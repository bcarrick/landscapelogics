// The interactive 3D viewport.
import * as THREE from 'three';
import { OrbitControls } from 'three/examples/jsm/controls/OrbitControls.js';
import { TransformControls } from 'three/examples/jsm/controls/TransformControls.js';
import { EffectComposer } from 'three/examples/jsm/postprocessing/EffectComposer.js';
import { RenderPass } from 'three/examples/jsm/postprocessing/RenderPass.js';
import { SMAAPass } from 'three/examples/jsm/postprocessing/SMAAPass.js';
import { OutlinePass } from 'three/examples/jsm/postprocessing/OutlinePass.js';
import { UnrealBloomPass } from 'three/examples/jsm/postprocessing/UnrealBloomPass.js';
import { ShaderPass } from 'three/examples/jsm/postprocessing/ShaderPass.js';
import { OutputPass } from 'three/examples/jsm/postprocessing/OutputPass.js';
import { GTAOPass } from 'three/examples/jsm/postprocessing/GTAOPass.js';
import { store, getObj } from '../app/store';
import { tools, type PtrEvent } from '../app/tools';
import { SceneSync, type LightSource } from './SceneSync';
import { EnvironmentRig } from './environment';
import { materials } from './materials';
import { tickEffects } from './effects';
import { translateObject, rotateObject, objectCenter, selectionBounds } from '../model/transform';
import { initSkeleton } from './builders/house';
import type { AnyObject, Project } from '../model/types';

/** Lightweight photographic color grading + gentle lens vignette for crisp VizTerra-like realism. */
const RealismGradeShader = {
  uniforms: {
    tDiffuse: { value: null },
    uContrast: { value: 1.055 },
    uSaturation: { value: 1.1 },
    uWarmth: { value: 0.0 },
    uVignette: { value: 0.1 },
  },
  vertexShader: `
    varying vec2 vUv;
    void main() {
      vUv = uv;
      gl_Position = projectionMatrix * modelViewMatrix * vec4(position, 1.0);
    }
  `,
  fragmentShader: `
    uniform sampler2D tDiffuse;
    uniform float uContrast;
    uniform float uSaturation;
    uniform float uWarmth;
    uniform float uVignette;
    varying vec2 vUv;
    void main() {
      vec4 tex = texture2D(tDiffuse, vUv);
      vec3 c = tex.rgb;
      // Subtle warm golden-hour grade
      c *= vec3(1.0 + uWarmth * 0.06, 1.0 + uWarmth * 0.015, 1.0 - uWarmth * 0.055);
      // Vibrance-aware saturation (boosts muted greens/blues without clipping brights)
      float luma = dot(c, vec3(0.2126, 0.7152, 0.0722));
      float mx = max(c.r, max(c.g, c.b));
      float mn = min(c.r, min(c.g, c.b));
      float sat = mx > 0.001 ? (mx - mn) / mx : 0.0;
      float boost = mix(uSaturation, 1.0, sat * 0.65);
      c = mix(vec3(luma), c, boost);
      // Gentle S-curve midtone contrast in linear-ish space
      c = max(vec3(0.0), (c - 0.18) * uContrast + 0.18);
      // Subtle photographic lens vignette
      vec2 d = vUv - 0.5;
      float vig = 1.0 - dot(d, d) * uVignette * 2.0;
      c *= clamp(vig, 0.78, 1.0);
      gl_FragColor = vec4(c, tex.a);
    }
  `,
};

export interface CameraState {
  position: [number, number, number];
  target: [number, number, number];
  fov: number;
}

const QUALITY = {
  low: { ratio: 1, shadow: 1024, ao: false, bloom: false, lights: 4, tex: 256, aniso: 2 },
  medium: { ratio: 1.25, shadow: 2048, ao: false, bloom: true, lights: 8, tex: 512, aniso: 4 },
  high: { ratio: 1.5, shadow: 4096, ao: true, bloom: true, lights: 12, tex: 512, aniso: 8 },
  ultra: { ratio: 2, shadow: 4096, ao: true, bloom: true, lights: 16, tex: 1024, aniso: 16 },
};

export class Viewport3D {
  readonly renderer: THREE.WebGLRenderer;
  readonly scene = new THREE.Scene();
  readonly camera = new THREE.PerspectiveCamera(50, 1, 0.1, 6000);
  readonly controls: OrbitControls;
  readonly sync = new SceneSync();
  readonly env = new EnvironmentRig();
  private composer: EffectComposer;
  private renderPass: RenderPass;
  private outline: OutlinePass;
  private bloom: UnrealBloomPass;
  private gtao: GTAOPass | null = null;
  private gradePass: ShaderPass;
  private output: OutputPass;
  private transform: TransformControls;
  private gizmoProxy = new THREE.Object3D();
  private gizmoStart: { pos: THREE.Vector3; rot: number; originals: Map<string, AnyObject> } | null = null;
  private helpers = new THREE.Group();
  /** Faint dashed outline of the lot on the ground, so an empty site is easy to see in 3D. */
  private siteOutline = new THREE.Line(
    new THREE.BufferGeometry(),
    new THREE.LineDashedMaterial({ color: '#f4f8f2', dashSize: 0.9, gapSize: 0.6, transparent: true, opacity: 0.55, depthWrite: false }),
  );
  private draftLine: THREE.Line;
  private cursorMark: THREE.Mesh;
  private ghost: THREE.Object3D | null = null;
  private ghostKey = '';
  private pointLights: THREE.PointLight[] = [];
  private spotLights: THREE.SpotLight[] = [];
  private lightGroup = new THREE.Group();
  private lightsAttached = false;
  private raf = 0;
  private clock = new THREE.Clock();
  private lastProject: unknown = null;
  private lastSyncTime = 0;
  private pendingSync = true;
  private container: HTMLElement;
  private ro: ResizeObserver;
  private visible = true;
  private keys = new Set<string>();
  private walkYaw = 0;
  private walkPitch = 0;
  private dragLook: { x: number; y: number } | null = null;
  private quality: keyof typeof QUALITY = 'high';
  private unsub: (() => void)[] = [];
  private raycaster = new THREE.Raycaster();
  private pointerDown: { x: number; y: number; button: number; t: number } | null = null;
  private lastHoverCheck = 0;
  fitted = false;
  private fittedId = '';
  onContextMenu: ((x: number, y: number, id: string | null) => void) | null = null;
  /** external per-frame hook (video/presentation) */
  onFrame: ((dt: number) => void) | null = null;
  /** when true the loop does not drive camera controls (video playback) */
  externalCamera = false;

