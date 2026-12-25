// One project on the big screen: showcase, property, brief, proposal and Design with AI, with Client Presentation Mode over all of it.

import GroundworkCore
import ShowroomKit
import SwiftUI

enum StudioSection: String, CaseIterable, Identifiable {
    case showcase = "Showcase", property = "Property", brief = "Site Brief", proposal = "Proposal", design = "Design with AI"
    var id: Self { self }
    var symbol: String {
        switch self { case .showcase: "photo.stack"; case .property: "map"; case .brief: "text.below.photo"; case .proposal: "doc.text"; case .design: "wand.and.stars" }
    }
}

/// A full-screen viewer opened from the studio.
enum StudioViewer: Identifiable {
    case gallery([GalleryItem], Int), wipe([ShowroomKit.Comparison], Int), options, scene, plan, map
    var id: String { switch self { case .gallery: "gallery"; case .wipe: "wipe"; case .options: "options"; case .scene: "scene"; case .plan: "plan"; case .map: "map" } }
}

struct StudioView: View {
    let session: PropertySession
    @Environment(AppModel.self) private var app
    @State private var section = StudioSection.showcase
    @State private var viewer: StudioViewer?
    @State private var run: DesignRun?
    @State private var asksToLeave = false

    private var sections: [StudioSection] {
        StudioSection.allCases.filter {
            switch $0 {
            case .showcase, .property: true
            case .brief: session.brief != nil || !session.requirements.isEmpty || app.features.isOn(.fieldVisits)
            case .proposal: app.features.isOn(.estimates)
            case .design: app.features.isOn(.assistants) && !app.presenting
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Group {
                switch session.phase {
                case .loading:
                    VStack(spacing: 26) { ProgressView().controlSize(.large); Text("Opening \(session.card.name)").font(.read) }.frame(maxWidth: .infinity, maxHeight: .infinity)
                case .failed(let why):
                    VStack(spacing: 10) {
                        Notice(symbol: "exclamationmark.triangle", title: "Can’t open this project", message: why)
                        Button("Try Again") { Task { await session.load() } }.buttonStyle(PillStyle(prominent: true))
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                case .ready:
                    switch section {
                    case .showcase: ShowcaseSection(session: session, viewer: $viewer)
                    case .property: PropertySection(session: session, viewer: $viewer)
                    case .brief: BriefSection(session: session, viewer: $viewer)
                    case .proposal: ProposalSection(session: session)
                    case .design: if let run { DesignSection(run: run, session: session, viewer: $viewer) }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .mask(UnderHeader())
        }
        .ignoresSafeArea(edges: .horizontal)
        .task {
            if app.isDemo { run = DesignRun(session: session); return }
            await session.load()
            if run == nil { run = DesignRun(session: session) }
        }
        .onExitCommand { if app.presenting { asksToLeave = true } else if section != .showcase { section = .showcase } else { leave() } }
        .onPlayPauseCommand { if viewer == nil, !session.comparisons.isEmpty { viewer = .wipe(session.comparisons, 0) } }
        .onChange(of: app.presenting) { if app.presenting, section == .design { section = .showcase } }
        // The first button has the focus, so a second press by accident keeps private details off the screen.
        .alert("End the client presentation?", isPresented: $asksToLeave) {
            Button("Keep Presenting") {}
            Button("End and Show Studio Details") { app.presenting = false }
            Button("Leave This Project") { leave() }
        } message: { Text("Leads, private notes and unit prices come back on screen when the presentation ends.") }
        .fullScreenCover(item: $viewer) { v in
            Group {
                switch v {
                case .gallery(let items, let n): GalleryViewer(session: session, items: items, index: n)
                case .wipe(let pairs, let n): WipeViewer(session: session, pairs: pairs, index: n)
                case .options: OptionCompareView(session: session)
                case .scene: SceneViewer(session: session)
                case .plan: PlanViewer(session: session)
                case .map: MapViewer(session: session)
                }
            }
            .background(Color.black.ignoresSafeArea())
        }
    }

    private func leave() { run?.stop(); app.close() }

    private var header: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 24) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(session.card.name).font(.screen).lineLimit(1).minimumScaleFactor(0.7)
                    if app.presenting { Text(session.clientName.isEmpty ? "Prepared for you" : "Prepared for \(session.clientName)").font(.small).foregroundStyle(.white.opacity(0.75)).lineLimit(1) }
                    else if !session.card.subtitle.isEmpty { Text(session.card.subtitle).font(.small).foregroundStyle(.white.opacity(0.75)).lineLimit(1) }
                }
                if app.view.showsPipeline { StageChip(stage: session.card.stage) }
                Spacer()
                if app.view.showsPipeline {
                    let on = app.starred.contains(session.card.id)
                    Button { if on { app.starred.remove(session.card.id) } else { app.starred.insert(session.card.id) } } label: { Label("Ambient", systemImage: on ? "star.fill" : "star") }
                        .buttonStyle(PillStyle(selected: on)).accessibilityHint("Shows this project in the ambient showcase")
                }
                if app.features.isOn(.presentation) {
                    Button { withAnimation(Brand.spring) { app.presenting.toggle() } } label: { Label(app.presenting ? "Presenting" : "Present", systemImage: app.presenting ? "play.tv.fill" : "play.tv") }
                        .buttonStyle(PillStyle(prominent: app.presenting)).accessibilityIdentifier("present")
                }
            }
            .shelfFocus()
            HStack(spacing: 20) {
                ForEach(sections) { s in
                    Button { section = s } label: { Label(s.rawValue, systemImage: s.symbol) }.buttonStyle(PillStyle(selected: section == s))
                        .accessibilityAddTraits(section == s ? .isSelected : []).accessibilityIdentifier("section-\(s.rawValue)")
                }
                Spacer()
            }
            .shelfFocus()
        }
        .padding(.horizontal, Brand.edge).padding(.top, 10).padding(.bottom, 22)
    }
}

