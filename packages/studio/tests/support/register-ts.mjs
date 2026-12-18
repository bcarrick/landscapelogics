// Lets `node --test` load the app's TypeScript/TSX modules directly. The source uses extensionless relative
// imports (as Vite allows), so ".ts" then ".tsx" is tried; TS/TSX is compiled with the transform that ships with
// Vite (rolldown), using React's automatic JSX runtime.
import { registerHooks } from 'node:module';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { transformSync } from 'rolldown/experimental';

// The shared code imports the running app's edition and platform layer by these names (each app's vite.config.ts
// sets them). Node runs the shared code as the web app does. GROUNDWORK_APP=windows or field picks another shell.
const app = process.env.GROUNDWORK_APP ?? 'web';
const appDir = (name) => new URL(`../../../../apps/${name}/`, import.meta.url);
const aliases = {
  '@landscapelogics/edition': new URL('edition', appDir(app)).href,
  // Field's Studio uses the web app's browser platform layer.
  '@landscapelogics/platform': new URL('platform', appDir(app === 'field' ? 'web' : app)).href,
};
const studioSrc = new URL('../../src/', import.meta.url).href;

registerHooks({
  resolve(specifier, context, next) {
    if (specifier in aliases) specifier = aliases[specifier];
    else if (specifier.startsWith('@landscapelogics/studio/')) specifier = studioSrc + specifier.slice('@landscapelogics/studio/'.length);
    try {
      return next(specifier, context);
    } catch (e) {
      if (!/^(\.{1,2}\/|file:)/.test(specifier) || /\.[cm]?[jt]sx?$/.test(specifier)) throw e;
      try {
        return next(specifier + '.ts', context);
      } catch {
        return next(specifier + '.tsx', context);
      }
    }
  },
  load(url, context, next) {
    // Stylesheets (imported by UI modules for Vite) mean nothing to Node: load them as empty modules.
    if (/\.css$/.test(url)) return { format: 'module', source: '', shortCircuit: true };
    if (!/\.tsx?$/.test(url) || url.includes('/node_modules/')) return next(url, context);
    const file = fileURLToPath(url);
    const out = transformSync(file, readFileSync(file, 'utf8'), { jsx: { runtime: 'automatic' } });
    if (out.errors?.length) throw new Error(file + ': ' + out.errors.map((e) => e.message).join('; '));
    return { format: 'module', source: out.code, shortCircuit: true };
  },
});
