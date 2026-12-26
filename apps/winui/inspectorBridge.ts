// The native inspector (LandscapeLogics.WinUI/InspectorPane.cs). While a design is open with the Inspector sidebar on,
// this page renders Studio's own inspector (ui/Panel.tsx) off screen through inspectorKit.tsx, reads it as a list
// of sections, rows and controls, and sends that to the app as an 'inspector' message whenever it changes. The
// app draws it with WinUI controls and sends edits back as page calls (inspectorSet). Studio's HTML inspector is
// hidden meanwhile. Present, Plans and Data drawers still use Studio's panel.
import React from 'react';
import { createRoot, type Root } from 'react-dom/client';
import { store, type AppState } from '@landscapelogics/studio/app/store';
import { MATERIALS, MATERIAL_CATEGORY_LABELS } from '@landscapelogics/studio/materials/catalog';
import type { MaterialCategory } from '@landscapelogics/studio/materials/types';
import { InspectorCapture, runInspectorHandler } from './inspectorKit';
import { notifyHost } from './host';

const PREF_KEY = 'groundwork.winui.nativeInspector.v1';

export type InspectorNode =
  | { t: 'section'; title: string; open: boolean; h: number; more: boolean; summary: string; actions: InspectorNode[]; items: InspectorNode[] }
  | { t: 'row'; label: string; hint: string; items: InspectorNode[] }
  | { t: 'note'; text: string }
  | ({ t: 'field'; k: string } & Record<string, unknown>);

/** Whether the native inspector is used (View → Windows inspector). On unless turned off. */
export function nativeInspectorOn(): boolean {
  try {
    return localStorage.getItem(PREF_KEY) !== 'off';
  } catch {
    return true;
  }
}

export function toggleNativeInspector(): void {
  try {
    localStorage.setItem(PREF_KEY, nativeInspectorOn() ? 'off' : 'on');
  } catch {
    /* ignore */
  }
  update();
}

function wanted(s: AppState): boolean {
  return nativeInspectorOn() && s.screen === 'editor' && s.stage === 'project' && s.panel.right && !s.presentation;
}

// ------------------------------------------------------------------ reading the descriptions back

function data(el: Element, key: string): any {
  const raw = el.getAttribute(`data-${key}`);
  if (raw === null) return undefined;
  try {
    return JSON.parse(raw);
  } catch {
    return raw;
  }
}

const text = (el: Node | null | undefined) => (el?.textContent ?? '').replace(/\s+/g, ' ').trim();

function readField(el: Element): InspectorNode {
  const out: Record<string, unknown> = {};
  for (const a of Array.from(el.attributes)) if (a.name.startsWith('data-')) out[a.name.slice(5)] = data(el, a.name.slice(5));
  if (out.k === 'button') out.label = text(el) || (out.tip as string) || 'Button';
  if (out.k === 'segmented')
    out.options = Array.from(el.children)
      .filter((c) => c.tagName === 'GW-O')
      .map((c) => ({ value: data(c, 'v'), label: text(c) || data(c, 't') || data(c, 'v'), title: data(c, 't') ?? '' }));
  if (out.k === 'info')
    out.items = Array.from(el.children)
      .filter((c) => c.tagName === 'GW-I')
      .map((c) => ({ label: data(c, 'k'), value: text(c), warn: !!c.querySelector('.warn') }));
  return { t: 'field', ...(out as { k: string }) };
}

const DESC = 'gw-s,gw-r,gw-f,gw-n';

/** Studio's own <button>s (not the kit's), found on the last read: a native button clicks the hidden one. */
let rawButtons: HTMLElement[] = [];

function rawButton(el: HTMLElement): InspectorNode | null {
  const label = text(el) || el.getAttribute('aria-label') || el.getAttribute('title') || '';
  if (!label) return null;
  rawButtons.push(el);
  const disabled = (el as HTMLButtonElement).disabled === true;
  return { t: 'field', k: 'button', raw: rawButtons.length - 1, label, tip: el.getAttribute('title') ?? '', variant: 'default', disabled, active: el.classList.contains('active') };
}

