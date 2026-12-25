// Full-screen picture viewers: gallery with zoom and pan, the before and after wipe, and two options side by side.

import GroundworkCore
import ShowroomKit
import SwiftUI

/// Captions and hints that fade away, and come back with any use of the remote.
struct ViewerChrome<Top: View>: View {
    let hints: [(String, String)]
    let wake: Int
    @ViewBuilder let top: Top
    @State private var visible = true
    var body: some View {
        VStack {
            HStack(alignment: .top) { top; Spacer(minLength: 0) }
            Spacer()
            RemoteHints(hints)
        }
        .padding(.horizontal, Brand.edge).padding(.vertical, 60)
        .opacity(visible ? 1 : 0)
        .animation(.easeInOut(duration: 0.4), value: visible)
        .allowsHitTesting(false)
        .task(id: wake) { visible = true; try? await Task.sleep(for: .seconds(6)); if !Task.isCancelled { visible = false } }
    }
}

struct ViewerCaption: View {
    var eyebrow: String
    var title: String
    var detail: String = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Eyebrow(eyebrow)
            Text(title).font(.shelf).lineLimit(2)
            if !detail.isEmpty { Text(detail).font(.small).foregroundStyle(.white.opacity(0.8)).lineLimit(3) }
        }
        .padding(.horizontal, 32).padding(.vertical, 22).frame(maxWidth: 900, alignment: .leading).fixedSize(horizontal: true, vertical: true).glass(tint: 0.64)
    }
}

struct GalleryViewer: View {
    let session: PropertySession
    let items: [GalleryItem]
    @State var index: Int
    @State private var zoom: CGFloat = 1
    @State private var offset = CGSize.zero
    @State private var travel: CGFloat = 0
    @State private var wake = 0
    @State private var playing = false
    private static let screen = CGSize(width: 1920, height: 1080)

    var body: some View {
        let item = items[min(index, items.count - 1)]
        ZStack {
            ProjectPicture(session: session, source: item.source, maxPixels: 3840, fits: item.kind != .render)
                .id(item.id).transition(.opacity)
                .scaleEffect(zoom).offset(offset)
                .ignoresSafeArea()
            RemoteSurface(label: "\(item.title). \(index + 1) of \(items.count)", onSwipe: swipe, onSwipeEnd: { _ in travel = 0 }, onMove: move, onSelect: nextZoom,
                          onHold: { wake += 1; withAnimation(Brand.spring) { zoom = 1; offset = .zero } }, onPlayPause: { playing.toggle(); wake += 1 }).ignoresSafeArea()
            ViewerChrome(hints: zoom > 1 ? [("hand.draw", "Swipe to look around"), ("plus.magnifyingglass", "Press for \(zoom >= 4 ? "full view" : "closer")")]
                         : [("hand.draw", "Swipe for the next picture"), ("plus.magnifyingglass", "Press to zoom"), ("playpause", playing ? "Stop slideshow" : "Slideshow")], wake: wake) {
                ViewerCaption(eyebrow: "\(item.kind.label) · \(index + 1) of \(items.count)", title: item.title, detail: detail(item))
            }.ignoresSafeArea()
        }
        .animation(.easeInOut(duration: 0.3), value: index)
        .task(id: "\(playing)|\(index)") {
            guard playing else { return }
            try? await Task.sleep(for: .seconds(7))
            if !Task.isCancelled { go(1) }
        }
        .task(id: index) {
            // The neighbors are ready before the next swipe.
            for n in [index + 1, index - 1] where items.indices.contains(n) { _ = try? await session.picture(items[n].source, maxPixels: 3840) }
        }
    }

