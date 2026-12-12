# Landscape Logics landing page

The public page for Landscape Logics (landscapelogics.com). It's a static React + Vite site that Firebase Hosting serves from Landscape Logics' own Firebase project, `landscape-logics`, the same project as the app. There is no server of its own and no outside hosting platform.

## Commands

Node 22 and the pinned pnpm (10.18.0):

```sh
pnpm install --frozen-lockfile
pnpm dev      # local preview on port 3000
pnpm check    # TypeScript
pnpm test     # Vitest
pnpm build    # writes dist/public: the page prerendered to HTML, plus a non-indexable 404.html
```

## Publishing

`firebase.json` serves `dist/public` from the Hosting target `landing`, which `.firebaserc` points at the site `landscapelogics-home` in the `landscape-logics` project. The app itself stays on that project's default site (`landscape-logics`), deployed from the `landscapelogics` repo and served at app.landscapelogics.com; the page's Log in and Open the app links go there (`brand.appUrl`).

```sh
firebase hosting:sites:create landscapelogics-home --project landscape-logics   # once
firebase deploy --only hosting:landing --project landscape-logics             # runs pnpm build first
```

This repo deploys Hosting only. Firestore rules for the whole project live in the `landscapelogics` repo (`apps/web/firestore.rules`); never deploy rules from here, or the app's rules would be replaced.

## Launch list

`client/src/components/LaunchDialog.tsx` saves signups to Firestore at `waitlist/{lowercase email}` with the email, chosen platform and the server's timestamp. `client/src/lib/waitlist.ts` validates the input; `client/src/lib/firebaseWaitlist.ts` does the write and loads only when someone submits, so Firebase isn't part of the page's first load. The rule that allows this is in the app repo's `firestore.rules`: anyone may add an entry with exactly those fields, and no browser may read, change or delete one. A repeat signup is refused by that rule, and the form tells the person they're already on the list. Read the list in the Firebase console (Firestore → `waitlist`).

Requests carry an App Check token from the app's reCAPTCHA Enterprise key, so the landing page's domains must be on that key's domain list. A hidden honeypot field quietly drops simple bots.

## Editing

- `client/src/lib/brand.ts`: company and product names, the free/$1 setting, the GitHub link, the hero image and the FAQ.
- `client/src/pages/Home.tsx`: page sections and platform cards.
- `client/src/components/ProductPreview.tsx` and `SignatureShowcase.tsx`: the screenshot gallery and the two presentation images, served from `client/public/product-captures/`. PNG masters are in `docs/stakeholder-review/assets/`. See `SOURCES.md` and `PRODUCT_CAPTURES.json`.
- `client/public/hero-garden.svg`: the hero illustration.
- `Testimonials.tsx`: clearly labeled draft quotes. Replace them only with approved real feedback.
- Appearance: `ThemeContext.tsx`, `lib/theme.ts`, `ThemeToggle.tsx` and `theme.css`. The choice persists under the localStorage key `theme`, and the inline script in `client/index.html` avoids a flash on first paint.
- `client/src/components/RoiCalculator.tsx` with the arithmetic in `shared/roi.ts`: a user-controlled estimate of time value, not measured savings. Nothing entered there is sent anywhere.

Canonical and og:url metadata are not set yet; add them in `client/index.html` once the production domain is live.