  constructor(container: HTMLElement) {
    this.container = container;
    this.renderer = new THREE.WebGLRenderer({ antialias: false, preserveDrawingBuffer: true, powerPreference: 'high-performance' });
    this.renderer.outputColorSpace = THREE.SRGBColorSpace;
    this.renderer.toneMapping = THREE.AgXToneMapping;
    this.renderer.toneMappingExposure = 1;
    this.renderer.shadowMap.enabled = true;
    this.renderer.shadowMap.type = THREE.PCFSoftShadowMap;
    this.renderer.domElement.className = 'viewport3d-canvas';
    this.renderer.domElement.tabIndex = 0;
    container.appendChild(this.renderer.domElement);

    this.camera.position.set(25, 22, 30);
    this.controls = new OrbitControls(this.camera, this.renderer.domElement);
    this.controls.enableDamping = true;
    this.controls.dampingFactor = 0.12;
    this.controls.maxPolarAngle = Math.PI * 0.495;
    this.controls.minDistance = 1;
    this.controls.maxDistance = 900;
    this.controls.screenSpacePanning = false;
    this.controls.mouseButtons = { LEFT: THREE.MOUSE.ROTATE, MIDDLE: THREE.MOUSE.DOLLY, RIGHT: THREE.MOUSE.PAN };

    this.scene.add(this.env.group, this.sync.root, this.helpers, this.lightGroup);
    this.lightGroup.visible = false;

    const mat = new THREE.LineBasicMaterial({ color: '#1c7ed6', depthTest: false, transparent: true });
    this.draftLine = new THREE.Line(new THREE.BufferGeometry(), mat);
    this.draftLine.renderOrder = 20;
    this.draftLine.frustumCulled = false;
    this.cursorMark = new THREE.Mesh(new THREE.RingGeometry(0.12, 0.2, 24), new THREE.MeshBasicMaterial({ color: '#f76707', depthTest: false, side: THREE.DoubleSide, transparent: true }));
    this.cursorMark.rotation.x = -Math.PI / 2;
    this.cursorMark.renderOrder = 21;
    this.cursorMark.visible = false;
    this.helpers.add(this.draftLine, this.cursorMark, this.siteOutline);
    this.siteOutline.renderOrder = 2;

    // transform gizmo
    this.transform = new TransformControls(this.camera, this.renderer.domElement);
    this.transform.setSpace('world');
    this.transform.showY = false;
    this.transform.setSize(0.9);
    const helper: THREE.Object3D = (this.transform as any).getHelper ? (this.transform as any).getHelper() : (this.transform as unknown as THREE.Object3D);
    this.scene.add(helper, this.gizmoProxy);
    this.transform.addEventListener('dragging-changed', (e: any) => {
      this.controls.enabled = !e.value;
      if (e.value) this.gizmoBegin();
      else this.gizmoEnd();
    });
    this.transform.addEventListener('objectChange', () => this.gizmoChange());

    // post-processing
    const size = new THREE.Vector2(1, 1);
    // The composer target is deliberately not multisampled: with any MSAA render in the frame, Chromium on
    // macOS (ANGLE over Metal) turns UnrealBloomPass's output transparent black and the whole 3D view goes
    // dark. Edges are antialiased by the SMAA pass after tone mapping instead.
    const rt = new THREE.WebGLRenderTarget(1, 1, { type: THREE.HalfFloatType });
    this.composer = new EffectComposer(this.renderer, rt);
    this.renderPass = new RenderPass(this.scene, this.camera);
    this.composer.addPass(this.renderPass);
    try {
      this.gtao = new GTAOPass(this.scene, this.camera, 1, 1);
      this.gtao.output = GTAOPass.OUTPUT.Default;
      (this.gtao as any).blendIntensity = 0.92;
      this.gtao.updateGtaoMaterial({ radius: 0.9, distanceExponent: 1.4, thickness: 1.6, scale: 1.15, samples: 16 });
      this.gtao.updatePdMaterial({ lumaPhi: 10, depthPhi: 2, normalPhi: 3, radius: 6, rings: 2, samples: 14 });
      this.composer.addPass(this.gtao);
    } catch (e) {
      this.gtao = null;
    }
    this.outline = new OutlinePass(size, this.scene, this.camera);
    this.outline.edgeStrength = 4;
    this.outline.edgeThickness = 1.2;
    this.outline.visibleEdgeColor.set('#3fa2ff');
    this.outline.hiddenEdgeColor.set('#1d4f7a');
    this.composer.addPass(this.outline);
    this.bloom = new UnrealBloomPass(size, 0.3, 0.55, 1.05);
    this.composer.addPass(this.bloom);
    this.gradePass = new ShaderPass(RealismGradeShader);
    this.composer.addPass(this.gradePass);
    this.output = new OutputPass();
    this.composer.addPass(this.output);
    this.composer.addPass(new SMAAPass());

    this.makeLightPool(16, 16);

    const el = this.renderer.domElement;
    el.addEventListener('pointerdown', this.onDown);
    el.addEventListener('pointermove', this.onMove);
    el.addEventListener('pointerup', this.onUp);
    el.addEventListener('dblclick', this.onDbl);
    el.addEventListener('contextmenu', (e) => e.preventDefault());
    el.addEventListener('wheel', this.onWheel, { passive: false });
    window.addEventListener('keydown', this.onKey);
    window.addEventListener('keyup', this.onKeyUp);
    this.ro = new ResizeObserver(() => this.resize());
    this.ro.observe(container);
    this.unsub.push(store.subscribe(() => this.onStore()));
    materials.onTextureReady = ((prev) => () => {
      prev?.();
    })(materials.onTextureReady);
    initSkeleton().then(() => {
      // rebuild houses once the roof solver is ready
      for (const [id, rec] of this.sync.nodes) if (rec.obj.type === 'house') this.sync.nodes.delete(id), this.sync.root.remove(rec.node);
      this.lastProject = null;
      this.pendingSync = true;
    });
    this.resize();
    this.applyQuality();
    this.doSync(true);
    this.loop();
  }

  dispose() {
    cancelAnimationFrame(this.raf);
    this.ro.disconnect();
    this.unsub.forEach((u) => u());
    window.removeEventListener('keydown', this.onKey);
    window.removeEventListener('keyup', this.onKeyUp);
    this.transform.dispose();
    this.controls.dispose();
    this.sync.grassField.dispose();
    this.renderer.dispose();
    this.renderer.domElement.remove();
  }

