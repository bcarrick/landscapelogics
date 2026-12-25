# Verification and current scope

## Verification completed

`swift test` passed all 9 tests, covering Firestore decoding, Keychain session save/refresh/reload/clear, proposal decisions and feedback counts, Field brief-to-numbered-photo matching, callable JSON, and presentation privacy. The unsigned generic tvOS build completed successfully with Xcode 27.3 and the shared `LandscapeLogicsTV` scheme. The built bundle was checked for ID `com.brettcarrick.landscapelogics.tv.manus`, the current native catalogs (403 plants, 13 containers, 220 objects, 270 materials), and the Landscape Logics brand mark. No simulator or physical Apple TV install, sign-in, or live callable request was performed.

## Data and change boundaries

This is a new tvOS-only app under `apps/tv/`. No shared Studio code, feature toggles, Mac/WinUI/Field implementation, Firestore or Storage rules, or deployed Firebase resources were changed. Account-scoped Firestore and Storage reads follow the existing project contracts. The TV client does not directly write Firestore or Storage; homeowner decisions remain on the existing secure proposal page. Catalog JSON and the brand mark are copied from tracked repository exports during the app build.

## External setup still required

Before real sign-in can be tested, register a Google OAuth client for TVs/limited-input devices and supply its ID in Xcode build configuration. Before enabling the existing callable, register/configure the tvOS Firebase app and App Check provider; the AI action remains fail-closed until its required values are provided. A signed Apple TV install also requires an Apple Developer provisioning profile for the requested bundle ID.

## Not complete in this iteration

This iteration does not include a tvOS Top Shelf extension or layered `.brandassets` app icon. Field visit records and reviewed summaries are displayed, but Field ZIP import is not implemented. Photo matching is deliberately narrow: a reviewed brief pairs with project media only when both explicitly identify the same photo number; no undocumented storage or ZIP contract is assumed. Site-plan/aerial editing and 3D scene rendering are not available on TV; the app reports saved project data and can request written AI concept text only. Proposal decisions and feedback are handed off by QR to the existing homeowner page; the TV app does not submit decisions. OAuth, App Check, live Firebase sign-in/data, and on-device remote navigation have not been integration-tested against a configured Apple TV account/device.
