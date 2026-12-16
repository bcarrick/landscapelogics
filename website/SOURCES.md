# Landscape Logics source notes

## Product facts

Landscape Logics is a product from PRIME Prototypes for small property-care businesses, field technicians and solo operators. Studio runs in the browser at app.landscapelogics.com in an invite-only beta. The iPhone (Field) and Mac (Studio) apps are invite-only through TestFlight, with no public download; Android is an invite-only beta and Windows has beta builds. A free launch is the working default, with a possible $1 launch and no pricing tiers. GitHub account: `bcarrick`.

## Screenshots

The gallery, the featured view and the hero phone show real captures of the current Landscape Logics Studio and Field builds from this repository, using their built-in fictional data (Studio's Sample Backyard and Field's practice visit). `.github/workflows/landing-captures.yml` retakes them: it starts the Firebase emulators, signs Studio in to the Auth emulator as a demo user, opens both apps in headless Chromium with WebGL, captures them with Playwright and converts them to WebP. Run it from the Actions tab after a visible UI change. Commit, dimensions and hashes are in `PRODUCT_CAPTURES.json`.

| File (`client/public/product-captures/`)   | Size        | Shows                                                    |
| ------------------------------------------ | ----------- | -------------------------------------------------------- |
| `landscape-logics-studio-split.webp`       | 2400 × 1500 | Studio's split site plan and 3D view, Sample Backyard    |
| `landscape-logics-studio-3d.webp`          | 2400 × 1500 | Studio's full 3D view of the Sample Backyard             |
| `landscape-logics-studio-pipeline.webp`    | 2400 × 1500 | Studio's project pipeline with the sample project        |
| `landscape-logics-field-desktop-map.webp`  | 2400 × 1500 | Field's practice-visit site map, zones and tools         |
| `landscape-logics-field-desktop-notes.webp`| 2400 × 1500 | A note pinned to a zone and the proposal checklist       |
| `landscape-logics-field-phone-map.webp`    | 860 × 1864  | Field's practice map at phone size, 2× density           |
| `landscape-logics-field-phone-notes.webp`  | 860 × 1864  | Field's visit notes at phone size, 2× density            |

The window bar and phone frame around each capture are page styling; the captured interface is unchanged and uncropped. The hero image (`client/public/hero-garden.svg`) is an illustration, not a product screenshot.

## Feature scope

Verified from the app's code and documentation: Field site maps, zones and pins, photos, scoped notes, voice memos, a proposal checklist, practice mode, visit packages and handoff to Studio; Studio 2D/3D landscape design, a client directory, a project pipeline, estimates, proposals and construction-plan tools. The screenshots use fictional data and don't establish field accuracy, reliability, availability or measured time savings. Landscape Logics is landscape-design and site-visit software, not an invoicing or messaging product.

## Testimonials

The landing page has no testimonials. The earlier sample quotes were removed because no real, approved customer feedback had been supplied. Add a section back only with approved real words.
