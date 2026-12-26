import { createHash } from 'node:crypto';
import { mkdir, readFile, writeFile } from 'node:fs/promises';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { defineConfig, type Plugin } from 'vite';
import react from '@vitejs/plugin-react';
import { buildStamp } from '../../scripts/build-stamp.mjs';
import { viteSingleFile } from 'vite-plugin-singlefile';

function fieldOffline(): Plugin {
  return {
    name: 'landscapelogics-field-offline',
    configureServer(server) {
      server.middlewares.use((req, _res, next) => {
        if (/^\/field(?:\/|\/inbox)?(?:\?|$)/.test(req.url ?? '')) {
          req.url = '/field.html' + ((req.url ?? '').includes('?') ? '?' + req.url!.split('?')[1] : '');
        }
        next();
      });
    },
    async writeBundle(options, bundle) {
      const worker = await readFile('server/field-worker.js', 'utf8');
      const fieldEntry = Object.values(bundle).find((entry) => entry.type === 'chunk' && entry.isEntry && entry.name === 'field');
      if (fieldEntry?.type !== 'chunk') throw new Error('The Field app entry is missing.');
      // Both HTML entries share modules. Include the emitted graph so Field review and opening
      // an existing project can use dynamically imported modules while disconnected.
      const shell = ['/field/', '/field/manifest.webmanifest', '/field/icon-192.png', '/field/icon-512.png',
        ...Object.keys(bundle).filter((name) => name.startsWith('assets/') && /\.(js|css)$/.test(name)).sort().map((name) => '/' + name)];
      const output = options.dir ?? 'dist';
      const stable = await Promise.all(['field.html', 'field/manifest.webmanifest', 'field/icon-192.png', 'field/icon-512.png']
        .map((name) => readFile(join(output, name))));
      const digest = createHash('sha256').update(JSON.stringify(shell)).update(worker);
      for (const file of stable) digest.update(file);
      const version = digest.digest('hex').slice(0, 16);
      const folder = join(options.dir ?? 'dist', 'field');
      await mkdir(folder, { recursive: true });
      await writeFile(join(folder, 'sw.js'), `const VERSION = "${version}";\nconst SHELL = ${JSON.stringify(shell)};\n${worker}`);
    },
  };
}

const here = (path: string) => fileURLToPath(new URL(path, import.meta.url));

// The single-file variant is the original client presentation export. The google3d mode builds the one-file
// Google 3D views page the native iPhone and Android apps load in a WebView (src/field/google3d).
// The same page also writes the phones' visit packages with the shared code (src/field/files.ts), which reaches
// the capture modules; they need a platform layer, and a WebView is a browser.
export default defineConfig(({ mode }) => mode === 'google3d' ? {
  // The page also runs Property Capture, which writes this build into each capture; the app adds its own name.
  define: buildStamp('Landscape Logics Field', here('./package.json')),
  resolve: {
    alias: {
      // The web app's browser layer, with capture files sent to the app (src/field/capture/platform.ts).
      '@landscapelogics/platform': here('./src/field/capture/platform.ts'),
      '@landscapelogics/studio': here('../../packages/studio/src'),
    },
  },
  plugins: [viteSingleFile()],
  publicDir: false,
  build: {
    target: 'es2022',
    chunkSizeWarningLimit: 4000,
    rollupOptions: { input: { google3d: 'google3d.html' } },
    outDir: 'dist-native',
    emptyOutDir: false,
  },
} : ({
  // The shared Studio code imports this app's edition and platform layer by these names. Field's Studio runs in a
  // browser or WebView, so it uses the web app's browser platform layer.
  // Which build this is: written into each Property Capture (packages/studio/src/app/buildInfo.ts).
  define: buildStamp('Landscape Logics Field', here('./package.json')),
  resolve: {
    alias: {
      '@landscapelogics/edition': here('./edition.tsx'),
      '@landscapelogics/platform': here('../web/platform.ts'),
      '@landscapelogics/studio': here('../../packages/studio/src'),
    },
  },
  plugins: mode === 'single' ? [react(), viteSingleFile()] : mode === 'native' ? [react()] : [react(), fieldOffline()],
  server: { port: 5178, strictPort: true },
  build: {
    target: 'es2022',
    chunkSizeWarningLimit: 4000,
    ...(mode === 'single' ? {} : mode === 'native' ? { rollupOptions: { input: { field: 'field.html' } } } : { rollupOptions: { input: { studio: 'index.html', field: 'field.html' } } }),
    outDir: mode === 'single' ? 'dist-single' : mode === 'native' ? 'dist-native' : 'dist',
  },
}));
