// landscapelogics-mcp: stdio MCP connector for Landscape Logics for Windows.
//
// Claude Desktop, Claude Code, Codex, or OpenAI's Secure MCP Tunnel spawns this executable
// and communicates via newline-delimited JSON-RPC 2.0 over stdin/stdout.
// Tool calls are bridged to the running Landscape Logics for Windows app over a loopback WebSocket.

use serde_json::{json, Value};
use std::collections::HashMap;
use std::env;
use std::io::{self, BufRead, Write};
use std::net::{TcpListener, TcpStream};
use std::sync::{mpsc, Arc, Mutex};
use std::thread;
use std::time::{Duration, Instant};
use tungstenite::handshake::server::{ErrorResponse, Request, Response};
use tungstenite::http::StatusCode;
use tungstenite::protocol::frame::coding::CloseCode;
use tungstenite::protocol::CloseFrame;
use tungstenite::{Message, WebSocket};

/// How long a tool call waits for the app to connect before failing. The app retries every few
/// seconds, so a call made right after the user turns the assistant on still goes through.
const CONNECT_GRACE: Duration = Duration::from_secs(12);
/// Sent through the outbound queue to close the app's connection with a reason.
const CLOSE_MARKER: &str = "\u{0}close";
const CONNECTOR_VERSION: &str = "0.2.0";

/// The assistant app on the other end of MCP (from initialize's clientInfo), shown in Landscape Logics.
static MCP_CLIENT: Mutex<Option<String>> = Mutex::new(None);

fn pretty_client_name(name: &str, version: Option<&str>) -> String {
    let lower = name.to_lowercase();
    let pretty = if lower.contains("claude-ai") || lower.contains("claude desktop") {
        "Claude Desktop".to_string()
    } else if lower.contains("claude-code") {
        "Claude Code".to_string()
    } else if lower.contains("codex") {
        "Codex".to_string()
    } else if lower.contains("antigravity") || lower.contains("gemini") {
        "Antigravity".to_string()
    } else {
        name.to_string()
    };
    match version {
        Some(v) if !v.is_empty() => format!("{pretty} {v}"),
        _ => pretty,
    }
}

fn welcome_message(client: ClientKind, port: u16) -> String {
    json!({
        "type": "welcome",
        "connector": "landscapelogics-mcp",
        "version": CONNECTOR_VERSION,
        "client": match client { ClientKind::Claude => "claude", ClientKind::ChatGpt => "chatgpt", ClientKind::Gemini => "gemini", ClientKind::Grok => "grok", ClientKind::Copilot => "copilot" },
        "clientLabel": client.name(),
        "mcpClient": MCP_CLIENT.lock().unwrap().clone(),
        "port": port
    })
    .to_string()
}

const TOOL_SCHEMAS_JSON: &str = include_str!("tool_schemas.json");
const PORTS_PER_CLIENT: u16 = 10;
const LATEST_HANDSHAKE_VERSION: &str = "2025-11-25";
const STATELESS_VERSION: &str = "2026-07-28";
const PROTOCOL_VERSION_KEY: &str = "io.modelcontextprotocol/protocolVersion";
const CLIENT_CAPABILITIES_KEY: &str = "io.modelcontextprotocol/clientCapabilities";

#[derive(Clone, Copy, PartialEq, Eq)]
enum ClientKind {
    Claude,
    ChatGpt,
    Gemini,
    Grok,
    Copilot,
}

impl ClientKind {
    fn name(self) -> &'static str {
        match self {
            ClientKind::Claude => "Claude",
            ClientKind::ChatGpt => "ChatGPT",
            ClientKind::Gemini => "Gemini",
            ClientKind::Grok => "Grok",
            ClientKind::Copilot => "GitHub Copilot",
        }
    }

    fn port_offset(self) -> u16 {
        match self {
            ClientKind::Claude => 0,
            ClientKind::ChatGpt => PORTS_PER_CLIENT,
            ClientKind::Gemini => 2 * PORTS_PER_CLIENT,
            ClientKind::Grok => 3 * PORTS_PER_CLIENT,
            ClientKind::Copilot => 4 * PORTS_PER_CLIENT,
        }
    }

    fn connect_instructions(self) -> &'static str {
        match self {
            ClientKind::Claude => "In Landscape Logics for Windows, choose Assistants > Set Up AI Assistants…, pick Claude and press Turn On.",
            ClientKind::ChatGpt => {
                "Open the project you want to share, then choose Assistants > Set Up AI Assistants…, pick ChatGPT and press Share This Project in Landscape Logics for Windows."
            }
            ClientKind::Gemini => "In Landscape Logics for Windows, choose Assistants > Set Up AI Assistants…, pick Gemini and press Turn On.",
            ClientKind::Grok => "In Landscape Logics for Windows, choose Assistants > Set Up AI Assistants…, pick Grok and press Turn On.",
            ClientKind::Copilot => "In Landscape Logics for Windows, choose Assistants > Set Up AI Assistants…, pick GitHub Copilot and press Turn On.",
        }
    }
}

