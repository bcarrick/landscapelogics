// "Site Visit Notes" in a project's Details: the newest brief reviewed in Landscape Logics Field, sorted under its
// headings (client wishes, problems on site, measurements…) with the visit's photos beside the lines that name them, as
// the web app shows it in the client's Requirements (src/ui/FieldSummaries.tsx SiteVisitNotes there). Design with AI
// starts from the same brief (AIDesignSheet). Photos come from the visit package cached on this Mac at import.

import AppKit
import LandscapeLogicsCore
import SwiftUI

struct SiteVisitNotesSection: View {
    let project: Project

    @State private var account = AccountStore.shared
    @State private var brief: FieldSummary?
    @State private var sections: [VisitNotes.Section] = []
    @State private var earlier = 0
    /// Imported photo id → the photo's file on this Mac (only photos the brief names).
    @State private var photos: [String: URL] = [:]
    @State private var open: String?

    var body: some View {
        Group {
            if let brief, !sections.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Divider()
                    Text("Site visit notes").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Label("\(brief.reviewedAt.map { "Reviewed \($0.formatted(date: .abbreviated, time: .shortened))" } ?? "Review date pending") in Landscape Logics Field",
                          systemImage: "iphone")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    ForEach(Array(sections.enumerated()), id: \.offset) { si, section in
                        VStack(alignment: .leading, spacing: 3) {
                            if !section.heading.isEmpty {
                                Text(section.heading).font(.callout.weight(.semibold)).foregroundStyle(.secondary)
                            }
                            ForEach(Array(section.lines.enumerated()), id: \.offset) { li, line in
                                lineView(line, key: "\(si).\(li)")
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    if earlier > 0 {
                        Text("\(earlier) earlier brief\(earlier == 1 ? " is" : "s are") under Reviewed Field Summaries.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Text("Design with AI adds these notes to what it starts from.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .task(id: "\(project.id)|\(project.fieldVisit?.linkedProjectId ?? "")|\(project.fieldVisit?.photoIds?.joined(separator: ",") ?? "")|\(account.uid ?? "")") {
            await load()
        }
    }

    private struct Pic: Identifiable {
        let n: Int
        let id: String
        let url: URL
    }

    @ViewBuilder private func lineView(_ line: VisitNotes.Line, key: String) -> some View {
        let pics: [Pic] = line.photos.compactMap { n in
            guard let id = VisitNotes.photoID(forNumber: n, origin: project.fieldVisit), let url = photos[id] else { return nil }
            return Pic(n: n, id: id, url: url)
        }
        let shown = pics.first { "\(key).\($0.id)" == open }
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .top, spacing: 6) {
                Text("– \(line.text)")
                    .font(.callout)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                ForEach(pics) { pic in
                    Button {
                        open = open == "\(key).\(pic.id)" ? nil : "\(key).\(pic.id)"
                    } label: {
                        thumbnail(pic.url)
                            .frame(width: 36, height: 36)
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                            .overlay(RoundedRectangle(cornerRadius: 4)
                                .stroke(shown?.id == pic.id ? Color.accentColor : Color.secondary.opacity(0.3)))
                    }
                    .buttonStyle(.plain)
                    .help("Photo \(pic.n)")
                    .accessibilityLabel("Show photo \(pic.n)")
                }
            }
            if let shown, let image = NSImage(contentsOf: shown.url) {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: 260)
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                    .accessibilityLabel("Photo \(shown.n) from the site visit")
            }
        }
    }

    @ViewBuilder private func thumbnail(_ url: URL) -> some View {
        if let image = NSImage(contentsOf: url) {
            Image(nsImage: image).resizable().scaledToFill()
        } else {
            Image(systemName: "photo").foregroundStyle(.secondary)
        }
    }

    private func load() async {
        guard account.isSignedIn, let uid = account.uid, let session = try? await account.validSession() else {
            brief = nil
            sections = []
            return
        }
        let items = (try? await FieldSummaries.list(uid: uid, projectID: project.id, fieldVisit: project.fieldVisit,
                                                    idToken: session.idToken, http: account.http)) ?? []
        let usable = items.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let newest = usable.first
        let parsed = newest.map { VisitNotes.parse($0.text) } ?? []
        brief = newest
        sections = parsed
        earlier = max(0, usable.count - 1)
        // The photos the brief names, unpacked from the visit package cached on this Mac (off the main thread).
        var wanted: [String] = []
        for section in parsed {
            for line in section.lines {
                for n in line.photos {
                    if let id = VisitNotes.photoID(forNumber: n, origin: project.fieldVisit), !wanted.contains(id) { wanted.append(id) }
                }
            }
        }
        guard !wanted.isEmpty else {
            photos = [:]
            return
        }
        let p = project, ids = wanted
        photos = await Task.detached(priority: .utility) {
            var out: [String: URL] = [:]
            for id in ids {
                if let url = try? FieldVisits.materializeCachedPhoto(id: id, uid: uid, project: p) { out[id] = url }
            }
            return out
        }.value
    }
}
