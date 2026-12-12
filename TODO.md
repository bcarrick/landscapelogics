# Landscape Logics landing page

## Current request: invoicing/client follow-up drafts and persistent appearance control

- [x] Update Dan Armstrong and Katie Short's sample quotes to focus on the aspiration of spending less time invoicing and following up with clients. Keep both names and unmistakable sample/draft/pending-approval disclosures; do not imply verified measured savings, real feedback, or shipped invoicing/client-communication features.
- [x] Provide a clear, visibly labeled, accessible dark/light toggle with pressed/switch semantics, always available while scrolling on mobile and desktop without obstructing content. Persist explicit choices in localStorage, honor the system preference initially, tolerate unavailable/invalid storage and missing browser globals, and initialize the palette before paint where practical.
- [x] Provide complete readable light and dark palettes across page panels, illustrative phone/desktop previews, calculator, signup/modal, inputs, FAQ, and footer. Preserve genuine Archivo 800/900 text weights (no text below 800), responsive phone proportions, calculator and signup behavior, and all page sections.
- [x] Add focused tests for the draft quote content and theme SSR/initialization behavior viable in the existing Vitest Node environment; pass `pnpm check`, `pnpm test`, and `pnpm build`. Do not use browser/Playwright/screenshots for this landing-page change, claim actual app captures, commit/push, change Git remotes/infrastructure/project configuration/app source repos, or modify SOURCES.md/LAUNCH.md.

Current-request validation (2026-12-06): `pnpm check`, all 77 tests, `pnpm build`, and `git diff --check` pass. Added 23 Node-compatible theme tests and one focused quote-content test. Tests cover switchable-provider/page SSR without browser globals, valid/invalid/denied storage, system-first initialization, pre-paint bootstrap agreement, persistence helpers, native-button pressed semantics, sticky controls, preserved font/phone rules, and light/dark semantic text pairs at 4.5:1 or better. A browser-free CSS cascade review at 320, 390, 768, and 1280px checks 295 direct-text nodes in each palette: no contrast below 4.5:1 or weight below 800 outside the unchanged photograph overlays. This is static evidence, not a rendered geometry or browser accessibility audit. The labeled header toggle remains in normal sticky flow; a second toggle stays within the signup dialog's focus trap and sticky toolbar. Archivo's actual 800/900 font request and 9:19.5 handset geometry are unchanged. All seven main section IDs and the header control are in production initial HTML; the early palette script precedes the stylesheet. Existing calculator and waitlist tests remain passing. No browser automation, screenshots, commits, pushes, Git/infrastructure/configuration/app-repository changes, or SOURCES.md/LAUNCH.md edits were made for this UI change. Product capture/provenance integration is separate. The build retains its existing non-fatal warning for the intentionally non-module `/api/platform/config.js` script. Managed diagnostic tools were unavailable to this subagent; the project's TypeScript check succeeded instead.

## Prior implementation history (preserved)

- [x] Build a premium, responsive SaaS landing page for PRIME Prototypes and Landscape Logics, aimed at small property-care and field-service businesses, technicians, and solo operators; use “Less admin. More ground covered.” and a free-launch working default without pricing tiers.
- [x] Gather feature details and real product screenshots from the user's Landscape Logics repositories under ~/Developer/, including “Groudwork Moblie App”, or verified bcarrick GitHub repositories. Do not invent a groundwork-backend GitHub link or label conceptual UI as a real screenshot. RESOLVED for browser screenshots: authorized private GitHub access now works, both source browser builds succeed, and actual Studio/Field screenshots replace the concepts. Native Mac/iOS work still requires a shared Mac workspace.
- [x] Include a product showcase and features grounded in available source information; label illustrative previews and avoid unsupported promises. Current copy is grounded in user-provided product facts. Both phone and interactive desktop concepts are explicitly labeled illustrative and use sample data; they do not fulfill the real-screenshot requirement above.
- [x] Include iOS, Android, and Web platform information, distinguishing upcoming access from verified available releases. All are marked coming soon, with platform-specific launch-list buttons and no fabricated app-store links.
- [x] Include a short “Why it's free” section explaining: ship simply, put it in front of real people, and improve it from their feedback. Explain that free is the working plan and a simple $1 launch is also under consideration.
- [x] Include verified GitHub access links and a working launch-access waitlist with email validation, persistent storage, duplicate handling, and success/error feedback. No pricing tiers; keep launch model and destinations editable. The verified bcarrick profile is used, not an unverified repo; signup stores normalized email and platform in MySQL with a unique email constraint, honeypot and coarse peer throttling. There is no fabricated download.
- [x] Include accessible FAQ, responsive navigation, PRIME Prototypes branding, footer links, and mobile-friendly layout. Dialog has native email validation, consent, server feedback, Escape/close controls, and explicit focus restoration; key copy and disclosures have contrast above 4.5:1 against their surfaces.
- [x] Prepare search-friendly initial HTML and metadata, route manifest, production build, and project logo. Build-time prerendering delivers meaningful content without JS; canonical/public origin is intentionally omitted until an actual public domain is configured. Production has a real non-indexable 404 page. Managed Preview health and route manifest are verified.
- [x] Save a checkpoint ready for the user to publish after final affected checks. TypeScript, production build, 36 tests, production health/initial-HTML/route-manifest/404 checks pass. The actual screenshot requirement remains blocked above; the site is saved without publication.

