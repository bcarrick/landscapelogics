# Landscape Logics landing page

The page is built with React, TypeScript, Vite, Express, tRPC, and MySQL. The launch-access list is real persistent storage, not a simulated form. No payment processing or customer email service is configured, and signup does not send email or provide a download.

## Before a source-verified public launch

Private GitHub access is now available. The real Studio and Field browser apps were compiled and opened, and their own Sample Backyard/practice-visit workflows were captured. The hero and product gallery use actual browser-build screenshots, not illustrative interfaces. See `SOURCES.md` and `PRODUCT_CAPTURES.json` for repository versions, image dimensions, hashes, and capture provenance. Studio's editor capture comes from the snapshot included in the Field repository; the newest canonical Studio has a Google sign-in gate that was not bypassed. Native iOS/macOS builds still require the user's shared Mac workspace; do not relabel browser screenshots as native captures.

Confirm the final free or $1 model and the actual released platforms. The page currently describes a free launch as the working default, mentions the possible $1 model, uses the verified https://github.com/bcarrick profile, and marks iOS, Android, and Web access as upcoming. Do not replace that profile link with a guessed repository name; groundwork-backend is not public.

## Editing

`client/src/lib/brand.ts` centralizes company/product names, the free/$1 CTA setting, the GitHub destination, hero image, and FAQ text. `client/src/pages/Home.tsx` contains the page sections and platform cards. `client/src/components/ProductPreview.tsx` defines the real screenshot gallery and hero phone; `ProductPreview.css` styles its theme-aware frame without altering image pixels. Uploaded image paths are used for delivery and `client/public/product-captures/` retains portable WebP backups. `client/src/components/LaunchDialog.tsx` connects the signup UI to `waitlist.join`.

Appearance is controlled by `ThemeContext.tsx`, `lib/theme.ts`, `ThemeToggle.tsx`, and `theme.css`. The labeled header toggle is sticky; the signup dialog includes a toggle inside its own focus trap. Initial preference follows the system, explicit selection persists under localStorage key `theme`, and the early inline script in `client/index.html` minimizes first-paint flashes. Preserve the Archivo 800/900 font files and minimum 800 weights. Real screenshot text remains exactly as rendered by the source apps.

`Testimonials.tsx` contains the user-requested Dan Armstrong/Katie Short invoicing/client-follow-up aspirations. They remain clearly labeled drafts pending customer approval, not measured results or claims of a current invoicing/messaging feature. Replace them only with approved real feedback before presenting endorsements.

`brand.releases` reserves verified future release destinations; platform cards intentionally remain waitlist buttons until release-specific copy and availability are updated. No source-code license or app-store approval is claimed.

Canonical and og:url metadata have not been configured. Use a confirmed production origin when adding them in `client/index.html`, never a Preview origin. Sitemap and robots are handled by the hosting gateway unless overridden.

## Commands and persistence

Use `pnpm dev` through the managed runtime for Preview. `pnpm check`, `pnpm test`, and `pnpm build` verify types, focused tests, and the production output. Build also prerenders public page content and creates a non-indexable 404 page. The Dockerfile serves the compiled Express application on PORT, default 3000, with `/api/health` for readiness.

The additive waitlist migration has been applied. Development and published instances share the managed MySQL database. Waitlist rows store email, platform, and createdAt. Duplicate signups preserve the original row. No public endpoint exposes the signup list. Consent is requested in the UI; no separate consent-version column or email delivery system is implemented.

The form uses a honeypot and a coarse, bounded in-process transport-peer ceiling of 300 attempts per 15 minutes, deliberately ignoring unverified forwarded-IP headers. Proxy visitors can share a quota; replicas and restarts do not share limiter state. For a larger launch, configure verified edge protection or a durable shared limiter. Real visitor records were not inserted as tests.

Saving a checkpoint and publishing are separate operations. The user's current auto-publish setting submits publication when a checkpoint is pushed; the Dashboard reports completion. Do not submit a duplicate publish or claim the newest version is live based only on a successful push. Review changes in Preview and confirm release-specific content before distribution.

## Interactive time-value calculator

The calculator is in `client/src/components/RoiCalculator.tsx`, with bounded arithmetic in `shared/roi.ts` and focused calculation/prerender tests in `server/roi.test.ts` and `server/roi-ui.test.ts`. Default inputs are illustrative: one person, five admin hours per person per week, a user-assumed 25% reduction, $35/hour, and 48 working weeks. Sliders and a season selector recalculate live; solo/crew examples, reset, monthly/yearly switching, and a formula disclosure are included. Inputs exist only in React state; no calculation data is submitted or persisted.

Annual hours freed = people × weekly admin hours per person × working weeks × assumed reduction. Gross annual time value = annual hours freed × hourly value; monthly figures use annual totals divided by 12. This is not measured Landscape Logics efficacy, revenue, profit, cash savings, or a financial ROI percentage; it excludes implementation and operating costs. The page explicitly presents these as user-controlled estimates.
