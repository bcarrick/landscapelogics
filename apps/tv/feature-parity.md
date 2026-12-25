# tvOS feature parity

The tvOS `Apps/tv` target is a showroom and command-center client. It intentionally reads and displays the same Firebase project data as the desktop apps rather than editing the full 2D/3D design file.

| Capability | tvOS implementation |
|---|---|
| Property capture | Reads capture photos, aerials and site plans from the shared project media library. Capture authoring stays on desktop and Field. |
| Presentation | Full-screen gallery, before/after scrub, site plan, proposal, ambient showroom and presentation-mode filtering. |
| Estimates & proposals | Reads the live homeowner share, every option, totals, approval and QR handoff. |
| Construction plans | Site plan and takeoff legend are shown; sheet editing remains in desktop Studio. |
| Site analysis | Captured aerial and analysis imagery is shown; terrain authoring remains in desktop Studio. |
| Advanced camera | Gallery pan/zoom and cinematic showroom playback are available; 3D camera authoring remains on desktop. |
| AI assistants | `designGenerate` and `aiLocalConfigStatus` use the existing Firebase callable contract and account routing. |
| Precision drawing aids | Display-only on tvOS because the app has no 2D editing surface. |
| Field visits | Live inbox, unread state, synced photos and reviewed walk-and-talk briefs. |
