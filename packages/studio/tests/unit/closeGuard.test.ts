// Closing the window with unsaved changes (Windows close button, Alt+F4, File → Exit): the pending changes are saved
// and the window closes; Save / Don't Save / Cancel is asked only when that save fails.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import '../support/cloudStubs';
// Static imports are all resolved before any module runs, so the app modules load after the stubs are in place.
await import('../../src/ui/App'); // loads the editions first (the store's import order otherwise trips a circular import)
const { store } = await import('../../src/app/store');
const { openAndKeep } = await import('../../src/app/persistence');
const { closeAppFlow, isCloseBypassed } = await import('../../src/app/commands');
const { buildSampleBackyardBefore } = await import('../../src/demo/sampleProperty');

const idbStores = (globalThis as any).__idbStores as Map<string, Map<unknown, unknown>>;

async function until(check: () => boolean) {
  for (let i = 0; i < 300 && !check(); i++) await new Promise((r) => setTimeout(r, 10));
}

async function openAndEdit() {
  await openAndKeep(buildSampleBackyardBefore());
  store.update((d) => {
    d.name = `${d.name} (edited)`;
  });
  assert.equal(store.get().screen, 'editor');
  assert.equal(store.get().dirty, true);
}

// This one runs first: closing for real can't be taken back in the same module.
test("asks Save / Don't Save / Cancel when the pending changes can't be saved", async () => {
  await openAndEdit();
  const broken = [...idbStores.values()];
  for (const s of broken)
    (s as any).set = () => {
      throw new Error('disk full');
    };
  try {
    closeAppFlow();
    await until(() => !!store.get().dialog);
  } finally {
    for (const s of broken) delete (s as any).set;
  }
  assert.equal(store.get().dialog?.kind, 'unsaved-changes');
  assert.equal(store.get().dialog?.data?.action, 'close-app');
  assert.equal(isCloseBypassed(), false);
  assert.equal(store.get().dirty, true);
  store.set({ dialog: null });
});

test('saves the pending changes and closes without asking', async () => {
  await openAndEdit();
  closeAppFlow();
  await until(() => isCloseBypassed() || !!store.get().dialog);
  assert.equal(store.get().dialog, null);
  assert.equal(isCloseBypassed(), true);
  assert.equal(store.get().dirty, false);
});
