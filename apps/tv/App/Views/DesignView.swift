// Design with AI from the couch: a site photo, the brief, a style, then watch it being built and see the new render.

import GroundworkCore
import ShowroomKit
import SwiftUI

struct DesignSection: View {
    @Bindable var run: DesignRun
    let session: PropertySession
    @Binding var viewer: StudioViewer?
    @State private var editsBrief = false

    var body: some View {
        Group {
            switch run.phase {
            case .setup: setup
            case .planning, .building: progress
            case .choosing: choosing
            case .done: done
            case .failed(let why):
                VStack(spacing: 10) {
                    Notice(symbol: "exclamationmark.triangle", title: "The design stopped", message: why)
                    HStack(spacing: 24) {
                        if run.plan != nil { Button("Try Building Again") { run.startBuilding() }.buttonStyle(PillStyle(prominent: true)) }
                        Button("Start Over") { run.startOver() }.buttonStyle(PillStyle(prominent: run.plan == nil))
                    }
                    if !run.results.isEmpty { results.padding(.top, 30) }
                }.frame(maxHeight: .infinity)
            }
        }
        .animation(.easeInOut(duration: 0.35), value: run.phase)
    }

    private var photos: [GalleryItem] { session.items.filter { $0.kind == .sitePhoto } }

    private var setup: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 34) {
                if !photos.isEmpty {
                    title("1", "Start from a site photo")
                    ScrollView(.horizontal) {
                        LazyHStack(spacing: 34) {
                            Button { run.photo = nil } label: {
                                VStack(spacing: 14) { Image(systemName: "photo.badge.checkmark").font(.system(size: 50, weight: .light)); Text("No photo").font(.small) }
                                    .frame(width: 300, height: 190).background(RoundedRectangle(cornerRadius: 20).fill(.white.opacity(0.08))).overlay(alignment: .topTrailing) { if run.photo == nil { check } }.modifier(FocusRing(radius: 20))
                            }.buttonStyle(.borderless)
                            ForEach(photos) { p in
                                Button { run.photo = p } label: {
                                    ProjectPicture(session: session, source: p.source, maxPixels: 640).frame(width: 300, height: 190).clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                                        .overlay(alignment: .topTrailing) { if run.photo == p { check } }.modifier(FocusRing(radius: 20)).hoverEffect(.highlight)
                                }.buttonStyle(.borderless).accessibilityLabel(p.title).accessibilityAddTraits(run.photo == p ? .isSelected : [])
                            }
                        }.padding(.horizontal, Brand.edge).padding(.vertical, 14)
                    }.scrollClipDisabled().shelfFocus()
                }
                title(photos.isEmpty ? "1" : "2", "The brief")
                Button { editsBrief = true } label: {
                    HStack(alignment: .top, spacing: 26) {
                        Text(run.brief.isEmpty ? "Say what this yard should be. Select to dictate or type." : run.brief).font(.read).lineLimit(6).multilineTextAlignment(.leading).foregroundStyle(run.brief.isEmpty ? .white.opacity(0.6) : .white)
                        Spacer(minLength: 0)
                        Image(systemName: "mic").font(.system(size: 34)).foregroundStyle(Brand.lime)
                    }.padding(30).frame(maxWidth: .infinity, alignment: .leading)
                }.buttonStyle(PanelStyle()).padding(.horizontal, Brand.edge)
                title(photos.isEmpty ? "2" : "3", "A style")
                ScrollView(.horizontal) {
                    HStack(spacing: 22) {
                        ForEach(StylePreset.all) { s in
                            Button { run.preset = s } label: {
                                VStack(alignment: .leading, spacing: 16) { Image(systemName: s.symbol).font(.system(size: 42)).foregroundStyle(Brand.lime); Text(s.name).font(.cardTitle).lineLimit(2, reservesSpace: true).multilineTextAlignment(.leading) }.padding(26).frame(width: 290, alignment: .leading)
                            }.buttonStyle(PanelStyle(selected: run.preset == s)).accessibilityAddTraits(run.preset == s ? .isSelected : [])
                        }
                    }.padding(.horizontal, Brand.edge).padding(.vertical, 14)
                }.scrollClipDisabled().shelfFocus()
                title(photos.isEmpty ? "3" : "4", "Options and budget")
                HStack(spacing: 20) {
                    ForEach([AITier.good, .better, .best], id: \.self) { t in Button(t.label) { if run.tiers.contains(t) { run.tiers.remove(t) } else { run.tiers.insert(t) } }.buttonStyle(PillStyle(selected: run.tiers.contains(t))) }
                    Divider().frame(height: 50)
                    ForEach([nil, 25_000, 50_000, 100_000, 200_000] as [Double?], id: \.self) { b in Button(b.map { "Up to \(Money.short($0))" } ?? "Any budget") { run.budget = b }.buttonStyle(PillStyle(selected: run.budget == b)) }
                }.padding(.horizontal, Brand.edge).shelfFocus()
                HStack(spacing: 26) {
                    Button { run.startPlanning() } label: { Label("Design It", systemImage: "wand.and.stars") }.buttonStyle(PillStyle(prominent: true)).disabled(!run.canPlan).accessibilityIdentifier("design-start")
                    Text("New options are saved beside this design. The original isn’t changed.").font(.small).foregroundStyle(.white.opacity(0.7))
                }.padding(.horizontal, Brand.edge).shelfFocus()
            }
            .padding(.top, 10).padding(.bottom, 90)
        }
        .scrollClipDisabled()
        .fullScreenCover(isPresented: $editsBrief) { BriefEditor(text: $run.brief) }
    }
    private var check: some View { Image(systemName: "checkmark.circle.fill").font(.system(size: 40)).symbolRenderingMode(.palette).foregroundStyle(Brand.ink, Brand.lime).padding(12) }
    private func title(_ n: String, _ s: String) -> some View {
        HStack(spacing: 18) { Text(n).font(.system(size: 25, weight: .bold)).foregroundStyle(Brand.ink).frame(width: 46, height: 46).background(Circle().fill(Brand.lime)); Text(s).font(.shelf) }.padding(.horizontal, Brand.edge)
    }

    private var progress: some View {
        HStack(spacing: 80) {
            ZStack {
                Circle().stroke(.white.opacity(0.12), lineWidth: 26)
                if run.phase == .planning { SpinningArc() } else { Circle().trim(from: 0, to: max(0.03, run.progress)).stroke(Brand.sweep, style: .init(lineWidth: 26, lineCap: .round)).rotationEffect(.degrees(-90)).animation(.easeInOut(duration: 0.8), value: run.progress) }
                VStack(spacing: 14) {
                    LogoMark(size: 130)
                    if let start = run.startedAt { TimelineView(.periodic(from: start, by: 1)) { c in Text(Duration.seconds(max(0, c.date.timeIntervalSince(start))).formatted(.time(pattern: .minuteSecond))).font(.shelf).monospacedDigit() } }
                }
            }.frame(width: 480, height: 480)
            VStack(alignment: .leading, spacing: 24) {
                Eyebrow(run.phase == .planning ? "Planning" : "Building")
                Text(run.status).font(.screen).lineLimit(3).contentTransition(.opacity)
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(run.log.suffix(6)) { e in Label(e.text, systemImage: e.isProblem ? "exclamationmark.triangle" : "checkmark").font(.read).foregroundStyle(e.isProblem ? Brand.leaf : .white.opacity(0.85)).lineLimit(2).transition(.move(edge: .bottom).combined(with: .opacity)) }
                }.frame(minHeight: 320, alignment: .top).animation(Brand.spring, value: run.log)
                Button("Stop") { run.stop() }.buttonStyle(PillStyle())
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.padding(.horizontal, Brand.edge + 20).frame(maxHeight: .infinity)
    }

    private var choosing: some View {
        VStack(alignment: .leading, spacing: 26) {
            Text("Pick what to build").font(.screen)
            if let plan = run.plan {
                Text(plan.brief).font(.read).foregroundStyle(.white.opacity(0.8)).lineLimit(3)
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 30) {
                        ForEach(Array(plan.options.enumerated()), id: \.offset) { i, o in
                            Button { if run.chosen.contains(i) { run.chosen.remove(i) } else { run.chosen.insert(i) } } label: {
                                VStack(alignment: .leading, spacing: 14) {
                                    HStack { Text(o.tier.label.uppercased()).font(.eyebrow).kerning(2).foregroundStyle(Brand.lime); Spacer(); Image(systemName: run.chosen.contains(i) ? "checkmark.circle.fill" : "circle").font(.system(size: 36)).foregroundStyle(run.chosen.contains(i) ? Brand.lime : .white.opacity(0.5)) }
                                    Text(o.name).font(.shelf).lineLimit(2).multilineTextAlignment(.leading)
                                    Text(Money.whole(o.budget)).font(.shelf).foregroundStyle(Brand.lime)
                                    Text(o.summary).font(.small).foregroundStyle(.white.opacity(0.85)).lineLimit(4).multilineTextAlignment(.leading)
                                    ForEach(o.scope.prefix(4), id: \.self) { Text("• \($0)").font(.small).lineLimit(1) }
                                }.padding(32).frame(width: 540, height: 500, alignment: .topLeading)
                            }.buttonStyle(PanelStyle(radius: 28, selected: run.chosen.contains(i))).accessibilityAddTraits(run.chosen.contains(i) ? .isSelected : [])
                        }
                    }.padding(18)
                }.scrollClipDisabled().shelfFocus()
                HStack(spacing: 24) {
                    Button("Build \(run.chosen.count) Design\(run.chosen.count == 1 ? "" : "s")") { run.startBuilding() }.buttonStyle(PillStyle(prominent: true)).disabled(run.chosen.isEmpty)
                    Button("Start Over") { run.startOver() }.buttonStyle(PillStyle())
                }.shelfFocus()
            }
            Spacer(minLength: 0)
        }.padding(.horizontal, Brand.edge)
    }

    private var done: some View {
        VStack(alignment: .leading, spacing: 26) {
            Text(run.results.count == 1 ? "Your new design is ready" : "\(run.results.count) new designs are ready").font(.screen)
            results
            HStack(spacing: 24) {
                if session.designs.count > 1 { Button("Compare Options") { viewer = .options }.buttonStyle(PillStyle(prominent: true)) }
                Button("Design Another") { run.startOver() }.buttonStyle(PillStyle())
            }
            ForEach(run.log.filter(\.isProblem)) { Label($0.text, systemImage: "exclamationmark.triangle").font(.small).foregroundStyle(Brand.leaf) }
            Spacer(minLength: 0)
        }.padding(.horizontal, Brand.edge).frame(maxWidth: .infinity, alignment: .leading)
    }
    private var results: some View {
        ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: 40) {
                ForEach(run.results) { r in
                    let item = GalleryItem(kind: .render, title: r.name, caption: r.summary, projectID: r.id, source: r.render)
                    Button { viewer = .gallery([item], 0) } label: { GalleryTile(session: session, item: item, width: run.results.count == 1 ? 860 : 640) }.buttonStyle(.borderless)
                }
            }.padding(18)
        }.scrollClipDisabled().shelfFocus()
    }
}

