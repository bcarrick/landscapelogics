// Terrain mesh with splat-painted materials, macro color variation, and optional draped aerial image.
import * as THREE from 'three';
import type { BackgroundImage, Project } from '../../model/types';
import type { TerrainField } from '../../terrain/terrain';
import { materials } from '../materials';
import { ValueNoise2D } from '../../lib/noise';

let macroTex: THREE.Texture | null = null;
function macroTexture(): THREE.Texture {
  if (macroTex) return macroTex;
  const s = 256;
  const c = document.createElement('canvas');
  c.width = c.height = s;
  const ctx = c.getContext('2d')!;
  const img = ctx.createImageData(s, s);
  const n = new ValueNoise2D(4242);
  for (let y = 0; y < s; y++)
    for (let x = 0; x < s; x++) {
      const v = n.fbm((x / s) * 4, (y / s) * 4, 4, 4);
      const k = (y * s + x) * 4;
      const g = Math.floor(v * 255);
      img.data[k] = g;
      img.data[k + 1] = Math.floor(n.fbm((x / s) * 8 + 3, (y / s) * 8, 3, 8) * 255);
      img.data[k + 2] = 0;
      img.data[k + 3] = 255;
    }
  ctx.putImageData(img, 0, 0);
  macroTex = new THREE.CanvasTexture(c);
  macroTex.wrapS = macroTex.wrapT = THREE.RepeatWrapping;
  macroTex.colorSpace = THREE.NoColorSpace;
  return macroTex;
}

export class TerrainMesh {
  mesh: THREE.Mesh;
  material: THREE.MeshStandardMaterial;
  private uniforms: Record<string, { value: any }>;
  private splatCanvas = document.createElement('canvas');
  private splatTex: THREE.CanvasTexture;
  private lastField: TerrainField | null = null;
  private lastPaint: unknown = null;
  private lastBg: BackgroundImage | null | undefined = undefined;
  private aerialTex: THREE.Texture | null = null;
  private lastBaseMat = '';

