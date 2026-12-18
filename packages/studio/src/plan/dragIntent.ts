// What a left-button drag on the 2D site plan does with the Select tool. Kept pure so it can be unit tested.
//
// Like map apps and most design tools when zoomed in: a drag only moves objects that are already selected.
// Dragging empty space, or an object that isn't selected, pans the view; a click without dragging still
// selects. Shift or Ctrl/⌘ drag draws a selection box, Alt keeps its layer-cycling click, and a selected
// object's handles (points, rotate) still drag as before.

export interface PlanDragInput {
  tool: string;
  /** Mouse button: 0 left, 1 middle, 2 right. */
  button: number;
  shift: boolean;
  ctrl: boolean;
  alt: boolean;
  /** Settings → "Drag to pan the plan". Off keeps the old behaviour (drag moves, empty space box-selects). */
  dragPans: boolean;
  /** A material brush is armed (clicks paint). */
  materialBrush: boolean;
  /** The pointer is on a handle of the selection. */
  onHandle: boolean;
  /** Objects under the pointer, top first. */
  hits: readonly string[];
  selection: readonly string[];
}

export type PlanDragIntent = 'pan' | 'tool';

export function planDragIntent(i: PlanDragInput): PlanDragIntent {
  if (!i.dragPans || i.tool !== 'select' || i.button !== 0) return 'tool';
  if (i.materialBrush || i.onHandle || i.shift || i.ctrl || i.alt) return 'tool';
  if (i.hits.some((id) => i.selection.includes(id))) return 'tool';
  return 'pan';
}

/** Pointer travel, in screen pixels, before a press counts as a drag rather than a click. */
export const DRAG_THRESHOLD_PX = 4;

/**
 * Wheel events: a trackpad's two-finger scroll pans and a mouse wheel zooms. Ctrl+wheel (also a trackpad
 * pinch in browsers) always zooms. Once a scroll gesture is judged to be a pan, the rest of it keeps
 * panning, so a mostly-vertical two-finger swipe doesn't turn into a zoom halfway through.
 */
export interface WheelSample {
  deltaX: number;
  deltaY: number;
  deltaMode: number;
  ctrl: boolean;
  /** Event time in milliseconds. */
  t: number;
}

export class WheelClassifier {
  private lastPanAt = -Infinity;
  /** Gap, in milliseconds, that ends a scroll gesture. */
  static readonly GESTURE_GAP = 220;

  classify(w: WheelSample): 'pan' | 'zoom' {
    if (w.ctrl) {
      this.lastPanAt = -Infinity;
      return 'zoom';
    }
    if (w.t - this.lastPanAt < WheelClassifier.GESTURE_GAP) {
      this.lastPanAt = w.t;
      return 'pan';
    }
    if (looksLikeTrackpad(w)) {
      this.lastPanAt = w.t;
      return 'pan';
    }
    return 'zoom';
  }
}

function looksLikeTrackpad(w: WheelSample): boolean {
  if (w.deltaMode !== 0) return false; // line or page steps come from a mouse wheel
  // A plain mouse wheel never scrolls sideways (Shift+wheel does, and panning sideways suits it too); a
  // trackpad swipe almost always carries a little sideways movement. A purely vertical step still zooms, as
  // before, because some mouse wheels on macOS send small fractional steps that look like a trackpad's.
  return w.deltaX !== 0 && Math.abs(w.deltaX) >= Math.abs(w.deltaY) * 0.05;
}
