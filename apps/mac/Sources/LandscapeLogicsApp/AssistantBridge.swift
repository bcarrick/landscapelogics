// Tracks open project windows and forwards local connector requests to the editor.

import AppKit
import LandscapeLogicsCore
import SwiftUI

// MARK: - Open editors

/// What a project window exposes to assistant tools.
@MainActor
final class EditorHandle {
    var project: () -> Project = { .new() }
    var apply: (String, (inout Project) -> Void) -> Void = { _, _ in }
    var select: (String?) -> Void = { _ in }
    var hasUnsavedChanges: () -> Bool = { false }
    var clearUnsavedChanges: () -> Void = {}
    var undoManager: UndoManager?
    weak var window: NSWindow? { didSet { if window != nil { hadWindow = true } } }
    /// Hidden and unavailable to assistant or CRM operations when its account does not own the active session.
    var accountAccessLocked = false
    /// Set once the editor has had a window: after that, no window means it was closed (not that it's still opening).
    private(set) var hadWindow = false

    var fileURL: URL? {
        (window?.windowController?.document as? NSDocument)?.fileURL?.standardizedFileURL
    }

    var accountUID: String? {
        AccountProjectOwnership.accountUID(in: fileURL)
    }
}

@MainActor
final class EditorRegistry {
    static let shared = EditorRegistry()
    private var handles: [WeakHandle] = []
    /// Live 3D views (for debug snapshots).
    let views = NSHashTable<LandscapeLogicsARView>.weakObjects()
    private weak var active: EditorHandle?

    private struct WeakHandle { weak var handle: EditorHandle? }

    private init() {
        NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main) { note in
            let window = note.object as? NSWindow
            MainActor.assumeIsolated {
                if let h = EditorRegistry.shared.handles.compactMap(\.handle).first(where: { $0.window === window }) {
                    EditorRegistry.shared.active = h
                    // Opening a project that just came from Field clears its blue dot (on every device).
                    FieldVisitsStore.shared.projectOpened(h.project().id)
                }
            }
        }
        // A closed project window leaves Claude's list right away.
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { note in
            let window = note.object as? NSWindow
            MainActor.assumeIsolated {
                let r = EditorRegistry.shared
                let closesEditor = r.handles.contains { $0.handle?.window != nil && $0.handle?.window === window }
                r.handles.removeAll { $0.handle == nil || ($0.handle?.window != nil && $0.handle?.window === window) }
                if r.pinned?.window === window { r.pinned = nil }
                if r.active?.window === window { r.active = nil }
                // Projects & CRM stops showing the project as open (so it can be deleted, and synced again).
                if closesEditor { DispatchQueue.main.async { CRMStore.shared.refreshProjects() } }
            }
        }
    }

    /// Whether Claude can work in a window: on screen, minimized to the Dock, or in a hidden
    /// app all count (a minimized window isn't "visible" to AppKit, but it's still open).
    /// `ifUnknown` is the answer for a handle whose window isn't attached yet.
    private func isOpen(_ h: EditorHandle, ifUnknown: Bool) -> Bool {
        guard !h.accountAccessLocked else { return false }
        guard let w = h.window else { return h.hadWindow ? false : ifUnknown }
        return w.isVisible || w.isMiniaturized || NSApp.isHidden
    }

    func register(_ h: EditorHandle) {
        handles.removeAll { $0.handle == nil || $0.handle === h }
        handles.append(WeakHandle(handle: h))
        refreshAccountAccess(h)
        guard !h.accountAccessLocked else { return }
        active = h
    }

    var all: [EditorHandle] { handles.compactMap(\.handle).filter { isOpen($0, ifUnknown: true) } }

    var openAccountUIDs: Set<String> {
        Set(handles.compactMap(\.handle).compactMap(\.accountUID))
    }

    func refreshAccountAccess(_ h: EditorHandle) {
        let wasLocked = h.accountAccessLocked
        let allowed = AccountProjectOwnership.canDisplay(h.fileURL, forAccountUID: AccountStore.shared.identityUID)
        h.accountAccessLocked = !allowed
        guard !allowed else {
            if wasLocked { h.window?.makeKeyAndOrderFront(nil) }
            return
        }
        h.window?.orderOut(nil)
        if active === h { active = nil }
        if pinned === h { pinned = nil }
    }

    func refreshAllAccountAccess() {
        for handle in handles.compactMap(\.handle) { refreshAccountAccess(handle) }
    }

    /// Runs the normal window close path for every editor owned by this account. A cancelled
    /// Save/Close prompt leaves the remaining handles in place and blocks identity changes.
    @discardableResult
    func closeAccountOwnedEditors(for uid: String) -> AccountIdentityTransition {
        let targets = handles.compactMap(\.handle).filter { $0.accountUID == uid }
        var closeCancelled = false
        for handle in targets {
            guard let window = handle.window else {
                closeCancelled = true
                break
            }
            window.makeKeyAndOrderFront(nil)
            window.performClose(nil)
            let remainsOpen = handles.contains {
                $0.handle === handle && $0.handle?.window === window
            }
            if remainsOpen {
                closeCancelled = true
                break
            }
        }
        let remainingURLs = handles.compactMap(\.handle).compactMap {
            $0.accountUID == uid ? $0.fileURL : nil
        }
        return AccountIdentityTransition.state(
            forAccountUID: uid,
            openDocumentURLs: remainingURLs,
            closeCancelled: closeCancelled
        )
    }

    /// A window Claude opened with new_project. Claude keeps working there while it's open, even if
    /// another window (for example one macOS restored at launch) takes focus.
    weak var pinned: EditorHandle?

    func pin(_ h: EditorHandle) {
        pinned = h
        active = h
        h.window?.makeKeyAndOrderFront(nil)
    }

    /// The project Claude works on: the one it created, else the key window's, else the most recent.
    var current: EditorHandle? {
        if let p = pinned, isOpen(p, ifUnknown: false) { return p }
        if let a = active, isOpen(a, ifUnknown: true) { return a }
        return all.last
    }
}

