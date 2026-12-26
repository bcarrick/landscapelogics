import { fileURLToPath } from 'node:url';
import { defineConfig } from 'vite';
import react from '@vitejs/plugin-react';
import type { Plugin } from 'vite';
import { buildStamp } from '../../scripts/build-stamp.mjs';

const here = (path: string) => fileURLToPath(new URL(path, import.meta.url));

// Studio's UI kit is swapped for inspectorKit.tsx, which renders Studio's own controls everywhere except inside the
// off-screen inspector that the native inspector reads (see inspectorBridge.ts).
const studioKit = here('../../packages/studio/src/ui/kit.tsx');
const inspectorKit = here('./inspectorKit.tsx');
function inspectorKitPlugin(): Plugin {
  return {
    name: 'landscapelogics-inspector-kit',
    enforce: 'pre',
    async resolveId(source, importer, options) {
      if (!importer || importer === inspectorKit || !/(^|\/)kit(\.tsx)?$/.test(source)) return null;
      const resolved = await this.resolve(source, importer, { ...options, skipSelf: true });
      return resolved?.id === studioKit ? inspectorKit : null;
    },
  };
}

// The page that the WinUI 3 app (LandscapeLogics.WinUI) shows in its WebView2. `npm run build` writes dist/, which the
// C# project copies next to LandscapeLogics.exe as Web\ and serves as http://tauri.localhost (see MainWindow.cs).
export default defineConfig({
  plugins: [inspectorKitPlugin(), react()],
  base: './',
  // Which build this is: written into each Property Capture (packages/studio/src/app/buildInfo.ts).
  define: buildStamp('Landscape Logics for Windows', here('./package.json')),
  resolve: {
    alias: {
      '@landscapelogics/edition': here('./edition.tsx'),
      '@landscapelogics/platform': here('./platform.ts'),
      '@landscapelogics/studio': here('../../packages/studio/src'),
    },
  },
  // .env.local at the repository root holds the desktop sign-in secret (VITE_LL_DESKTOP_OAUTH_CLIENT_SECRET).
  envDir: here('../..'),
  clearScreen: false,
  server: { port: 1430, strictPort: true },
  build: {
    target: 'es2022',
    chunkSizeWarningLimit: 4000,
    outDir: 'dist',
  },
});
