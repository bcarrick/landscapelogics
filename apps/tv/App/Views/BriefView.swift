// The site visit: sorted walk-and-talk notes on the left, the numbered photo each one is about on the right.

import GroundworkCore
import ShowroomKit
import SwiftUI

struct BriefSection: View {
    let session: PropertySession
    @Binding var viewer: StudioViewer?
    @Environment(AppModel.self) private var app
    @FocusState private var focus: String?
    @State private var shown: [VisitPhoto] = []

    private struct Row: Identifiable { let id: String; let line: VisitNotes.Line }
    private struct Block: Identifiable { let id: String; let heading: String; let rows: [Row] }

    private var blocks: [Block] {
        var out: [Block] = []
        if !session.requirements.isEmpty {
            let lines = session.requirements.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "-•* \t")) }.filter { !$0.isEmpty }
            out.append(Block(id: "req", heading: "Client requirements", rows: lines.enumerated().map { Row(id: "req-\($0)", line: .init(text: $1, photos: VisitNotes.photoNumbers($1))) }))
        }
        for (i, s) in app.view.sections(session.brief?.sections ?? []).enumerated() where !s.lines.isEmpty {
            out.append(Block(id: "s\(i)", heading: s.heading.isEmpty ? "Site brief" : s.heading, rows: s.lines.enumerated().map { Row(id: "s\(i)-\($0)", line: $1) }))
        }
        if app.view.showsInternalNotes, let notes = session.root?.info.notes.trimmingCharacters(in: .whitespacesAndNewlines), !notes.isEmpty {
            out.append(Block(id: "private", heading: "Private notes", rows: notes.split(whereSeparator: \.isNewline).enumerated().map { Row(id: "private-\($0)", line: .init(text: String($1), photos: [])) }))
        }
        return out
    }
    private var photos: [VisitPhoto] { session.brief?.photos ?? [] }
    private func item(_ p: VisitPhoto) -> GalleryItem { GalleryItem(kind: .sitePhoto, title: "Photo \(p.number)", caption: "", projectID: session.card.id, source: .fieldPhoto(project: session.card.id, id: p.id)) }

    var body: some View {
        let blocks = blocks
        if blocks.isEmpty, photos.isEmpty {
            Notice(symbol: "text.below.photo", title: "No site brief yet", message: session.problems["brief"] ?? "Record a walk and talk in Landscape Logics Field. Its sorted notes and numbered photos appear here.").frame(maxHeight: .infinity)
        } else {
            HStack(alignment: .top, spacing: 56) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 16) {
                        ForEach(blocks) { b in
                            HStack(spacing: 16) { if b.id == "private" { Image(systemName: "lock.fill").foregroundStyle(Brand.leaf) }; Text(b.heading).font(.shelf) }.padding(.top, 18)
                            ForEach(b.rows) { r in
                                let linked = session.brief?.photos(for: r.line) ?? []
                                Button { if let first = linked.first, let n = photos.firstIndex(of: first) { viewer = .gallery(photos.map(item), n) } } label: {
                                    HStack(alignment: .top, spacing: 22) {
                                        Circle().fill(linked.isEmpty ? .white.opacity(0.35) : Brand.leaf).frame(width: 12, height: 12).padding(.top, 13)
                                        VStack(alignment: .leading, spacing: 10) {
                                            Text(r.line.text).font(.read).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                                            if !linked.isEmpty { Label(linked.map { "\($0.number)" }.joined(separator: ", "), systemImage: "camera").font(.small).foregroundStyle(Brand.leaf) }
                                        }
                                        Spacer(minLength: 0)
                                    }.padding(26)
                                }
                                .buttonStyle(PanelStyle()).focused($focus, equals: r.id)
                            }
                        }
                        if blocks.isEmpty { Text("The notes for this visit haven’t been summarized yet. Its photos are on the right.").font(.read).foregroundStyle(.white.opacity(0.75)) }
                    }
                    .padding(18).padding(.bottom, 80)
                }
                .frame(width: photos.isEmpty ? nil : 780).shelfFocus()
                if !photos.isEmpty { pictures.frame(maxWidth: .infinity).shelfFocus() }
            }
            .padding(.leading, Brand.edge - 18).padding(.trailing, Brand.edge)
            .onAppear { if shown.isEmpty { shown = Array(photos.prefix(1)) } }
            .onChange(of: focus) {
                guard let id = focus, let row = blocks.lazy.flatMap(\.rows).first(where: { $0.id == id }) else { return }
                let linked = session.brief?.photos(for: row.line) ?? []
                if !linked.isEmpty, linked != shown { withAnimation(.easeInOut(duration: 0.3)) { shown = linked } }
            }
        }
    }

    private var pictures: some View {
        VStack(alignment: .leading, spacing: 28) {
            // Up to four photos for the line in focus, sharing the same space.
            let list = Array(shown.prefix(4))
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14), count: list.count > 1 ? 2 : 1), spacing: 14) {
                ForEach(list) { p in
                    ProjectPicture(session: session, source: item(p).source, maxPixels: 1920).frame(height: list.count > 2 ? 253 : 520).overlay(alignment: .topLeading) { PhotoNumber(p.number).padding(18) }.clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                }
            }.frame(height: 520)
            ScrollView(.horizontal) {
                LazyHStack(spacing: 26) {
                    ForEach(Array(photos.enumerated()), id: \.element.id) { i, p in
                        Button { viewer = .gallery(photos.map(item), i) } label: {
                            ProjectPicture(session: session, source: item(p).source, maxPixels: 480).frame(width: 214, height: 150).overlay(alignment: .topLeading) { PhotoNumber(p.number).scaleEffect(0.8).padding(6) }
                                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(Brand.leaf, lineWidth: shown.contains(p) ? 4 : 0))
                                .modifier(FocusRing(radius: 18)).hoverEffect(.highlight)
                        }.buttonStyle(.borderless).accessibilityLabel("Photo \(p.number)").focused($focus, equals: "photo-\(p.id)")
                    }
                }.padding(20)
            }.scrollClipDisabled()
        }
        .padding(.top, 34)
        .onChange(of: focus) { if let f = focus, f.hasPrefix("photo-"), let p = photos.first(where: { "photo-\($0.id)" == f }) { withAnimation(.easeInOut(duration: 0.3)) { shown = [p] } } }
    }
}