/// Gives an editor its NSWindow.
struct WindowReader: NSViewRepresentable {
    let onWindow: (NSWindow) -> Void
    func makeNSView(context: Context) -> NSView { Reader(onWindow) }
    func updateNSView(_ nsView: NSView, context: Context) {}
    final class Reader: NSView {
        let onWindow: (NSWindow) -> Void
        init(_ f: @escaping (NSWindow) -> Void) { onWindow = f; super.init(frame: .zero) }
        required init?(coder: NSCoder) { nil }
        override func viewDidMoveToWindow() { if let w = window { onWindow(w) } }
    }
}

// MARK: - Connection to the connector

enum AssistantClient: CaseIterable {
    case claude
    case chatGPT
    case gemini
    case grok
    case copilot

    var name: String {
        switch self {
        case .claude: "Claude"
        case .chatGPT: "ChatGPT"
        case .gemini: "Gemini"
        case .grok: "Grok"
        case .copilot: "GitHub Copilot"
        }
    }

    /// The connector's --client value (Claude is its default channel). Matches LandscapeLogicsConnector's ConnectorClient.
    var clientArgument: String {
        switch self {
        case .claude: "claude"
        case .chatGPT: "chatgpt"
        case .gemini: "gemini"
        case .grok: "grok"
        case .copilot: "copilot"
        }
    }

    /// Ten ports per assistant from the base port, in the same order as the helper (LandscapeLogicsConnector/main.swift).
    var portOffset: Int {
        switch self {
        case .claude: 0
        case .chatGPT: 10
        case .gemini: 20
        case .grok: 30
        case .copilot: 40
        }
    }

    var defaultsKey: String? {
        switch self {
        case .claude: "claudeBridgeEnabled"
        case .gemini: "geminiBridgeEnabled"
        case .grok: "grokBridgeEnabled"
        case .copilot: "copilotBridgeEnabled"
        case .chatGPT: nil
        }
    }
}

/// A tool call that failed in Landscape Logics, kept for the Assistants menu.
struct AssistantFailure: Equatable {
    let tool: String
    let message: String
    let at: Date
}

