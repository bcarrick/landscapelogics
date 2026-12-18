// The Leads inbox list, matching the web app's (src/ui/LeadsView.tsx there): website estimate requests with what AI
// read from the message and photos, and Accept / Not a lead.

import GroundworkCore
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
                Text(lead.name.isEmpty ? lead.email : lead.name).font(.headline)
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