fn log(msg: &str) {
    let _ = writeln!(io::stderr(), "[landscapelogics-mcp] {msg}");
}

fn parse_client() -> ClientKind {
    let args: Vec<String> = env::args().skip(1).collect();
    if args.is_empty() {
        return ClientKind::Claude;
    }
    if args.len() == 2 && args[0] == "--client" {
        match args[1].as_str() {
            "claude" => return ClientKind::Claude,
            "chatgpt" => return ClientKind::ChatGpt,
            "gemini" => return ClientKind::Gemini,
            "grok" => return ClientKind::Grok,
            "copilot" => return ClientKind::Copilot,
            _ => {}
        }
    }
    if args.len() == 1 && (args[0] == "--help" || args[0] == "-h") {
        log("Usage: landscapelogics-mcp [--client claude|chatgpt|gemini|grok|copilot]");
        std::process::exit(0);
    }
    log("Usage: landscapelogics-mcp [--client claude|chatgpt|gemini|grok|copilot]");
    std::process::exit(64);
}

fn configured_base_port() -> u16 {
    let default_port = 7521u16;
    let highest = u16::MAX - (5 * PORTS_PER_CLIENT - 1);
    match env::var("LANDSCAPELOGICS_NATIVE_PORT") {
        Ok(v) => match v.parse::<u16>() {
            Ok(p) if p >= 1 && p <= highest => p,
            _ => {
                log(&format!(
                    "LANDSCAPELOGICS_NATIVE_PORT must be 1..={highest}. Using {default_port}."
                ));
                default_port
            }
        },
        Err(_) => default_port,
    }
}

fn is_allowed_origin(origin: &str) -> bool {
    let o = origin.trim().to_ascii_lowercase();
    o == "http://tauri.localhost"
        || o == "https://tauri.localhost"
        || o == "tauri://localhost"
        || o == "http://localhost:1420"
        || o == "http://127.0.0.1:1420"
}

struct BridgeState {
    outbound: Option<mpsc::Sender<String>>,
    pending: HashMap<String, mpsc::Sender<Value>>,
    next_id: u64,
    /// Which app connection is current. An older one (another window) is closed when a new one arrives.
    conn_id: u64,
    ever_connected: bool,
}

struct Bridge {
    state: Arc<Mutex<BridgeState>>,
    port: u16,
}

impl Bridge {
    fn start(client: ClientKind) -> Self {
        let base = configured_base_port() + client.port_offset();
        let mut listener = None;
        let mut bound_port = base;
        for port in base..(base + PORTS_PER_CLIENT) {
            if let Ok(l) = TcpListener::bind(("127.0.0.1", port)) {
                bound_port = port;
                listener = Some(l);
                break;
            }
        }
        let listener = listener.unwrap_or_else(|| {
            log(&format!(
                "Could not bind any loopback port in {}..{}",
                base,
                base + PORTS_PER_CLIENT
            ));
            std::process::exit(1);
        });
        log(&format!(
            "Listening for {} on ws://127.0.0.1:{}",
            client.name(),
            bound_port
        ));

        let state = Arc::new(Mutex::new(BridgeState {
            outbound: None,
            pending: HashMap::new(),
            next_id: 1,
            conn_id: 0,
            ever_connected: false,
        }));
        let state_bg = Arc::clone(&state);

        thread::spawn(move || {
            for stream in listener.incoming().flatten() {
                let st = Arc::clone(&state_bg);
                thread::spawn(move || handle_ws(stream, st, client, bound_port));
            }
        });

        Bridge {
            state,
            port: bound_port,
        }
    }