@MainActor
@Observable
final class AssistantBridge {
    static let claude = AssistantBridge(.claude)
    static let chatGPT = AssistantBridge(.chatGPT)
    static let gemini = AssistantBridge(.gemini)
    static let grok = AssistantBridge(.grok)
    static let copilot = AssistantBridge(.copilot)
    /// Every assistant, in the order the menu and the setup sheet list them.
    static var all: [AssistantBridge] { [claude, chatGPT, gemini, grok, copilot] }
    static func bridge(for client: AssistantClient) -> AssistantBridge {
        switch client {
        case .claude: claude
        case .chatGPT: chatGPT
        case .gemini: gemini
        case .grok: grok
        case .copilot: copilot
        }
    }
    private static let basePort = {
        guard let port = Int(ProcessInfo.processInfo.environment["LANDSCAPELOGICS_NATIVE_PORT"] ?? ""),
              (1...65486).contains(port) else { return 7521 }
        return port
    }()

    enum Status { case off, connecting, connected }

    private let client: AssistantClient
    private(set) var enabled: Bool
    /// Ports with a connected connector.
    private(set) var connectedPorts: Set<Int> = []
    private(set) var lastTool: String?
    private(set) var lastToolAt: Date?
    /// The tool running now, and since when.
    private(set) var busyTool: String?
    private(set) var busySince: Date?
    /// The last tool that failed, with Landscape Logics' reason.
    private(set) var lastFailure: AssistantFailure?
    /// When Landscape Logics started looking for the connector without finding it.
    private(set) var searchingSince: Date?
    /// Set when a working connection dropped, until it comes back.
    private(set) var droppedAt: Date?

    var status: Status { !enabled ? .off : connectedPorts.isEmpty ? .connecting : .connected }
    var displayName: String { client.name }
    var kind: AssistantClient { client }

    /// Looks for the connector again right away (the menu's Retry Now).
    func retryNow() {
        guard enabled else { return }
        connect()
    }
    var sharedProjectName: String? { enabled ? sharedEditor?.project().name : nil }