  setVisible(v: boolean) {
    this.visible = v;
    if (v) {
      if (store.get().project !== this.lastProject) this.pendingSync = true;
      this.resize();
    }
  }

  private makeLightPool(nPoint: number, nSpot: number) {
    for (let i = 0; i < nPoint; i++) {
      const l = new THREE.PointLight('#ffd8a8', 0, 8, 2);
      l.castShadow = false;
      this.pointLights.push(l);
      this.lightGroup.add(l);
    }
    for (let i = 0; i < nSpot; i++) {
      const l = new THREE.SpotLight('#ffd8a8', 0, 10, 0.6, 0.6, 2);
      l.castShadow = false;
      this.spotLights.push(l);
      this.lightGroup.add(l, l.target);
    }
  }

  applyQuality() {
    const s = store.get();
    const q = QUALITY[s.config.quality] ?? QUALITY.high;
    this.quality = s.config.quality;
    const fast = s.fastEdit;
    this.renderer.setPixelRatio(fast ? 1 : Math.min(window.devicePixelRatio || 1, q.ratio));
    this.env.sun.shadow.mapSize.set(q.shadow, q.shadow);
    this.env.sun.shadow.map?.dispose();
    (this.env.sun.shadow as any).map = null;
    if (this.gtao) this.gtao.enabled = q.ao && !fast;
    materials.setQuality(q.tex, q.aniso);
    this.resize();
  }

  resize() {
    const r = this.container.getBoundingClientRect();
    const w = Math.max(1, Math.floor(r.width)),
      h = Math.max(1, Math.floor(r.height));
    this.renderer.setSize(w, h, false);
    this.renderer.domElement.style.width = w + 'px';
    this.renderer.domElement.style.height = h + 'px';
    this.camera.aspect = w / h;
    this.camera.updateProjectionMatrix();
    const pr = this.renderer.getPixelRatio();
    this.composer.setPixelRatio(pr);
    this.composer.setSize(w, h);
  }

  // ------------------------------------------------------------------ store sync
  private onStore() {
    this.updateLeftDrag();
    const s = store.get();
    if (s.project !== this.lastProject) this.pendingSync = true;
    if (s.config.quality !== this.quality) this.applyQuality();
    this.updateOutline();
    this.updateGizmo();
  }

  private doSync(force = false) {
    const s = store.get();
    const now = performance.now();
    // throttle heavy rebuilds while dragging
    if (!force && store.inTransaction() && now - this.lastSyncTime < 90) return;
    this.pendingSync = false;
    this.lastSyncTime = now;
    this.lastProject = s.project;
    const site = store.site();
    try {
      this.sync.sync(s.project, site, { stage: s.stage, season: s.project.env.season, presentation: s.presentation, hiddenTypes: s.hiddenTypes, quality: s.config.quality });
    } catch (e) {
      console.error('SceneSync error:', e);
    }
    this.updateSiteOutline(s.project, site, s.presentation);
    {
      const f = site.terrain;
      const g = f.grid;
      let mn = Infinity;
      for (let i = 0; i < g.nx; i++) mn = Math.min(mn, f.h[i], f.h[(g.ny - 1) * g.nx + i]);
      for (let j = 0; j < g.ny; j++) mn = Math.min(mn, f.h[j * g.nx], f.h[j * g.nx + g.nx - 1]);
      const halfMin = Math.min((g.nx - 1) * g.step, (g.ny - 1) * g.step) / 2;
      // Fit sun shadow frustum tightly around actual design objects for crisp architectural shadows
      const ob = selectionBounds(s.project.objects.filter((o) => !o.hidden && o.type !== 'propertyLine' && o.type !== 'guide'));
      const shadowBox = ob
        ? {
            cx: (ob.minX + ob.maxX) / 2,
            cz: -((ob.minY + ob.maxY) / 2),
            radius: Math.max(ob.maxX - ob.minX, ob.maxY - ob.minY) * 0.65 + 7,
          }
        : undefined;
      this.env.setBounds(s.project.site, mn - 0.04, halfMin * 0.92, shadowBox);
    }
    if (!this.fitted || s.project.id !== this.fittedId) {
      this.fitted = true;
      this.fittedId = s.project.id;
      const initCam = s.project.initialCameraID ? s.project.cameras.find((c) => c.id === s.project.initialCameraID) : undefined;
      if (initCam) {
        this.setCamera({ position: initCam.position, target: initCam.target, fov: initCam.fov });
      } else {
        this.frameSite();
      }
    }
    this.updateOutline();
    this.updateGizmo();
  }

  private updateSiteOutline(project: Project, site: ReturnType<typeof store.site>, presentation: boolean) {
    const hasLotLine = project.objects.some((o) => o.type === 'propertyLine' && !o.hidden);
    this.siteOutline.visible = !presentation && !hasLotLine;
    if (!this.siteOutline.visible) return;
    const s = project.site;
    const corners = [
      [s.x, s.y],
      [s.x + s.width, s.y],
      [s.x + s.width, s.y + s.depth],
      [s.x, s.y + s.depth],
      [s.x, s.y],
    ];
    const pts: THREE.Vector3[] = [];
    for (let i = 0; i < 4; i++) {
      const [ax, ay] = corners[i];
      const [bx, by] = corners[i + 1];
      const n = Math.max(1, Math.ceil(Math.hypot(bx - ax, by - ay)));
      for (let k = 0; k < n; k++) {
        const x = ax + ((bx - ax) * k) / n;
        const y = ay + ((by - ay) * k) / n;
        pts.push(new THREE.Vector3(x, site.terrain.heightAt(x, y) + 0.06, -y));
      }
    }
    pts.push(pts[0].clone());
    this.siteOutline.geometry.dispose();
    this.siteOutline.geometry = new THREE.BufferGeometry().setFromPoints(pts);
    this.siteOutline.computeLineDistances();
  }

  /** Overview of the whole lot from the south-east, fitted to the view's shape. */
  frameSite() {
    const s = store.get().project.site;
    const c = new THREE.Vector3(s.x + s.width / 2, 0, -(s.y + s.depth / 2));
    const radius = Math.hypot(s.width, s.depth) / 2;
    const vfov = THREE.MathUtils.degToRad(this.camera.fov);
    const hfov = 2 * Math.atan(Math.tan(vfov / 2) * this.camera.aspect);
    const dist = (radius * 1.08) / Math.sin(Math.min(vfov, hfov) / 2);
    const dir = new THREE.Vector3(0.45, 0.62, 0.65).normalize();
    this.controls.target.copy(c);
    this.camera.position.copy(c).addScaledVector(dir, Math.min(dist, 400));
    this.controls.update();
  }