    /// Waits up to `grace` for the app to connect.
    fn wait_for_app(&self, grace: Duration) -> bool {
        let until = Instant::now() + grace;
        loop {
            if self.state.lock().unwrap().outbound.is_some() {
                return true;
            }
            if Instant::now() >= until {
                return false;
            }
            thread::sleep(Duration::from_millis(250));
        }
    }

    /// Closes the app's connection with a reason it can show (the assistant closed the connector).
    fn close_app(&self) {
        if let Some(tx) = self.state.lock().unwrap().outbound.clone() {
            let _ = tx.send(CLOSE_MARKER.to_string());
        }
    }

    fn call(&self, client: ClientKind, tool: &str, args: Value, timeout: Duration) -> Result<Value, String> {
        self.wait_for_app(CONNECT_GRACE);
        let (call_id, rx) = {
            let mut guard = self.state.lock().unwrap();
            let ever = guard.ever_connected;
            let tx_out = guard.outbound.clone().ok_or_else(|| {
                let what = if ever {
                    "Landscape Logics for Windows disconnected and has not come back."
                } else {
                    "Landscape Logics for Windows has not connected to this connector yet."
                };
                format!(
                    "{what} (The connector is listening on port {}.) Ask the user to open Landscape Logics for Windows and turn the assistant on: {} No Assistants button? Turn on Settings > Features > AI assistants. The dot turns green when connected. Then try again.",
                    self.port,
                    client.connect_instructions()
                )
            })?;
            let id = format!("c{}", guard.next_id);
            guard.next_id += 1;
            let (resp_tx, resp_rx) = mpsc::channel();
            guard.pending.insert(id.clone(), resp_tx);
            let payload = json!({
                "type": "call",
                "id": id,
                "tool": tool,
                "args": args,
                "timeoutMs": timeout.as_millis() as u64
            })
            .to_string();
            if tx_out.send(payload).is_err() {
                guard.pending.remove(&id);
                guard.outbound = None;
                return Err(format!(
                    "Lost connection to Landscape Logics for Windows. {}",
                    client.connect_instructions()
                ));
            }
            (id, resp_rx)
        };

        match rx.recv_timeout(timeout) {
            Ok(msg) => Ok(msg),
            Err(_) => {
                let mut guard = self.state.lock().unwrap();
                guard.pending.remove(&call_id);
                Err(format!(
                    "Landscape Logics for Windows did not finish {tool} within {} s. It may still be busy (large renders and address lookups are slow). Call get_design to see what was applied before retrying.",
                    timeout.as_secs()
                ))
            }
        }
    }
}

fn handle_ws(stream: TcpStream, state: Arc<Mutex<BridgeState>>, client: ClientKind, port: u16) {
    let callback = |req: &Request, response: Response| -> Result<Response, ErrorResponse> {
        if let Some(origin) = req.headers().get("Origin") {
            let allowed = origin.to_str().map(is_allowed_origin).unwrap_or(false);
            if !allowed {
                let mut err = ErrorResponse::new(Some("Origin not allowed".to_string()));
                *err.status_mut() = StatusCode::FORBIDDEN;
                return Err(err);
            }
        }
        Ok(response)
    };

    let mut ws: WebSocket<TcpStream> = match tungstenite::accept_hdr(stream, callback) {
        Ok(ws) => ws,
        Err(e) => {
            log(&format!("WebSocket handshake rejected: {e}"));
            return;
        }
    };
    let _ = ws
        .get_ref()
        .set_read_timeout(Some(Duration::from_millis(50)));

    let (tx, rx) = mpsc::channel::<String>();
    let my_id = {
        let mut guard = state.lock().unwrap();
        // A newer window replaces an older one; the older one is told why and closed below.
        if let Some(old) = guard.outbound.take() {
            let _ = old.send(CLOSE_MARKER.to_string() + ":4000");
        }
        guard.conn_id += 1;
        guard.ever_connected = true;
        guard.outbound = Some(tx);
        guard.conn_id
    };
    log("Landscape Logics for Windows app connected");
    let _ = ws.send(Message::Text(welcome_message(client, port).into()));

    loop {
        while let Ok(out_msg) = rx.try_recv() {
            if let Some(rest) = out_msg.strip_prefix(CLOSE_MARKER) {
                let (code, reason) = if rest == ":4000" {
                    (4000, "Another Landscape Logics window connected to this assistant".to_string())
                } else {
                    (4001, format!("{} closed the Landscape Logics connector", client.name()))
                };
                let _ = ws.close(Some(CloseFrame { code: CloseCode::from(code), reason: reason.into() }));
                let _ = ws.flush();
                cleanup_connection(&state, my_id);
                return;
            }
            if ws.send(Message::Text(out_msg.into())).is_err() {
                cleanup_connection(&state, my_id);
                return;
            }
        }
        match ws.read() {
            Ok(Message::Text(txt)) => {
                if let Ok(val) = serde_json::from_str::<Value>(&txt) {
                    if val.get("type").and_then(Value::as_str) == Some("result") {
                        if let Some(id) = val.get("id").and_then(Value::as_str) {
                            let sender = {
                                let mut guard = state.lock().unwrap();
                                guard.pending.remove(id)
                            };
                            if let Some(s) = sender {
                                let _ = s.send(val);
                            }
                        }
                    }
                }
            }
            Ok(Message::Ping(p)) => {
                let _ = ws.send(Message::Pong(p));
            }
            Ok(Message::Close(_)) => {
                cleanup_connection(&state, my_id);
                return;
            }
            Ok(_) => {}
            Err(tungstenite::Error::Io(ref e))
                if e.kind() == io::ErrorKind::WouldBlock || e.kind() == io::ErrorKind::TimedOut =>
            {
                // Poll outbound queue again
            }
            Err(_) => {
                cleanup_connection(&state, my_id);
                return;
            }
        }
    }
}

