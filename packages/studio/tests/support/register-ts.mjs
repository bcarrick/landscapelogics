// Lets `node --test` load the app's TypeScript/TSX modules directly. The source uses extensionless relative
// imports (as Vite allows), so ".ts" then ".tsx" is tried; TS/TSX is compiled with the transform that ships with
// Vite (rolldown), using React's automatic JSX runtime.
import { registerHooks } from 'node:module';
import { readFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { fileURLToPath } from 'node:url';
import { transformSync } from 'rolldown/experimental';

// The shared code imports the running app's edition and platform layer by these names (each app's vite.config.ts
// sets them). Node runs the shared code as the web app does. LANDSCAPELOGICS_APP=windows or field picks another shell.
const app = process.env.LANDSCAPELOGICS_APP ?? 'web';
const appDir = (name) => new URL(`../../../../apps/${name}/`, import.meta.url);
const aliases = {
  '@landscapelogics/edition': new URL('edition', appDir(app)).href,
  // Field's Studio uses the web app's browser platform layer.
  '@landscapelogics/platform': new URL('platform', appDir(app === 'field' ? 'web' : app)).href,
};
// Webpack bundles look for the browser's global object as `self`.
globalThis.self ??= globalThis;

// Packages shipped as webpack/UMD CommonJS bundles (see load below).
const CJS_BUNDLES = ['straight-skeleton'];
const studioSrc = new URL('../../src/', import.meta.url).href;

registerHooks({
  resolve(specifier, context, next) {
    if (specifier in aliases) specifier = aliases[specifier];
    else if (specifier.startsWith('@landscapelogics/studio/')) specifier = studioSrc + specifier.slice('@landscapelogics/studio/'.length);
    const resolved = (() => {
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
    })();
    // Test stand-ins (tests/support/cloudStubs.ts): a module whose path ends with a key is swapped for its stub.
    const stubs = globalThis.__studioStubs;
    if (stubs && !context.parentURL?.includes('/tests/support/stubs/')) {
      const key = Object.keys(stubs).find((k) => resolved.url.endsWith(k));
      if (key) return { ...resolved, url: stubs[key], shortCircuit: true };
    }
    return resolved;
  },
  load(url, context, next) {
    // CommonJS bundles whose named exports Node can't see (Vite finds them): wrap them in an ES module.
    if (CJS_BUNDLES.some((p) => url.includes(`/node_modules/${p}/`)) && url.endsWith('.js') && !context.conditions?.includes('require')) {
      const names = Object.keys(createRequire(import.meta.url)(fileURLToPath(url))).filter((k) => /^[A-Za-z_$][\w$]*$/.test(k) && k !== 'default');
      const source = `import { createRequire } from 'node:module';\nconst m = createRequire(${JSON.stringify(url)})(${JSON.stringify(fileURLToPath(url))});\nexport default m;\n${names.map((n) => `export const ${n} = m.${n};`).join('\n')}`;
      return { format: 'module', source, shortCircuit: true };
    }
    // Vite asset imports: `?raw` gives the file's text, `?url` (and the rest) its address.
    const q = /\?([a-z]+)$/.exec(url);
    if (q) {
      const file = fileURLToPath(url.slice(0, -q[0].length));
      const value = q[1] === 'raw' ? readFileSync(file, 'utf8') : url.slice(0, -q[0].length);
      return { format: 'module', source: `export default ${JSON.stringify(value)};`, shortCircuit: true };
    }
    // Stylesheets (imported by UI modules for Vite) mean nothing to Node: load them as empty modules.
    if (/\.css$/.test(url)) return { format: 'module', source: '', shortCircuit: true };
    if (!/\.tsx?$/.test(url) || url.includes('/node_modules/')) return next(url, context);
    const file = fileURLToPath(url);
    const out = transformSync(file, readFileSync(file, 'utf8'), { jsx: { runtime: 'automatic' } });
    if (out.errors?.length) throw new Error(file + ': ' + out.errors.map((e) => e.message).join('; '));
    // Vite's import.meta.env, as a test build: no DEV server, no .env values.
    const env = 'if (!import.meta.env) import.meta.env = { MODE: "test", DEV: false, PROD: false, SSR: false, BASE_URL: "/" };\n';
    return { format: 'module', source: env + out.code, shortCircuit: true };
  },
});
