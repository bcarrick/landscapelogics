# Groundwork landing page

The page is built with React, TypeScript, Vite, Express, tRPC, and MySQL. The launch-access list is real persistent storage, not a simulated form. No payment processing or customer email service is configured, and signup does not send email or provide a download.

## Before a source-verified public launch

Share the Groundwork repositories from ~/Developer/ on the Mac, including “Groudwork Moblie App”, or provide repository archives and screenshots. Public access to the bcarrick account did not reveal a Groundwork repository. Current previews are intentionally labeled illustrative; replace these with actual app screens after reviewing the real code. Feature copy currently uses the product facts supplied by the owner, not unverified implementation claims.

Confirm the final free or $1 model and the actual released platforms. The page currently describes a free launch as the working default, mentions the possible $1 model, uses the verified https://github.com/bcarrick profile, and marks iOS, Android, and Web access as upcoming. Do not replace that profile link with a guessed repository name; groundwork-backend is not public.

## Editing

`client/src/lib/brand.ts` centralizes company/product names, the free/$1 CTA setting, the GitHub destination, hero image, and FAQ text. `client/src/pages/Home.tsx` contains the page sections and platform cards. `client/src/components/ProductPreview.tsx` contains the labeled sample interfaces. `client/src/components/LaunchDialog.tsx` connects the signup UI to `waitlist.join`.

`brand.releases` reserves verified future release destinations; platform cards intentionally remain waitlist buttons until release-specific copy and availability are updated. No source-code license or app-store approval is claimed.

A real public origin has not been configured because the website is not yet published. Once the destination domain is known, add its actual canonical and og:url metadata in `client/index.html`; do not use a Preview origin. Sitemap and robots are handled by the hosting gateway unless overridden.

## Commands and persistence

Use `pnpm dev` through the managed runtime for Preview. `pnpm check`, `pnpm test`, and `pnpm build` verify types, focused tests, and the production output. Build also prerenders public page content and creates a non-indexable 404 page. The Dockerfile serves the compiled Express application on PORT, default 3000, with `/api/health` for readiness.

The additive waitlist migration has been applied. Development and published instances share the managed MySQL database. Waitlist rows store email, platform, and createdAt. Duplicate signups preserve the original row. No public endpoint exposes the signup list. Consent is requested in the UI; no separate consent-version column or email delivery system is implemented.

The form uses a honeypot and a coarse, bounded in-process transport-peer ceiling of 300 attempts per 15 minutes, deliberately ignoring unverified forwarded-IP headers. Proxy visitors can share a quota; replicas and restarts do not share limiter state. For a larger launch, configure verified edge protection or a durable shared limiter. Real visitor records were not inserted as tests.

Saving a checkpoint does not publish the website. Review it in Preview, complete the source-dependent content when available, and use Publish when ready.
