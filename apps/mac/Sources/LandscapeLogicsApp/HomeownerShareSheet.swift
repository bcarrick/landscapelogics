// Client Directory → Share with Homeowner…: one link per client where the homeowner spins each design around in 3D,
// chooses an option and leaves comments. The same link, record and page as the web app's Share dialog
// (packages/studio src/share/ShareDialog.tsx), so a link made here can be updated on the web or in Windows and the
// reverse. Feedback the homeowner leaves is copied into each option's activity log, once per entry.

import AppKit
import LandscapeLogicsCore
import SwiftUI

struct HomeownerShareSheet: View {
    let client: ClientRecord
    @Environment(\.dismiss) private var dismiss
    @State private var store = CRMStore.shared
    @State private var account = AccountStore.shared
    @State private var share: HomeownerShare?
    @State private var feedback: [ShareFeedback] = []
    @State private var loading = true
    @State private var busy = ""
    @State private var error = ""
    @State private var picked: [String: Bool] = [:]
    @State private var labels: [String: String] = [:]
    @State private var tiers: [String: String] = [:]
    @State private var message = ""
    @State private var showPrices = true
    /// Account-wide (users/{uid}/preferences/notifications); nil until read.
    @State private var emailMe: Bool?
    @State private var copied = false

    private var options: [ProjectSummary] { store.projects(for: client) }
    private var chosen: [ProjectSummary] { options.filter { picked[$0.projectID] == true } }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Share with Homeowner").font(.title2.bold())
                Spacer()
                if loading { ProgressView().controlSize(.small) }
            }
            Text("One link for \(client.name.isEmpty ? "this client" : client.name) shows the designs you pick in 3D. They can compare them, choose a favorite or approve one, and send comments, with no account needed.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if !account.isSignedIn {
                Label("Sign in to your Landscape Logics account to share designs with a link.", systemImage: "person.crop.circle.badge.exclamationmark")
                    .padding(.vertical, 20)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if let share { linkSection(share) }
                        if share?.decision != nil || !feedback.isEmpty { feedbackSection }
                        optionsSection
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }

            if !error.isEmpty {
                Text(error).font(.callout).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if !busy.isEmpty {
                    ProgressView().controlSize(.small)
                    Text(busy).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
                if account.isSignedIn {
                    Button(share == nil ? "Create Link" : "Update Link") { Task { await publish() } }
                        .keyboardShortcut(.defaultAction)
                        .buttonStyle(.borderedProminent)
                        .disabled(!busy.isEmpty || loading || chosen.isEmpty)
                }
            }
        }
        .padding(22)
        .frame(width: 620, height: 640)
        .task { await setUp() }
    }

    // MARK: - Sections

    private func linkSection(_ share: HomeownerShare) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Proposal link").font(.headline)
            HStack {
                Text(share.url.absoluteString)
                    .textSelection(.enabled)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(share.revoked ? .secondary : .primary)
                    .strikethrough(share.revoked)
                Spacer()
                Button(copied ? "Copied" : "Copy") { copy(share.url) }
                Button("Open") { NSWorkspace.shared.open(share.url) }.disabled(share.revoked)
                if !client.email.isEmpty, let mail = HomeownerShares.mailto(email: client.email, message: message, url: share.url) {
                    Button("Email") { NSWorkspace.shared.open(mail) }.disabled(share.revoked)
                }
            }
            HStack {
                Text(share.revoked ? "The link is off, so the homeowner sees a message that it’s no longer available."
                     : "Anyone with the link can see the designs you share.")
                    .font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button(share.revoked ? "Turn Link On" : "Turn Link Off") { Task { await toggleRevoked(share) } }
                    .disabled(!busy.isEmpty)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.secondary.opacity(0.08)))
    }

    private var feedbackSection: some View {
        let decision = effectiveDecision()
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Homeowner feedback").font(.headline)
                Spacer()
                Button { Task { await refresh() } } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.borderless)
                    .help("Check for new feedback")
                    .disabled(loading)
            }
            if let decision, decision.kind == .approve {
                let ok = decision
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(ok.name.isEmpty ? "The homeowner" : ok.name) approved **\(label(of: ok.optionId))** · \(Date(timeIntervalSince1970: ok.createdAt / 1000).formatted(date: .abbreviated, time: .shortened))")
                        if !ok.text.isEmpty { Text("“\(ok.text)”").foregroundStyle(.secondary).textSelection(.enabled) }
                    }
                } icon: {
                    Image(systemName: "checkmark.seal.fill").foregroundStyle(.green)
                }
            } else if let decision, decision.kind == .favorite {
                let fav = decision
                Label {
                    Text("\(fav.name.isEmpty ? "The homeowner" : fav.name) picked **\(label(of: fav.optionId))** as their favorite")
                } icon: {
                    Image(systemName: "heart.fill").foregroundStyle(.pink)
                }
            }
            ForEach(feedback.filter { $0.kind == .comment }) { c in
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(c.name.isEmpty ? "Homeowner" : c.name) · \(c.optionId.isEmpty ? "Whole proposal" : label(of: c.optionId)) · \(Date(timeIntervalSince1970: c.createdAt / 1000).formatted(date: .abbreviated, time: .shortened))")
                        .font(.caption).foregroundStyle(.secondary)
                    Text(c.text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func effectiveDecision() -> ShareFeedback? {
        if let saved = share?.decision {
            if let detail = feedback.first(where: { $0.kind.rawValue == saved.kind.rawValue && $0.optionId == saved.optionId }) {
                return detail
            }
            return ShareFeedback(
                id: "share-decision",
                kind: ShareFeedback.Kind(rawValue: saved.kind.rawValue) ?? .favorite,
                optionId: saved.optionId,
                name: "",
                text: "",
                createdAt: saved.updatedAt
            )
        }
        return HomeownerShares.currentDecision(feedback)
    }

    private var optionsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(share == nil ? "What the link shows" : "Update what the link shows").font(.headline)
            if options.isEmpty {
                Text("This client has no designs yet. Make one with New Option…, then share it here.")
                    .foregroundStyle(.secondary)
            }
            ForEach(options) { o in
                HStack {
                    Toggle(isOn: Binding(get: { picked[o.projectID] == true }, set: { picked[o.projectID] = $0 })) { EmptyView() }
                        .toggleStyle(.checkbox)
                        .disabled(picked[o.projectID] != true && chosen.count >= HomeownerShares.maxOptions)
                    TextField("Name shown", text: Binding(get: { labels[o.projectID] ?? o.name }, set: { labels[o.projectID] = $0 }))
                        .textFieldStyle(.roundedBorder)
                        .accessibilityLabel("Name shown for \(o.name)")
                    Text(o.name).font(.caption).foregroundStyle(.secondary).lineLimit(1).frame(maxWidth: 160, alignment: .leading)
                }
            }
            Text("Message").font(.subheadline.weight(.medium)).padding(.top, 4)
            TextEditor(text: $message)
                .font(.body)
                .frame(height: 70)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.3)))
            Toggle("Show each option’s estimated price", isOn: $showPrices)
            Toggle("Email me when a homeowner sends feedback", isOn: Binding(get: { emailMe ?? true }, set: { on in Task { await setEmailMe(on) } }))
                .disabled(emailMe == nil)
            Text("Goes to \(account.email ?? "your sign-in email"), for every link you share.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    // MARK: - Actions

    private func label(of id: String) -> String {
        share?.options.first(where: { $0.id == id })?.label ?? labels[id] ?? "Removed option"
    }

    private func setUp() async {
        let first = client.name.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? "there"
        message = "Hi \(first), here are the designs for your yard. Look them over, choose your preferred option, and send me any questions or changes."
        for (n, o) in options.enumerated() {
            picked[o.projectID] = n < HomeownerShares.maxOptions
            let tier: String
            if case .string(let t)? = store.loadProject(o)?.crm?.otherFields["optionTier"] { tier = t } else { tier = "" }
            tiers[o.projectID] = tier
            labels[o.projectID] = Self.tierLabel(tier, custom: o.optionLabel) ?? o.name
        }
        await refresh()
        await loadEmailMe()
    }

    private func loadEmailMe() async {
        guard let uid = account.uid else { return }
        do {
            let session = try await AccountStore.shared.validSession()
            emailMe = try await CloudNotificationPreferences.readFeedbackEmail(uid: uid, idToken: session.idToken, http: account.http)
        } catch {
            emailMe = true
        }
    }

    /// The web Share dialog's "Email me when a homeowner sends feedback" (setFeedbackEmail in shareCloud.ts).
    private func setEmailMe(_ on: Bool) async {
        guard let uid = account.uid else { return }
        let before = emailMe
        emailMe = on
        do {
            let session = try await AccountStore.shared.validSession()
            try await CloudNotificationPreferences.writeFeedbackEmail(on, uid: uid, idToken: session.idToken, http: account.http)
        } catch {
            emailMe = before
            self.error = error.localizedDescription
        }
    }

    /// optionTierLabel in crm/types.ts.
    static func tierLabel(_ tier: String, custom: String?) -> String? {
        if let custom = custom?.trimmingCharacters(in: .whitespacesAndNewlines), !custom.isEmpty { return custom }
        switch tier {
        case "good": return "Good (Option A)"
        case "better": return "Better (Option B)"
        case "best": return "Best (Option C)"
        default: return nil
        }
    }

    private func refresh() async {
        guard let uid = account.uid else {
            loading = false
            return
        }
        loading = true
        error = ""
        defer { loading = false }
        do {
            let session = try await AccountStore.shared.validSession()
            guard let found = try await HomeownerShares.find(ownerUID: uid, clientID: client.id, idToken: session.idToken, http: account.http) else {
                share = nil
                feedback = []
                return
            }
            share = found
            message = found.message
            showPrices = found.showPrices
            let shared = Set(found.optionIds)
            for o in options { picked[o.projectID] = shared.contains(o.projectID) }
            for o in found.options { labels[o.id] = o.label }
            feedback = try await HomeownerShares.feedback(shareID: found.id, idToken: session.idToken, http: account.http)
            logFeedback(found, feedback)
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// Copies each feedback entry into its option's activity log, once (logFeedback in ShareDialog.tsx).
    private func logFeedback(_ share: HomeownerShare, _ entries: [ShareFeedback]) {
        let labels = Dictionary(share.options.map { ($0.id, $0.label) }, uniquingKeysWith: { a, _ in a })
        let activities: [(projectID: String, activity: ActivityEntry)] = entries.compactMap { f -> (projectID: String, activity: ActivityEntry)? in
            let target: String? = f.optionId.isEmpty ? share.optionIds.first : f.optionId
            guard let target else { return nil }
            let entry = ActivityEntry(id: "act_share_\(f.id)", timestamp: f.createdAt, kind: .note,
                                      text: HomeownerShares.activityText(for: f, labels: labels))
            return (projectID: target, activity: entry)
        }
        store.logShareFeedback(activities)
    }

    private func publish() async {
        guard let uid = account.uid, busy.isEmpty, !chosen.isEmpty else { return }
        error = ""
        busy = "Preparing designs…"
        defer { busy = "" }
        do {
            var input: [(projectID: String, webJSON: Data, label: String, tier: String)] = []
            var firstProject: Project?
            var published: [Project] = []
            for o in chosen.prefix(HomeownerShares.maxOptions) {
                guard let p = store.loadProject(o) else { throw ShareError.message("Couldn’t open “\(o.name)”.") }
                if firstProject == nil { firstProject = p }
                published.append(p)
                let shared = try p.encoded()
                let label = (labels[o.projectID] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let webJSON = try WebInterop.shared.webProject(fromSharedFile: shared)
                input.append((projectID: o.projectID, webJSON: webJSON, label: label.isEmpty ? o.name : label, tier: tiers[o.projectID] ?? ""))
            }
            let snapshot = input
            let prepared = try await Task.detached { try HomeownerShares.prepare(snapshot) }.value
            let brand = store.brand
            let details = ShareDetails(
                clientId: client.id,
                title: "Landscape design for \(client.name)",
                clientName: client.name,
                company: brand.companyName.isEmpty ? (firstProject?.info.company ?? "") : brand.companyName,
                designer: firstProject?.info.designer ?? "",
                logo: Self.logoDataURL(brand.logoData),
                message: message.trimmingCharacters(in: .whitespacesAndNewlines),
                showPrices: showPrices
            )
            let session = try await AccountStore.shared.validSession()
            let isNew = share == nil
            let id = try await HomeownerShares.publish(ownerUID: uid, details: details, options: prepared, existingID: share?.id,
                                                       idToken: session.idToken, http: account.http) { step in
                Task { @MainActor in if !busy.isEmpty { busy = step } }
            }
            for p in published { DesignVersionsStore.shared.keep(p, reason: .share) }
            if isNew { copy(HomeownerShares.url(for: id)) }
            await refresh()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func toggleRevoked(_ share: HomeownerShare) async {
        busy = share.revoked ? "Turning the link back on…" : "Turning the link off…"
        defer { busy = "" }
        do {
            let session = try await AccountStore.shared.validSession()
            try await HomeownerShares.setRevoked(share.id, revoked: !share.revoked, idToken: session.idToken, http: account.http)
            await refresh()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func copy(_ url: URL) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url.absoluteString, forType: .string)
        copied = true
        Task {
            try? await Task.sleep(for: .seconds(2))
            copied = false
        }
    }

    /// The company logo as a data URL, as the web app stores it (empty when there's none or it's too big for a link).
    static func logoDataURL(_ data: Data?) -> String {
        guard let data, !data.isEmpty else { return "" }
        let mime = data.starts(with: [0xFF, 0xD8, 0xFF]) ? "image/jpeg" : "image/png"
        let url = "data:\(mime);base64," + data.base64EncodedString()
        return url.count <= HomeownerShares.logoMax ? url : ""
    }
}