  constructor() {
    this.splatCanvas.width = this.splatCanvas.height = 4;
    this.splatTex = new THREE.CanvasTexture(this.splatCanvas);
    this.splatTex.colorSpace = THREE.NoColorSpace;
    this.uniforms = {
      splatMap: { value: this.splatTex },
      splatRect: { value: new THREE.Vector4(0, 0, 1, 1) },
      paint0: { value: null },
      paint1: { value: null },
      paint2: { value: null },
      paint3: { value: null },
      paintSize: { value: new THREE.Vector4(1, 1, 1, 1) },
      paintOn: { value: new THREE.Vector4(0, 0, 0, 0) },
      macroMap: { value: macroTexture() },
      macroAmt: { value: 0.22 },
      snowCover: { value: 0 },
      aerialMap: { value: null },
      aerialOn: { value: 0 },
      aerialM: { value: new THREE.Matrix3() },
      aerialOpacity: { value: 1 },
    };
    this.material = new THREE.MeshStandardMaterial({
      color: '#7aa25a',
      roughness: 0.95,
      // Push terrain slightly back in depth so flush terrain-following roads, driveways, and mulch beds never Z-fight at distance.
      polygonOffset: true,
      polygonOffsetFactor: 1,
      polygonOffsetUnits: 1,
    });
    this.material.onBeforeCompile = (shader) => {
      Object.assign(shader.uniforms, this.uniforms);
      shader.vertexShader = shader.vertexShader
        .replace('#include <common>', '#include <common>\nvarying vec2 vPlan;')
        .replace('#include <worldpos_vertex>', '#include <worldpos_vertex>\nvec4 wpT = modelMatrix * vec4( transformed, 1.0 );\nvPlan = vec2(wpT.x, -wpT.z);');
      shader.fragmentShader = shader.fragmentShader
        .replace(
          '#include <common>',
          `#include <common>
varying vec2 vPlan;
uniform sampler2D splatMap; uniform vec4 splatRect;
uniform sampler2D paint0; uniform sampler2D paint1; uniform sampler2D paint2; uniform sampler2D paint3;
uniform vec4 paintSize; uniform vec4 paintOn;
uniform sampler2D macroMap; uniform float macroAmt; uniform float snowCover;
uniform sampler2D aerialMap; uniform float aerialOn; uniform mat3 aerialM; uniform float aerialOpacity;`,
        )
        .replace(
          '#include <map_fragment>',
          `#include <map_fragment>
{
  vec2 m1 = texture2D(macroMap, vPlan / 41.0).rg;
  vec2 m2 = texture2D(macroMap, vPlan / 13.5 + vec2(0.37, 0.71)).rg;
  #ifdef USE_MAP
    // Anti-tiling dual-scale rotated blend breaks up visible texture repeats across large lawns
    vec2 rotUv = mat2(0.766, -0.643, 0.643, 0.766) * vMapUv * 0.73 + vec2(0.31, 0.59);
    vec4 altSample = texture2D(map, rotUv);
    diffuseColor.rgb = mix(diffuseColor.rgb, altSample.rgb, smoothstep(0.25, 0.75, m2.r) * 0.48);
  #endif
  float macro = mix(1.0 - macroAmt, 1.0 + macroAmt, m1.r) * mix(0.91, 1.07, m1.g) * mix(0.95, 1.05, m2.g);
  diffuseColor.rgb *= macro;
  vec2 suv = (vPlan - splatRect.xy) / splatRect.zw;
  vec4 sw = texture2D(splatMap, suv) * paintOn;
  if (sw.r > 0.001) diffuseColor.rgb = mix(diffuseColor.rgb, texture2D(paint0, vPlan / paintSize.x).rgb * macro, sw.r);
  if (sw.g > 0.001) diffuseColor.rgb = mix(diffuseColor.rgb, texture2D(paint1, vPlan / paintSize.y).rgb * macro, sw.g);
  if (sw.b > 0.001) diffuseColor.rgb = mix(diffuseColor.rgb, texture2D(paint2, vPlan / paintSize.z).rgb * macro, sw.b);
  if (sw.a > 0.001) diffuseColor.rgb = mix(diffuseColor.rgb, texture2D(paint3, vPlan / paintSize.w).rgb * macro, sw.a);
  if (aerialOn > 0.5) {
    vec3 auv = aerialM * vec3(vPlan, 1.0);
    if (auv.x >= 0.0 && auv.x <= 1.0 && auv.y >= 0.0 && auv.y <= 1.0) {
      diffuseColor.rgb = mix(diffuseColor.rgb, texture2D(aerialMap, auv.xy).rgb, aerialOpacity);
    }
  }
  if (snowCover > 0.001) {
    float snowMask = smoothstep(0.15, 0.85, snowCover * 1.15 - (m1.g - 0.5) * 0.35);
    diffuseColor.rgb = mix(diffuseColor.rgb, vec3(0.93, 0.96, 0.99), clamp(snowMask * snowCover, 0.0, 0.96));
  }
}`,
        );
    };
    this.mesh = new THREE.Mesh(new THREE.BufferGeometry(), this.material);
    this.mesh.receiveShadow = true;
    this.mesh.castShadow = false;
    this.mesh.name = 'terrain';
    this.mesh.userData.terrain = true;
  }

  update(field: TerrainField, project: Project) {
    this.uniforms.macroAmt.value = Math.max(0, Math.min(0.6, (project.env.groundVariation ?? 0.35) * 0.65));
    this.uniforms.snowCover.value = Math.max(0, Math.min(1, project.env.snowCover ?? 0));
    const baseId = project.terrain.material.id;
    if (baseId !== this.lastBaseMat) {
      this.lastBaseMat = baseId;
      const set = materials.texturesNow(baseId);
      if (set) {
        this.material.map = set.map;
        this.material.normalMap = set.normal ?? null;
        this.material.roughnessMap = set.rough ?? null;
        this.material.color.set(project.terrain.material.tint ?? '#ffffff');
        this.material.needsUpdate = true;
      } else this.material.color.set(materials.colorOf(baseId));
    }
    if (field !== this.lastField) {
      this.lastField = field;
      this.buildGeometry(field, materials.sizeOf(baseId));
    }
    if (project.terrain.paint !== this.lastPaint) {
      this.lastPaint = project.terrain.paint;
      this.updateSplat(field, project);
    }
    if (project.background !== this.lastBg) {
      this.lastBg = project.background;
      this.updateAerial(project.background);
    }
  }