  /** Magazine-style human eye-level backyard perspective looking toward the house & yard center. */
  frameEyeLevel() {
    const p = store.get().project;
    const s = p.site;
    const ob = selectionBounds(p.objects.filter((o) => !o.hidden && o.type !== 'propertyLine'));
    const cx = ob ? (ob.minX + ob.maxX) / 2 : s.x + s.width / 2;
    const cy = ob ? (ob.minY + ob.maxY) / 2 : s.y + s.depth / 2;
    const span = ob ? Math.max(ob.maxX - ob.minX, ob.maxY - ob.minY) : Math.max(s.width, s.depth);
    const dist = Math.max(10, Math.min(26, span * 0.68));
    const px = cx + dist * 0.42;
    const py = cy - dist * 0.85;
    const g = store.site().surfaceAt(px, py).h;
    const tH = store.site().surfaceAt(cx, cy).h;
    this.animateTo(
      {
        position: [px, g + 1.7, -py],
        target: [cx, tH + 1.4, -cy],
        fov: 46,
      },
      0.7,
    );
  }

  /** Elevated 3/4 bird's-eye architectural hero perspective. */
  frameHero() {
    const p = store.get().project;
    const s = p.site;
    const ob = selectionBounds(p.objects.filter((o) => !o.hidden && o.type !== 'propertyLine'));
    const cx = ob ? (ob.minX + ob.maxX) / 2 : s.x + s.width / 2;
    const cy = ob ? (ob.minY + ob.maxY) / 2 : s.y + s.depth / 2;
    const r = ob ? Math.max(12, Math.max(ob.maxX - ob.minX, ob.maxY - ob.minY)) : Math.max(s.width, s.depth);
    const tH = store.site().surfaceAt(cx, cy).h;
    this.animateTo(
      {
        position: [cx + r * 0.52, tH + r * 0.46, -(cy - r * 0.78)],
        target: [cx, tH + 0.6, -cy],
        fov: 48,
      },
      0.7,
    );
  }

  private updateOutline() {
    const s = store.get();
    const objs: THREE.Object3D[] = [];
    if (!s.presentation)
      for (const id of s.selection) {
        const n = this.sync.objectNode(id);
        if (n) objs.push(n);
      }
    this.outline.selectedObjects = objs;
    this.outline.enabled = objs.length > 0;
  }

  // ------------------------------------------------------------------ gizmo
  private updateGizmo() {
    const s = store.get();
    const sel = s.selection.map((id) => getObj(id)).filter(Boolean) as AnyObject[];
    const movable = sel.length > 0 && s.tool === 'select' && !s.presentation && !s.walk && !s.viewOnly && sel.every((o) => !o.locked && o.type !== 'terrainLine' && o.type !== 'markup');
    if (!movable) {
      if (this.transform.object) this.transform.detach();
      return;
    }
    if (this.gizmoStart) return;
    const c = sel.length === 1 ? objectCenter(sel[0]) : avgCenter(sel);
    const site = store.site();
    const h = site.surfaceAt(c.x, c.y).h;
    this.gizmoProxy.position.set(c.x, h + 0.05, -c.y);
    this.gizmoProxy.rotation.set(0, 0, 0);
    if (this.transform.object !== this.gizmoProxy) this.transform.attach(this.gizmoProxy);
    this.transform.setMode(s.toolOpts.gizmoMode === 'rotate' ? 'rotate' : 'translate');
    this.transform.showX = this.transform.showZ = s.toolOpts.gizmoMode !== 'rotate';
    this.transform.showY = s.toolOpts.gizmoMode === 'rotate';
  }

  private gizmoBegin() {
    const s = store.get();
    const objs = s.selection.map((id) => getObj(id)).filter(Boolean) as AnyObject[];
    this.gizmoStart = { pos: this.gizmoProxy.position.clone(), rot: this.gizmoProxy.rotation.y, originals: new Map(objs.map((o) => [o.id, JSON.parse(JSON.stringify(o))])) };
    store.begin('gizmo');
  }

  private gizmoChange() {
    const g = this.gizmoStart;
    if (!g) return;
    const dx = this.gizmoProxy.position.x - g.pos.x;
    const dy = -(this.gizmoProxy.position.z - g.pos.z);
    const dr = this.gizmoProxy.rotation.y - g.rot;
    const center = { x: g.pos.x, y: -g.pos.z };
    const snapG = store.get().snaps.grid ? tools.gridSize() : 0;
    const sdx = snapG ? Math.round(dx / snapG) * snapG : dx;
    const sdy = snapG ? Math.round(dy / snapG) * snapG : dy;
    store.update(
      (p) => {
        for (const [id, orig] of g.originals) {
          const idx = p.objects.findIndex((o) => o.id === id);
          if (idx < 0) continue;
          const c = JSON.parse(JSON.stringify(orig));
          if (Math.abs(dr) > 1e-6) rotateObject(c, dr, center);
          translateObject(c, sdx, sdy);
          p.objects[idx] = c;
        }
      },
      { history: false },
    );
  }

  private gizmoEnd() {
    store.commit();
    this.gizmoStart = null;
    this.updateGizmo();
  }

  // ------------------------------------------------------------------ picking
  private ndc(ev: { clientX: number; clientY: number }): THREE.Vector2 {
    const r = this.renderer.domElement.getBoundingClientRect();
    return new THREE.Vector2(((ev.clientX - r.left) / r.width) * 2 - 1, -((ev.clientY - r.top) / r.height) * 2 + 1);
  }

  /** Pick the design object and/or ground point under the cursor. */
  pick(ev: { clientX: number; clientY: number }, objectsOnly = false): { id: string | null; point: THREE.Vector3 | null } {
    this.raycaster.setFromCamera(this.ndc(ev), this.camera);
    const targets: THREE.Object3D[] = [];
    for (const [, rec] of this.sync.nodes) if (rec.node.visible) targets.push(rec.node);
    const hits = this.raycaster.intersectObjects(targets, true);
    let best: { id: string | null; point: THREE.Vector3; d: number } | null = null;
    for (const h of hits) {
      let o: THREE.Object3D | null = h.object;
      let id: string | null = null;
      while (o) {
        if (o.userData.objId) {
          id = o.userData.objId;
          break;
        }
        o = o.parent;
      }
      if ((h.object as any).isSprite || (h.object as any).isLine || (h.object as any).isPoints) continue;
      best = { id, point: h.point, d: h.distance };
      break;
    }
    if (objectsOnly) return { id: best?.id ?? null, point: best?.point ?? null };
    // terrain via ray marching
    const tp = this.rayTerrain(this.raycaster.ray);
    if (tp && (!best || this.camera.position.distanceTo(tp) < best.d - 0.01)) return { id: null, point: tp };
    return { id: best?.id ?? null, point: best?.point ?? tp };
  }

