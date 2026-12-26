import CoreFoundation
import Foundation

private let schemas = try! JSONSerialization.jsonObject(with: Data(toolSchemasJSON.utf8)) as! [String: Any]
private let capabilities = ["tools": ["listChanged": false]]
private let serverInfo = ["name": "landscapelogics-mac", "title": "Landscape Logics for Mac", "version": "0.1.0"]
private let latestHandshakeVersion = "2025-11-25"
private let handshakeVersions: Set<String> = [latestHandshakeVersion, "2025-06-18", "2025-03-26", "2024-11-05"]
private let statelessVersion = "2026-07-28"
private let protocolVersionKey = "io.modelcontextprotocol/protocolVersion"
private let clientCapabilitiesKey = "io.modelcontextprotocol/clientCapabilities"
private let serverInfoKey = "io.modelcontextprotocol/serverInfo"
private let legacySlowTools: Set<String> = ["render_3d", "render_plan", "compare_view", "new_project"]
private let chatGPTSlowTools = legacySlowTools.union(["export_ar", "load_lot_from_address"])

private let tools: [[String: Any]] = {
    let destructive: Set<String> = [
        "delete_objects", "export_ar", "load_lot_from_address", "save_project",
        "set_environment", "set_site", "set_terrain", "undo", "update_object",
    ]
    return (schemas["tools"] as! [[String: Any]]).map { source in
        var tool = source
        let name = source["name"] as! String
        let readOnly = (source["annotations"] as? [String: Bool])?["readOnlyHint"] == true
        tool["annotations"] = [
            "readOnlyHint": readOnly,
            "destructiveHint": destructive.contains(name),
            "idempotentHint": readOnly,
            "openWorldHint": name == "load_lot_from_address",
        ]
        return tool
    }
}()

private let instructions: String = {
    let original = schemas["instructions"] as! String
    guard client == .chatgpt else { return original }
    return """
        Use Landscape Logics for landscape design requests on the user's Mac. If no project is shared,
        ask the user to open it and choose Assistants > ChatGPT… > Share This Project in Landscape Logics.
        Call get_design before editing and use its coordinate ranges and units. Use search_catalog
        to look up plant, item, and material IDs. Change, save, or export a design only when the user asks.
        A requested new_project opens a new Landscape Logics window and moves sharing to it.

        Plan coordinates are in feet or meters, with x increasing east and y increasing north.
        Use render_plan and render_3d to check your work. load_lot_from_address sends the address
        to OpenStreetMap and can load imagery, elevation, and footprints. The user can stop sharing
        in Landscape Logics and undo design changes there.
        """
}()

private enum MCPRequestID: Hashable {
    case string(String)
    case integer(NSNumber)

    init?(_ value: Any?) {
        if let value = value as? String {
            self = .string(value)
        } else if let value = value as? NSNumber, CFGetTypeID(value) != CFBooleanGetTypeID(),
                  value.doubleValue.isFinite, value.doubleValue.rounded() == value.doubleValue {
            self = .integer(value)
        } else {
            return nil
        }
    }

    var jsonValue: Any {
        switch self {
        case .string(let value): value
        case .integer(let value): value
        }
    }
}

private struct MCPRequest {
    let id: MCPRequestID
    let method: String
    let params: [String: Any]

    private var meta: [String: Any] { params["_meta"] as? [String: Any] ?? [:] }
    private var isStateless: Bool { method == "server/discover" || meta[protocolVersionKey] != nil }

    func run() async {
        if isStateless {
            guard let version = meta[protocolVersionKey] as? String, meta[clientCapabilitiesKey] is [String: Any] else {
                fail(-32602, "Stateless MCP requests require a protocol version and client capabilities in params._meta.")
                return
            }
            guard version == statelessVersion else {
                fail(-32022, "Unsupported protocol version", data: [
                    "requested": version,
                    "supported": [statelessVersion] + handshakeVersions.sorted(by: >),
                ])
                return
            }
        }

        switch method {
        case "initialize" where !isStateless:
            let requested = params["protocolVersion"] as? String ?? latestHandshakeVersion
            reply([
                "protocolVersion": handshakeVersions.contains(requested) ? requested : latestHandshakeVersion,
                "capabilities": capabilities,
                "serverInfo": serverInfo,
                "instructions": instructions,
            ])
        case "server/discover":
            // ttlMs and cacheScope follow the 2026-07-28 spec's example. The spec doesn't mark them
            // required, but Codex's client (0.173) rejects a discover result without them and never
            // loads the tools. The result only changes with the helper's version.
            reply([
                "supportedVersions": [statelessVersion] + handshakeVersions.sorted(by: >),
                "capabilities": capabilities,
                "instructions": instructions,
                "ttlMs": 3_600_000,
                "cacheScope": "public",
            ])
        case "ping":
            reply([:])
        case "tools/list":
            reply(["tools": tools])
        case "tools/call":
            await call()
        default:
            fail(-32601, "Method not found: \(method)")
        }
    }

