# Landscape Logics connector for AI assistants (MCP)

This connector lets Claude, ChatGPT (Codex), Gemini (Antigravity), Grok (Grok Build) or GitHub Copilot design in Landscape Logics. It works with Claude Desktop, Claude Code, Codex, Antigravity, or any MCP client. Claude's actions run in the live app, so you watch the design change as Claude works. Claude can render 3D views and the 2D plan to check its own work.

## How it works

1. The assistant starts this MCP server (`server.mjs`) on your computer.
2. The server serves the Landscape Logics app at http://localhost:7520 and waits for it to connect.
3. In Landscape Logics, turn on AI assistants under **Settings → Features** if the top bar has no **Assistants** menu, then open the **Assistants** menu in the top bar choose **Set Up AI Assistants…**, pick the assistant (Claude, ChatGPT, Gemini, Grok or GitHub Copilot) and press **Turn On** (**Share This Project** for ChatGPT). The dialog shows the setup steps and config for each assistant's apps. The app connects and runs each tool call in the editor.

Each assistant gets its own port, matching Landscape Logics for Windows and Landscape Logics for Mac, so several can be set up at once:

| Assistant | Command | Port |
|---|---|---|
| Claude | `node server.mjs` | 7520 |
| ChatGPT (Codex) | `node server.mjs --client chatgpt` | 7531 |
| Gemini (Antigravity) | `node server.mjs --client gemini` | 7541 |
| Grok (Grok Build) | `node server.mjs --client grok` | 7551 |
| GitHub Copilot | `node server.mjs --client copilot` | 7561 |

