// "Reviewed field summaries" in a project's Details: the AI summaries reviewed and saved in Landscape Logics Field on a
// phone, read-only, as the web app shows them (src/ui/FieldSummaries.tsx there). Loaded from the account each time
// the section appears, and again with Refresh.

import LandscapeLogicsCore
import SwiftUI

struct FieldSummariesSection: View {
    let projectID: String
    /// Set on a design imported from a Field visit: its briefs may be on the phone's linked project.
    var fieldVisit: FieldVisitOrigin? = nil

    private enum LoadState: Equatable {
        case loading, signedOut, denied, failed(String), ready([FieldSummary])
    }

    @State private var account = AccountStore.shared
    @State private var state: LoadState = .loading

    private var countLabel: String? {
        if case .ready(let items) = state, !items.isEmpty { return "\(items.count)" }
        return nil
    }

    var body: some View {
        InspectorSection("Reviewed Field Summaries", id: "details-field-summaries", open: true, summary: countLabel) {
            content
            HStack {
                Spacer()
                Button("Refresh") { Task { await load() } }
                    .controlSize(.small)
                    .disabled(state == .loading || !account.isSignedIn)
            }
        }
        .task(id: "\(projectID)|\(fieldVisit?.linkedProjectId ?? "")|\(account.uid ?? "")") { await load() }
    }

    @ViewBuilder private var content: some View {
        switch state {
        case .loading:
            note("Loading summaries…", "arrow.triangle.2.circlepath")
        case .signedOut:
            note("Sign in to see summaries saved from Landscape Logics Field.", "lock")
        case .denied:
            note("Your account can’t view summaries for this project. It may have been deleted, or it belongs to another account.", "lock")
        case .failed(let message):
            note("Couldn’t load summaries: \(message)", "icloud.slash")
        case .ready(let items) where items.isEmpty:
            note("No reviewed summaries yet. Summaries reviewed and saved in Landscape Logics Field on a phone show up here.", "iphone")
        case .ready(let items):
            ForEach(items) { item in
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.reviewedAt.map { "Reviewed \($0.formatted(date: .abbreviated, time: .shortened))" } ?? "Review date pending")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(item.text)
                        .font(.callout)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 3)
            }
        }
    }

    private func note(_ text: String, _ symbol: String) -> some View {
        Label(text, systemImage: symbol)
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func load() async {
        guard account.isSignedIn, let uid = account.uid else {
            state = .signedOut
            return
        }
        state = .loading
        do {
            let session = try await account.validSession()
            state = .ready(try await FieldSummaries.list(uid: uid, projectID: projectID, fieldVisit: fieldVisit,
                                                         idToken: session.idToken, http: account.http))
        } catch FieldSummaries.LoadError.denied {
            state = .denied
        } catch {
            state = .failed(error.localizedDescription)
        }
    }
}