  private buildGeometry(field: TerrainField, matSize: number) {
    const g = field.grid;
    const n = g.nx * g.ny;
    const pos = new Float32Array(n * 3);
    const nor = new Float32Array(n * 3);
    const uv = new Float32Array(n * 2);
    for (let j = 0; j < g.ny; j++)
      for (let i = 0; i < g.nx; i++) {
        const k = j * g.nx + i;
        const x = g.x0 + i * g.step,
          y = g.y0 + j * g.step;
        pos[k * 3] = x;
        pos[k * 3 + 1] = field.h[k];
        pos[k * 3 + 2] = -y;
        uv[k * 2] = x / matSize;
        uv[k * 2 + 1] = y / matSize;
        const hl = field.h[j * g.nx + Math.max(0, i - 1)],
          hr = field.h[j * g.nx + Math.min(g.nx - 1, i + 1)];
        const hd = field.h[Math.max(0, j - 1) * g.nx + i],
          hu = field.h[Math.min(g.ny - 1, j + 1) * g.nx + i];
        const dx = (hr - hl) / (2 * g.step),
          dy = (hu - hd) / (2 * g.step);
        // normal of z=f(x,y) in plan -> world (x, up, -y)
        const nx = -dx,
          ny = 1,
          nz = dy;
        const l = Math.hypot(nx, ny, nz);
        nor[k * 3] = nx / l;
        nor[k * 3 + 1] = ny / l;
        nor[k * 3 + 2] = nz / l;
      }
    const idx = new Uint32Array((g.nx - 1) * (g.ny - 1) * 6);
    let q = 0;
    for (let j = 0; j < g.ny - 1; j++)
      for (let i = 0; i < g.nx - 1; i++) {
        const a = j * g.nx + i,
          b = a + 1,
          c = a + g.nx,
          d = c + 1;
        // CCW in plan => up-facing
        idx[q++] = a;
        idx[q++] = b;
        idx[q++] = d;
        idx[q++] = a;
        idx[q++] = d;
        idx[q++] = c;
      }
    const geo = new THREE.BufferGeometry();
    geo.setAttribute('position', new THREE.BufferAttribute(pos, 3));
    geo.setAttribute('normal', new THREE.BufferAttribute(nor, 3));
    geo.setAttribute('uv', new THREE.BufferAttribute(uv, 2));
    geo.setIndex(new THREE.BufferAttribute(idx, 1));
    geo.computeBoundingSphere();
    geo.computeBoundingBox();
    this.mesh.geometry.dispose();
    this.mesh.geometry = geo;
  }