    private func call() async {
        guard let name = params["name"] as? String, tools.contains(where: { $0["name"] as? String == name }) else {
            fail(-32602, "Unknown tool \(params["name"] as? String ?? "")")
            return
        }
        let args = params["arguments"] ?? [String: Any]()
        guard !isStateless || args is [String: Any] else {
            fail(-32602, "Tool arguments must be an object.")
            return
        }

        let started = ProcessInfo.processInfo.systemUptime
        do {
            try await ensureConnected()
            let timeout: TimeInterval
            if client == .chatgpt {
                // OpenAI's tunnel allows 120 seconds including queue time and response delivery.
                let budget: TimeInterval = chatGPTSlowTools.contains(name) ? 100 : 60
                timeout = started + budget - ProcessInfo.processInfo.systemUptime
                guard timeout > 0 else { throw ToolFailure("Landscape Logics took too long to connect.") }
            } else {
                timeout = legacySlowTools.contains(name) ? 120 : 60
            }
            let result = try await bridge.call(name, args, timeout: timeout)
            var content: [[String: Any]] = [["type": "text", "text": result["text"] as? String ?? ""]]
            if let image = result["image"] as? [String: Any], let data = image["data"] as? String {
                content.append(["type": "image", "data": data, "mimeType": image["mimeType"] as? String ?? "image/jpeg"])
            }
            let tooLarge = content.count > 1
                ? "This render is too large for the ChatGPT connection. Request a smaller width and height."
                : "This project result is too large for the ChatGPT connection."
            reply(["content": content], oversizedResult: toolError(tooLarge))
        } catch {
            reply(toolError(error.localizedDescription))
        }
    }

    private func toolError(_ message: String) -> [String: Any] {
        ["content": [["type": "text", "text": "Error: \(message)"]], "isError": true]
    }

    private func reply(_ result: [String: Any], oversizedResult: [String: Any]? = nil) {
        guard !Task.isCancelled else { return }
        func envelope(_ result: [String: Any]) -> [String: Any] {
            var payload = result
            if isStateless {
                payload["resultType"] = "complete"
                payload["_meta"] = [serverInfoKey: serverInfo]
            }
            return ["jsonrpc": "2.0", "id": id.jsonValue, "result": payload]
        }
        send(envelope(result), oversizedResponse: oversizedResult.map(envelope))
    }

    private func fail(_ code: Int, _ message: String, data: [String: Any]? = nil) {
        guard !Task.isCancelled else { return }
        var error: [String: Any] = ["code": code, "message": message]
        if let data { error["data"] = data }
        send(["jsonrpc": "2.0", "id": id.jsonValue, "error": error])
    }
}

/// Retains only active RPCs since a tunnel connection can run indefinitely.
actor MCPRequests {
    private struct Active {
        let token: UUID
        let task: Task<Void, Never>
    }

    private var active: [MCPRequestID: Active] = [:]

    func receive(_ message: [String: Any]) {
        guard message["jsonrpc"] as? String == "2.0", let method = message["method"] as? String else { return }
        let params = message["params"] as? [String: Any] ?? [:]
        if method == "notifications/cancelled", message["id"] == nil {
            if let id = MCPRequestID(params["requestId"]) { active.removeValue(forKey: id)?.task.cancel() }
            return
        }
        // Notifications never invoke tools or receive replies.
        guard !method.hasPrefix("notifications/"), let id = MCPRequestID(message["id"]), active[id] == nil else { return }
        let request = MCPRequest(id: id, method: method, params: params)
        let token = UUID()
        let task = Task {
            await request.run()
            if active[id]?.token == token { active.removeValue(forKey: id) }
        }
        active[id] = Active(token: token, task: task)
    }

    func finish() async {
        for request in Array(active.values) { await request.task.value }
    }
}
