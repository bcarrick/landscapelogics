// landscapelogics-mcp: the stdio MCP connector for Landscape Logics for Mac.
//
// Claude Desktop, Claude Code, or OpenAI's Secure MCP Tunnel starts this program and exchanges
// newline-delimited JSON-RPC over stdin/stdout. Tool calls reach the app over a loopback
// WebSocket. Each client uses a separate bank of ports so the app can grant access independently.
//
// Only local, non-browser clients may connect: the listener is bound to 127.0.0.1 and refuses any
// WebSocket handshake that carries an Origin header (browsers always send one).

import AppKit
import Foundation
import Network

let bundleID = "app.groundwork.native"
private let portsPerClient = 10

enum ConnectorClient: String {
    case claude, chatgpt, gemini, grok, copilot

    var name: String {
        switch self {
        case .claude: "Claude"
        case .chatgpt: "ChatGPT"
        case .gemini: "Gemini"
        case .grok: "Grok"
        case .copilot: "GitHub Copilot"
        }
    }
    var portOffset: Int {
        switch self {
        case .claude: 0
        case .chatgpt: portsPerClient
        case .gemini: 2 * portsPerClient
        case .grok: 3 * portsPerClient
        case .copilot: 4 * portsPerClient
        }
    }
    var connectInstructions: String {
        switch self {
        case .claude: "In Landscape Logics, choose Assistants > Set Up AI Assistants…, pick Claude and turn it on."
        case .chatgpt: "Open the project you want to use, then choose Assistants > Set Up AI Assistants…, pick ChatGPT and choose Share This Project in Landscape Logics."
        case .gemini: "In Landscape Logics, choose Assistants > Set Up AI Assistants…, pick Gemini and turn it on."
        case .grok: "In Landscape Logics, choose Assistants > Set Up AI Assistants…, pick Grok and turn it on."
        case .copilot: "In Landscape Logics, choose Assistants > Set Up AI Assistants…, pick GitHub Copilot and turn it on."
        }
    }
}

func selectedClient(_ arguments: [String]) -> ConnectorClient {
    if arguments.isEmpty { return .claude }
    if arguments.count == 2, arguments[0] == "--client", let client = ConnectorClient(rawValue: arguments[1]) {
        return client
    }
    log("Usage: landscapelogics-mcp [--client claude|chatgpt|gemini|grok|copilot]")
    exit(arguments == ["--help"] || arguments == ["-h"] ? 0 : 64)
}

let client = selectedClient(Array(CommandLine.arguments.dropFirst()))

private func configuredBasePort() -> Int {
    let defaultPort = 7521
    let highestBase = Int(UInt16.max) - (5 * portsPerClient - 1)
    guard let value = ProcessInfo.processInfo.environment["LANDSCAPELOGICS_NATIVE_PORT"] else { return defaultPort }
    guard let port = Int(value), (1...highestBase).contains(port) else {
        log("LANDSCAPELOGICS_NATIVE_PORT must be a port from 1 to \(highestBase). Using \(defaultPort).")
        return defaultPort
    }
    return port
}

private let firstPort = configuredBasePort() + client.portOffset
private let ports = firstPort..<(firstPort + portsPerClient)

func log(_ s: String) {
    FileHandle.standardError.write(Data("[landscapelogics-mcp] \(s)\n".utf8))
}

// MARK: - stdout (MCP messages only)

let stdoutQueue = DispatchQueue(label: "stdout")
func send(_ obj: [String: Any], oversizedResponse: [String: Any]? = nil) {
    guard var data = try? JSONSerialization.data(withJSONObject: obj, options: [.withoutEscapingSlashes]) else { return }
    // Leave room for the hosted tunnel's envelope around the 10 MiB response.
    if client == .chatgpt, data.count > 8 * 1024 * 1024, let oversizedResponse,
       let fallback = try? JSONSerialization.data(withJSONObject: oversizedResponse, options: [.withoutEscapingSlashes]) {
        data = fallback
    }
    stdoutQueue.sync {
        FileHandle.standardOutput.write(data)
        FileHandle.standardOutput.write(Data("\n".utf8))
    }
}

// MARK: - App bridge

final class Bridge: @unchecked Sendable {
    private let queue = DispatchQueue(label: "bridge")
    private var listener: NWListener?
    private var app: NWConnection?
    private var pending: [String: (Result<[String: Any], Error>) -> Void] = [:]
    private var listenerError: String?

    var isConnected: Bool { queue.sync { app != nil } }
    var listenError: String? { queue.sync { listenerError } }

    func start() { queue.async { self.listen(on: ports.lowerBound) } }

