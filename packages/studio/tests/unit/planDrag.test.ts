// Panning the 2D site plan (src/plan/dragIntent.ts): which left-drags pan instead of moving objects, and which
// wheel events pan instead of zooming.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { planDragIntent, WheelClassifier, type PlanDragInput } from '../../src/plan/dragIntent';

const base: PlanDragInput = {
  tool: 'select',
  button: 0,
  shift: false,
  ctrl: false,
  alt: false,
  dragPans: true,
  materialBrush: false,
  onHandle: false,
  hits: [],
  selection: [],
};

test('dragging empty space or an unselected object pans', () => {
  assert.equal(planDragIntent(base), 'pan');
  assert.equal(planDragIntent({ ...base, hits: ['lawn'] }), 'pan');
  assert.equal(planDragIntent({ ...base, hits: ['lawn'], selection: ['patio'] }), 'pan');
});

test('dragging a selected object still moves it, also when it is under another object', () => {
  assert.equal(planDragIntent({ ...base, hits: ['patio'], selection: ['patio'] }), 'tool');
  assert.equal(planDragIntent({ ...base, hits: ['tree', 'patio'], selection: ['patio'] }), 'tool');
});

test('handles, modifiers, other tools and other buttons keep their own behaviour', () => {
  assert.equal(planDragIntent({ ...base, onHandle: true }), 'tool');
  assert.equal(planDragIntent({ ...base, shift: true }), 'tool', 'Shift-drag box selects');
  assert.equal(planDragIntent({ ...base, ctrl: true }), 'tool', 'Ctrl/Cmd-drag box selects');
  assert.equal(planDragIntent({ ...base, alt: true, hits: ['a', 'b'] }), 'tool', 'Alt-click cycles layers');
  assert.equal(planDragIntent({ ...base, materialBrush: true, hits: ['lawn'] }), 'tool');
  assert.equal(planDragIntent({ ...base, tool: 'line' }), 'tool');
  assert.equal(planDragIntent({ ...base, tool: 'rect' }), 'tool');
  assert.equal(planDragIntent({ ...base, button: 2 }), 'tool');
});

test('turning the setting off brings back drag-to-move and box select on empty space', () => {
  assert.equal(planDragIntent({ ...base, dragPans: false }), 'tool');
  assert.equal(planDragIntent({ ...base, dragPans: false, hits: ['lawn'] }), 'tool');
});

test('a mouse wheel zooms; a trackpad swipe pans for the whole gesture', () => {
  const w = new WheelClassifier();
  // Mouse wheel: whole steps, no sideways movement.
  assert.equal(w.classify({ deltaX: 0, deltaY: 100, deltaMode: 0, ctrl: false, t: 0 }), 'zoom');
  assert.equal(w.classify({ deltaX: 0, deltaY: 3, deltaMode: 1, ctrl: false, t: 50 }), 'zoom');
  // A macOS mouse wheel's small fractional step still zooms.
  assert.equal(w.classify({ deltaX: 0, deltaY: 4.000244140625, deltaMode: 0, ctrl: false, t: 1000 }), 'zoom');
  // Trackpad: a little sideways movement marks the gesture as a pan...
  assert.equal(w.classify({ deltaX: 1, deltaY: 12, deltaMode: 0, ctrl: false, t: 2000 }), 'pan');
  // ...and the rest of it keeps panning even when it goes straight up or down.
  assert.equal(w.classify({ deltaX: 0, deltaY: 18, deltaMode: 0, ctrl: false, t: 2016 }), 'pan');
  assert.equal(w.classify({ deltaX: 0, deltaY: 22, deltaMode: 0, ctrl: false, t: 2032 }), 'pan');
  // A pause ends the gesture: the mouse wheel zooms again.
  assert.equal(w.classify({ deltaX: 0, deltaY: 100, deltaMode: 0, ctrl: false, t: 3000 }), 'zoom');
  // Pinch (Ctrl+wheel) always zooms.
  assert.equal(w.classify({ deltaX: 2, deltaY: 1.5, deltaMode: 0, ctrl: true, t: 4000 }), 'zoom');
  // Shift+wheel scrolls sideways and pans.
  assert.equal(w.classify({ deltaX: 100, deltaY: 0, deltaMode: 0, ctrl: false, t: 5000 }), 'pan');
});