  private updateSplat(field: TerrainField, project: Project) {
    const strokes = project.terrain.paint;
    const slots: string[] = [];
    for (const s of strokes) if (!slots.includes(s.material) && s.material !== '__erase__' && slots.length < 4) slots.push(s.material);
    const g = field.grid;
    const w = (g.nx - 1) * g.step,
      h = (g.ny - 1) * g.step;
    const res = Math.min(1024, Math.max(64, Math.ceil(Math.max(w, h) / 0.08)));
    const cw = Math.ceil((res * w) / Math.max(w, h)),
      ch = Math.ceil((res * h) / Math.max(w, h));
    this.uniforms.splatRect.value.set(g.x0, g.y0, w, h);
    const layers = slots.map(() => {
      const c = document.createElement('canvas');
      c.width = cw;
      c.height = ch;
      return c;
    });
    const toPx = (x: number, y: number): [number, number] => [((x - g.x0) / w) * cw, ((y - g.y0) / h) * ch];
    for (const s of strokes) {
      const slot = slots.indexOf(s.material);
      const rPx = (s.radius / w) * cw;
      layers.forEach((c, li) => {
        const ctx = c.getContext('2d')!;
        ctx.globalCompositeOperation = li === slot ? 'source-over' : 'destination-out';
        for (const p of s.points) {
          const [px, py] = toPx(p[0], p[1]);
          const grad = ctx.createRadialGradient(px, py, 0, px, py, Math.max(1, rPx));
          const a = Math.max(0.05, Math.min(1, s.strength));
          grad.addColorStop(0, `rgba(255,255,255,${a})`);
          grad.addColorStop(0.65, `rgba(255,255,255,${a * 0.8})`);
          grad.addColorStop(1, 'rgba(255,255,255,0)');
          ctx.fillStyle = grad;
          ctx.beginPath();
          ctx.arc(px, py, Math.max(1, rPx), 0, Math.PI * 2);
          ctx.fill();
        }
      });
    }
    this.splatCanvas.width = cw;
    this.splatCanvas.height = ch;
    const out = this.splatCanvas.getContext('2d')!;
    const img = out.createImageData(cw, ch);
    const datas = layers.map((c) => c.getContext('2d')!.getImageData(0, 0, cw, ch).data);
    for (let i = 0; i < cw * ch; i++) {
      // canvas row 0 = y0 (we draw with y increasing downward == plan y increasing); flipY handled by texture
      for (let l = 0; l < 4; l++) img.data[i * 4 + l] = datas[l] ? datas[l][i * 4 + 3] : 0;
    }
    out.putImageData(img, 0, 0);
    this.splatTex.dispose();
    this.splatTex = new THREE.CanvasTexture(this.splatCanvas);
    this.splatTex.colorSpace = THREE.NoColorSpace;
    this.splatTex.flipY = false;
    this.uniforms.splatMap.value = this.splatTex;
    const on = new THREE.Vector4(0, 0, 0, 0);
    const size = new THREE.Vector4(1, 1, 1, 1);
    slots.forEach((id, i) => {
      const set = materials.texturesNow(id);
      (this.uniforms as any)['paint' + i].value = set?.map ?? null;
      if (set) on.setComponent(i, 1);
      size.setComponent(i, materials.sizeOf(id));
    });
    this.uniforms.paintOn.value = on;
    this.uniforms.paintSize.value = size;
  }

  private updateAerial(bg: BackgroundImage | null) {
    if (!bg || !bg.show3d || !bg.visible) {
      this.uniforms.aerialOn.value = 0;
      return;
    }
    const img = new Image();
    img.onload = () => {
      this.aerialTex?.dispose();
      const t = new THREE.Texture(img);
      t.colorSpace = THREE.SRGBColorSpace;
      t.flipY = false;
      t.needsUpdate = true;
      this.aerialTex = t;
      // plan -> uv: image top-left at (bg.x, bg.y); x right, image rows go DOWN (decreasing plan y)
      const wM = img.width * bg.scale,
        hM = img.height * bg.scale;
      const r = (-bg.rotation * Math.PI) / 180;
      const c = Math.cos(r),
        s = Math.sin(r);
      // translate to origin, rotate, scale
      const m = new THREE.Matrix3();
      // u = ((x-x0)c - (y-y0)s)/w ; v = -((x-x0)s + (y-y0)c)/h
      m.set(c / wM, -s / wM, (-bg.x * c + bg.y * s) / wM, -s / hM, -c / hM, (bg.x * s + bg.y * c) / hM, 0, 0, 1);
      this.uniforms.aerialM.value = m;
      this.uniforms.aerialMap.value = t;
      this.uniforms.aerialOn.value = 1;
      this.uniforms.aerialOpacity.value = Math.max(0.2, bg.opacity);
    };
    img.src = bg.image;
  }
}
