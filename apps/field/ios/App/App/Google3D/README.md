# Google 3D views page

`google3d.html` here is Field's engine page: cloud sync, visit export and the Google 3D views all run in it. It is
built from `google3d.html` and `src/field/google3d/` into `dist-native/` and copied here by `npm run build:native`
(or `npm run build:google3d`), and is not committed.

The App target's first build phase, `Build Field's engine page` (`scripts/ios-engine-page.sh`), builds it when it is
missing or older than its sources, so a plain Xcode or `xcodebuild` build includes it. That needs Node and the repo's
`npm ci`. If the page still isn't there, the build stops with an error rather than producing an app that can't sync.