  private rayTerrain(ray: THREE.Ray): THREE.Vector3 | null {
    const field = store.site().terrain;
    const p = ray.origin.clone();
    const d = ray.direction;
    let step = 0.5;
    let prevAbove = p.y > field.heightAt(p.x, -p.z);
    for (let t = 0; t < 1500; ) {
      const q = ray.origin.clone().addScaledVector(d, t);
      const h = field.heightAt(q.x, -q.z);
      const above = q.y > h;
      if (!above && prevAbove) {
        // refine
        let a = Math.max(0, t - step),
          b = t;
        for (let i = 0; i < 20; i++) {
          const m = (a + b) / 2;
          const qm = ray.origin.clone().addScaledVector(d, m);
          if (qm.y > field.heightAt(qm.x, -qm.z)) a = m;
          else b = m;
        }
        return ray.origin.clone().addScaledVector(d, (a + b) / 2);
      }
      prevAbove = above;
      step = Math.min(4, 0.25 + t * 0.02);
      t += step;
    }
    // fallback: plane y = 0
    if (Math.abs(d.y) > 1e-6) {
      const t = -ray.origin.y / d.y;
      if (t > 0) return ray.origin.clone().addScaledVector(d, t);
    }
    return null;
  }

  private ptrEvent(ev: PointerEvent | MouseEvent): PtrEvent | null {
    const hit = this.pick(ev);
    if (!hit.point) return null;
    const dist = this.camera.position.distanceTo(hit.point);
    const r = this.renderer.domElement.getBoundingClientRect();
    const tol = (dist * Math.tan((this.camera.fov * Math.PI) / 360) * 2 * 8) / r.height;
    return {
      p: { x: hit.point.x, y: -hit.point.z },
      tol,
      hitId: hit.id,
      hitZ: hit.point.y,
      button: ev.button,
      shift: ev.shiftKey,
      ctrl: ev.ctrlKey || ev.metaKey,
      alt: ev.altKey,
      view: '3d',
    };
  }

  private isToolActive(): boolean {
    const t = store.get().tool;
    return t !== 'select' && t !== 'pan';
  }

  private onDown = (ev: PointerEvent) => {
    this.renderer.domElement.focus();
    if (store.get().walk) {
      this.dragLook = { x: ev.clientX, y: ev.clientY };
      this.renderer.domElement.setPointerCapture(ev.pointerId);
      return;
    }
    this.pointerDown = { x: ev.clientX, y: ev.clientY, button: ev.button, t: performance.now() };
    if (this.isToolActive() && ev.button === 0) {
      this.controls.enabled = false;
      const e = this.ptrEvent(ev);
      if (e) tools.down(e);
      this.renderer.domElement.setPointerCapture(ev.pointerId);
    }
  };

  private onMove = (ev: PointerEvent) => {
    if (store.get().walk && this.dragLook) {
      const dx = ev.clientX - this.dragLook.x,
        dy = ev.clientY - this.dragLook.y;
      this.dragLook = { x: ev.clientX, y: ev.clientY };
      this.walkYaw -= dx * 0.004;
      this.walkPitch = Math.max(-1.3, Math.min(1.3, this.walkPitch - dy * 0.004));
      return;
    }
    const now = performance.now();
    if (this.isToolActive()) {
      if (now - this.lastHoverCheck < 30) return;
      this.lastHoverCheck = now;
      const e = this.ptrEvent(ev);
      if (e) {
        tools.move(e);
        this.cursorMark.visible = true;
        this.cursorMark.position.set(e.p.x, (e.hitZ ?? 0) + 0.03, -e.p.y);
      }
      return;
    }
    if (now - this.lastHoverCheck < 60 || ev.buttons) return;
    this.lastHoverCheck = now;
    const hit = this.pick(ev, true);
    if (hit.id !== store.get().hover) store.set({ hover: hit.id });
  };

  private onUp = (ev: PointerEvent) => {
    if (this.dragLook) {
      this.dragLook = null;
      return;
    }
    const pd = this.pointerDown;
    this.pointerDown = null;
    if (this.isToolActive()) {
      const e = this.ptrEvent(ev);
      if (e) tools.up(e);
      this.controls.enabled = true;
      return;
    }
    if (!pd) return;
    const moved = Math.hypot(ev.clientX - pd.x, ev.clientY - pd.y) > 4;
    if (moved || (this.transform as any).dragging) return;
    const hit = this.pick(ev, true);
    if (pd.button === 2) {
      const r = this.renderer.domElement.getBoundingClientRect();
      this.onContextMenu?.(ev.clientX - r.left, ev.clientY - r.top, hit.id);
      return;
    }
    if (pd.button === 0) {
      const e = this.ptrEvent(ev);
      if (e) {
        e.hitId = hit.id;
        tools.down(e);
        tools.up(e);
      }
    }
  };

  private onDbl = (ev: MouseEvent) => {
    const e = this.ptrEvent(ev);
    if (!e) return;
    if (this.isToolActive()) {
      tools.dblclick(e);
      return;
    }
    // focus the camera on the double-clicked point
    if (e.hitZ !== undefined) {
      const target = new THREE.Vector3(e.p.x, e.hitZ, -e.p.y);
      const off = this.camera.position.clone().sub(this.controls.target);
      this.animateTo({ position: target.clone().add(off.multiplyScalar(0.6)).toArray() as any, target: target.toArray() as any, fov: this.camera.fov }, 0.6);
    }
  };

  private onWheel = (ev: WheelEvent) => {
    if (store.get().walk) {
      ev.preventDefault();
      this.camera.fov = Math.max(25, Math.min(90, this.camera.fov + ev.deltaY * 0.02));
      this.camera.updateProjectionMatrix();
    }
  };

  private onKey = (ev: KeyboardEvent) => {
    if (!this.visible) return;
    const t = ev.target as HTMLElement;
    if (t && (t.tagName === 'INPUT' || t.tagName === 'TEXTAREA' || t.tagName === 'SELECT')) return;
    this.keys.add(ev.key.toLowerCase());
    if (ev.key === ' ') this.updateLeftDrag();
    if (ev.key === 'Escape' && store.get().walk) store.set({ walk: null });
  };
  private onKeyUp = (ev: KeyboardEvent) => {
    this.keys.delete(ev.key.toLowerCase());
    if (ev.key === ' ') this.updateLeftDrag();
  };

