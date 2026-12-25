// The showroom running by itself: slow moves over finished designs, with a before and after dissolve where there's a matching photo.

import GroundworkCore
import ShowroomKit
import SwiftUI

@MainActor @Observable
final class AmbientReel {
    struct Slide: Identifiable, Equatable {
        let id: Int
        var before: Picture?
        var picture: Picture
        var title: String
        var caption: String
    }
    private(set) var slide: Slide?
    private(set) var problem: String?
    private var count = 0

    /// Starred projects when there are any, then finished and approved work, then the newest designs.
    static func order(_ all: [ProjectCard], starred: Set<String>) -> [ProjectCard] {
        let drawn = all.filter { $0.objects > 0 }
        let picked = drawn.filter { starred.contains($0.id) }
        if !picked.isEmpty { return picked }
        let finished: Set<ProjectStage> = [.approved, .inConstruction, .completed]
        return Array((drawn.filter { finished.contains($0.stage) } + drawn.filter { !finished.contains($0.stage) }).prefix(10))
    }

    func run(_ app: AppModel) async {
        while !Task.isCancelled {
            let cards = Self.order(app.store.projects, starred: app.starred)
            if cards.isEmpty { problem = "There are no designs to show yet."; return }
            var shown = 0
            for card in cards {
                let s = PropertySession(store: app.store, card: card)
                #if DEBUG
                if app.isDemo { await DemoStudio.fill(s) }
                #endif
                if !app.isDemo { await s.load() }
                guard s.phase == .ready else { continue }
                let renders = s.items.filter { $0.kind == .render }.prefix(5)
                for item in renders {
                    let pair = s.comparisons.first { $0.after.id == item.id && $0.isMatched }
                    guard let p = try? await s.picture(item.source, maxPixels: 3840) else { if Task.isCancelled { return }; continue }
                    var before: Picture?
                    if let pair { before = try? await s.picture(pair.before.source, maxPixels: 3840) }
                    if Task.isCancelled { return }
                    count += 1; shown += 1
                    let caption = [item.title == card.name ? "" : item.title, item.tier.isEmpty ? "" : item.tier.capitalized].filter { !$0.isEmpty }.joined(separator: " · ")
                    withAnimation(.easeInOut(duration: 1.8)) { slide = Slide(id: count, before: before, picture: p, title: card.name, caption: caption) }
                    try? await Task.sleep(for: .seconds(app.ambientSeconds))
                    if Task.isCancelled { return }
                }
            }
            if shown == 0 { problem = "These designs couldn’t be opened. Check the connection in Settings."; try? await Task.sleep(for: .seconds(30)) }
        }
    }
}

struct AmbientView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var reel = AmbientReel()

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let s = reel.slide { KenBurns(slide: s, seconds: Double(app.ambientSeconds) + 2, still: still).id(s.id).transition(.opacity).ignoresSafeArea() }
            else if let p = reel.problem { BotanicalBackground(); Notice(symbol: "sparkles.tv", title: "Ambient Showcase", message: p) }
            else { BotanicalBackground(); VStack(spacing: 30) { LogoMark(size: 150); Text("Getting the showroom ready").font(.shelf) } }
            if let s = reel.slide {
                LinearGradient(colors: [.clear, .black.opacity(0.6)], startPoint: .center, endPoint: .bottom).ignoresSafeArea()
                HStack(alignment: .bottom) {
                    if app.ambientCaptions {
                        VStack(alignment: .leading, spacing: 8) { Text(s.title).font(.screen).lineLimit(1); if !s.caption.isEmpty { Text(s.caption).font(.read).foregroundStyle(.white.opacity(0.85)).lineLimit(1) } }.id("t\(s.id)").transition(.opacity)
                    }
                    Spacer()
                    Wordmark(size: 50).opacity(0.92)
                }
                .shadow(color: .black.opacity(0.6), radius: 12).padding(.horizontal, Brand.edge).padding(.bottom, 60).frame(maxHeight: .infinity, alignment: .bottom).ignoresSafeArea()
            }
            RemoteSurface(label: "Ambient showcase. \(reel.slide?.title ?? "")", onSelect: { app.showsAmbient = false }, onPlayPause: { app.showsAmbient = false }).ignoresSafeArea()
        }
        .task { await reel.run(app) }
    }
}

struct KenBurns: View {
    let slide: AmbientReel.Slide
    let seconds: Double
    let still: Bool
    @State private var moved = false
    @State private var revealed = false
    var body: some View {
        ZStack {
            Fill(picture: slide.picture)
            if let b = slide.before { Fill(picture: b).opacity(revealed ? 0 : 1) }
        }
        .scaleEffect(still ? 1 : moved ? 1.13 : 1.02, anchor: [.topLeading, .bottomTrailing, .top, .bottomLeading, .topTrailing][slide.id % 5])
        .onAppear {
            withAnimation(.linear(duration: seconds)) { moved = true }
            withAnimation(.easeInOut(duration: 2.4).delay(seconds * 0.28)) { revealed = true }
        }
    }
}