    @Environment(AppModel.self) private var app
    private func detail(_ item: GalleryItem) -> String {
        var parts = [item.caption]
        if item.kind == .render, let s = session.sheets.first(where: { $0.projectID == item.projectID }) {
            if s.plantCount > 0 { parts.append("\(s.plantCount) plants") }
            if app.features.isOn(.estimates), app.view.showsTotals(share: session.share), s.totals.grand > 0 { parts.append(Money.whole(s.totals.grand)) }
        }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private func go(_ by: Int) {
        guard items.count > 1 else { return }
        zoom = 1; offset = .zero
        index = (index + by + items.count) % items.count
        wake += 1
    }
    private func pan(_ dx: CGFloat, _ dy: CGFloat) {
        let mx = Self.screen.width * (zoom - 1) / 2, my = Self.screen.height * (zoom - 1) / 2
        offset = CGSize(width: min(mx, max(-mx, offset.width + dx)), height: min(my, max(-my, offset.height + dy)))
    }
    private func swipe(_ d: CGSize) {
        if zoom > 1 { withAnimation(.interactiveSpring(duration: 0.18)) { pan(d.width * 1.4, d.height * 1.4) }; return }
        travel += d.width
        if abs(travel) > 420 { go(travel < 0 ? 1 : -1); travel = 0 }
    }
    private func move(_ m: RemoteMove) {
        if zoom > 1 {
            withAnimation(.easeOut(duration: 0.2)) { switch m { case .left: pan(260, 0); case .right: pan(-260, 0); case .up: pan(0, 180); case .down: pan(0, -180) } }
        } else if m == .left { go(-1) } else if m == .right { go(1) } else { wake += 1 }
    }
    private func nextZoom() {
        wake += 1
        withAnimation(Brand.spring) { zoom = zoom >= 4 ? 1 : zoom * 2; if zoom == 1 { offset = .zero } else { offset = CGSize(width: offset.width * 2, height: offset.height * 2) } }
    }
}

/// Before and after with a line you push across the picture.
struct WipeViewer: View {
    let session: PropertySession
    let pairs: [ShowroomKit.Comparison]
    @State var index: Int
    @State private var at: CGFloat = 0.5
    @State private var wake = 0
    @State private var isPlaying = false
    @State private var sideBySide = false
    @State private var vertical: CGFloat = 0

    var body: some View {
        let pair = pairs[min(index, pairs.count - 1)]
        ZStack {
            GeometryReader { g in
                if sideBySide {
                    HStack(spacing: 6) {
                        ProjectPicture(session: session, source: pair.before.source, maxPixels: 1920, fits: true)
                        ProjectPicture(session: session, source: pair.after.source, maxPixels: 1920, fits: true)
                    }
                } else {
                    ProjectPicture(session: session, source: pair.after.source, maxPixels: 3840).id(pair.after.id)
                    ProjectPicture(session: session, source: pair.before.source, maxPixels: 3840).id(pair.before.id)
                        .modifier(WipeMask(at: at))
                    WipeLine(at: at, height: g.size.height, width: g.size.width)
                }
            }
            .ignoresSafeArea()
            RemoteSurface(label: "Before and after, \(pair.after.title). \(Int(at * 100)) percent before", onSwipe: { d in
                isPlaying = false
                if abs(d.height) > abs(d.width) * 1.6 {
                    vertical += d.height
                    if abs(vertical) > 380 { next(vertical < 0 ? 1 : -1); vertical = 0 }
                } else { vertical = 0; at = min(1, max(0, at + d.width / 1500)) }
            }, onSwipeEnd: { _ in vertical = 0 }, onMove: { m in
                isPlaying = false
                switch m {
                case .left: withAnimation(.easeOut(duration: 0.16)) { at = max(0, at - 0.06) }
                case .right: withAnimation(.easeOut(duration: 0.16)) { at = min(1, at + 0.06) }
                case .up: next(-1)
                case .down: next(1)
                }
            }, onSelect: { wake += 1; withAnimation(Brand.spring) { sideBySide.toggle() } }, onPlayPause: { wake += 1; sideBySide = false; isPlaying.toggle() }).ignoresSafeArea()
            ViewerChrome(hints: [("hand.draw", "Swipe to wipe"), ("rectangle.split.2x1", sideBySide ? "Press for the wipe" : "Press for side by side"), ("playpause", isPlaying ? "Stop" : "Play the wipe")]
                         + (pairs.count > 1 ? [("chevron.up.chevron.down", "Next view")] : []), wake: wake) {
                ViewerCaption(eyebrow: "Before & after · \(index + 1) of \(pairs.count)", title: pair.after.title,
                              detail: pair.isMatched ? "\(pair.before.title) from the same spot" : "\(pair.before.title). The photo and design are from different spots.")
            }.ignoresSafeArea()
            HStack { tag(pair.before.kind == .sitePhoto ? "Site photo" : "Before"); Spacer(); tag("Design") }
                .padding(.horizontal, Brand.edge).frame(maxHeight: .infinity, alignment: .bottom).padding(.bottom, 160).ignoresSafeArea()
        }
        .task(id: isPlaying) {
            guard isPlaying else { return }
            while !Task.isCancelled {
                withAnimation(.easeInOut(duration: 3.4)) { at = at > 0.5 ? 0 : 1 }
                try? await Task.sleep(for: .seconds(4.2))
            }
        }
    }
    private func tag(_ s: String) -> some View { Text(s).font(.small).padding(.horizontal, 24).padding(.vertical, 12).glass(30, tint: 0.7) }
    private func next(_ by: Int) {
        guard pairs.count > 1 else { return }
        withAnimation(.easeInOut(duration: 0.3)) { index = (index + by + pairs.count) % pairs.count }
        wake += 1
    }
}

struct WipeMask: ViewModifier, Animatable {
    var at: CGFloat
    nonisolated var animatableData: CGFloat { get { at } set { at = newValue } }
    func body(content: Content) -> some View { content.mask(alignment: .leading) { GeometryReader { g in Rectangle().frame(width: g.size.width * at) } } }
}
struct WipeLine: View, Animatable {
    var at: CGFloat
    let height: CGFloat, width: CGFloat
    nonisolated var animatableData: CGFloat { get { at } set { at = newValue } }
    var body: some View {
        ZStack {
            Rectangle().fill(.white).frame(width: 5, height: height).shadow(color: .black.opacity(0.6), radius: 10)
            Image(systemName: "chevron.left.chevron.right").font(.system(size: 32, weight: .bold)).foregroundStyle(Brand.ink).frame(width: 84, height: 84).background(Circle().fill(.white)).shadow(radius: 14)
        }
        .position(x: width * at, y: height / 2)
    }
}

/// Two options from the same camera.
struct OptionCompareView: View {
    let session: PropertySession
    @Environment(AppModel.self) private var app
    @State private var a = 0
    @State private var b = 1
    @State private var view = 0
    @State private var travel = CGSize.zero
    @State private var wake = 0