struct SpinningArc: View {
    @State private var turn = 0.0
    var body: some View {
        Circle().trim(from: 0, to: 0.28).stroke(Brand.sweep, style: .init(lineWidth: 26, lineCap: .round)).rotationEffect(.degrees(turn))
            .onAppear { withAnimation(.linear(duration: 1.6).repeatForever(autoreverses: false)) { turn = 360 } }
    }
}

/// tvOS edits one line at a time, so the brief is edited as a list of lines.
struct BriefEditor: View {
    @Binding var text: String
    @Environment(\.dismiss) private var dismiss
    @State private var lines: [Line] = []
    private struct Line: Identifiable { let id = UUID(); var text: String }
    var body: some View {
        ZStack {
            BotanicalBackground()
            VStack(alignment: .leading, spacing: 24) {
                Text("The brief").font(.screen)
                Text("Select a line, then hold the mic button on the remote to dictate. Clear a line to remove it.").font(.read).foregroundStyle(.white.opacity(0.75))
                ScrollView {
                    LazyVStack(spacing: 18) {
                        ForEach($lines) { $l in TextField("What should this yard be?", text: $l.text).font(.read) }
                    }.padding(30)
                }.scrollClipDisabled()
                HStack(spacing: 24) {
                    Button("Done") { dismiss() }.buttonStyle(PillStyle(prominent: true))
                    Button("Add a Line") { lines.append(Line(text: "")) }.buttonStyle(PillStyle())
                    Button("Clear All") { lines = [Line(text: "")] }.buttonStyle(PillStyle())
                }.shelfFocus()
            }.padding(Brand.edge)
        }
        .onAppear { lines = text.components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.map(Line.init); if lines.isEmpty { lines = [Line(text: "")] } }
        .onDisappear { text = lines.map { $0.text.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: "\n") }
    }
}
