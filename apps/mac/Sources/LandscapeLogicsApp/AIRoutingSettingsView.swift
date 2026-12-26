// Settings → AI Routing: run each AI feature on Gemini or on your own OpenAI-compatible endpoint (LiteLLM on a Mac
// Studio, say), the same screen as the web and Windows apps. The routing choice is saved to the account in Firestore
// (CloudAIRoutingPreferences) and read by every AI Cloud Function, so it applies on every app and on Field. The
// endpoint's key is sent to the server once (AILocalEndpoint.save) and never stored on this Mac.

import LandscapeLogicsCore
import Observation
import SwiftUI

@MainActor
@Observable
final class AIRoutingSettingsModel {
    private(set) var preferences: AIRoutingPreferences?
    private(set) var endpoint: AILocalEndpointStatus?
    private(set) var test: AIRoutingTestResult?
    private(set) var discoveredModels: [String] = []
    private(set) var busy: String?
    private(set) var saveText = ""
    var error: String?
    var address = ""
    var apiKey = ""
    @ObservationIgnored private var loadedUID: String?
    @ObservationIgnored private var saveSeq = 0

    private var account: AccountStore { AccountStore.shared }

    func load() async {
        guard let uid = account.uid else {
            preferences = nil
            endpoint = nil
            loadedUID = nil
            return
        }
        guard loadedUID != uid else { return }
        loadedUID = uid
        error = nil
        do {
            let session = try await account.validSession()
            preferences = try await CloudAIRoutingPreferences.read(uid: uid, idToken: session.idToken, http: account.http)
        } catch {
            self.error = error.localizedDescription
        }
        do {
            let session = try await account.validSession()
            let status = try await AILocalEndpoint.status(
                idToken: session.idToken, appCheckToken: await AppCheck.limitedUseToken(http: account.http), http: account.http)
            endpoint = status
            address = status.baseUrl ?? ""
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// Shows the change at once and saves it to the account.
    func update(_ next: AIRoutingPreferences) {
        guard let uid = account.uid else { return }
        preferences = next
        saveText = "Saving…"
        saveSeq += 1
        let seq = saveSeq
        Task {
            do {
                let session = try await account.validSession()
                let saved = try await CloudAIRoutingPreferences.write(next, uid: uid, idToken: session.idToken, http: account.http)
                guard seq == saveSeq else { return }
                preferences = saved
                saveText = "Saved to your account"
            } catch {
                guard seq == saveSeq else { return }
                saveText = "Not saved"
                self.error = error.localizedDescription
            }
        }
    }

    private func serverJob(_ what: String, _ job: (String, String?, CloudHTTP) async throws -> Void) async {
        guard busy == nil else { return }
        busy = what
        error = nil
        defer { busy = nil }
        do {
            let session = try await account.validSession()
            try await job(session.idToken, await AppCheck.limitedUseToken(http: account.http), account.http)
        } catch {
            self.error = error.localizedDescription
        }
    }

    func saveEndpoint() async {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        await serverJob("save") { token, appCheck, http in
            let status = try await AILocalEndpoint.save(baseUrl: address, apiKey: key.isEmpty ? nil : key, idToken: token, appCheckToken: appCheck, http: http)
            endpoint = status
            address = status.baseUrl ?? address
            apiKey = ""
        }
    }

    func removeKey() async {
        guard let base = endpoint?.baseUrl else { return }
        await serverJob("save") { token, appCheck, http in
            endpoint = try await AILocalEndpoint.save(baseUrl: base, apiKey: "", idToken: token, appCheckToken: appCheck, http: http)
        }
    }

    func clearEndpoint() async {
        await serverJob("clear") { token, appCheck, http in
            endpoint = try await AILocalEndpoint.clear(idToken: token, appCheckToken: appCheck, http: http)
            address = ""
            apiKey = ""
            test = nil
            discoveredModels = []
        }
    }

    func runTest() async {
        await serverJob("test") { token, appCheck, http in
            let result = try await AILocalEndpoint.test(idToken: token, appCheckToken: appCheck, http: http)
            test = result
            if !result.models.isEmpty { discoveredModels = result.models }
        }
    }

    var addressProblem: String? {
        address.trimmingCharacters(in: .whitespaces).isEmpty ? nil : AILocalEndpoint.addressProblem(address)
    }

    var canSaveEndpoint: Bool {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        return busy == nil && !trimmed.isEmpty && addressProblem == nil && (trimmed != (endpoint?.baseUrl ?? "") || !apiKey.isEmpty)
    }
}

/// One local model field: type any name, or pick from the endpoint's list (or the presets).
private struct LocalModelField: View {
    let value: String
    let choices: [String]
    let commit: (String) -> Void
    @State private var text = ""

    var body: some View {
        HStack(spacing: 4) {
            TextField("Model", text: $text)
                .textFieldStyle(.roundedBorder)
                .onSubmit(save)
                .onAppear { text = value }
                .onChange(of: value) { _, new in text = new }
            Menu {
                ForEach(choices, id: \.self) { m in
                    Button(m) {
                        text = m
                        save()
                    }
                }
            } label: {
                Image(systemName: "chevron.down")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Choose a model your endpoint serves")
        }
        .frame(width: 180)
    }

    private func save() {
        let v = text.trimmingCharacters(in: .whitespaces)
        guard v != value else { return }
        guard CloudAIRoutingPreferences.isValidLocalModel(v) else {
            text = value
            return
        }
        commit(v)
    }
}

struct AIRoutingSettings: View {
    @State private var model = AIRoutingSettingsModel()
    @State private var account = AccountStore.shared

    var body: some View {
        Section {
            if account.isSignedIn {
                endpointRows
                if let prefs = model.preferences {
                    globalRows(prefs)
                    ForEach(AIFeature.allCases) { featureRow($0, prefs) }
                }
                if let error = model.error {
                    Text(error).font(.caption).foregroundStyle(.red)
                }
            } else {
                Text("Sign in to your Landscape Logics account to choose where each AI feature runs.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        } header: {
            HStack {
                Text("AI Routing")
                Spacer()
                if !model.saveText.isEmpty {
                    Text(model.saveText).font(.caption).foregroundStyle(.secondary)
                }
            }
        } footer: {
            Text("Choose where each AI feature runs: Google Gemini, or your own OpenAI-compatible server such as LiteLLM on a Mac Studio. A home server needs a public HTTPS address, such as a Cloudflare or Tailscale tunnel. Your choice follows your account to every Landscape Logics app.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .task(id: account.uid) { await model.load() }
    }

    @ViewBuilder private var endpointRows: some View {
        let configured = model.endpoint?.configured ?? false
        TextField("Local endpoint address", text: $model.address, prompt: Text("https://llm.example.com/v1"))
            .autocorrectionDisabled()
        SecureField(
            "API key",
            text: $model.apiKey,
            prompt: Text(model.endpoint?.keySet == true ? "Saved, ending in \(model.endpoint?.last4 ?? "")" : "Optional, like sk-…")
        )
        if let problem = model.addressProblem {
            Text(problem).font(.caption).foregroundStyle(.red)
        } else if let endpoint = model.endpoint {
            Text(configured
                 ? "Saved: \(endpoint.baseUrl ?? "")\(endpoint.keySet ? ", key ending in \(endpoint.last4 ?? "")" : ", no key"). The key is kept on the Landscape Logics server, not on this Mac."
                 : "No local endpoint yet. Every feature runs on Gemini until you add one.")
                .font(.caption).foregroundStyle(.secondary)
        }
        HStack {
            Button(model.busy == "save" ? "Saving…" : "Save") { Task { await model.saveEndpoint() } }
                .disabled(!model.canSaveEndpoint)
            Button(model.busy == "test" ? "Testing…" : "Test & Refresh Models") { Task { await model.runTest() } }
                .disabled(model.busy != nil || !configured)
            Spacer()
            if model.endpoint?.keySet == true {
                Button("Remove Key") { Task { await model.removeKey() } }.disabled(model.busy != nil)
            }
            if configured {
                Button(model.busy == "clear" ? "Removing…" : "Remove Endpoint", role: .destructive) { Task { await model.clearEndpoint() } }
                    .disabled(model.busy != nil)
            }
        }
        .controlSize(.small)
        if let test = model.test { testRows(test) }
    }

    @ViewBuilder private func testRows(_ t: AIRoutingTestResult) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            if let local = t.local, local.ok {
                Label("Local (\(local.model)): answered in \(AIRoutingTestResult.formatMs(local.latencyMs))\(local.jsonOk == false ? ", but not as the JSON asked for" : "").",
                      systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            } else {
                Label("Local: \(t.local?.error ?? t.localError ?? t.modelsError ?? "no answer")", systemImage: "xmark.circle.fill").foregroundStyle(.red)
            }
            if !t.models.isEmpty {
                Text("\(t.models.count) model\(t.models.count == 1 ? "" : "s") found (/models in \(AIRoutingTestResult.formatMs(t.modelsLatencyMs))).")
                    .foregroundStyle(.secondary)
            } else if let e = t.modelsError {
                Text("Couldn’t list models: \(e)").foregroundStyle(.secondary)
            }
            if let g = t.gemini {
                if g.ok {
                    Label("Gemini (\(g.model)): answered in \(AIRoutingTestResult.formatMs(g.latencyMs)).", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                } else {
                    Label("Gemini: \(g.error ?? "no answer")", systemImage: "xmark.circle.fill").foregroundStyle(.red)
                }
            }
            if let l = t.local, l.ok, let g = t.gemini, g.ok {
                Text(l.latencyMs <= g.latencyMs
                     ? "Local was \(AIRoutingTestResult.formatMs(g.latencyMs - l.latencyMs)) faster."
                     : "Gemini was \(AIRoutingTestResult.formatMs(l.latencyMs - g.latencyMs)) faster.")
                    .foregroundStyle(.secondary)
            }
        }
        .font(.caption)
    }

    @ViewBuilder private func globalRows(_ prefs: AIRoutingPreferences) -> some View {
        Toggle(isOn: Binding(get: { prefs.fallbackToGemini }, set: { v in
            var next = prefs
            next.fallbackToGemini = v
            model.update(next)
        })) {
            Text("Fall back to Gemini if local is offline")
            Text("If your server is asleep, slow or answers badly, Gemini answers instead.")
        }
        Picker("Local reasoning effort", selection: Binding(get: { prefs.localReasoningEffort }, set: { v in
            var next = prefs
            next.localReasoningEffort = v
            model.update(next)
        })) {
            ForEach(AIReasoningEffort.allCases) { Text($0.label).tag($0) }
        }
        Picker(selection: Binding(get: { prefs.localTimeoutMs }, set: { v in
            var next = prefs
            next.localTimeoutMs = v
            model.update(next)
        })) {
            ForEach(Array(Set(CloudAIRoutingPreferences.localTimeoutChoices + [prefs.localTimeoutMs])).sorted(), id: \.self) { ms in
                Text("\(ms / 1000) s").tag(ms)
            }
        } label: {
            Text("Local timeout")
            Text("Proposals wait \(CloudAIRoutingPreferences.localTimeout(for: .designGenerate, timeoutMs: prefs.localTimeoutMs) / 1000) s; summaries, lead reading and replies wait \(CloudAIRoutingPreferences.localTimeout(for: .summarizeNotes, timeoutMs: prefs.localTimeoutMs) / 1000) s, so Gemini can still answer in time.")
        }
    }

    @ViewBuilder private func featureRow(_ feature: AIFeature, _ prefs: AIRoutingPreferences) -> some View {
        let row = prefs.route(feature)
        let local = row.route == .local
        let configured = model.endpoint?.configured ?? false
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(feature.label)
                Text(feature.description).font(.caption).foregroundStyle(.secondary)
                if local && !configured && model.endpoint != nil {
                    Text(prefs.fallbackToGemini
                         ? "No local endpoint saved, so this runs on Gemini for now."
                         : "No local endpoint saved, so this shows an error until you add one or turn on fallback.")
                        .font(.caption).foregroundStyle(.orange)
                }
            }
            Spacer(minLength: 8)
            Toggle("Gemini", isOn: Binding(get: { !local }, set: { on in
                if on && local { model.update(prefs.with(feature, route: .gemini)) }
            }))
            .toggleStyle(.checkbox)
            .accessibilityLabel("\(feature.label) on Gemini")
            Toggle("Local", isOn: Binding(get: { local }, set: { on in
                if on && !local { model.update(prefs.with(feature, route: .local)) }
            }))
            .toggleStyle(.checkbox)
            .disabled(!configured && !local)
            .help(configured ? "Run this on your own endpoint" : "Save a local endpoint above first")
            .accessibilityLabel("\(feature.label) on your local endpoint")
            if local {
                LocalModelField(
                    value: row.localModel,
                    choices: CloudAIRoutingPreferences.localModelChoices(discovered: model.discoveredModels, current: row.localModel)
                ) { model.update(prefs.with(feature, localModel: $0)) }
            } else {
                Picker("Gemini model", selection: Binding(get: { row.geminiModel }, set: { model.update(prefs.with(feature, geminiModel: $0)) })) {
                    ForEach([CloudAIRoutingPreferences.geminiAuto] + CloudAIRoutingPreferences.geminiModels, id: \.self) {
                        Text(CloudAIRoutingPreferences.geminiModelLabel($0)).tag($0)
                    }
                }
                .labelsHidden()
                .frame(width: 180)
            }
        }
    }
}