  /** Left-drag orbits; with the Pan tool or while Space is held it pans, as in the site plan. Right-drag always pans. */
  private updateLeftDrag() {
    const pan = store.get().tool === 'pan' || this.keys.has(' ');
    this.controls.mouseButtons.LEFT = pan ? THREE.MOUSE.PAN : THREE.MOUSE.ROTATE;
  }

  // ------------------------------------------------------------------ camera
  getCamera(): CameraState {
    return { position: this.camera.position.toArray() as any, target: this.controls.target.toArray() as any, fov: this.camera.fov };
  }

  setCamera(c: CameraState) {
    this.camera.position.fromArray(c.position);
    this.controls.target.fromArray(c.target);
    this.camera.fov = c.fov;
    this.camera.updateProjectionMatrix();
    this.camera.lookAt(this.controls.target);
    if (store.get().walk) {
      const d = this.controls.target.clone().sub(this.camera.position).normalize();
      this.walkYaw = Math.atan2(-d.x, -d.z);
      this.walkPitch = Math.asin(d.y);
    }
  }

  private anim: { from: CameraState; to: CameraState; t: number; dur: number } | null = null;
  animateTo(to: CameraState, dur = 1) {
    this.anim = { from: this.getCamera(), to, t: 0, dur };
  }

  enterWalk(mode: 'walk' | 'fly') {
    const d = this.controls.target.clone().sub(this.camera.position);
    if (mode === 'walk') {
      const t = this.controls.target;
      const h = store.site().surfaceAt(t.x, -t.z).h;
      const back = new THREE.Vector3(d.x, 0, d.z).normalize().multiplyScalar(-6);
      this.camera.position.set(t.x + back.x, h + 1.65, t.z + back.z);
      d.copy(t).sub(this.camera.position);
    }
    d.normalize();
    this.walkYaw = Math.atan2(-d.x, -d.z);
    this.walkPitch = mode === 'walk' ? -0.05 : Math.asin(d.y);
    this.controls.enabled = false;
  }

  exitWalk() {
    const dir = new THREE.Vector3(0, 0, -1).applyEuler(new THREE.Euler(this.walkPitch, this.walkYaw, 0, 'YXZ'));
    this.controls.target.copy(this.camera.position).addScaledVector(dir, 8);
    this.controls.enabled = true;
  }

  private walkStep(dt: number, mode: 'walk' | 'fly') {
    const speed = (store.get().config.walkSpeed || 1.4) * (this.keys.has('shift') ? 3 : 1) * (mode === 'fly' ? 4 : 1.6);
    const fwd = new THREE.Vector3(-Math.sin(this.walkYaw), 0, -Math.cos(this.walkYaw));
    const right = new THREE.Vector3(-fwd.z, 0, fwd.x);
    const mv = new THREE.Vector3();
    if (this.keys.has('w') || this.keys.has('arrowup')) mv.add(fwd);
    if (this.keys.has('s') || this.keys.has('arrowdown')) mv.sub(fwd);
    if (this.keys.has('d') || this.keys.has('arrowright')) mv.add(right);
    if (this.keys.has('a') || this.keys.has('arrowleft')) mv.sub(right);
    if (mode === 'fly') {
      if (this.keys.has('e') || this.keys.has(' ')) mv.y += 1;
      if (this.keys.has('q')) mv.y -= 1;
    }
    if (mv.lengthSq() > 0) mv.normalize().multiplyScalar(speed * dt);
    this.camera.position.add(mv);
    if (mode === 'walk') {
      const h = store.site().surfaceAt(this.camera.position.x, -this.camera.position.z, undefined, false).h + 1.65;
      this.camera.position.y += (h - this.camera.position.y) * Math.min(1, dt * 8);
    } else {
      const g = store.site().terrain.heightAt(this.camera.position.x, -this.camera.position.z) + 0.5;
      if (this.camera.position.y < g) this.camera.position.y = g;
    }
    this.camera.rotation.set(this.walkPitch, this.walkYaw, 0, 'YXZ');
  }

  // ------------------------------------------------------------------ helpers
  private updateHelpers() {
    const ov = tools.overlay;
    const s = store.get();
    const site = store.site();
    const dr = ov.draft;
    if (dr && dr.length >= 2) {
      const pts: THREE.Vector3[] = [];
      for (let i = 0; i < dr.length; i++) {
        const p = dr[i];
        pts.push(new THREE.Vector3(p.x, site.surfaceAt(p.x, p.y).h + 0.06, -p.y));
      }
      if (ov.draftClosed) pts.push(pts[0].clone());
      this.draftLine.geometry.dispose();
      this.draftLine.geometry = new THREE.BufferGeometry().setFromPoints(pts);
      this.draftLine.visible = true;
    } else this.draftLine.visible = false;
    if (!this.isToolActive()) this.cursorMark.visible = false;
    // placement ghost
    const g = ov.ghost;
    const key = g ? `${g.kind}|${g.id}` : '';
    if (key !== this.ghostKey) {
      if (this.ghost) this.helpers.remove(this.ghost);
      this.ghost = null;
      this.ghostKey = key;
      if (g) {
        this.ghost = g.kind === 'plant' ? this.sync.plantNode({ id: 'ghost', type: 'plant', species: g.id, x: 0, y: 0, rotation: 0, scale: 1, container: '', seed: 1, elevation: 0 }, s.project.env.season) : this.sync.itemNode({ id: 'ghost', type: 'item', item: g.id, x: 0, y: 0, rotation: 0, elevation: 0, autoElevate: true, scale: 1, colors: {} });
        this.helpers.add(this.ghost);
      }
    }
    if (this.ghost && g) {
      this.ghost.position.set(g.p.x, site.surfaceAt(g.p.x, g.p.y).h, -g.p.y);
      this.ghost.rotation.y = g.rot;
      if (g.kind === 'plant') this.ghost.scale.setScalar(s.toolOpts.plantScale ?? 1);
    }
  }

