## What changed

<!-- Before / After in plain words. -->

## Every app

Tick each app that has this change, or say why it doesn't need it. Code in `packages/studio` reaches web, Windows and Field's Studio by itself; the Mac, WinUI's native parts and Field's native apps need their own change (see CLAUDE.md).

- [ ] Web (`apps/web`, Studio)
- [ ] Windows (`apps/winui`): Studio part and native C# part (menus, Home, inspector, capture window)
- [ ] Mac (`apps/mac`, Swift)
- [ ] Field: Studio, and the iOS and Android apps where they have this part
- [ ] Doesn't apply to: <!-- app and why -->

## Checks

- [ ] Ran `npm run catalogs:native` and `npm run interop:native` if shared catalogs or capture code changed, and `npm run features:check` if feature toggles changed
- [ ] Updated `feature-parity.json` if a feature toggle was added or removed
