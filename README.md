# Landscape Logics — Less admin. More ground covered.

React / Express / tRPC / Drizzle starter, adapted from the Sandbox web-db-user template.

- `pnpm dev`: development server; honors `PORT` (default 3000).
- `pnpm build` / `pnpm start`: build and serve `dist/index.js` and `dist/public/`.
- `pnpm db:migrate`: apply checked-in migrations. `pnpm db:push`: generate and apply new schema changes.
- `pnpm check` / `pnpm test`: types and application tests.

Start with the Webdev skill's default-template guide. Platform login, storage, payments and service contracts live in its shared references; read the relevant capability before extending its helper.

`server/_core/publicConfig.ts` exposes only named public runtime values. Private keys stay server-side. The platform serves managed `/manus-storage/` assets; the application does not register a second proxy.

Platform configuration is readable and editable through `webdev.config`. Default settings are initial values, not enforced constraints. The agent may modify the files, commands and configuration or follow the flexible guide for another stack.

## Private GitHub copy and Mac checkout

This repository preserves the Manus landing-page history through checkpoint `40d2b3b29412f5698f209599104641323561449c`, including the contrasting PRIME parent branding, original source-built product captures, and high-resolution glamour PNG masters. It is a separate private source copy, not a change to the website's Manus publishing repository.

The requested Mac destination is `~/Developer/landscapelogics-website/`. With GitHub CLI authenticated to the owning account and the destination absent or empty:

```sh
mkdir -p ~/Developer
gh repo clone bcarrick/landscapelogics-website ~/Developer/landscapelogics-website
cd ~/Developer/landscapelogics-website
```

Use Node.js compatible with Vite 7 (the source was built using Node 22) and the package's pinned pnpm 10.18.0. Once those tools are available:

```sh
pnpm install --frozen-lockfile
pnpm check
pnpm test
pnpm build
```

`pnpm dev` runs the full application. The waitlist requires a configured MySQL `DATABASE_URL` and the checked-in migrations. The platform integration reads environment variables listed in `server/_core/env.ts`; configure required values privately, never in Git. This source export does not copy live database records, production credentials, or the Manus storage service. Some page assets use platform-served `/manus-storage/` URLs; their service is not provided by a plain Git checkout. The source-built product image files and two high-resolution PNG masters are also committed under `client/public/product-captures/` and `docs/stakeholder-review/assets/`.

The source checkpoint passed all 91 tests, TypeScript, and its production build before export. The export adds documentation only; it does not claim that dependencies, services, or a local preview have already been set up on the Mac.