/// Forgets the connection and fails its calls, unless a newer window has already taken over.
fn cleanup_connection(state: &Arc<Mutex<BridgeState>>, my_id: u64) {
    let mut guard = state.lock().unwrap();
    if guard.conn_id != my_id {
        return;
    }
    guard.outbound = None;
    for (_, tx) in guard.pending.drain() {
        let _ = tx.send(json!({
            "type": "result",
            "ok": false,
            "error": "Landscape Logics for Windows disconnected before the tool finished (the window was closed, reloaded, or the assistant was turned off). Nothing after the last finished step was applied. Call get_design once it reconnects to see where things stand."
        }));
    }
    log("Landscape Logics for Windows app disconnected");
}

fn build_tools(raw_schemas: &Value) -> Vec<Value> {
    let destructive = [
        "delete_objects",
        "export_ar",
        "load_lot_from_address",
        "save_project",
        "set_environment",
        "set_site",
        "set_terrain",
        "undo",
        "update_object",
    ];
    let list = raw_schemas["tools"].as_array().cloned().unwrap_or_default();
    list.into_iter()
        .map(|mut tool| {
            let name = tool["name"].as_str().unwrap_or("").to_string();
            let read_only = tool
                .get("annotations")
                .and_then(|a| a.get("readOnlyHint"))
                .and_then(Value::as_bool)
                .unwrap_or(false);
            tool["annotations"] = json!({
                "readOnlyHint": read_only,
                "destructiveHint": destructive.contains(&name.as_str()),
                "idempotentHint": read_only,
                "openWorldHint": name == "load_lot_from_address",
            });
            tool
        })
        .collect()
}

fn build_instructions(client: ClientKind, raw_schemas: &Value) -> String {
    if client == ClientKind::ChatGpt {
        return "Use Landscape Logics for landscape design requests on the user's Windows PC. If no project is shared, \
ask the user to open it and choose Assistants > ChatGPT… > Share This Project in Landscape Logics. \
Call get_design before editing and use its coordinate ranges and units. Use search_catalog \
to look up plant, item, and material IDs. Change, save, or export a design only when the user asks. \
Plan coordinates are in feet or meters, with x increasing east and y increasing north. \
Use render_plan and render_3d to check your work. load_lot_from_address sends the address \
to OpenStreetMap and can load imagery, elevation, and footprints. The user can stop sharing \
in Landscape Logics and undo design changes there."
            .to_string();
    }
    raw_schemas["instructions"]
        .as_str()
        .unwrap_or("Use Landscape Logics for 3D landscape design.")
        .to_string()
}