    private var views: [(String, ViewRef)] { [("Best view", .hero), ("Whole property", .overview)] + (0..<4).map { ("Angle \($0 + 1)", .standard($0)) } }

    var body: some View {
        let designs = session.designs
        ZStack {
            HStack(spacing: 6) { side(designs[min(a, designs.count - 1)], "A"); side(designs[min(b, designs.count - 1)], "B") }.ignoresSafeArea()
            RemoteSurface(label: "Comparing \(session.optionName(designs[min(a, designs.count - 1)].id)) with \(session.optionName(designs[min(b, designs.count - 1)].id))", onSwipe: { d in
                travel.width += d.width; travel.height += d.height
                if abs(travel.width) > 420 { change(.right, travel.width < 0 ? 1 : -1) } else if abs(travel.height) > 380 { change(.down, travel.height < 0 ? 1 : -1) }
            }, onSwipeEnd: { _ in travel = .zero }, onMove: { m in change(m, m == .left || m == .up ? -1 : 1) },
               onSelect: { wake += 1; withAnimation(.easeInOut(duration: 0.3)) { view = (view + 1) % views.count } }, onPlayPause: { wake += 1; withAnimation(Brand.spring) { swap(&a, &b) } }).ignoresSafeArea()
            ViewerChrome(hints: [("arrow.left.arrow.right", "Change B"), ("arrow.up.arrow.down", "Change A"), ("camera.viewfinder", "Press for the next angle"), ("playpause", "Swap")], wake: wake) { EmptyView() }.ignoresSafeArea()
        }
    }
    private func change(_ m: RemoteMove, _ by: Int) {
        travel = .zero; wake += 1
        let n = session.designs.count
        guard n > 2 else { withAnimation(Brand.spring) { swap(&a, &b) }; return }
        withAnimation(.easeInOut(duration: 0.3)) {
            if m == .left || m == .right { repeat { b = (b + by + n) % n } while b == a } else { repeat { a = (a + by + n) % n } while a == b }
        }
    }
    private func side(_ p: Project, _ letter: String) -> some View {
        let sheet = session.sheets.first { $0.projectID == p.id }
        return ProjectPicture(session: session, source: .view(project: p.id, views[view].1), maxPixels: 2560).id("\(p.id)|\(view)")
            .overlay(alignment: .topLeading) {
                HStack(alignment: .top, spacing: 22) {
                    Text(letter).font(.system(size: 34, weight: .heavy)).foregroundStyle(Brand.ink).frame(width: 62, height: 62).background(Circle().fill(Brand.lime))
                    VStack(alignment: .leading, spacing: 8) {
                        Text(session.optionName(p.id)).font(.shelf).lineLimit(2)
                        if let sheet {
                            HStack(spacing: 20) {
                                Text(sheet.tierLabel)
                                if sheet.plantCount > 0 { Label("\(sheet.plantCount) plants", systemImage: "leaf") }
                                if app.features.isOn(.estimates), app.view.showsTotals(share: session.share) { Text(Money.whole(sheet.totals.grand)).foregroundStyle(Brand.lime) }
                            }.font(.small).lineLimit(1)
                            if !sheet.summary.isEmpty { Text(sheet.summary).font(.small).foregroundStyle(.white.opacity(0.8)).lineLimit(3) }
                        }
                        Text(views[view].0).font(.small).foregroundStyle(.white.opacity(0.65))
                    }
                }
                .padding(26).frame(maxWidth: 800, alignment: .leading).glass(tint: 0.66).padding(.leading, letter == "A" ? Brand.edge : 40).padding(.trailing, 40).padding(.top, 60)
            }
    }
}