If a port is taken (for example by Landscape Logics for Mac's helper), the connector uses the next one, up to four higher; the app checks those too. Set `LANDSCAPELOGICS_PORT` to force a port.

**Set Up Assistants…** in the Assistants menu shows each snippet below with your connector path filled in, ready to copy.

The server listens only on your own computer (127.0.0.1). It accepts local app connections only from Landscape Logics addresses: the connectors' own `http://localhost` ports, the dev server at `http://localhost:5178`, and the hosted sites.

**On this computer:** open http://localhost:7520 (the connector serves the app there). The local WebSocket stays the path for localhost and for Landscape Logics for Windows.

**On https://app.landscapelogics.com (any browser, including Safari):** the page cannot open `ws://127.0.0.1` (Safari blocks it as mixed content; Chrome asks for Local Network Access and often fails with "not found"). Use the Firebase cloud relay instead:

1. Sign in at https://app.landscapelogics.com.
2. Open **Assistants → Set Up AI Assistants…**, press **Create Pairing Token**, and copy the token (shown once).
3. Run the pairing command once, for example `node /absolute/path/to/landscapelogics/mcp/server.mjs --pair llr_…`. That stores the token in `~/.landscapelogics/relay.json`. You can also set `LANDSCAPELOGICS_RELAY_TOKEN`.
4. Add the connector to your assistant as below, turn the assistant on in the app, and keep the tab open.

The pairing is scoped to your signed-in account, stored hashed on the server, and revocable from the same dialog. Tool calls and JPEG renders travel through Firestore (and Storage when a render would exceed Firestore's document size).

## Install

Requires Node.js 18 or later (the rest of the monorepo uses 22). From the top of the monorepo, build the web app once (it goes to `apps/web/dist`, which the connector serves), then install the connector:

```bash
npm install
npm run build
cd mcp
npm install
```

Rebuild with `npm run build` at the top after changing the app. To serve a different build, set `LANDSCAPELOGICS_DIST` to its folder.

### Claude Desktop

Open Claude Desktop's settings, go to **Developer**, and click **Edit Config**. Add Landscape Logics to `mcpServers`, using the absolute path to `server.mjs`:

```json
{
  "mcpServers": {
    "landscapelogics": {
      "command": "node",
      "args": ["/absolute/path/to/landscapelogics/mcp/server.mjs"]
    }
  }
}
```

Restart Claude Desktop. The Landscape Logics tools then appear under the tools (connectors) menu in a chat.

### Claude Code

```bash
claude mcp add landscapelogics -- node /absolute/path/to/landscapelogics/mcp/server.mjs
```

### ChatGPT (Codex)

Add this to `~/.codex/config.toml` (used by the Codex CLI, IDE extension and app), then choose **Share This Project** in Landscape Logics' Assistants menu:

```toml
[mcp_servers.landscapelogics]
command = "node"
args = ["/absolute/path/to/landscapelogics/mcp/server.mjs", "--client", "chatgpt"]
```

### Gemini (Antigravity)

Add this to Antigravity's `mcp_config.json`, then turn Gemini on in Landscape Logics' **Assistants → Set Up AI Assistants…**:

```json
{
  "mcpServers": {
    "landscapelogics": {
      "command": "node",
      "args": ["/absolute/path/to/landscapelogics/mcp/server.mjs", "--client", "gemini"]
    }
  }
}
```

## Use it

1. Open a chat in your assistant (this starts the connector).
2. Open Landscape Logics: http://localhost:7520 on this computer, or https://app.landscapelogics.com after pairing the cloud relay.
3. Turn the assistant on in the **Assistants** menu. The dot turns green when connected.
4. Ask, for example:
   - "Start a new 80 by 120 foot lot and design a backyard with a paver patio, a pergola, a fire pit area and privacy plantings along the back fence."
   - "Here are photos of my backyard. Recreate it: the house is 52 feet wide, the patio is about 20 by 14 feet off the back door..."
   - "Load the lot at [address], trace the existing driveway, then add a curved walkway to the front door." (This sends the address to OpenStreetMap.)

Claude works best when you give it real measurements. It can estimate layout and style from photos, but not exact sizes.

## Status and troubleshooting

The Assistants button in the top bar shows how each assistant is doing, and its menu explains it in plain words:

| Dot | Means | What to do |
|---|---|---|
| Grey | Off | Turn the assistant on in the Assistants menu. |
| Yellow, "looking…" | Landscape Logics is checking for the connector (it checks every few seconds). | Wait a moment. |
| Green, "connected" | Connected; the menu names the assistant app (for example Claude Desktop) and its last action. | Ask it to design. |
| Blue, "working…" | The assistant is running a step, with how long it has taken. | Large renders and address lookups can take a minute or two. |
| Red, "needs attention" | Not found after 10 s, the connection dropped (the menu says why), or the last action failed (the menu shows the reason). | Follow the fix in the menu, or press **Retry now**. |

No Assistants button? Turn on **Settings → Features → AI assistants**.

What the connector does when something goes wrong:

- A tool call made while the app isn't connected waits up to 12 s for it (so turning the assistant on right after asking works), then tells the assistant exactly what to ask the user to do.
- If the app disconnects during a call (tab closed or reloaded, window replaced), the call fails at once with the reason instead of waiting for the timeout.
- A connection that stops answering (laptop asleep, frozen tab) is dropped after about 30 s so the status stays honest.
- When the assistant quits or the chat ends, the app is told, and shows "Claude closed its Landscape Logics connector" instead of a bare disconnect.
- A second Landscape Logics tab or window takes over the connection; the first one says so.
- Slow steps (renders, address lookups, exports) get up to 90 to 120 s; the app answers a little before the connector gives up, so the assistant gets the real reason.

## Tools

| Tool | What it does |
|---|---|
| `get_design` | Summary of the site and every object (ids, positions, sizes, materials) |
| `search_catalog` | Find plant (403), object (220) or material (270) ids |
| `new_project`, `set_site` | Start a design and set lot size, north, zone, address, client |
| `load_lot_from_address` | Aerial imagery, terrain and building footprints for a real address |
| `add_object` | House, hardscape, pool, spa, pond, stream, deck, wall or fence, planter, custom shape, pergola, kitchen, steps, string lights, terrain line, property line, label, irrigation pipe, sprinkler, irrigation valve |
| `add_opening` | Doors and windows on a house wall, optionally recessed |
| `place_plants`, `place_items` | Plants (positions or rows) and objects (with rotation) |
| `update_object`, `delete_objects` | Change, move, rotate or remove anything |
| `set_terrain` | Overall slope, mounds and dips, lawn material |
| `set_environment` | Time of day, season, sky, surroundings, lights, fire |
| `render_3d`, `render_plan` | Images Claude uses to check its work |
| `get_quantities` | Areas, materials, plant schedule and cost estimate |
| `export_ar` | Download the design as GLB, USDZ (AR Quick Look), OBJ, or a Blender package (`format: "blender"`) that builds an organized .blend |
| `save_project`, `undo` | Save to the browser; undo changes |

Coordinates use the project's units (feet or meters), with the origin at the site center, x pointing east and y pointing north. Lengths can also be strings like `12'6"` or `3.5m`.

This connector's tool list is the reference for Landscape Logics' other assistants. `node mcp/list-tools.mjs` prints it as JSON. The in-app Gemini assistant (`src/ai/toolDeclarations.ts`) is checked against it by `tests/unit/assistantTools.test.ts`, Landscape Logics for Windows generates its connector's list from it (`npm run mcp:schemas` there), and Landscape Logics for Mac compares its own with `node scripts/check-tool-schemas.mjs` there.

## Settings

- `LANDSCAPELOGICS_PORT`: WebSocket port (default `7520`). If you change it, set the same port in the app with `localStorage['groundwork.claudeBridge.v1'] = '{"enabled":true,"port":7600}'` and reload.
- `LANDSCAPELOGICS_ALLOWED_ORIGINS`: extra comma-separated origins allowed to connect, for example another hosting address.
- `LANDSCAPELOGICS_RELAY_TOKEN`: pairing token for the cloud relay (`llr_…`). `--pair` writes the same token to `~/.landscapelogics/relay.json`.
- `LANDSCAPELOGICS_RELAY_SIGNIN`: override the `mcpRelaySignIn` URL (tests and emulators).