fn write_stdout(stdout_lock: &Mutex<()>, client: ClientKind, obj: &Value, fallback: Option<&Value>) {
    let mut line = serde_json::to_string(obj).unwrap_or_else(|_| "{}".to_string());
    if client == ClientKind::ChatGpt && line.len() > 8 * 1024 * 1024 {
        if let Some(fb) = fallback {
            if let Ok(s) = serde_json::to_string(fb) {
                line = s;
            }
        }
    }
    let _g = stdout_lock.lock().unwrap();
    let mut out = io::stdout().lock();
    let _ = writeln!(out, "{line}");
    let _ = out.flush();
}

fn main() {
    let client = parse_client();
    let raw_schemas: Value =
        serde_json::from_str(TOOL_SCHEMAS_JSON).expect("embedded tool_schemas.json must be valid");
    let tools = build_tools(&raw_schemas);
    let instructions = build_instructions(client, &raw_schemas);
    let bridge = Arc::new(Bridge::start(client));
    let stdout_lock = Arc::new(Mutex::new(()));
    let capabilities = json!({ "tools": { "listChanged": false } });
    let server_info = json!({
        "name": "landscapelogics-windows",
        "title": "Landscape Logics for Windows",
        "version": "0.1.0"
    });
    let handshake_versions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"];
    let supported_versions = json!([
        STATELESS_VERSION,
        "2025-11-25",
        "2025-06-18",
        "2025-03-26",
        "2024-11-05"
    ]);

    let stdin = io::stdin();
    for line_res in stdin.lock().lines() {
        let line = match line_res {
            Ok(l) => l,
            Err(_) => break,
        };
        let trimmed = line.trim();
        if trimmed.is_empty() {
            continue;
        }
        let msg: Value = match serde_json::from_str(trimmed) {
            Ok(v) => v,
            Err(_) => continue,
        };
        let id = match msg.get("id") {
            Some(v) if !v.is_null() => v.clone(),
            _ => continue, // notification
        };
        let method = msg.get("method").and_then(Value::as_str).unwrap_or("");
        let params = msg.get("params").cloned().unwrap_or_else(|| json!({}));
        let meta = params.get("_meta").cloned().unwrap_or_else(|| json!({}));
        let is_stateless = method == "server/discover" || meta.get(PROTOCOL_VERSION_KEY).is_some();

        if is_stateless {
            let ver = meta.get(PROTOCOL_VERSION_KEY).and_then(Value::as_str);
            let has_caps = meta
                .get(CLIENT_CAPABILITIES_KEY)
                .map(Value::is_object)
                .unwrap_or(false);
            if ver.is_none() || !has_caps {
                let err = json!({
                    "jsonrpc": "2.0",
                    "id": id,
                    "error": {
                        "code": -32602,
                        "message": "Stateless MCP requests require a protocol version and client capabilities in params._meta."
                    }
                });
                write_stdout(&stdout_lock, client, &err, None);
                continue;
            }
            if ver != Some(STATELESS_VERSION) {
                let err = json!({
                    "jsonrpc": "2.0",
                    "id": id,
                    "error": {
                        "code": -32022,
                        "message": "Unsupported protocol version",
                        "data": { "requested": ver, "supported": supported_versions }
                    }
                });
                write_stdout(&stdout_lock, client, &err, None);
                continue;
            }
        }

        match method {
            "initialize" if !is_stateless => {
                if let Some(info) = params.get("clientInfo") {
                    if let Some(name) = info.get("name").and_then(Value::as_str) {
                        let pretty = pretty_client_name(name, info.get("version").and_then(Value::as_str));
                        log(&format!("assistant connected over MCP: {pretty}"));
                        *MCP_CLIENT.lock().unwrap() = Some(pretty);
                        // Tell an already-connected app who is on the other end.
                        if let Some(tx) = bridge.state.lock().unwrap().outbound.clone() {
                            let _ = tx.send(welcome_message(client, bridge.port));
                        }
                    }
                }
                let req_ver = params
                    .get("protocolVersion")
                    .and_then(Value::as_str)
                    .unwrap_or(LATEST_HANDSHAKE_VERSION);
                let chosen = if handshake_versions.contains(&req_ver) {
                    req_ver
                } else {
                    LATEST_HANDSHAKE_VERSION
                };
                let resp = json!({
                    "jsonrpc": "2.0",
                    "id": id,
                    "result": {
                        "protocolVersion": chosen,
                        "capabilities": capabilities,
                        "serverInfo": server_info,
                        "instructions": instructions
                    }
                });
                write_stdout(&stdout_lock, client, &resp, None);
            }
            "server/discover" => {
                let resp = json!({
                    "jsonrpc": "2.0",
                    "id": id,
                    "result": {
                        "supportedVersions": supported_versions,
                        "capabilities": capabilities,
                        "instructions": instructions,
                        "ttlMs": 3_600_000,
                        "cacheScope": "public"
                    }
                });
                write_stdout(&stdout_lock, client, &resp, None);
            }
            "ping" => {
                let resp = json!({ "jsonrpc": "2.0", "id": id, "result": {} });
                write_stdout(&stdout_lock, client, &resp, None);
            }
            "tools/list" => {
                let resp = json!({
                    "jsonrpc": "2.0",
                    "id": id,
                    "result": { "tools": tools }
                });
                write_stdout(&stdout_lock, client, &resp, None);
            }
            "tools/call" => {
                let tool_name = params
                    .get("name")
                    .and_then(Value::as_str)
                    .unwrap_or("")
                    .to_string();
                let tool_args = params.get("arguments").cloned().unwrap_or_else(|| json!({}));
                let bridge_c = Arc::clone(&bridge);
                let stdout_c = Arc::clone(&stdout_lock);
                thread::spawn(move || {
                    let slow = matches!(
                        tool_name.as_str(),
                        "render_3d" | "render_plan" | "new_project" | "export_ar" | "load_lot_from_address"
                    );
                    let timeout = if slow {
                        Duration::from_secs(120)
                    } else {
                        Duration::from_secs(45)
                    };
                    let started = Instant::now();
                    match bridge_c.call(client, &tool_name, tool_args, timeout) {
                        Ok(reply) => {
                            let ok = reply.get("ok").and_then(Value::as_bool).unwrap_or(false);
                            if ok {
                                let res = &reply["result"];
                                let mut content: Vec<Value> = Vec::new();
                                if let Some(txt) = res.get("text").and_then(Value::as_str) {
                                    content.push(json!({ "type": "text", "text": txt }));
                                }
                                if let Some(img) = res.get("image").and_then(Value::as_object) {
                                    if let (Some(data), Some(mime)) = (
                                        img.get("data").and_then(Value::as_str),
                                        img.get("mimeType").and_then(Value::as_str),
                                    ) {
                                        content.push(json!({
                                            "type": "image",
                                            "data": data,
                                            "mimeType": mime
                                        }));
                                    }
                                }
                                let resp = json!({
                                    "jsonrpc": "2.0",
                                    "id": id,
                                    "result": { "content": content, "isError": false }
                                });
                                let fallback = json!({
                                    "jsonrpc": "2.0",
                                    "id": id,
                                    "result": {
                                        "content": [{
                                            "type": "text",
                                            "text": format!("Tool {tool_name} completed in {:.1}s, but the rendered image exceeded ChatGPT's 8 MiB tunnel envelope.", started.elapsed().as_secs_f32())
                                        }],
                                        "isError": false
                                    }
                                });
                                write_stdout(&stdout_c, client, &resp, Some(&fallback));
                            } else {
                                let err_msg = reply
                                    .get("error")
                                    .and_then(Value::as_str)
                                    .unwrap_or("Tool execution failed");
                                let resp = json!({
                                    "jsonrpc": "2.0",
                                    "id": id,
                                    "result": {
                                        "content": [{ "type": "text", "text": err_msg }],
                                        "isError": true
                                    }
                                });
                                write_stdout(&stdout_c, client, &resp, None);
                            }
                        }
                        Err(e) => {
                            let resp = json!({
                                "jsonrpc": "2.0",
                                "id": id,
                                "result": {
                                    "content": [{ "type": "text", "text": e }],
                                    "isError": true
                                }
                            });
                            write_stdout(&stdout_c, client, &resp, None);
                        }
                    }
                });
            }
            _ => {
                let err = json!({
                    "jsonrpc": "2.0",
                    "id": id,
                    "error": { "code": -32601, "message": format!("Method not found: {method}") }
                });
                write_stdout(&stdout_lock, client, &err, None);
            }
        }
    }
    // The assistant closed stdin (chat ended or app quit): tell Landscape Logics why before exiting.
    bridge.close_app();
    thread::sleep(Duration::from_millis(300));
}