## Visual refinement requested after first preview

- [x] Replace the overly tall, overflowing phone with a realistic, compact handset contained within the hero image at desktop and mobile sizes; simplify the sample screen rather than stretching it.
- [x] Make typography noticeably bolder throughout the entire website, including hero and section headings, navigation, buttons, descriptive copy, FAQ, and signup form, while preserving a clear hierarchy.

Visual refinement verified: handset containment, both sample cards visible, and no horizontal overflow at 390px, 768px, and 1024px; desktop containment also confirmed at 1280px. Hero/section headings use weight 800, primary controls 750, and descriptive copy 550–600. TypeScript and production build pass.

## Heavy typography correction

- [x] Apply a genuinely thick/black font treatment throughout the entire site: headings at weight 900 and all other copy, navigation, controls, labels, disclosures, and product-preview text at a minimum weight of 800. Use actual heavy font files rather than the previous medium/semibold weights.

Heavy typography verified in-browser: Archivo 800 and 900 files are loaded; no text on the landing page computes below 800; form fields, descriptions and consent labels are 800, and headings/CTAs are 900. Mobile at 390px has no horizontal overflow and the phone remains contained with both cards visible. TypeScript and production build pass.

## Interactive property-care ROI calculator

- [x] Add an interactive, responsive calculator for small property-care businesses using editable team size, weekly admin time per person, assumed reduction, hourly time value, and working weeks per year; include solo/small-crew presets and a reset.
- [x] Show live monthly/yearly estimates for time freed and its monetary value, plus a before/after admin-time visualization and a transparent calculation breakdown. Label assumptions and estimates clearly; do not present them as measured Landscape Logics results, guaranteed savings, new revenue, or a percentage return on a free product.
- [x] Preserve the heavy Archivo 800/900 typography, keyboard-accessible controls, existing launch-access flow, and responsive layout. Add calculator navigation links and focused calculation tests; keep inputs local with no collection or persistence.

Calculator validation: all 50 tests pass, including 10 calculation tests and 4 public-markup tests. TypeScript and production build pass; the calculator is included in initial HTML and its section links resolve. Existing repository screenshot blocker remains unchanged.

## Solo-operator testimonial section

- [x] Add a polished, responsive customer-testimonial section featuring the exact names Dan Armstrong and Katie Short and solo property-care perspectives, preserving Archivo 800/900 typography.
- [x] Because no actual customer feedback was supplied, clearly label the quotes and profiles as sample copy pending approval; do not invent verified endorsements, business names, ratings, usage statistics, or customer photos.

Testimonial section validation: all 53 tests pass, including 3 testimonial markup/disclosure tests; TypeScript and production build pass. Both requested names appear in the prerendered page, and no unverified ratings or customer photos were added.

## Real source-built product images

- [x] Compile and open the actual Landscape Logics code from the user's GitHub account and replace the illustrative phone and desktop concepts with real app captures. Identify browser captures accurately and preserve the corrected phone proportions and Archivo 800/900 landing-page typography.
- [x] Use the apps' own fictional sample/practice workflows, not private customer data or fabricated screenshots; provide a responsive, accessible gallery and full-size image access. Document repository commits and build/capture provenance.
- [x] Build the actual native Android app without replacing behavior or speech assets: unchanged mobile commit 24ba45b produces a verified, debug-signed app.groundwork.field v0.2.0 APK (96,582,805 bytes). No Android unit tests exist; do not claim runtime verification from compilation.
- [ ] Run and capture native Android on a compatible emulator/device, and build/open native Apple apps when the user's Mac workspace becomes available. BLOCKED: no connected Android device, no compatible accelerated emulator here, and neither Mac has a shared workspace. Browser captures remain explicitly labeled browser builds, not native Android/iOS screenshots.

