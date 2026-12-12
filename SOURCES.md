# Landscape Logics source notes

## Product facts

Landscape Logics is a multi-platform product from PRIME Prototypes for small property-care businesses, field technicians and solo operators. Target platforms: iOS, Android and Web. A free launch is the working default, with a possible $1 launch and no pricing tiers. GitHub account: `bcarrick`. There is no public backend repository, so none is linked.

## Screenshots

The gallery and the hero phone show real captures of the compiled Landscape Logics Studio and Field **browser** builds, using their built-in fictional sample and practice data. They are not native iOS, Android or Mac screenshots and don't show released app-store downloads. Studio's editor capture comes from the Studio snapshot included with Field; the newest Studio sits behind Google sign-in, which wasn't bypassed. Repository versions, dimensions and hashes are in `PRODUCT_CAPTURES.json`.

| File (`client/public/product-captures/`)       | Size        | Shows                                                         |
| ---------------------------------------------- | ----------- | ------------------------------------------------------------- |
| `landscape-logics-studio-sample-backyard.webp` | 1440 × 900  | Studio's split 2D/3D editor with the built-in Sample Backyard |
| `landscape-logics-studio-projects.webp`        | 1600 × 1000 | Studio's home and project pipeline, empty workspace           |
| `landscape-logics-field-desktop-map.webp`      | 1600 × 1000 | Field's practice map, zone list and tools                     |
| `landscape-logics-field-desktop-notes.webp`    | 1600 × 1000 | Field's notes and proposal checklist, fictional visit         |
| `landscape-logics-field-practice-map.webp`     | 860 × 1864  | The same Field practice map at phone size, 2× density         |
| `landscape-logics-field-practice-notes.webp`   | 860 × 1864  | Field's notes at phone size, 2× density                       |

These captures predate the rename and still show the old name inside the app's own interface; retake them from the current apps when convenient. The hero image (`client/public/hero-garden.svg`) is an illustration, not a product screenshot.

### Presentation images

Two 2560 × 1440 presentation images frame the Studio Sample Backyard capture and the Field practice map. Only the outer frame, type and lighting were designed; the captured interface sits inside unchanged and uncropped. The page serves WebP copies (`landscape-logics-studio-glamour.webp`, `landscape-logics-field-glamour.webp`) and links each to its untouched capture; the PNG masters are in `docs/stakeholder-review/assets/`.

## Feature scope

Verified from the app's code and documentation: Field site maps, zones and pins, photos, scoped notes, voice memos, a proposal checklist, practice mode, visit packages and handoff to Studio; Studio 2D/3D landscape design, a client directory, a project pipeline, estimates, proposals and construction-plan tools. The screenshots use fictional data and don't establish field accuracy, reliability, availability or measured time savings. Landscape Logics is landscape-design and site-visit software, not an invoicing or messaging product.

## Testimonial drafts

The names Dan Armstrong and Katie Short were supplied for testimonials about saving time on invoicing and client follow-up. No actual feedback or approved quotes were supplied, so `Testimonials.tsx` uses clearly labeled sample copy with no ratings, measured savings, business names or portraits. Replace it with their approved words before presenting these as real endorsements.