struct ShowcaseSection: View {
    let session: PropertySession
    @Binding var viewer: StudioViewer?

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 46) {
                HStack(spacing: 44) {
                    if let pair = session.comparisons.first {
                        feature("Before & After", session.comparisons.count == 1 ? "1 view to wipe through" : "\(session.comparisons.count) views to wipe through", "rectangle.lefthalf.inset.filled.arrow.left", split: pair) { viewer = .wipe(session.comparisons, 0) }
                    }
                    if session.designs.count > 1, let a = session.designs.first, let b = session.designs.last {
                        feature("Compare Options", "\(session.designs.count) designs, side by side", "rectangle.split.2x1", split: nil, a: .view(project: a.id, .hero), b: .view(project: b.id, .hero)) { viewer = .options }
                    } else if let one = session.items.first {
                        feature(one.title, "Full screen", "arrow.up.left.and.arrow.down.right", split: nil, a: one.source, b: nil) { viewer = .gallery(session.items, 0) }
                    }
                }
                .padding(.horizontal, Brand.edge).shelfFocus()
                ForEach(GalleryItem.Kind.allCases, id: \.self) { kind in
                    let list = session.items.filter { $0.kind == kind }
                    if !list.isEmpty {
                        Shelf(kind.label, height: 350) {
                            ForEach(Array(list.enumerated()), id: \.element.id) { i, item in
                                Button { viewer = .gallery(list, i) } label: { GalleryTile(session: session, item: item) }.buttonStyle(.borderless)
                            }
                        }
                    }
                }
                if session.items.isEmpty { Notice(symbol: "photo.stack", title: "Nothing to show yet", message: "Draw this property on the web or Mac app, or start one here with Design with AI.") }
                ForEach(session.problems.sorted { $0.key < $1.key }, id: \.key) { Text($0.value).font(.small).foregroundStyle(Brand.leaf).padding(.horizontal, Brand.edge) }
            }
            .padding(.vertical, 20).padding(.bottom, 60)
        }
        .scrollClipDisabled()
    }

    private func feature(_ title: String, _ detail: String, _ symbol: String, split: ShowroomKit.Comparison?, a: PictureSource? = nil, b: PictureSource? = nil, action: @escaping () -> Void) -> some View {
        let first = split?.before.source ?? a, second = split?.after.source ?? b
        return Button(action: action) {
            GeometryReader { g in
                HStack(spacing: 0) {
                    if let first { ProjectPicture(session: session, source: first).frame(width: second == nil ? g.size.width : g.size.width / 2) }
                    if let second { ProjectPicture(session: session, source: second).frame(width: g.size.width / 2).overlay(alignment: .leading) { Rectangle().fill(.white).frame(width: 4) } }
                }
            }
            .frame(height: 440)
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 6) {
                    Label(title, systemImage: symbol).font(.shelf).lineLimit(1)
                    Text(detail).font(.small).foregroundStyle(.white.opacity(0.85))
                }
                .padding(30).frame(maxWidth: .infinity, alignment: .leading)
                .background(LinearGradient(colors: [.clear, .black.opacity(0.8)], startPoint: .top, endPoint: .bottom))
            }
            .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous)).modifier(FocusRing(radius: 28)).hoverEffect(.highlight)
        }
        .buttonStyle(.borderless).accessibilityLabel(title).accessibilityIdentifier("feature-\(title)")
    }
}

struct GalleryTile: View {
    let session: PropertySession
    let item: GalleryItem
    var width: CGFloat = 480
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ProjectPicture(session: session, source: item.source, maxPixels: 960)
                .frame(width: width, height: width * 9 / 16)
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous)).modifier(FocusRing()).hoverEffect(.highlight)
            Text(item.title).font(.cardTitle).lineLimit(1).padding(.top, 18)
            if !item.caption.isEmpty { Text(item.caption).font(.small).foregroundStyle(.white.opacity(0.7)).lineLimit(1) }
        }
        .frame(width: width, alignment: .leading)
    }
}