Source-image validation (2026-12-06): six authentic source-app captures are retained as optimized, unretouched WebP backups with exact source revisions/dimensions/hashes in PRODUCT_CAPTURES.json. The gallery offers four real browser views, full-size links, and a real Field phone capture. All 82 tests passed; the 32 affected gallery/theme/testimonial tests passed again after moving CSS to the browser-only entry, and final TypeScript/production build/prerender/diff checks pass. Initial HTML includes the screenshot assets, pre-paint theme control, and updated draft quotes; section anchors are valid, Preview health is 200, and the uploaded Studio image has correct image/webp content type and byte-for-byte WebP integrity. No native iOS/Android screenshot has been claimed.

## Glamorized capture showcase and stakeholder review

- [x] Preserve the two real browser captures inside premium presentation frames without redrawing the app UI: 2560 × 1440 PNG masters with provenance linking each frame to its untouched source.
- [x] Feature both images in a new `SignatureShowcase` above the raw capture gallery, with links to the untouched originals, responsive layout, theme-safe styling, and Archivo 800/900 typography.
- [x] Export a five-page landscape A4 stakeholder PDF with both captures embedded at native 2560 × 1440 resolution (about 238 PPI), vector typography, and verified provenance.
- [x] Create and validate a ten-slide Landscape Logics product and architecture deck grounded in the captures, repository README/manifests, and source modules; separate build proof from runtime proof.

Showcase validation (2026-12-06): 84 tests pass, including new featured-capture, untouched-original, placement, and typography checks. TypeScript and production build/prerender pass. The PDF passed strict Typst compilation, deterministic verification (9 checks), and visual review of all five pages. The deck passed Slides validation with all 10 pages edited and delivered. Android native runtime remains unverified in this environment; the user reports their Android step is complete, but no native capture has been supplied or independently checked here.

## Prominent parent-brand backlink

- [x] Link this site back to https://PRIMEprototypes.com and make Landscape Logics's relationship to PRIME Prototypes clear and prominent in the header, philosophy section, and footer. Preserve the heavy Archivo 800/900 typography, responsive layout, visible theme toggle, and product captures; then commit and push the update.

Parent-brand validation (2026-12-06): 89 tests pass; TypeScript, production build/prerender, and diff checks pass. Initial HTML contains five direct parent-company links. The sticky header now accommodates both branding and navigation rows, and menu viewport limits subtract both rows at mobile/tablet breakpoints. Source-cascade checks cover 320, 390, 768, 1024, and 1280px; no browser-based visual review was performed. Existing product images, theme toggle, and waitlist behavior remain intact.

## Parent-site products and contrasting parent-brand identity

- [ ] Add a dedicated Our Products section to the actual PRIMEprototypes.com source highlighting the linked Landscape Logics landing page; preserve its existing work collection and navigation, and use actual product captures with truthful platform/release wording.
- [x] Give the PRIME Prototypes promotion on Landscape Logics a drastically different color/style from the forest-green product identity, while preserving heavy Archivo typography, accessible links, responsive two-row header behavior and the product captures.

Distinct parent-brand validation (2026-12-06): the header parent banner, philosophy parent link, and prominent footer company card use a scoped cobalt (#3525C8), warm-white (#FFF6ED), and decorative coral (#FF8D70) identity with sharp corners, boxed CTAs, bold wordmarks, and industrial stripe detail. Landscape Logics's forest-green light/dark palettes, component markup, genuine app captures, links, navigation-row sizing, mobile menu limits and scroll offsets remain unchanged. PRIME's normal/hover/focus text pairing is 8.736:1; touch targets remain at least 44px, and the mobile philosophy label is protected from inherited small-font specificity. All 91 tests, TypeScript, production build/prerender, and diff checks pass. No browser-based visual review was performed.

Parent-site access blocker: the live PRIMEprototypes.com portfolio was inspected, but its source is absent from the 16 repositories accessible in the authorized bcarrick account. The related Armstrong Firebase project is a separate site and was not modified. A deferred question requests the actual parent-site repository, existing project, or source folder. No Our Products section has yet been added to the live parent website; keep this outcome open rather than imply that the independent Landscape Logics restyle completes it.