    private var sharedEditor: EditorHandle?
    @ObservationIgnored private var tasks: [Int: URLSessionWebSocketTask] = [:]
    @ObservationIgnored private var callsInFlight: [UUID: Task<Void, Never>] = [:]
    /// Own session: the shared one allows only a few connections per host, which made links to
    /// later ports wait behind failing attempts on empty ones.
    @ObservationIgnored private let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.httpMaximumConnectionsPerHost = 32
        c.timeoutIntervalForRequest = 4
        c.waitsForConnectivity = false
        return URLSession(configuration: c)
    }()
    @ObservationIgnored private var generation = 0

    private init(_ client: AssistantClient) {
        self.client = client
        enabled = client.defaultsKey.map { UserDefaults.standard.bool(forKey: $0) } ?? false
        if client == .chatGPT {
            NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { [weak self] note in
                let window = note.object as? NSWindow
                MainActor.assumeIsolated {
                    guard let self, let window, self.sharedEditor?.window === window else { return }
                    self.stopSharing()
                }
            }
        }
    }

    /// Called at launch: reconnects if the user turned the connection on before.
    func start() { if enabled { connect() } }

    func setClaudeEnabled(_ on: Bool) {
        setPersistentEnabled(on)
    }

    func setPersistentEnabled(_ on: Bool) {
        guard let key = client.defaultsKey else { return }
        enabled = on
        UserDefaults.standard.set(on, forKey: key)
        if on { connect() } else { disconnect() }
    }

    func isSharing(_ editor: EditorHandle) -> Bool { sharedEditor === editor }

    func share(_ editor: EditorHandle) {
        guard client == .chatGPT, editor.window != nil, !isSharing(editor) else { return }
        sharedEditor = editor
        enabled = true
        lastTool = nil
        connect()
    }

    func stopSharing() {
        guard client == .chatGPT else { return }
        enabled = false
        sharedEditor = nil
        lastTool = nil
        disconnect()
    }

    private func disconnect() {
        generation += 1
        for t in tasks.values { t.cancel(with: .goingAway, reason: nil) }
        tasks = [:]
        for task in callsInFlight.values { task.cancel() }
        callsInFlight = [:]
        connectedPorts = []
        busyTool = nil
        busySince = nil
        searchingSince = nil
        droppedAt = nil
    }

    private func connect() {
        disconnect()
        searchingSince = .now
        let gen = generation
        let first = Self.basePort + client.portOffset
        for port in first..<(first + 10) { link(port, gen) }
    }

    /// Keeps one port linked: connects, serves calls until the connector goes away, then retries.
    private func link(_ port: Int, _ gen: Int) {
        guard gen == generation, enabled else { return }
        let t = session.webSocketTask(with: URL(string: "ws://127.0.0.1:\(port)")!)
        t.maximumMessageSize = 64 * 1024 * 1024
        tasks[port] = t
        t.resume()
        Task {
            do {
                let hello: [String: Any] = ["type": "hello", "app": "landscapelogics-native"]
                try await t.send(.string(String(decoding: try JSONSerialization.data(withJSONObject: hello), as: UTF8.self)))
                guard gen == generation else { return }
                connectedPorts.insert(port)
                searchingSince = nil
                droppedAt = nil
                while gen == generation {
                    let msg = try await t.receive()
                    if case .string(let s) = msg { handle(s, on: t, generation: gen) }
                }
            } catch {
                t.cancel()
                guard gen == generation else { return }
                if connectedPorts.remove(port) != nil, connectedPorts.isEmpty {
                    // A working connection dropped: the chat ended, the assistant quit, or the helper crashed.
                    droppedAt = .now
                    searchingSince = .now
                    busyTool = nil
                    busySince = nil
                }
                try? await Task.sleep(for: .seconds(2.5))
                link(port, gen)
            }
        }
    }

    private func handle(_ text: String, on t: URLSessionWebSocketTask, generation gen: Int) {
        guard enabled, gen == generation,
              let msg = try? JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)), msg["type"]?.stringValue == "call",
              let id = msg["id"]?.stringValue, let tool = msg["tool"]?.stringValue else { return }
        lastTool = tool
        lastToolAt = .now
        busyTool = tool
        busySince = .now
        let request = UUID()
        callsInFlight[request] = Task {
            defer {
                callsInFlight.removeValue(forKey: request)
                if callsInFlight.isEmpty {
                    busyTool = nil
                    busySince = nil
                }
                lastToolAt = .now
            }
            var reply: [String: Any] = ["type": "result", "id": id]
            do {
                try Task.checkCancellation()
                let r = try await AgentHost.run(tool, args: msg["args"] ?? .object([:]), client: client, sharedEditor: sharedEditor) { editor in
                    if gen == self.generation { self.sharedEditor = editor }
                }
                var result: [String: Any] = ["text": r.text]
                if let img = r.image { result["image"] = ["data": img.base64EncodedString(), "mimeType": r.imageMime] }
                reply["ok"] = true
                reply["result"] = result
            } catch {
                reply["ok"] = false
                reply["error"] = error.localizedDescription
                if !(error is CancellationError) {
                    lastFailure = AssistantFailure(tool: tool, message: error.localizedDescription, at: .now)
                }
            }
            if enabled, gen == generation, let data = try? JSONSerialization.data(withJSONObject: reply) {
                try? await t.send(.string(String(decoding: data, as: UTF8.self)))
            }
        }
    }
}

// MARK: - Claude Desktop setup

@MainActor
enum ClaudeDesktopSetup {
    static var helperURL: URL { Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/landscapelogics-mcp") }
    static var configURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Claude/claude_desktop_config.json")
    }

    enum InstallState: Equatable {
        case noClaudeDesktop
        case notAdded
        case added
        /// The config points at another copy of Landscape Logics (for example one still in Downloads).
        case otherCopy(String)
    }

    private static var cached: (state: InstallState, at: Date)?

    /// Whether Claude Desktop's config starts this copy's connector. Re-read at most every few seconds.
    static var installState: InstallState {
        if let c = cached, Date.now.timeIntervalSince(c.at) < 5 { return c.state }
        let state = readInstallState()
        cached = (state, .now)
        return state
    }

    private static func readInstallState() -> InstallState {
        guard let data = try? Data(contentsOf: configURL) else {
            let appInstalled = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.anthropic.claudefordesktop") != nil
            return appInstalled ? .notAdded : .noClaudeDesktop
        }
        guard let config = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let servers = config["mcpServers"] as? [String: Any],
              let entry = servers[connectorName] as? [String: Any],
              let command = entry["command"] as? String else { return .notAdded }
        return command == helperURL.path ? .added : .otherCopy(command)
    }

    /// The connector's entry under mcpServers. Builds from before the Landscape Logics rename used legacyConnectorName;
    /// installing removes that entry so Claude doesn't show two copies.
    static let connectorName = "landscapelogics-mac"
    static let legacyConnectorName = "groundwork-native"