  private assignLights() {
    const s = store.get();
    const night = this.env.state.night;
    const lightsOn = s.project.env.lightsAuto ? night > 0.35 : s.project.env.lightsOn;
    const want = (lightsOn && night > 0.05) || this.sync.lights.some((l) => l.flicker);
    if (want !== this.lightsAttached) {
      this.lightsAttached = want;
      this.lightGroup.visible = want;
    }
    this.sync.frame(this.clock.elapsedTime, night, lightsOn, true);
    if (!want) return;
    const q = QUALITY[this.quality] ?? QUALITY.high;
    const camPos = this.camera.position;
    const sorted = this.sync.lights.slice().sort((a, b) => a.pos.distanceToSquared(camPos) - b.pos.distanceToSquared(camPos));
    const points = sorted.filter((l) => l.kind === 'point' && (lightsOn || l.flicker)).slice(0, q.lights);
    const spots = sorted.filter((l) => l.kind === 'spot' && lightsOn).slice(0, q.lights);
    const t = this.clock.elapsedTime;
    this.pointLights.forEach((pl, i) => {
      const src: LightSource | undefined = points[i];
      // Unused pool lights are hidden, not just dimmed: every visible light costs shading time
      // for every pixel. Changing the count recompiles shaders, which only happens when the
      // number of active lights changes (day/night, lights added or removed).
      pl.visible = !!src;
      if (!src) {
        pl.intensity = 0;
        return;
      }
      pl.position.copy(src.pos);
      pl.color.copy(src.color);
      pl.distance = src.distance;
      const flick = src.flicker ? 0.75 + 0.25 * Math.sin(t * 13 + i) * Math.sin(t * 7.3 + i * 2) : 1;
      pl.intensity = src.intensity * flick * (src.flicker ? Math.max(0.35, night) : 1);
    });
    this.spotLights.forEach((sl, i) => {
      const src = spots[i];
      sl.visible = !!src;
      if (!src) {
        sl.intensity = 0;
        return;
      }
      sl.position.copy(src.pos);
      if (src.target) sl.target.position.copy(src.target);
      sl.color.copy(src.color);
      sl.distance = src.distance;
      sl.angle = src.angle;
      sl.penumbra = src.penumbra;
      sl.intensity = src.intensity * 1.6;
      sl.target.updateMatrixWorld();
    });
  }

  private loop = () => {
    this.raf = requestAnimationFrame(this.loop);
    const dt = Math.min(0.1, this.clock.getDelta());
    if (!this.visible || this.renderer.xr.isPresenting) return;
    if (this.pendingSync) this.doSync();
    const s = store.get();
    if (this.anim) {
      this.anim.t += dt / this.anim.dur;
      const k = Math.min(1, this.anim.t);
      const e = k < 0.5 ? 2 * k * k : 1 - Math.pow(-2 * k + 2, 2) / 2;
      const a = this.anim.from,
        b = this.anim.to;
      this.camera.position.set(a.position[0] + (b.position[0] - a.position[0]) * e, a.position[1] + (b.position[1] - a.position[1]) * e, a.position[2] + (b.position[2] - a.position[2]) * e);
      this.controls.target.set(a.target[0] + (b.target[0] - a.target[0]) * e, a.target[1] + (b.target[1] - a.target[1]) * e, a.target[2] + (b.target[2] - a.target[2]) * e);
      this.camera.fov = a.fov + (b.fov - a.fov) * e;
      this.camera.updateProjectionMatrix();
      this.camera.lookAt(this.controls.target);
      if (k >= 1) this.anim = null;
    } else if (s.walk) this.walkStep(dt, s.walk);
    else if (!this.externalCamera) this.controls.update();
    this.onFrame?.(dt);
    this.env.update(s.project.env, s.project, this.renderer, this.scene, s.fastEdit, this.clock.elapsedTime);
    this.assignLights();
    this.updateHelpers();
    const sunDir = this.env.sun.position.clone().sub(this.env.sun.target.position).normalize();
    tickEffects(this.clock.elapsedTime, sunDir, this.env.sun.color, this.env.state.night, this.env.state.dusk);
    // Warm glow bloom at dusk & night only: in daylight it puts halos around sunlit white walls
    const night = this.env.state.night;
    const dusk = this.env.state.dusk;
    const bloomOk = !s.fastEdit && QUALITY[this.quality].bloom;
    this.bloom.enabled = bloomOk && (night > 0.15 || dusk > 0.35);
    this.bloom.strength = night > 0.15 ? 0.24 + night * 0.48 + dusk * 0.1 : 0.12 + dusk * 0.14;
    this.bloom.threshold = night > 0.15 ? 0.85 - night * 0.25 : 1.12 - dusk * 0.15;
    this.gradePass.enabled = !s.fastEdit;
    this.gradePass.uniforms.uWarmth.value = dusk * 0.85 - night * 0.2;
    this.gradePass.uniforms.uVignette.value = s.presentation ? 0.14 : 0.08;
    this.renderer.shadowMap.enabled = !s.fastEdit;
    // billboards
    for (const [, rec] of this.sync.nodes)
      if (rec.obj.type === 'image3d' && rec.obj.billboard)
        rec.node.traverse((c) => {
          if (c.userData.billboard) {
            const dx = this.camera.position.x - c.position.x,
              dz = this.camera.position.z - c.position.z;
            c.rotation.y = Math.atan2(dx, dz);
          }
        });
    this.composer.render(dt);
  };

