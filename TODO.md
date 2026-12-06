# Groundwork landing page

- [x] Build a premium, responsive SaaS landing page for PRIME Prototypes and Groundwork, aimed at small property-care and field-service businesses, technicians, and solo operators; use “Less admin. More ground covered.” and a free-launch working default without pricing tiers.
- [ ] Gather feature details and real product screenshots from the user's Groundwork repositories under ~/Developer/, including “Groudwork Moblie App”, or verified bcarrick GitHub repositories. Do not invent a groundwork-backend GitHub link or label conceptual UI as a real screenshot. BLOCKED: repository access is pending; both Macs have no shared workspace, public GitHub has no Groundwork repos, and the GitHub access suggestion was not accepted.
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
