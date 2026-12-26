// The Field visits list, matching the web app's (src/ui/FieldVisitsView.tsx there). Visits land in the projects by
// themselves (FieldVisitsStore.refreshAndAutoImport); Add Now only brings one in sooner or tries again after an error.

import LandscapeLogicsCore
import SwiftUI

struct FieldVisitsListView: View {
    let query: String
    @State private var visits = FieldVisitsStore.shared
    @State private var crm = CRMStore.shared

    private static let dateFormat: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        return f
    }()

    var body: some View {
        VStack(spacing: 0) {
            if visits.offline {
                banner("wifi.slash", "Offline: showing the visits from the last check. New ones are added when you reconnect.")
            }
            content
            if let checked = visits.lastChecked {
                Text("Checked \(Self.dateFormat.string(from: checked)) · checks for new visits every 30 seconds")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(8)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder private var content: some View {
        switch visits.state {
        case .idle, .loading:
            note("arrow.triangle.2.circlepath", "Loading field visits…", "Checking for visits saved from Landscape Logics Field.")
        case .failed(let message):
            note("exclamationmark.triangle", "Couldn’t load field visits", message)
        case .ready:
            let rows = filtered
            if visits.visits.isEmpty {
                note("iphone", "No field visits yet", "Visits saved in Landscape Logics Field on a phone show up here and in your projects by themselves.")
            } else if rows.isEmpty {
                Text("No visits match “\(query)”.").foregroundStyle(.secondary).frame(maxHeight: .infinity)
            } else {
                List(rows) { visit in row(visit) }
                    .listStyle(.inset)
            }
        }
    }

    private var filtered: [FieldVisitRecord] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return visits.visits }
        return visits.visits.filter { v in
            if v.title.lowercased().contains(q) { return true }
            guard let linked = linkedProject(v) else { return false }
            return "\(linked.name) \(linked.clientName)".lowercased().contains(q)
        }
    }

    private func linkedProject(_ v: FieldVisitRecord) -> ProjectSummary? {
        v.projectId.isEmpty ? nil : crm.projects.first { $0.projectID == v.projectId }
    }

    @ViewBuilder private func row(_ v: FieldVisitRecord) -> some View {
        let importedID = FieldVisits.importedProjectID(visitID: v.id, revision: v.revision)
        let imported = visits.imported(v, in: crm.projects)
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "iphone").foregroundStyle(.secondary).frame(width: 20)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    if FieldVisits.isUnread(v) {
                        Circle()
                            .fill(CRMHubView.unreadBlue)
                            .frame(width: 8, height: 8)
                            .help("New from Field")
                            .accessibilityLabel("New")
                    }
                    Text(v.title.isEmpty ? "Untitled visit" : v.title).font(.headline)
                }
                Text("Revision \(v.revision) · \(v.updatedAt.map { "Updated \(Self.dateFormat.string(from: $0))" } ?? "Saving…") · \(ByteCountFormatter.string(fromByteCount: Int64(v.bytes), countStyle: .file))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                linkLine(v)
                if let error = visits.errors[importedID] {
                    Label(error, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.red)
                }
            }
            Spacer()
            if let imported {
                Label("In your projects", systemImage: "checkmark.circle").font(.caption).foregroundStyle(.green)
                Button("Open Design") { crm.openProject(imported) }
            } else if visits.wasDeleted(v) {
                Label("Deleted from your account", systemImage: "trash").font(.caption).foregroundStyle(.secondary)
            } else if visits.busy.contains(importedID) {
                ProgressView().controlSize(.small)
                Text("Adding…").font(.caption).foregroundStyle(.secondary)
            } else {
                Button(visits.errors[importedID] == nil ? "Add Now" : "Try Again") { Task { await visits.importVisit(v) } }
                    .buttonStyle(.borderedProminent)
                    .disabled(visits.offline)
                    .help("Visits are added to your projects by themselves; this adds this one now.")
            }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder private func linkLine(_ v: FieldVisitRecord) -> some View {
        if v.projectId.isEmpty {
            Label("Not linked to a CRM project", systemImage: "link.badge.plus").font(.caption).foregroundStyle(.secondary)
        } else if let linked = linkedProject(v) {
            HStack(spacing: 4) {
                Image(systemName: "link")
                Text("Linked to")
                Button(linked.name) { crm.openProject(linked) }.buttonStyle(.link)
                if !linked.clientName.isEmpty { Text("· \(linked.clientName)") }
                Text(linked.stage.label).padding(.horizontal, 5).background(Capsule().fill(.quaternary))
            }
            .font(.caption)
        } else {
            Label("Linked to a CRM project that isn’t in your projects (it may have been deleted)", systemImage: "exclamationmark.triangle")
                .font(.caption)
                .foregroundStyle(.orange)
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
