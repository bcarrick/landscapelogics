import AppKit
import SwiftUI

/// The toolbar's Assistants menu: the status of each assistant that is on, and one "Set Up AI Assistants…" item.
/// Connecting, sharing and the per-assistant steps live in AssistantSetupSheet.
struct AssistantsButton: View {
    let openSetup: () -> Void

    var body: some View {
        Menu {
            ForEach(AssistantClient.allCases.filter { AssistantBridge.bridge(for: $0).enabled }, id: \.self) { client in
                let bridge = AssistantBridge.bridge(for: client)
                Section(client.name) {
                    status(bridge)
                    if bridge.summary().tone == .problem || bridge.status == .connecting {
                        Button("Retry Now", systemImage: "arrow.clockwise") { bridge.retryNow() }
                    }
                }
            }
            Section {
                Button("Set Up AI Assistants…", systemImage: "gearshape", action: openSetup)
            }
        } label: {
            // Ticks so "working for 12 s" and "not found" stay current while the toolbar is visible.
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                let lead = leading(ctx.date)
                Label("Assistants", systemImage: symbol(lead?.tone))
                    .foregroundStyle(color(lead?.tone))
                    .accessibilityValue(lead?.title ?? "Off")
                    .help(lead.map { [$0.title, $0.detail, $0.fix].compactMap { $0 }.joined(separator: " ") } ?? "Design with Claude, ChatGPT, Gemini, Grok or GitHub Copilot")
            }
        }
        .accessibilityLabel("Assistants")
    }

    /// One disabled menu row with the status, and the detail and fix under it.
    @ViewBuilder private func status(_ bridge: AssistantBridge) -> some View {
        let s = bridge.summary()
        Text(s.title)
        if let detail = s.detail { Text(detail) }
        if let fix = s.fix { Text(fix) }
    }

    /// The assistant that most needs attention: working, then failing, then connected.
    private func leading(_ now: Date) -> AssistantStatusSummary? {
        AssistantBridge.all
            .filter(\.enabled)
            .map { $0.summary(now: now) }
            .max { $0.tone.rank < $1.tone.rank }
    }

    private func symbol(_ tone: AssistantStatusSummary.Tone?) -> String {
        switch tone {
        case .busy, .ok: "bubble.left.and.bubble.right.fill"
        case .problem: "exclamationmark.bubble"
        default: "bubble.left.and.bubble.right"
        }
    }

    private func color(_ tone: AssistantStatusSummary.Tone?) -> Color {
        switch tone {
        case .busy: .blue
        case .ok: LandscapeLogicsStyle.accent
        case .problem: .orange
        default: .primary
        }
    }
}

extension AssistantStatusSummary.Tone {
    /// Which status the toolbar shows first: working, then failing, then connected.
    var rank: Int {
        switch self {
        case .busy: 4
        case .problem: 3
        case .ok: 2
        case .searching: 1
        case .off: 0
        }
    }
}

// MARK: - Setup guide

/// The steps and copy-paste config for one app of an assistant. Same content as the web app's
/// packages/studio/src/agent/assistantSetup.ts, which lists the official guide each step comes from.
struct AssistantSetupApp: Identifiable {
    struct Step {
        let text: String
        var code: String?
        var copyLabel: String?
    }

    let id: String
    let label: String
    var note: String?
    /// "Add to Claude Desktop" / "Add to Antigravity": writes the config for the user.
    var oneClick: (@MainActor () -> Void)?
    let steps: [Step]
    let docsLabel: String
    let docsURL: String
}

@MainActor
enum AssistantSetupGuide {
    static var helperPath: String { ClaudeDesktopSetup.helperURL.path }
    static var serverName: String { ClaudeDesktopSetup.connectorName }

    static func args(_ client: AssistantClient) -> [String] {
        client == .claude ? [] : ["--client", client.clientArgument]
    }