    /// Listens on `port`, moving to the next port in the range if another connector has it.
    private func listen(on port: Int) {
        guard ports.contains(port) else {
            let error = "Couldn't find a free local port from \(ports.lowerBound) to \(ports.upperBound - 1) for \(client.name)."
            listenerError = error
            log(error)
            return
        }
        let ws = NWProtocolWebSocket.Options()
        ws.autoReplyPing = true
        ws.maximumMessageSize = 64 * 1024 * 1024
        ws.setClientRequestHandler(queue) { _, headers in
            let fromBrowser = headers.contains { $0.name.lowercased() == "origin" }
            if fromBrowser { log("refused a connection from a web page") }
            return NWProtocolWebSocket.Response(status: fromBrowser ? .reject : .accept, subprotocol: nil)
        }
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: UInt16(port))!)
        params.defaultProtocolStack.applicationProtocols.insert(ws, at: 0)
        do {
            let l = try NWListener(using: params)
            l.stateUpdateHandler = { [weak self, weak l] state in
                guard let self else { return }
                switch state {
                case .ready: log("waiting for Landscape Logics on ws://127.0.0.1:\(port)")
                case .failed(let e):
                    log("port \(port) unavailable (\(e)); trying the next one")
                    l?.cancel()
                    self.listen(on: port + 1)
                default: break
                }
            }
            l.newConnectionHandler = { [weak self] c in self?.accept(c) }
            l.start(queue: queue)
            listener = l
        } catch {
            listen(on: port + 1)
        }
    }

    private func accept(_ c: NWConnection) {
        if let old = app { old.cancel() }
        app = c
        c.stateUpdateHandler = { [weak self, weak c] state in
            guard let self, let c else { return }
            switch state {
            case .ready: log("Landscape Logics connected")
            case .failed, .cancelled:
                if self.app === c {
                    self.app = nil
                    log("Landscape Logics disconnected")
                    let waiting = self.pending
                    self.pending = [:]
                    for (_, done) in waiting { done(.failure(ToolFailure("Landscape Logics disconnected before finishing."))) }
                }
            default: break
            }
        }
        c.start(queue: queue)
        receive(c)
    }

    private func receive(_ c: NWConnection) {
        c.receiveMessage { [weak self] data, _, _, error in
            guard let self else { return }
            if let data, let msg = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                if msg["type"] as? String == "result", let id = msg["id"] as? String, let done = self.pending.removeValue(forKey: id) {
                    if msg["ok"] as? Bool == true { done(.success(msg["result"] as? [String: Any] ?? [:])) }
                    else { done(.failure(ToolFailure(msg["error"] as? String ?? "The tool failed in Landscape Logics."))) }
                }
            }
            if error == nil, self.app === c { self.receive(c) }
        }
    }

    /// Sends a tool call to the app and waits for its result.
    func call(_ tool: String, _ args: Any, timeout: TimeInterval) async throws -> [String: Any] {
        let id = UUID().uuidString
        try Task.checkCancellation()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { cont in
                queue.async {
                    guard let c = self.app else {
                        cont.resume(throwing: ToolFailure("Landscape Logics disconnected. \(client.connectInstructions)"))
                        return
                    }
                    let payload: [String: Any] = ["type": "call", "id": id, "tool": tool, "args": args]
                    guard let data = try? JSONSerialization.data(withJSONObject: payload) else {
                        cont.resume(throwing: ToolFailure("The tool arguments could not be read."))
                        return
                    }
                    self.pending[id] = { cont.resume(with: $0) }
                    self.queue.asyncAfter(deadline: .now() + timeout) {
                        self.pending.removeValue(forKey: id)?(.failure(ToolFailure("Landscape Logics didn't answer \(tool) within \(Int(timeout)) seconds.")))
                    }
                    let meta = NWProtocolWebSocket.Metadata(opcode: .text)
                    let ctx = NWConnection.ContentContext(identifier: "call", metadata: [meta])
                    c.send(content: data, contentContext: ctx, isComplete: true, completion: .contentProcessed { error in
                        if let error { self.pending.removeValue(forKey: id)?(.failure(error)) }
                    })
                }
            }
        } onCancel: {
            self.queue.async {
                self.pending.removeValue(forKey: id)?(.failure(CancellationError()))
            }
        }
    }
}

struct ToolFailure: LocalizedError {
    let message: String
    init(_ m: String) { message = m }
    var errorDescription: String? { message }
}

let bridge = Bridge()

// MARK: - Launching the app

/// The app bundle that contains this helper (…/Landscape Logics.app/Contents/Helpers/landscapelogics-mcp).
func containingApp() -> URL? {
    let exe = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
    let app = exe.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    return app.pathExtension == "app" ? app : nil
}

/// Makes sure Landscape Logics is running and connected, launching it if needed.
func ensureConnected() async throws {
    if bridge.isConnected { return }
    if let err = bridge.listenError { throw ToolFailure(err) }
    let installedApp = containingApp() ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
    let installedBundleID = installedApp.flatMap { Bundle(url: $0)?.bundleIdentifier } ?? bundleID
    let running = !NSRunningApplication.runningApplications(withBundleIdentifier: installedBundleID).isEmpty
    if !running {
        log("launching Landscape Logics")
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        if let app = installedApp {
            _ = try? await NSWorkspace.shared.openApplication(at: app, configuration: config)
        } else {
            throw ToolFailure("Landscape Logics for Mac isn't installed. Ask the user to install it in the Applications folder.")
        }
    }
    // Give the app time to resume a previously authorized local connection.
    for _ in 0..<(running ? 12 : 60) {
        if bridge.isConnected { return }
        try await Task.sleep(for: .milliseconds(250))
    }
    let status = running ? "Landscape Logics is open but not connected to \(client.name)." : "Landscape Logics has been opened."
    throw ToolFailure("\(status) Ask the user to connect, then try again. \(client.connectInstructions)")
}

bridge.start()
log("MCP server ready (stdio, \(client.name))")

Task {
    let requests = MCPRequests()
    do {
        for try await line in FileHandle.standardInput.bytes.lines {
            guard !line.isEmpty, let data = line.data(using: .utf8),
                  let msg = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            await requests.receive(msg)
        }
    } catch {
        log("stdin error: \(error)")
    }
    await requests.finish()
    exit(0)
}

RunLoop.main.run()