function readChildren(parent: Element): InspectorNode[] {
  const out: InspectorNode[] = [];
  for (const node of Array.from(parent.childNodes)) {
    if (node.nodeType === Node.TEXT_NODE) {
      const t = text(node);
      if (t) out.push({ t: 'note', text: t });
      continue;
    }
    if (!(node instanceof Element)) continue;
    if (node.classList.contains('panel-title')) continue;
    switch (node.tagName) {
      case 'GW-S': {
        const head = Array.from(node.children);
        const actions = head.find((c) => c.tagName === 'GW-A');
        const body = head.find((c) => c.tagName === 'GW-B');
        out.push({
          t: 'section',
          title: data(node, 'title') ?? '',
          open: !!data(node, 'open'),
          h: data(node, 'h'),
          more: !!data(node, 'more'),
          summary: text(head.find((c) => c.tagName === 'GW-M')),
          actions: actions ? readChildren(actions).filter((n) => n.t === 'field') : [],
          items: body ? readChildren(body) : [],
        });
        break;
      }
      case 'GW-R':
        out.push({ t: 'row', label: data(node, 'label') ?? '', hint: data(node, 'hint') ?? '', items: readChildren(node) });
        break;
      case 'GW-F':
        out.push(readField(node));
        break;
      case 'GW-N': {
        const t = text(node);
        if (t) out.push({ t: 'note', text: t });
        break;
      }
      default:
        // Studio's own HTML around the controls: look inside it, or keep its words when it holds no controls.
        if (node.tagName === 'BUTTON' || node.getAttribute('role') === 'button') {
          const b = rawButton(node as HTMLElement);
          if (b) out.push(b);
        } else if (node.querySelector(DESC + ',button,[role=button]')) out.push(...readChildren(node));
        else if (!['SVG', 'CANVAS', 'IMG', 'BUTTON', 'INPUT', 'SELECT', 'TEXTAREA', 'STYLE'].includes(node.tagName.toUpperCase())) {
          const t = text(node);
          if (t) out.push({ t: 'note', text: t });
        }
    }
  }
  return out;
}

// ------------------------------------------------------------------ the off-screen inspector

let host: HTMLDivElement | null = null;
let root: Root | null = null;
let observer: MutationObserver | null = null;
let scheduled = false;
let lastSent = '';

function send() {
  scheduled = false;
  let payload: Record<string, unknown>;
  if (!host || !root) payload = { visible: false };
  else {
    const s = store.get();
    rawButtons = [];
    payload = {
      visible: true,
      title: text(host.querySelector('.panel-title')) || 'Inspector',
      back: s.selection.length > 0,
      items: readChildren(host),
    };
  }
  const json = JSON.stringify(payload);
  if (json === lastSent) return;
  lastSent = json;
  notifyHost('inspector', payload);
}

function schedule() {
  if (scheduled) return;
  scheduled = true;
  // A microtask, not a timer: the page is behind the native window's controls and its timers can be throttled.
  queueMicrotask(send);
}

// Studio's Panel is loaded when first needed: importing it up front would run Studio's editor modules while the
// edition (which imports hostMenu.ts, which imports this file) is still loading.
let PanelComponent: React.ComponentType | null = null;
let loadingPanel = false;

function mount() {
  if (root) return;
  if (!PanelComponent) {
    if (!loadingPanel) {
      loadingPanel = true;
      void import('@landscapelogics/studio/ui/Panel').then((m) => {
        PanelComponent = m.Panel;
        update();
      });
    }
    return;
  }
  host = document.createElement('div');
  host.className = 'gw-native-inspector-source';
  host.setAttribute('aria-hidden', 'true');
  host.style.display = 'none';
  document.body.appendChild(host);
  root = createRoot(host);
  root.render(React.createElement(InspectorCapture, null, React.createElement(PanelComponent)));
  observer = new MutationObserver(schedule);
  observer.observe(host, { subtree: true, childList: true, attributes: true, characterData: true });
  document.documentElement.classList.add('gw-native-inspector');
  schedule();
}

function unmount() {
  if (!root) return;
  observer?.disconnect();
  observer = null;
  root.unmount();
  root = null;
  host?.remove();
  host = null;
  document.documentElement.classList.remove('gw-native-inspector');
  schedule();
}

function update() {
  if (wanted(store.get())) mount();
  else unmount();
}

/** Page calls from InspectorPane.cs (answered through homeBridge.ts). */
export const inspectorMethods: Record<string, (args: any) => Promise<unknown>> = {
  /** A native control changed: runs the handler it was given. False when that control is gone. */
  async inspectorSet(a: { h?: number; raw?: number; v?: unknown }) {
    if (typeof a.raw === 'number') {
      const el = rawButtons[a.raw];
      if (!el?.isConnected) return false;
      el.click();
      return true;
    }
    return runInspectorHandler(Number(a.h), a.v ?? null);
  },
  async inspectorBack() {
    store.set({ selection: [], sub: null });
  },
  /** Materials for the native picker, grouped by category. */
  async inspectorMaterials(a: { categories?: MaterialCategory[] | null }) {
    const cats = a.categories?.length ? new Set(a.categories) : null;
    return MATERIALS.filter((m) => !cats || cats.has(m.category)).map((m) => ({
      id: m.id,
      name: m.name,
      category: MATERIAL_CATEGORY_LABELS[m.category] ?? m.category,
      color: m.color,
    }));
  },
  /** Sends the inspector again, e.g. after the app reloaded its pane. */
  async inspectorRefresh() {
    lastSent = '';
    schedule();
  },
};

export function installInspectorBridge(): void {
  const style = document.createElement('style');
  style.textContent = '.gw-native-inspector .panel { display: none !important; }';
  document.head.appendChild(style);
  let last = wanted(store.get());
  store.subscribe(() => {
    const now = wanted(store.get());
    if (now !== last) {
      last = now;
      update();
    }
  });
  update();
}
