import { createRoot } from 'react-dom/client';
import './ui/styles.css';
import { App } from './ui/App';
import { installShortcuts } from './app/commands';
import { loadProject, parseProjectText, startAutosave } from './app/persistence';
import { isTauri, readProjectFileNative, takeStartupProjectPathNative } from '@landscapelogics/platform';

import { startBridgeIfEnabled } from './agent/bridge';

installShortcuts();
startBridgeIfEnabled();
startAutosave();
createRoot(document.getElementById('root')!).render(<App />);

//Debug handle for the browser console.
import { store } from './app/store';
import * as VP from './three/Viewport3D';
if (import.meta.env.DEV) (window as any).__gw = { store, get viewport() { return VP.viewport; } };

const fieldProject = new URLSearchParams(location.search).get('fieldProject');
if (fieldProject) {
  history.replaceState(null, '', location.pathname + location.hash);
  void loadProject(fieldProject).then((p) => {
    if (p) store.loadProject(p);
    else store.toast('This field design is unavailable on this device.', 'error');
  }).catch(() => store.toast('Could not open this field design.', 'error'));
}
// If launched by double-clicking a .landscapelogics / .landscapelogics.json file in Windows Explorer, open it directly.
if (isTauri()) {
  void (async () => {
    const startupPath = await takeStartupProjectPathNative();
    if (!startupPath) return;
    try {
      const text = await readProjectFileNative(startupPath);
      const proj = parseProjectText(text);
      store.loadProject(proj);
      const fname = startupPath.split(/[\\/]/).pop() || startupPath;
      store.toast(`Opened ${fname}`, 'success');
    } catch (e) {
      store.toast('Could not open startup file: ' + (e instanceof Error ? e.message : String(e)), 'error');
    }
  })();
}
