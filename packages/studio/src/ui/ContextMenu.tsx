import { useEffect, useLayoutEffect, useRef, useState } from 'react';
import { createPortal } from 'react-dom';
import { store, getObj, select } from '../app/store';
import {
  copySelection,
  paste,
  duplicateSelection,
  deleteSelection,
  rotateSelection,
  mirrorSelection,
  setHidden,
  unhideAll,
  setLocked,
  groupSelection,
  ungroupSelection,
  selectMatching,
} from '../app/commands';
import { tools } from '../app/tools';
import { objectDisplayName } from '../app/hittest';
import { saveSelectionAsTemplate } from '../app/templates';
import { TYPE_LABELS } from '../model/defaults';
import { closestOnPath } from '../geom/path';
import { hasPath, isClosedShape } from '../model/transform';
import { platformKeys } from './tips';
import { requestPrompt } from './kit';
import { computePointOrigin } from './menuPlacement';

export interface CtxState {
  x: number;
  y: number;
  id: string | null;
  view: '2d' | '3d';
  p?: { x: number; y: number };
  hits?: string[];
}

export function ContextMenu({ state, onClose }: { state: CtxState; onClose: () => void }) {
  const menuRef = useRef<HTMLDivElement>(null);
  const [pos, setPos] = useState<{ left: number; top: number; maxHeight?: number; origin: string } | null>(null);

  useLayoutEffect(() => {
    const el = menuRef.current;
    if (!el) return;
    const margin = 8;
    const vw = window.innerWidth;
    const vh = window.innerHeight;
    const w = el.offsetWidth;
    const h = el.offsetHeight;
    const left = Math.max(margin, Math.min(state.x, vw - w - margin));
    const maxHeight = h > vh - margin * 2 ? vh - margin * 2 : undefined;
    const clampedH = maxHeight ?? h;
    const top = Math.max(margin, Math.min(state.y, vh - clampedH - margin));
    const origin = computePointOrigin({ x: state.x, y: state.y }, { left, top, maxHeight }, { width: w, height: h });
    setPos({ left, top, maxHeight, origin });
  }, [state.x, state.y]);

  useEffect(() => {
    const onPointerDown = (e: PointerEvent) => {
      if (menuRef.current && menuRef.current.contains(e.target as Node)) return;
      onClose();
    };
    const onKeyDown = (e: KeyboardEvent) => {
      if (e.key === 'Escape') {
        e.preventDefault();
        e.stopPropagation();
        onClose();
        return;
      }
      if (!menuRef.current) return;
      const buttons = Array.from(menuRef.current.querySelectorAll<HTMLButtonElement>('button[role="menuitem"]:not(:disabled)'));
      if (!buttons.length) return;
      const idx = buttons.indexOf(document.activeElement as HTMLButtonElement);
      if (e.key === 'ArrowDown') {
        e.preventDefault();
        buttons[(idx + 1 + buttons.length) % buttons.length].focus();
      } else if (e.key === 'ArrowUp') {
        e.preventDefault();
        buttons[(idx - 1 + buttons.length) % buttons.length].focus();
      } else if (e.key === 'Home') {
        e.preventDefault();
        buttons[0].focus();
      } else if (e.key === 'End') {
        e.preventDefault();
        buttons[buttons.length - 1].focus();
      }
    };
    window.addEventListener('pointerdown', onPointerDown, true);
    window.addEventListener('keydown', onKeyDown, true);
    return () => {
      window.removeEventListener('pointerdown', onPointerDown, true);
      window.removeEventListener('keydown', onKeyDown, true);
    };
  }, [onClose]);

  const s = store.get();
  const activeId = state.id && s.selection.includes(state.id) ? state.id : s.selection.length === 1 && state.hits?.includes(s.selection[0]) ? s.selection[0] : state.id;
  const o = activeId ? getObj(activeId) : null;
  const overlapHits = (state.hits ?? []).filter((id) => !!getObj(id));
  const items: ({ label: string; key?: string; danger?: boolean; run: () => void } | 'sep')[] = [];
  if (o) {
    items.push({ label: 'Copy', key: platformKeys('Mod+C'), run: copySelection });
    items.push({ label: 'Duplicate', key: platformKeys('Mod+D'), run: duplicateSelection });
    items.push({ label: 'Delete', key: 'Del', danger: true, run: deleteSelection });
    items.push('sep');
    items.push({ label: 'Rotate 90°', run: () => rotateSelection(90) });
    items.push({ label: 'Flip horizontal', run: () => mirrorSelection('x') });
    items.push({ label: 'Flip vertical', run: () => mirrorSelection('y') });
    if (hasPath(o) && state.p) {
      const pts = o.points;
      const closed = isClosedShape(o);
      let vi = -1;
      pts.forEach((q, i) => {
        if (Math.hypot(q.x - state.p!.x, q.y - state.p!.y) < 0.4) vi = i;
      });
      if (vi >= 0) items.push({ label: 'Delete point', run: () => tools.deleteVertex(o.id, vi) });
      else {
        const c = closestOnPath(state.p, pts, closed);
        if (c.d < 0.5) {
          items.push({ label: 'Add point here', run: () => tools.insertVertex(o.id, c.seg, c.point) });
          if (pts[c.seg].b) items.push({ label: 'Straighten segment', run: () => store.update((p) => void ((p.objects.find((x) => x.id === o.id) as any).points[c.seg].b = undefined)) });
        }
      }
    }
    items.push('sep');
    items.push({ label: 'Select matching', run: selectMatching });
    items.push({ label: 'Group', key: platformKeys('Mod+G'), run: groupSelection });
    items.push({ label: 'Ungroup', run: ungroupSelection });
    items.push({ label: o.locked ? 'Unlock' : 'Lock', run: () => setLocked(store.get().selection, !o.locked) });
    items.push({ label: 'Hide', key: 'H', run: () => setHidden(store.get().selection, true) });
    items.push({
      label: 'Save to library as template…',
      run: () => {
        void requestPrompt({
          title: 'Save as template',
          label: 'Template name',
          defaultValue: o.name || 'My template',
          confirmLabel: 'Save template',
        }).then((name) => {
          if (name && name.trim()) {
            saveSelectionAsTemplate(name.trim());
            store.toast(`Saved template "${name.trim()}"`, 'success');
          }
        });
      },
    });
  } else {
    items.push({ label: 'Paste', key: platformKeys('Mod+V'), run: paste });
    items.push({ label: 'Unhide all', run: unhideAll });
    items.push({ label: 'Select all', key: platformKeys('Mod+A'), run: () => select(s.project.objects.filter((x) => !x.hidden && !x.locked).map((x) => x.id)) });
  }

  return createPortal(
    <div
      ref={menuRef}
      className="ctx-menu"
      role="menu"
      aria-label="Canvas actions"
      data-ready={pos ? 'true' : 'false'}
      style={{
        position: 'fixed',
        left: pos?.left ?? state.x,
        top: pos?.top ?? state.y,
        maxHeight: pos?.maxHeight,
        overflowY: pos?.maxHeight !== undefined ? 'auto' : undefined,
        transformOrigin: pos?.origin ?? 'top left',
        visibility: pos ? 'visible' : 'hidden',
      }}
      onPointerDown={(e) => e.stopPropagation()}
      onMouseLeave={() => store.set({ hover: null })}
    >
      {overlapHits.length > 1 && (
        <>
          <div className="ctx-head">Select overlapping layer ({overlapHits.length})</div>
          {overlapHits.map((hid, idx) => {
            const obj = getObj(hid)!;
            const isSel = s.selection.includes(hid);
            return (
              <button
                key={hid}
                type="button"
                role="menuitem"
                className={'ctx-item' + (isSel ? ' active' : '')}
                onMouseEnter={() => store.set({ hover: hid })}
                onClick={() => {
                  select([hid], false);
                  store.set({ overlapStack: { ids: overlapHits, index: idx, p: state.p ?? { x: 0, y: 0 } } });
                  onClose();
                }}
              >
                <span className="grow">
                  {isSel ? '✓ ' : ''}
                  {objectDisplayName(obj)}
                </span>
                <span className="ctx-meta">{obj.locked ? 'Locked · ' : ''}{TYPE_LABELS[obj.type] ?? obj.type}</span>
              </button>
            );
          })}
          <div className="ctx-sep" role="separator" />
        </>
      )}
      {items.map((it, i) =>
        it === 'sep' ? (
          <div key={i} className="ctx-sep" role="separator" />
        ) : (
          <button
            key={i}
            type="button"
            role="menuitem"
            className={'ctx-item' + (it.danger ? ' danger' : '')}
            onClick={() => {
              it.run();
              onClose();
            }}
          >
            <span className="grow">{it.label}</span>
            {it.key && <span className="ctx-meta">{it.key}</span>}
          </button>
        ),
      )}
    </div>,
    document.body,
  );
}
