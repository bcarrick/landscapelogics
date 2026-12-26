// The Leads inbox list, matching the web app's (src/ui/LeadsView.tsx there): website estimate requests with what AI
// read from the message and photos, and Accept / Not a lead.

import AppKit
import LandscapeLogicsCore
import SwiftUI

struct LeadsListView: View {
    let query: String
    @State private var leads = LeadsStore.shared
    @State private var crm = CRMStore.shared
    @State private var filter: WebsiteLead.Status = .new
    @State private var expanded: Set<String> = []

    private static let dateFormat: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        return f
    }()

    var body: some View {
        VStack(spacing: 0) {
            if leads.offline {
                banner("wifi.slash", "Offline: showing the leads from the last check. Decisions need a connection.")
            }
            Picker("Show", selection: $filter) {
                Text(label("New", .new)).tag(WebsiteLead.Status.new)
                Text(label("Accepted", .accepted)).tag(WebsiteLead.Status.accepted)
                Text(label("Not a lead", .rejected)).tag(WebsiteLead.Status.rejected)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: 360)
            .padding(8)
            content
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task { await leads.poll() }
    }

    private func label(_ title: String, _ status: WebsiteLead.Status) -> String {
        let n = leads.leads.filter { $0.status == status }.count
        let unread = status == .new ? leads.unreadCount : 0
        if unread > 0 { return "\(title) (\(n), \(unread) unread)" }
        return n > 0 ? "\(title) (\(n))" : title
    }

    @ViewBuilder private var content: some View {
        switch leads.state {
        case .idle, .loading:
            note("arrow.triangle.2.circlepath", "Loading leads…", "Checking for estimate requests from your website.")
        case .failed(let message):
            note("exclamationmark.triangle", "Couldn’t load leads", message)
        case .ready:
            let rows = filtered
            if leads.leads.isEmpty {
                note("tray", "No leads yet", "Estimate requests from your website form land here. Set the form up in the web app under Settings → Website leads.")
            } else if rows.isEmpty {
                Text(query.isEmpty ? "Nothing here." : "No leads match “\(query)”.").foregroundStyle(.secondary).frame(maxHeight: .infinity)
            } else {
                List(rows) { lead in row(lead) }
                    .listStyle(.inset)
            }
        }
    }

    private var filtered: [WebsiteLead] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return leads.leads.filter { l in
            guard l.status == filter else { return false }
            guard !q.isEmpty else { return true }
            return [l.name, l.email, l.phone, l.address, l.service, l.message, l.summary].contains { $0.lowercased().contains(q) }
        }
    }

    @ViewBuilder private func row(_ lead: WebsiteLead) -> some View {
        let match = lead.status == .new ? WebsiteLeads.matchClient(lead, in: crm.clients) : nil
        let place = lead.bestAddress
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "tray.and.arrow.down").foregroundStyle(.secondary).frame(width: 20)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    if lead.isUnread {
                        Circle()
                            .fill(CRMHubView.unreadBlue)
                            .frame(width: 8, height: 8)
                            .help("New lead")
                            .accessibilityLabel("Unread")
                    }
                    Text(lead.name.isEmpty ? lead.email : lead.name).font(.headline)
                }
                Text("\(lead.receivedAt.map { Self.dateFormat.string(from: $0) } ?? "Just now") · \(lead.site.isEmpty ? "Website form" : lead.site)\(lead.service.isEmpty ? "" : " · \(lead.service)")")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack(spacing: 12) {
                    Text(lead.phone)
                    Text(lead.email)
                    if place.address.isEmpty {
                        Text("No address given").italic().foregroundStyle(.secondary)
                    } else {
                        Text(place.fromMessage ? "\(place.address) (from the message)" : place.address)
                            .foregroundStyle(place.fromMessage ? Color.orange : Color.primary)
                    }
                }
                .font(.callout)
                .textSelection(.enabled)
                reading(lead)
                if lead.photosAttached > 0 { photoStrip(lead) }
                if let draft = lead.draft { concepts(lead, draft) }
                if lead.status != .rejected { reply(lead) }
                if !lead.message.isEmpty {
                    Button(expanded.contains(lead.id) ? "Hide their message" : "Show their message") {
                        if expanded.contains(lead.id) { expanded.remove(lead.id) } else { expanded.insert(lead.id) }
                    }
                    .buttonStyle(.link)
                    .font(.caption)
                    if expanded.contains(lead.id) {
                        Text(lead.message).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                            .padding(8).background(RoundedRectangle(cornerRadius: 6).fill(.quaternary))
                    }
                }
                if let match {
                    Label("Same \(match.email.lowercased() == lead.email.lowercased() ? "email" : "phone") as your client \(match.name). Accepting adds this request to them.", systemImage: "person.crop.circle.badge.plus")
                        .font(.caption)
                }
                if lead.status == .accepted {
                    let to = crm.client(id: lead.clientId)
                    Label(to.map { "Added to \($0.name) with their requirements." } ?? "Added to your clients.", systemImage: "checkmark.circle")
                        .font(.caption).foregroundStyle(.green)
                }
                if let error = leads.errors[lead.id] {
                    Label(error, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.red)
                }
            }
            Spacer()
            actions(lead, match: match)
        }
        .padding(.vertical, 4)
        // Read once it has been on screen for a moment, like a message in a chat app (the web app waits as long).
        .task(id: "\(lead.id):\(lead.isUnread)") {
            guard lead.isUnread else { return }
            try? await Task.sleep(for: .milliseconds(1500))
            if !Task.isCancelled { leads.markSeen(lead) }
        }
    }

    @ViewBuilder private func reading(_ lead: WebsiteLead) -> some View {
        switch lead.aiStatus {
        case "done":
            VStack(alignment: .leading, spacing: 3) {
                if lead.isLead == false {
                    Label("AI thinks this may not be a real lead\(lead.leadReason.isEmpty ? "." : ": \(lead.leadReason)")", systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(.orange)
                }
                if !lead.summary.isEmpty { Label(lead.summary, systemImage: "sparkles").font(.callout) }
                if !lead.requestedWork.isEmpty {
                    Text(lead.requestedWork.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
                }
                if !lead.budget.isEmpty || !lead.timeline.isEmpty {
                    Text([lead.budget.isEmpty ? nil : "Budget: \(lead.budget)", lead.timeline.isEmpty ? nil : "Timeline: \(lead.timeline)"]
                        .compactMap { $0 }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary)
                }
                if !lead.openQuestions.isEmpty {
                    Text("To ask: \(lead.openQuestions.joined(separator: " · "))").font(.caption).foregroundStyle(.secondary)
                }
            }
        case "pending":
            Label("AI is reading the message and photos…", systemImage: "hourglass").font(.caption).foregroundStyle(.secondary)
        default:
            Label(lead.aiError.isEmpty ? "AI didn’t read this request." : lead.aiError, systemImage: "exclamationmark.triangle")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func photoStrip(_ lead: WebsiteLead) -> some View {
        HStack(alignment: .bottom, spacing: 8) {
            ForEach(Array(lead.photos.enumerated()), id: \.offset) { index, _ in
                let read = lead.photoReadings.first { $0.index == index }
                VStack(alignment: .leading, spacing: 2) {
                    Group {
                        if let image = leads.photos["\(lead.id):\(index)"] {
                            Image(nsImage: image).resizable().scaledToFill()
                        } else {
                            Image(systemName: "photo").foregroundStyle(.secondary)
                        }
                    }
                    .frame(width: 112, height: 84)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .background(RoundedRectangle(cornerRadius: 6).fill(.quaternary))
                    .help(read?.description ?? "")
                    Text(Self.kindLabel(read?.kind, index: index)).font(.caption2).foregroundStyle(.secondary)
                }
                .onAppear { leads.loadPhoto(lead, index: index) }
            }
            if lead.photos.count < lead.photosAttached {
                Text("More in the email.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private static let tierLabel = ["good": "Good", "better": "Better", "best": "Best"]

    @ViewBuilder private func concepts(_ lead: WebsiteLead, _ d: WebsiteLead.Draft) -> some View {
        let busy = leads.working[lead.id] == "redraft" || d.status == "pending"
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("Concepts", systemImage: "sparkles").font(.caption.weight(.semibold))
                Spacer()
                Text("Draft, not reviewed").font(.caption2).foregroundStyle(.secondary)
                    .padding(.horizontal, 6).background(Capsule().stroke(.quaternary))
            }
            if d.status == "pending" {
                Label("Looking at the property and drafting three concepts…", systemImage: "hourglass").font(.caption).foregroundStyle(.secondary)
            } else if d.status != "done" {
                Label(d.error.isEmpty ? "No concepts were drafted." : d.error, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.secondary)
            }
            if !d.aerialPath.isEmpty || !d.streetPath.isEmpty {
                HStack(spacing: 8) {
                    ForEach([(d.aerialPath, "From above"), (d.streetPath, "From the street")].filter { !$0.0.isEmpty }, id: \.0) { path, label in
                        VStack(alignment: .leading, spacing: 2) {
                            Group {
                                if let image = leads.photos[path] {
                                    Image(nsImage: image).resizable().scaledToFill()
                                } else {
                                    Image(systemName: "photo").foregroundStyle(.secondary)
                                }
                            }
                            .frame(width: 112, height: 84)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                            .background(RoundedRectangle(cornerRadius: 6).fill(.quaternary))
                            Text(label).font(.caption2).foregroundStyle(.secondary)
                        }
                        .onAppear { leads.loadFile(lead, path: path) }
                    }
                }
            }
            if !d.note.isEmpty { Text(d.note).font(.caption).foregroundStyle(.secondary) }
            if d.status == "done" {
                if !d.brief.isEmpty { Text(d.brief).font(.callout) }
                ForEach(Array(d.options.enumerated()), id: \.offset) { _, o in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(Self.tierLabel[o.tier] ?? o.tier).font(.caption2).padding(.horizontal, 5).background(Capsule().fill(.quaternary))
                            Text(o.name).font(.callout.weight(.semibold))
                            Spacer()
                            Text(o.rangeText).font(.callout.weight(.semibold))
                        }
                        if !o.summary.isEmpty { Text(o.summary).font(.caption).foregroundStyle(.secondary) }
                        if !o.scope.isEmpty {
                            Text(o.scope.map { "• \($0)" }.joined(separator: "\n")).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                Text("Drafted as \(d.style == "sizes" ? "one plan at three sizes" : "three different ideas"), priced from \(d.ownPrices ? "your price list" : "the built-in prices"), before any site visit.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if d.status == "skipped" {
                HStack {
                    Button("Draft Concepts Anyway") { Task { await leads.redraft(lead, style: d.style) } }
                    if busy { ProgressView().controlSize(.small) }
                }
                .disabled(busy || leads.offline)
            } else {
                HStack {
                    Button("Draft Again") { Task { await leads.redraft(lead, style: d.style) } }
                    Button(d.style == "sizes" ? "Draft as Three Ideas" : "Draft as One Plan, Three Sizes") {
                        Task { await leads.redraft(lead, style: d.style == "sizes" ? "ideas" : "sizes") }
                    }
                    if busy { ProgressView().controlSize(.small) }
                }
                .disabled(busy || leads.offline)
            }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8).fill(.quinary))
    }

    @ViewBuilder private func reply(_ lead: WebsiteLead) -> some View {
        let busy = leads.working[lead.id] == "reply"
        if lead.replyDraft.isEmpty {
            HStack {
                Button("Draft a Reply") { Task { await leads.draftReply(lead) } }.disabled(busy || leads.offline)
                if busy { ProgressView().controlSize(.small) }
            }
        } else {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Label("Reply to \(lead.email)", systemImage: "envelope").font(.caption.weight(.semibold))
                    Spacer()
                    Text("Not sent").font(.caption2).foregroundStyle(.secondary)
                }
                Text(lead.replyDraft).font(.callout).textSelection(.enabled)
                HStack {
                    if let url = WebsiteLeads.replyMailto(lead, text: lead.replyDraft) {
                        Link("Open in My Email", destination: url).buttonStyle(.borderedProminent)
                    }
                    Button("Copy") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(lead.replyDraft, forType: .string)
                    }
                    Button("Draft Again") { Task { await leads.draftReply(lead) } }.disabled(busy || leads.offline)
                    if busy { ProgressView().controlSize(.small) }
                }
                Text("Landscape Logics never sends it. It opens in your own email app for you to edit and send.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 8).fill(.quinary))
        }
    }

    private static func kindLabel(_ kind: String?, index: Int) -> String {
        switch kind {
        case "yard"?: "Their yard"
        case "inspiration"?: "Inspiration"
        case "plan"?: "Plan or sketch"
        case .some: "Photo"
        case nil: "Photo \(index + 1)"
        }
    }

    @ViewBuilder private func actions(_ lead: WebsiteLead, match: ClientRecord?) -> some View {
        if leads.busy.contains(lead.id) {
            ProgressView().controlSize(.small)
        } else {
            switch lead.status {
            case .new:
                VStack(alignment: .trailing, spacing: 6) {
                    Button(match.map { "Add to \($0.name)" } ?? "Accept") { Task { await leads.accept(lead, match: match) } }
                        .buttonStyle(.borderedProminent)
                    Button("Not a Lead") { Task { await leads.decide(lead, .rejected) } }
                }
                .disabled(leads.offline)
            case .rejected:
                Button("Move to New") { Task { await leads.decide(lead, .new) } }.disabled(leads.offline)
            case .accepted:
                Label("Accepted", systemImage: "checkmark.circle").font(.caption).foregroundStyle(.green)
            }
        }
    }

    private func note(_ icon: String, _ title: String, _ text: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: icon).font(.title2).foregroundStyle(.secondary)
            Text(title).font(.headline)
            Text(text).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 380)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func banner(_ icon: String, _ text: String) -> some View {
        Label(text, systemImage: icon)
            .font(.caption)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(8)
            .background(Color.orange.opacity(0.15))
    }
}