    /// A shell word, in double quotes when it has spaces (the helper sits inside "Landscape Logics.app").
    static func shellWord(_ v: String) -> String {
        guard v.contains(where: { $0 == " " || $0 == "\"" || $0 == "'" }) else { return v }
        return "\"" + v.replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    static func commandLine(_ client: AssistantClient) -> String {
        ([helperPath] + args(client)).map(shellWord).joined(separator: " ")
    }

    static func json(_ client: AssistantClient) -> String {
        let entry: [String: Any] = ["command": helperPath, "args": args(client)]
        let config: [String: Any] = ["mcpServers": [serverName: entry]]
        guard let data = try? JSONSerialization.data(withJSONObject: config, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    static func toml(_ client: AssistantClient) -> String {
        let quoted = args(client).map { "\"\($0)\"" }.joined(separator: ", ")
        return "[mcp_servers.\(serverName)]\ncommand = \"\(helperPath)\"\nargs = [\(quoted)]"
    }

    static func add(_ tool: String, _ client: AssistantClient) -> String {
        "\(tool) mcp add \(serverName) -- \(commandLine(client))"
    }

    static var tunnelCommand: String {
        let mcp = commandLine(.chatGPT).replacingOccurrences(of: "'", with: "'\\''")
        return [
            "read -rs -p \"Tunnel runtime key: \" CONTROL_PLANE_API_KEY && export CONTROL_PLANE_API_KEY && echo",
            "read -r -p \"Tunnel ID: \" TUNNEL_ID",
            "tunnel-client init --sample sample_mcp_stdio_local --profile landscapelogics --tunnel-id \"$TUNNEL_ID\" --mcp-command '\(mcp)'",
            "tunnel-client doctor --profile landscapelogics --explain",
            "tunnel-client run --profile landscapelogics",
        ].joined(separator: "\n")
    }

    static func apps(_ client: AssistantClient) -> [AssistantSetupApp] {
        typealias Step = AssistantSetupApp.Step
        switch client {
        case .claude:
            return [
                AssistantSetupApp(
                    id: "claude-desktop", label: "Claude Desktop",
                    note: "Add to Claude Desktop writes the config for you and keeps a backup. Then quit and reopen Claude.",
                    oneClick: { ClaudeDesktopSetup.install() },
                    steps: [
                        Step(text: "Or by hand: in Claude Desktop, open Settings from the Claude menu, choose Developer, then Edit Config."),
                        Step(text: "Add this to the file. If it already lists servers under \"mcpServers\", add just the Landscape Logics entry. Save the file.", code: json(client), copyLabel: "Copy Config"),
                        Step(text: "Quit Claude Desktop completely and open it again."),
                    ],
                    docsLabel: "Claude Desktop guide", docsURL: "https://modelcontextprotocol.io/docs/develop/connect-local-servers"),
                AssistantSetupApp(
                    id: "claude-code", label: "Claude Code",
                    steps: [Step(text: "Run this once in Terminal, then start a new Claude Code session.", code: add("claude", client), copyLabel: "Copy Command")],
                    docsLabel: "Claude Code guide", docsURL: "https://code.claude.com/docs/en/mcp"),
            ]
        case .chatGPT:
            return [
                AssistantSetupApp(
                    id: "codex", label: "Codex",
                    note: "The ChatGPT desktop app, the Codex CLI and the Codex IDE extension share this setup.",
                    steps: [
                        Step(text: "Run this once in Terminal.", code: add("codex", client), copyLabel: "Copy Command"),
                        Step(text: "Or add this to ~/.codex/config.toml.", code: toml(client), copyLabel: "Copy Config"),
                        Step(text: "Start a new chat. Share This Project here lets it work on the open project."),
                    ],
                    docsLabel: "Codex guide", docsURL: "https://developers.openai.com/codex/mcp"),
                AssistantSetupApp(
                    id: "chatgpt-web", label: "ChatGPT on the web",
                    note: "ChatGPT on the web reaches only servers on the internet, so this goes through OpenAI’s Secure MCP Tunnel. Custom servers need a plan that allows them.",
                    steps: [
                        Step(text: "In OpenAI Platform’s tunnel settings, create a tunnel, note its ID and a runtime key, and download tunnel-client."),
                        Step(text: "Run this in Terminal. It asks for the key and the tunnel ID, then keeps the tunnel open.", code: tunnelCommand, copyLabel: "Copy Tunnel Command"),
                        Step(text: "In ChatGPT, open Plugins, press +, choose Add custom MCP server, pick Tunnel under Connection, choose your tunnel, and confirm."),
                    ],
                    docsLabel: "Secure MCP Tunnel guide", docsURL: "https://developers.openai.com/api/docs/guides/secure-mcp-tunnels"),
            ]
        case .gemini:
            return [
                AssistantSetupApp(
                    id: "antigravity", label: "Antigravity",
                    note: "Add to Antigravity writes ~/.gemini/config/mcp_config.json for you and keeps a backup.",
                    oneClick: { AntigravitySetup.install() },
                    steps: [
                        Step(text: "Or by hand: in Antigravity, open the … menu at the top of the agent panel, choose MCP Servers, then Manage MCP Servers, then View raw config."),
                        Step(text: "Add this to mcp_config.json. If it already lists servers under \"mcpServers\", add just the Landscape Logics entry. Save the file.", code: json(client), copyLabel: "Copy Config"),
                    ],
                    docsLabel: "Antigravity guide", docsURL: "https://antigravity.google/docs/mcp/"),
                AssistantSetupApp(
                    id: "gemini-cli", label: "Gemini CLI",
                    steps: [
                        Step(text: "Add this to ~/.gemini/settings.json. If it already has \"mcpServers\", add just the Landscape Logics entry.", code: json(client), copyLabel: "Copy Config"),
                        Step(text: "Start Gemini CLI again. /mcp lists Landscape Logics when it is running."),
                    ],
                    docsLabel: "Gemini CLI guide", docsURL: "https://geminicli.com/docs/tools/mcp-server/"),
            ]
        case .grok:
            return [
                AssistantSetupApp(
                    id: "grok-build", label: "Grok Build",
                    note: "xAI’s terminal agent, in beta for SuperGrok and X Premium+ subscribers. Grok Bot runs on xAI’s computers, so it can’t reach Landscape Logics on your Mac.",
                    steps: [
                        Step(text: "Run this once in Terminal, then start a new Grok Build session.", code: add("grok", client), copyLabel: "Copy Command"),
                        Step(text: "Or add this to ~/.grok/config.toml.", code: toml(client), copyLabel: "Copy Config"),
                    ],
                    docsLabel: "Grok Build MCP guide",
                    docsURL: "https://github.com/xai-org/grok-build/blob/main/crates/codegen/xai-grok-pager/docs/user-guide/07-mcp-servers.md"),
            ]
        case .copilot:
            return [
                AssistantSetupApp(
                    id: "copilot-vscode", label: "VS Code",
                    note: "VS Code’s Copilot reads its user MCP file from here.",
                    steps: [
                        Step(text: "Add this to ~/.copilot/mcp-config.json. If it already has \"mcpServers\", add just the Landscape Logics entry.", code: json(client), copyLabel: "Copy Config"),
                        Step(text: "In VS Code, use Copilot Chat in Agent mode to work with Landscape Logics."),
                    ],
                    docsLabel: "VS Code MCP guide", docsURL: "https://code.visualstudio.com/docs/agents/reference/mcp-configuration"),
                AssistantSetupApp(
                    id: "copilot-cli", label: "Copilot CLI",
                    steps: [Step(text: "Run this once in Terminal, then start a new Copilot CLI session.", code: add("copilot", client), copyLabel: "Copy Command")],
                    docsLabel: "Copilot CLI guide",
                    docsURL: "https://docs.github.com/en/copilot/how-tos/copilot-cli/customize-copilot/add-mcp-servers"),
            ]
        }
    }
}

// MARK: - Setup sheet

/// One sheet for every assistant: pick it, follow its steps or copy its config, turn it on, and see its status.
struct AssistantSetupSheet: View {
    let editor: EditorHandle
    let projectName: String
    @Environment(\.dismiss) private var dismiss
    @AppStorage("assistantSetupLast") private var lastClient = "claude"
    @State private var client: AssistantClient = .claude
    @State private var appIDs: [String: String] = [:]
    @State private var copied: String?

    private var bridge: AssistantBridge { AssistantBridge.bridge(for: client) }
    private var apps: [AssistantSetupApp] { AssistantSetupGuide.apps(client) }
    private var app: AssistantSetupApp { apps.first { $0.id == appIDs[client.clientArgument] } ?? apps[0] }

    var body: some View {
        VStack(spacing: 0) {
            WorkflowSheetHeader(
                title: "Set Up AI Assistants",
                subtitle: "Add the Landscape Logics connector to your assistant once. Its changes show up live and can be undone.",
                systemImage: "bubble.left.and.bubble.right"
            )
            .padding(22)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Picker("Assistant", selection: $client) {
                        ForEach(AssistantClient.allCases, id: \.self) { c in
                            Text(c.name).tag(c)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()

                    statusRow

                    if apps.count > 1 {
                        Picker("App", selection: appSelection) {
                            ForEach(apps) { a in Text(a.label).tag(a.id) }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                    }
                    appSteps(app)
                    if client != .chatGPT {
                        Text("Copying a config turns \(client.name) on here, so Landscape Logics connects as soon as \(client.name) starts the connector.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(22)
            }
            Divider()
            HStack(spacing: 10) {
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 14)
            .background(.bar)
        }
        .frame(width: 620, height: 660)
        .onAppear { client = AssistantClient.allCases.first { $0.clientArgument == lastClient } ?? .claude }
        .onChange(of: client) { _, c in lastClient = c.clientArgument }
    }

    private var appSelection: Binding<String> {
        Binding(get: { app.id }, set: { appIDs[client.clientArgument] = $0 })
    }

    private var statusRow: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let s = bridge.summary(now: ctx.date)
            let sharingOff = client == .chatGPT && !bridge.enabled
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(sharingOff ? "Share This Project lets ChatGPT read and edit \(projectName)." : s.title)
                        .font(.headline)
                        .foregroundStyle(s.tone == .problem ? Color.orange : s.tone == .ok ? LandscapeLogicsStyle.accent : Color.primary)
                    if !sharingOff, let detail = s.detail {
                        Text(detail).font(.callout).foregroundStyle(.secondary)
                    }
                    if !sharingOff, let fix = s.fix {
                        Text(fix).font(.callout).foregroundStyle(.secondary)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer()
                toggle
            }
            .padding(13)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
            .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.primary.opacity(0.12)) }
        }
    }

    @ViewBuilder private var toggle: some View {
        if client == .chatGPT {
            if bridge.isSharing(editor) {
                Button("Stop Sharing", role: .destructive) { bridge.stopSharing() }
            } else {
                Button("Share This Project") { bridge.share(editor) }
                    .buttonStyle(.borderedProminent)
            }
        } else if bridge.enabled {
            Button("Turn Off") { bridge.setPersistentEnabled(false) }
        } else {
            Button("Turn On") { bridge.setPersistentEnabled(true) }
                .buttonStyle(.borderedProminent)
        }
    }

    private func appSteps(_ app: AssistantSetupApp) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(app.label).font(.headline).accessibilityAddTraits(.isHeader)
            if let note = app.note {
                Text(note).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if let oneClick = app.oneClick {
                Button("Add to \(app.label)") { oneClick() }
                    .buttonStyle(.borderedProminent)
            }
            ForEach(Array(app.steps.enumerated()), id: \.offset) { i, step in
                stepView(app, index: i, step: step)
            }
            if let url = URL(string: app.docsURL) {
                Link(app.docsLabel, destination: url).font(.callout)
            }
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.primary.opacity(0.12)) }
    }

    private func stepView(_ app: AssistantSetupApp, index i: Int, step: AssistantSetupApp.Step) -> some View {
        let key = "\(app.id)-\(i)"
        return VStack(alignment: .leading, spacing: 6) {
            Text("\(i + 1). \(step.text)").font(.callout).fixedSize(horizontal: false, vertical: true)
            if let code = step.code {
                Text(code)
                    .font(.system(size: 11, design: .monospaced))
                    .textSelection(.enabled)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                Button(copied == key ? "Copied" : (step.copyLabel ?? "Copy")) { copy(code, key: key) }
            }
        }
    }

    private func copy(_ value: String, key: String) {
        NSPasteboard.general.clearContents()
        guard NSPasteboard.general.setString(value, forType: .string) else { return }
        copied = key
        // Copying a config is the setup itself, so turn the assistant on. ChatGPT stays a deliberate Share This Project.
        if client != .chatGPT, !bridge.enabled { bridge.setPersistentEnabled(true) }
    }
}
