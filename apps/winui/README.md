# Landscape Logics for Windows (WinUI 3)

A native Windows app built on WinUI 3 (Windows App SDK 1.8, C#, .NET 8). The window, Mica title bar, menu bar, dialogs and everything that touches Windows are native. The 3D design surface is the shared Studio (`packages/studio`) in Microsoft Edge WebView2, so designs, tools and features stay the same as on the web and Mac.

It is the only Windows app. The earlier Tauri build was removed from this repository; the WinUI app keeps its WebView2 profile migration (below).

Other files in this folder: `windowsEdition.tsx` (Studio's Windows edition, wrapped by `edition.tsx`), `mcp-helper/` (the Rust source of `landscapelogics-mcp.exe`), `resources/lidar_analyze.py` and `icons/` (embedded in the app and installer), `scripts/` (connector tool list and LiDAR script sync, and `mac-compat/check_mac_compat.py`), and the [roadmap](ROADMAP.md) and [feature comparison](FEATURE_COMPARISON.md).

## What's native

| Part | How |
| --- | --- |
| Home | `HomePage.cs`: a `NavigationView` with your projects as cards (thumbnail, client, address, status, estimate, date) with search and sort, and Open, Rename, Duplicate, Save a copy and Delete on right-click, plus New design, Capture property and Open file. Its Folders section browses Property Captures, Documents, Desktop and Downloads with capture previews and picture thumbnails. The client pipeline and Field visits are still Studio's own Home (**Clients and field visits** at the bottom of the pane; File → All projects comes back) |
| Window | WinUI 3 `Window` with Mica, the title bar extended into the app, remembered size and maximized state. Studio's six Appearance themes drive the native window, Home, menus, cards, inspector and capture window |
| Menus | WinUI `MenuBar` in the title bar: File, Edit, View, Design, Tools, Help (`Menus.cs`). View → Appearance is a six-choice radio menu synced with Studio's saved `webTheme` preference. Items turn on, off and get ticked from Studio's state; feature-gated items hide when the feature is off in Settings → Features |
| Dialogs | Windows App SDK Open, Save and folder pickers; `ContentDialog` for About and "not responding" |
| Files | `.landscapelogics` opens Landscape Logics (per-user registry, no admin), File → Open recent, one running copy (a second double-click hands the file to the open window) |
| Errors | `InfoBar` for a missing WebView2, a crashed design view (with Reload), missing files |
| Property Capture | `CaptureWindow.cs`: its own window. Address search with suggestions, a satellite map of the lot (building outlines, numbered choices, click to pick the house), coverage and source choices, Google key and folder, then live progress with picture thumbnails. When it finishes: the address check, Open design, Load lot, Show folder, Copy prompt and Open context.md. Closing it while it runs asks before stopping. The capture itself is Studio's own engine, run in the page (`captureBridge.ts`) |
| Inspector | `InspectorPane.cs`: the panel at the right of a design, in WinUI controls: project settings (Site, Scene, Analysis, Details) and the selected object's properties, with lengths typed in your units, sliders, switches, drop-downs, a colour picker and a searchable material picker. It is Studio's own inspector, read through `inspectorBridge.ts`, so every object type and setting Studio has is there. View → Windows inspector switches back to Studio's HTML panel; the Present, Plans and Data drawers still use Studio's panel |
| Services | Disk access, the app's own HTTP client, Property Capture folders, USGS LiDAR in Python, Google sign-in through the default browser, the MCP connector path (`Services/`) |

## How the page and the app talk

`HostBridge.cs` and `host.ts` pass JSON over WebView2's `postMessage`. `platform.ts` implements Studio's platform layer (`@landscapelogics/platform`) with the same commands as the old Tauri build's Rust side. `hostMenu.ts` runs menu commands in Studio and sends the menu state back. `homeBridge.ts` answers the native Home's calls (`HostBridge.CallPageAsync`): the project list and the actions on a project, through Studio's own storage code, since projects live in the page's storage and sync to the account. `captureBridge.ts` answers the capture window's calls and streams its progress (`capture-event`, `capture-done`); anything in Studio that opens Property Capture opens the native window instead. `inspectorBridge.ts` renders Studio's inspector (`ui/Panel.tsx`) off screen with `inspectorKit.tsx`, which `vite.config.ts` puts in place of Studio's UI kit: outside that off-screen copy it draws Studio's normal controls, inside it each control becomes a small description (kind, label, value, choices) whose change handler the native pane calls (`inspectorSet`). The page stays loaded behind the native Home and comes forward for sign-in and Studio's dialogs.

The page is served from `Web\` next to `LandscapeLogics.exe` as `http://tauri.localhost`, the address the old Tauri build used. On first start Landscape Logics copies the old Tauri build's WebView2 profile (`%LOCALAPPDATA%\com.groundwork.windows\EBWebView`) into its own (`%LOCALAPPDATA%\Landscape Logics\WebView2`), so projects, settings and keys kept on the PC carry over. The MCP connector (`landscapelogics-mcp.exe`) already accepts that address.

## Build on Windows

On Windows 10 or 11 (a VM is fine), with Node.js 22 and the .NET 8 SDK:

```powershell
winget install OpenJS.NodeJS.LTS Microsoft.DotNet.SDK.8 Rustlang.Rustup JRSoftware.InnoSetup
cd apps\winui
.\build.ps1 -Run          # builds and starts Landscape Logics from apps\winui\publish\win-x64
.\build.ps1 -Installer    # also makes installer\Output\LandscapeLogics-Setup-<version>-x64.exe
```

Rust is only for `landscapelogics-mcp.exe` (Assistants → Connect); without it the build warns and leaves it out. Visual Studio isn't needed. To work on it in Visual Studio 2022, install the "WinUI application development" workload, open `LandscapeLogics.WinUI\LandscapeLogics.WinUI.csproj`, and build the page first with `npm run build -w @landscapelogics/winui`.

For live page edits, run `npm run dev -w @landscapelogics/winui` and start Landscape Logics with `LANDSCAPELOGICS_DEV_URL=http://localhost:1430` (this also turns on DevTools, F12). `LANDSCAPELOGICS_DEVTOOLS=1` turns DevTools on for the built page.

The app's log is at `%LOCALAPPDATA%\Landscape Logics\landscapelogics.log` (Help → Show log file).

## Claude Desktop

The installer's **Add Landscape Logics to Claude Desktop** option (on by default), **Tools → Add Landscape Logics to Claude Desktop**, and the button in **Assistants → Set Up Assistants…** all add `landscapelogics-mcp.exe` to Claude Desktop's `claude_desktop_config.json` as `landscapelogics-windows` (and removes the old `groundwork-windows` entry). Every other setting in that file is kept, the old file is saved next to it as `claude_desktop_config.json.landscapelogics-backup-<time>`, and a file that isn't valid JSON is left alone. It writes to `%APPDATA%\Claude` and to the Microsoft Store build's copy under `%LOCALAPPDATA%\Packages\*Claude*\LocalCache\Roaming\Claude`, whichever exist. Quit Claude from the tray and reopen it afterwards. `LandscapeLogics.exe --add-claude-connector` does the same without opening a window (`Services/ClaudeDesktop.cs`).

## App Check

Studio runs from `tauri.localhost`, which reCAPTCHA can't vouch for, so each install makes its own App Check debug
token on first use and keeps it in the WebView's storage (`packages/studio/src/cloud/appCheckToken.ts`). To let an
install through once App Check is enforced, choose **Help → Copy App Check token for this PC** and add it in the
Firebase console (landscape-logics) under **App Check → Apps → the web app → Manage debug tokens**. The copy skips
clipboard history and the cloud clipboard, and the token is never logged or shown. Treat it like a password. A new
install, or clearing the app's WebView data, makes a new token that needs registering again.

Debug tokens suit a handful of known PCs. Firebase has no attestation provider for Windows, so for a wider rollout the
better fit is a custom App Check provider: a Cloud Function that hands a short-lived App Check token to a signed-in
person on the access list, which Studio uses through `CustomProvider`. That isn't built yet.

## Releases

The **Release · Windows (WinUI)** workflow builds the installer and a portable zip on every `main` push that touches this app or Studio, and publishes a GitHub Release for `winui-v*` tags. Both are unsigned, so SmartScreen asks once (**More info → Run anyway**). The Checks workflow compiles the C# on Linux: the UI is built in code rather than XAML so it can.