    /// Adds the connector to Claude Desktop's config after asking. Keeps a backup of the old config.
    static func install() {
        let alert = NSAlert()
        alert.messageText = "Add Landscape Logics for Mac to Claude Desktop?"
        alert.informativeText = "This adds a \"landscapelogics-mac\" connector to Claude Desktop's configuration (a backup of the current file is kept). Restart Claude Desktop afterwards."
        alert.addButton(withTitle: "Add Connector")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        do {
            var config: [String: Any] = [:]
            if let data = try? Data(contentsOf: configURL) {
                config = (try JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
                try data.write(to: configURL.appendingPathExtension("bak-landscapelogics"))
            } else {
                try FileManager.default.createDirectory(at: configURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            }
            var servers = config["mcpServers"] as? [String: Any] ?? [:]
            servers.removeValue(forKey: legacyConnectorName)
            servers[connectorName] = ["command": helperURL.path, "args": [String]()]
            config["mcpServers"] = servers
            let out = try JSONSerialization.data(withJSONObject: config, options: [.prettyPrinted, .withoutEscapingSlashes])
            try out.write(to: configURL, options: .atomic)
            cached = nil
            AssistantBridge.claude.setClaudeEnabled(true)
            let done = NSAlert()
            done.messageText = "Connector added"
            done.informativeText = "Quit and reopen Claude Desktop, then start a chat. Claude connection is turned on in Landscape Logics, and the Assistants menu shows when Claude is connected."
            done.runModal()
        } catch {
            NSAlert(error: error).runModal()
        }
    }
}

// MARK: - Antigravity (Gemini) setup

@MainActor
enum AntigravitySetup {
    static var helperURL: URL { Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/landscapelogics-mcp") }
    static var configURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".gemini/config/mcp_config.json")
    }

    /// Adds the Landscape Logics for Mac connector to Antigravity's global MCP config.
    static func install() {
        let alert = NSAlert()
        alert.messageText = "Add Landscape Logics for Mac to Antigravity (Gemini)?"
        alert.informativeText = "This adds a \"landscapelogics-mac\" MCP server to ~/.gemini/config/mcp_config.json (a backup of the current file is kept) and enables the Gemini connection."
        alert.addButton(withTitle: "Add Connector")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        do {
            var config: [String: Any] = [:]
            if let data = try? Data(contentsOf: configURL), !data.isEmpty {
                config = (try JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
                try data.write(to: configURL.appendingPathExtension("bak-landscapelogics"))
            } else {
                try FileManager.default.createDirectory(at: configURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            }
            var servers = config["mcpServers"] as? [String: Any] ?? [:]
            servers.removeValue(forKey: ClaudeDesktopSetup.legacyConnectorName)
            servers[ClaudeDesktopSetup.connectorName] = ["command": helperURL.path, "args": ["--client", "gemini"]]
            config["mcpServers"] = servers
            let out = try JSONSerialization.data(withJSONObject: config, options: [.prettyPrinted, .withoutEscapingSlashes])
            try out.write(to: configURL, options: .atomic)
            AssistantBridge.gemini.setPersistentEnabled(true)
            let done = NSAlert()
            done.messageText = "Connector added to Antigravity"
            done.informativeText = "Gemini (Antigravity) is now connected in Landscape Logics. Refresh MCP servers or start a new chat in Antigravity to use Landscape Logics tools with Gemini 4 Neon."
            done.runModal()
        } catch {
            NSAlert(error: error).runModal()
        }
    }
}

// MARK: - Plain-language status

/// What the Assistants menu says about one connection: a title, a short detail, and what to do.
struct AssistantStatusSummary {
    enum Tone { case off, searching, ok, busy, problem }
    let tone: Tone
    let title: String
    let detail: String?
    let fix: String?
}

extension AssistantBridge {
    /// How long Landscape Logics looks before it says "not found" instead of "looking".
    static let notFoundAfter: TimeInterval = 10
    /// How long a failed action stays in the menu.
    static let failureVisibleFor: TimeInterval = 90

    static func toolLabel(_ tool: String) -> String {
        switch tool {
        case "get_design": "reading the design"
        case "search_catalog": "searching the catalog"
        case "new_project": "starting a project"
        case "set_site": "setting up the lot"
        case "load_lot_from_address": "loading the lot"
        case "add_object": "adding an element"
        case "add_opening": "adding a door or window"
        case "place_plants": "placing plants"
        case "place_items": "placing objects"
        case "update_object": "editing"
        case "delete_objects": "deleting"
        case "set_terrain": "shaping terrain"
        case "set_environment": "changing lighting"
        case "render_3d": "rendering 3D"
        case "render_plan": "checking the plan"
        case "compare_view": "comparing with a photo"
        case "ground_point": "measuring a photo"
        case "get_quantities": "reading quantities"
        case "save_project": "saving"
        case "export_ar": "exporting"
        case "undo": "undoing"
        default: tool.replacingOccurrences(of: "_", with: " ")
        }
    }

    private var setupFix: String {
        switch kind {
        case .claude:
            switch ClaudeDesktopSetup.installState {
            case .noClaudeDesktop:
                return "Install Claude Desktop, or add the connector to Claude Code, then open a chat."
            case .notAdded:
                return "Claude Desktop doesn't have the Landscape Logics connector yet. In Set Up AI Assistants…, choose Add to Claude Desktop, then reopen Claude."
            case .otherCopy:
                return "Claude Desktop starts another copy of Landscape Logics. In Set Up AI Assistants…, choose Add to Claude Desktop to point it here, then reopen Claude."
            case .added:
                return "Open Claude Desktop and start a chat; Claude starts the connector and Landscape Logics finds it."
            }
        case .chatGPT:
            return "Start Codex or the tunnel with the Landscape Logics connector (see Set Up AI Assistants…)."
        case .gemini:
            return "Open Antigravity or Gemini CLI with the Landscape Logics connector added (see Set Up AI Assistants…)."
        case .grok:
            return "Start Grok Build with the Landscape Logics connector added (see Set Up AI Assistants…)."
        case .copilot:
            return "Open GitHub Copilot in VS Code or the Copilot CLI with the Landscape Logics connector added (see Set Up AI Assistants…)."
        }
    }

    func summary(now: Date = .now) -> AssistantStatusSummary {
        let name = displayName
        switch status {
        case .off:
            return AssistantStatusSummary(tone: .off, title: "\(name) is off", detail: nil, fix: nil)
        case .connected:
            if let tool = busyTool {
                let secs = Int(now.timeIntervalSince(busySince ?? now))
                return AssistantStatusSummary(
                    tone: .busy, title: "\(name) is \(Self.toolLabel(tool))…",
                    detail: secs >= 3 ? "Working for \(secs) s" : nil,
                    fix: secs >= 45 ? "Large renders and address lookups can take a minute or two." : nil)
            }
            if let f = lastFailure, now.timeIntervalSince(f.at) < Self.failureVisibleFor {
                return AssistantStatusSummary(
                    tone: .problem, title: "\(name)'s last action failed",
                    detail: "\(Self.toolLabel(f.tool).capitalizedFirst): \(f.message)",
                    fix: "\(name) was told why and can try again.")
            }
            let last = lastTool.map { tool in
                "Last: \(Self.toolLabel(tool)), \(Self.ago(now.timeIntervalSince(lastToolAt ?? now)))"
            }
            return AssistantStatusSummary(tone: .ok, title: "\(name) connected", detail: last ?? "Ask \(name) to design something.", fix: nil)
        case .connecting:
            if droppedAt != nil {
                return AssistantStatusSummary(
                    tone: .problem, title: "\(name) disconnected",
                    detail: "The chat may have ended or \(name) quit. Landscape Logics reconnects when it's back.",
                    fix: setupFix)
            }
            let waited = now.timeIntervalSince(searchingSince ?? now)
            if waited < Self.notFoundAfter {
                return AssistantStatusSummary(tone: .searching, title: "Looking for \(name)…", detail: nil, fix: nil)
            }
            return AssistantStatusSummary(
                tone: .problem, title: "\(name) not found",
                detail: "No \(name) connector is running on this Mac. Landscape Logics keeps checking.",
                fix: setupFix)
        }
    }

    static func ago(_ seconds: TimeInterval) -> String {
        let s = Int(seconds)
        if s < 5 { return "just now" }
        if s < 60 { return "\(s) s ago" }
        if s < 3600 { return "\(s / 60) min ago" }
        return "\(s / 3600) h ago"
    }
}

private extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