  /** Render the current view to a canvas at a given size (tiles for large sizes). */
  async capture(width: number, height: number, cam?: CameraState): Promise<HTMLCanvasElement> {
    // The scene only follows the project while the 3D view is showing, so bring it up to date first
    // (otherwise a capture taken from the 2D plan, like the project thumbnail, shows an older design).
    if (this.pendingSync || store.get().project !== this.lastProject) this.doSync(true);
    const out = document.createElement('canvas');
    out.width = width;
    out.height = height;
    const ctx = out.getContext('2d')!;
    const prev = this.getCamera();
    if (cam) this.setCamera(cam);
    const prevAspect = this.camera.aspect;
    const prevSize = new THREE.Vector2();
    this.renderer.getSize(prevSize);
    const prevRatio = this.renderer.getPixelRatio();
    const helpersVis = this.helpers.visible;
    this.helpers.visible = false;
    const tvis = (this.transform as any).getHelper?.().visible;
    if ((this.transform as any).getHelper) (this.transform as any).getHelper().visible = false;
    const outlineObjs = this.outline.selectedObjects;
    this.outline.selectedObjects = [];
    this.outline.enabled = false;
    const maxTile = 2048;
    const tilesX = Math.ceil(width / maxTile),
      tilesY = Math.ceil(height / maxTile);
    const tw = Math.ceil(width / tilesX),
      th = Math.ceil(height / tilesY);
    this.renderer.setPixelRatio(1);
    this.renderer.setSize(tw, th, false);
    this.composer.setPixelRatio(1);
    this.composer.setSize(tw, th);
    this.camera.aspect = width / height;
    for (let ty = 0; ty < tilesY; ty++)
      for (let tx = 0; tx < tilesX; tx++) {
        if (tilesX * tilesY > 1) this.camera.setViewOffset(width, height, tx * tw, ty * th, tw, th);
        else this.camera.clearViewOffset();
        this.camera.updateProjectionMatrix();
        this.camera.updateMatrixWorld();
        this.env.update(store.get().project.env, store.get().project, this.renderer, this.scene, false);
        this.assignLights();
        this.composer.render(0.016);
        ctx.drawImage(this.renderer.domElement, 0, 0, tw, th, tx * tw, ty * th, tw, th);
        await new Promise((r) => setTimeout(r, 0));
      }
    this.camera.clearViewOffset();
    this.camera.aspect = prevAspect;
    this.camera.updateProjectionMatrix();
    this.helpers.visible = helpersVis;
    if ((this.transform as any).getHelper) (this.transform as any).getHelper().visible = tvis ?? true;
    this.outline.selectedObjects = outlineObjs;
    this.outline.enabled = outlineObjs.length > 0;
    this.renderer.setPixelRatio(prevRatio);
    this.renderer.setSize(prevSize.x, prevSize.y, false);
    this.resize();
    if (cam) this.setCamera(prev);
    return out;
  }

  /** Render a 360° equirectangular panorama from the current camera position. */
  async capturePanorama(width = 4096, height = 2048): Promise<HTMLCanvasElement> {
    this.doSync(true);
    const out = document.createElement('canvas');
    out.width = width;
    out.height = height;
    const ctx = out.getContext('2d')!;
    const prevSize = new THREE.Vector2();
    this.renderer.getSize(prevSize);
    const prevRatio = this.renderer.getPixelRatio();
    const helpersVis = this.helpers.visible;
    this.helpers.visible = false;
    const tvis = (this.transform as any).getHelper?.().visible;
    if ((this.transform as any).getHelper) (this.transform as any).getHelper().visible = false;
    const outlineObjs = this.outline.selectedObjects;
    this.outline.selectedObjects = [];
    this.outline.enabled = false;

    const cubeSize = Math.min(2048, Math.max(512, Math.round(height / 2)));
    const cubeRT = new THREE.WebGLCubeRenderTarget(cubeSize, {
      generateMipmaps: false,
      minFilter: THREE.LinearFilter,
      magFilter: THREE.LinearFilter,
      colorSpace: THREE.SRGBColorSpace,
    });
    const cubeCam = new THREE.CubeCamera(0.1, 4500, cubeRT);
    cubeCam.position.copy(this.camera.position);
    this.env.update(store.get().project.env, store.get().project, this.renderer, this.scene, false);
    this.assignLights();
    cubeCam.update(this.renderer, this.scene);

    const panoScene = new THREE.Scene();
    const panoCam = new THREE.OrthographicCamera(-1, 1, 1, -1, 0, 1);
    const mat = new THREE.ShaderMaterial({
      uniforms: { tCube: { value: cubeRT.texture } },
      vertexShader: `varying vec2 vUv; void main() { vUv = uv; gl_Position = vec4(position.xy, 0.0, 1.0); }`,
      fragmentShader: `
        uniform samplerCube tCube;
        varying vec2 vUv;
        void main() {
          float lon = (vUv.x - 0.5) * 6.28318530718;
          float lat = (vUv.y - 0.5) * 3.14159265359;
          vec3 dir = vec3(cos(lat) * sin(lon), sin(lat), -cos(lat) * cos(lon));
          gl_FragColor = textureCube(tCube, dir);
        }
      `,
    });
    const quad = new THREE.Mesh(new THREE.PlaneGeometry(2, 2), mat);
    panoScene.add(quad);

    this.renderer.setPixelRatio(1);
    this.renderer.setSize(width, height, false);
    this.renderer.render(panoScene, panoCam);
    ctx.drawImage(this.renderer.domElement, 0, 0, width, height);

    quad.geometry.dispose();
    mat.dispose();
    cubeRT.dispose();

    this.helpers.visible = helpersVis;
    if ((this.transform as any).getHelper) (this.transform as any).getHelper().visible = tvis ?? true;
    this.outline.selectedObjects = outlineObjs;
    this.outline.enabled = outlineObjs.length > 0;
    this.renderer.setPixelRatio(prevRatio);
    this.renderer.setSize(prevSize.x, prevSize.y, false);
    this.resize();
    return out;
  }

  /** Render one frame at the current camera into the canvas (used by video export). */
  renderFrame(width: number, height: number): HTMLCanvasElement {
    const sz = new THREE.Vector2();
    this.renderer.getSize(sz);
    if (sz.x !== width || sz.y !== height) {
      this.renderer.setPixelRatio(1);
      this.renderer.setSize(width, height, false);
      this.composer.setPixelRatio(1);
      this.composer.setSize(width, height);
      this.camera.aspect = width / height;
      this.camera.updateProjectionMatrix();
    }
    this.helpers.visible = false;
    this.outline.enabled = false;
    if ((this.transform as any).getHelper) (this.transform as any).getHelper().visible = false;
    this.env.update(store.get().project.env, store.get().project, this.renderer, this.scene, false, this.clock.elapsedTime);
    this.assignLights();
    const sDir = this.env.sun.position.clone().sub(this.env.sun.target.position).normalize();
    tickEffects(this.clock.elapsedTime, sDir, this.env.sun.color, this.env.state.night, this.env.state.dusk);
    this.composer.render(1 / 30);
    return this.renderer.domElement;
  }

  endFrameRendering() {
    this.helpers.visible = true;
    if ((this.transform as any).getHelper) (this.transform as any).getHelper().visible = true;
    this.renderer.setPixelRatio(Math.min(window.devicePixelRatio || 1, QUALITY[this.quality].ratio));
    this.resize();
    this.updateOutline();
  }

  forceSync() {
    this.doSync(true);
  }
}

function avgCenter(objs: AnyObject[]) {
  let x = 0,
    y = 0;
  for (const o of objs) {
    const c = objectCenter(o);
    x += c.x;
    y += c.y;
  }
  return { x: x / objs.length, y: y / objs.length };
}

export let viewport: Viewport3D | null = null;
export function setViewport(v: Viewport3D | null) {
  viewport = v;
}
