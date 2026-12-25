// The command center: the latest design full bleed, live numbers, then leads, visits and projects.

import GroundworkCore
import ShowroomKit
import SwiftUI

struct HomeView: View {
    @Environment(AppModel.self) private var app
    @State private var lead: WebsiteLead?
    @State private var visit: FieldVisitRecord?

    private var store: StudioStore { app.store }
    /// The design worth showing first: the newest one that has something drawn in it.
    private var featured: ProjectCard? { store.projects.first { $0.objects > 0 } ?? store.projects.first }

    var body: some View {
        Group {
            if store.hasLoaded, store.projects.isEmpty, store.leads.isEmpty, store.visits.isEmpty {
                Notice(symbol: store.problems.isEmpty ? "leaf" : "wifi.exclamationmark", title: store.problems.isEmpty ? "No projects yet" : "Can’t reach the studio",
                       message: store.problems.first ?? "Start a project on the web, Mac or Windows app, or a visit in Field. It shows up here by itself.")
            } else if !store.hasLoaded {
                VStack(spacing: 26) { ProgressView().controlSize(.large); Text("Opening your studio").font(.read) }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else { content }
        }
        .fullScreenCover(item: $lead) { LeadView(lead: $0).background(BotanicalBackground()) }
        .fullScreenCover(item: $visit) { VisitView(visit: $0).background(BotanicalBackground()) }
    }

    private var content: some View {
        ScrollView(.vertical) {
            LazyVStack(alignment: .leading, spacing: 56) {
                hero
                KPIStrip(kpis: store.kpis).padding(.horizontal, Brand.edge)
                if !store.openLeads.isEmpty {
                    Shelf("Incoming leads", badge: store.unreadLeads.count, height: 290) { ForEach(store.openLeads) { l in LeadCard(lead: l) { lead = l } } }
                }
                if app.features.isOn(.fieldVisits), !store.visits.isEmpty {
                    Shelf("Field visits", badge: store.unreadVisits.count, height: 240) {
                        ForEach(store.visits.prefix(20)) { v in
                            VisitCard(visit: v, project: store.project(for: v)) { if let p = store.project(for: v) { app.open(p) } else { visit = v } }
                        }
                    }
                }
                Shelf("Recent projects", height: 390) { ForEach(store.projects.prefix(12)) { ProjectTile(card: $0) } }
                ForEach([(StageFilter.designing, "On the drawing board"), (.proposalSent, "Waiting on the homeowner"), (.approved, "Approved")], id: \.0) { stage, title in
                    let list = ProjectList.apply(store.projects, filter: stage, sort: .recent)
                    if !list.isEmpty { Shelf(title, height: 390) { ForEach(list) { ProjectTile(card: $0) } } }
                }
                if !store.approvals.isEmpty { approvals }
                footer
            }
            .padding(.bottom, 80)
        }
        .scrollClipDisabled()
        .ignoresSafeArea(edges: [.top, .horizontal])
    }

    @ViewBuilder private var hero: some View {
        if let card = featured {
            ZStack(alignment: .bottomLeading) {
                CoverPicture(card: card, maxPixels: 3840)
                    .frame(maxWidth: .infinity).frame(height: 780)
                    .overlay {
                        LinearGradient(stops: [.init(color: .black.opacity(0.55), location: 0), .init(color: .clear, location: 0.3), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom)
                        LinearGradient(colors: [Brand.night.opacity(0.85), .clear], startPoint: .leading, endPoint: .init(x: 0.62, y: 0.5))
                    }
                    .mask { LinearGradient(stops: [.init(color: .black, location: 0.55), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom) }
                    .visualEffect { v, g in v.offset(y: min(0, -g.frame(in: .scrollView).minY * 0.35)) }
                VStack(alignment: .leading, spacing: 18) {
                    HStack(spacing: 18) { Eyebrow("Latest design"); StageChip(stage: card.stage); if store.unreadProjectIDs.contains(card.id) { UnreadBadge(text: "New visit") } }
                    Text(card.name).font(.hero).lineLimit(2).shadow(color: .black.opacity(0.5), radius: 16)
                    if !card.subtitle.isEmpty { Text(card.subtitle).font(.read).foregroundStyle(.white.opacity(0.85)).lineLimit(1) }
                    HStack(spacing: 24) {
                        Button { app.open(card) } label: { Label("Open Studio", systemImage: "rectangle.inset.filled.and.person.filled") }.buttonStyle(PillStyle(prominent: true)).accessibilityIdentifier("hero-open")
                        Button { app.open(card); app.presenting = true } label: { Label("Present to Client", systemImage: "play.tv") }.buttonStyle(PillStyle())
                        Button { app.showsAmbient = true } label: { Label("Ambient Showcase", systemImage: "sparkles.tv") }.buttonStyle(PillStyle())
                    }
                    .padding(.top, 14)
                    .shelfFocus()
                }
                .frame(maxWidth: 1300, alignment: .leading)
                .padding(.horizontal, Brand.edge).padding(.bottom, 40)
            }
        }
    }

    private var approvals: some View {
        Shelf("Homeowner answers", height: 190) {
            ForEach(store.approvals.prefix(12)) { a in
                Button { if let id = a.share.optionIds.first(where: { store.card($0) != nil }) ?? store.projects.first(where: { $0.clientID == a.share.clientId })?.id, let c = store.card(id) { app.open(c) } } label: {
                    VStack(alignment: .leading, spacing: 12) {
                        Label("Approved", systemImage: "checkmark.seal.fill").font(.small).foregroundStyle(Brand.lime)
                        Text(a.optionLabel).font(.cardTitle).lineLimit(1)
                        Text("\(a.entry.name) · \(Date(timeIntervalSince1970: a.entry.createdAt / 1000).formatted(.relative(presentation: .named)))").font(.small).foregroundStyle(.white.opacity(0.72)).lineLimit(1)
                    }
                    .padding(30).frame(width: 480, height: 190, alignment: .leading)
                }
                .buttonStyle(PanelStyle())
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 16) {
            Circle().fill(store.problems.isEmpty ? Brand.emerald : Brand.leaf).frame(width: 14, height: 14)
            if let p = store.problems.first { Text(p).lineLimit(2) }
            else if let t = store.lastSync { Text("Live. Updated \(t.formatted(date: .omitted, time: .shortened))") }
        }
        .font(.small).foregroundStyle(.white.opacity(0.65)).padding(.horizontal, Brand.edge)
    }
}

struct Shelf<Content: View>: View {
    let title: String
    let badge: Int
    /// The cards' height. A lazy row made during a fast scroll can be measured empty and stay that way without it.
    let height: CGFloat
    let content: Content
    init(_ title: String, badge: Int = 0, height: CGFloat, @ViewBuilder content: () -> Content) { self.title = title; self.badge = badge; self.height = height; self.content = content() }
    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack(spacing: 18) { Text(title).font(.shelf); if badge > 0 { UnreadBadge(text: "\(badge) new") } }.padding(.horizontal, Brand.edge)
            ScrollView(.horizontal) { LazyHStack(alignment: .top, spacing: 40) { content }.frame(minHeight: height, alignment: .top).padding(.horizontal, Brand.edge).padding(.vertical, 18) }
                .scrollClipDisabled().shelfFocus()
        }
    }
}

struct KPIStrip: View {
    let kpis: StudioKPIs
    var body: some View {
        HStack(spacing: 28) {
            tile("Active leads", "\(kpis.activeLeads)", "person.badge.plus", Color(hex: ProjectStage.lead.hexColor))
            tile("Pending proposals", "\(kpis.pendingProposals)", "paperplane", Color(hex: ProjectStage.proposalSent.hexColor), extra: kpis.pendingValue > 0 ? Money.short(kpis.pendingValue) : nil)
            tile("Homeowner approvals", "\(kpis.approvals)", "checkmark.seal", Brand.lime)
            tile("Recent visits", "\(kpis.recentVisits)", "figure.walk", Color(hex: ProjectStage.siteVisit.hexColor))
        }
    }
    private func tile(_ name: String, _ value: String, _ symbol: String, _ color: Color, extra: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 14) { Image(systemName: symbol).foregroundStyle(color); Text(name).foregroundStyle(.white.opacity(0.78)).lineLimit(1).minimumScaleFactor(0.85) }.font(.small)
            HStack(alignment: .firstTextBaseline, spacing: 18) {
                Text(value).font(.system(size: 60, weight: .bold)).monospacedDigit().contentTransition(.numericText())
                if let extra { Text(extra).font(.cardTitle).foregroundStyle(color) }
            }
        }
        .padding(.horizontal, 32).padding(.vertical, 26).frame(maxWidth: .infinity, alignment: .leading).glass()
        .accessibilityElement(children: .combine)
        .animation(Brand.spring, value: value)
    }
}

/// A project as a parallax picture card.
struct ProjectTile: View {
    let card: ProjectCard
    var width: CGFloat = 520
    @Environment(AppModel.self) private var app
    var body: some View {
        Button { app.open(card) } label: {
            VStack(alignment: .leading, spacing: 0) {
                CoverPicture(card: card)
                    .frame(width: width, height: width * 9 / 16)
                    .overlay(alignment: .topTrailing) { if app.store.unreadProjectIDs.contains(card.id) { UnreadBadge(text: "New visit").padding(16) } }
                    .overlay(alignment: .bottomLeading) { StageChip(stage: card.stage).padding(16) }
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .modifier(FocusRing())
                    .hoverEffect(.highlight)
                VStack(alignment: .leading, spacing: 5) {
                    Text(card.name).font(.cardTitle).lineLimit(1)
                    HStack {
                        Text(card.subtitle.isEmpty ? Date(timeIntervalSince1970: card.modified / 1000).formatted(date: .abbreviated, time: .omitted) : card.subtitle).lineLimit(1)
                        Spacer(minLength: 12)
                        if let e = card.estimate, e > 0 { Text(Money.short(e)).foregroundStyle(Brand.lime).fixedSize() }
                    }
                    .font(.small).foregroundStyle(.white.opacity(0.72))
                }
                .padding(.top, 20).frame(width: width, alignment: .leading)
            }
        }
        .buttonStyle(.borderless)
        .accessibilityIdentifier("project-\(card.id)")
        .accessibilityLabel("\(card.name), \(card.stage.label)")
    }
}

struct LeadCard: View {
    let lead: WebsiteLead
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 12) {
                HStack { Text(lead.name.isEmpty ? "New request" : lead.name).font(.cardTitle).lineLimit(1); Spacer(); if lead.isUnread { UnreadBadge() } }
                Text([lead.service, lead.bestAddress.address].filter { !$0.isEmpty }.joined(separator: " · ")).font(.small).foregroundStyle(Brand.lime).lineLimit(1)
                Text(lead.summary.isEmpty ? lead.message : lead.summary).font(.small).foregroundStyle(.white.opacity(0.8)).lineLimit(3).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                HStack(spacing: 18) {
                    if let d = lead.receivedAt { Text(d.formatted(.relative(presentation: .named))) }
                    if lead.photosAttached > 0 { Label("\(lead.photosAttached)", systemImage: "photo") }
                    if !lead.budget.isEmpty { Text(lead.budget).lineLimit(1) }
                }
                .font(.system(size: 23, weight: .medium)).foregroundStyle(.white.opacity(0.62))
            }
            .padding(30).frame(width: 560, height: 290, alignment: .topLeading)
        }
        .buttonStyle(PanelStyle())
    }
}

struct VisitCard: View {
    let visit: FieldVisitRecord
    let project: ProjectCard?
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 14) {
                HStack { Image(systemName: "figure.walk.motion").font(.system(size: 40)).foregroundStyle(Color(hex: ProjectStage.siteVisit.hexColor)); Spacer(); if FieldVisits.isUnread(visit) { UnreadBadge() } }
                Text(visit.title.isEmpty ? "Site visit" : visit.title).font(.cardTitle).lineLimit(2).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Text([project?.stage.label, visit.updatedAt?.formatted(.relative(presentation: .named))].compactMap { $0 }.joined(separator: " · ")).font(.small).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
            }
            .padding(30).frame(width: 440, height: 240, alignment: .topLeading)
        }
        .buttonStyle(PanelStyle())
    }
}

/// A visit that hasn't become a project yet: what came in, and where to open it.
struct VisitView: View {
    let visit: FieldVisitRecord
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var photos: [(id: String, picture: Picture)] = []
    @State private var problem: String?
    @State private var loading = true
    var body: some View {
        VStack(alignment: .leading, spacing: 30) {
            Eyebrow("Field visit")
            Text(visit.title.isEmpty ? "Site visit" : visit.title).font(.screen).lineLimit(2)
            Text("Open this visit once in the web, Mac or Windows app to turn it into a project. Until then its photos are here.").font(.read).foregroundStyle(.white.opacity(0.75))
            if loading { HStack(spacing: 20) { ProgressView(); Text("Getting the visit’s photos").font(.read) } }
            if let problem { Text(problem).font(.read).foregroundStyle(Brand.leaf) }
            if !loading, photos.isEmpty, problem == nil { Text("This visit has no photos.").font(.read) }
            ScrollView(.horizontal) {
                LazyHStack(spacing: 40) {
                    ForEach(Array(photos.enumerated()), id: \.element.id) { i, p in
                        Button {} label: {
                            Fill(picture: p.picture).frame(width: 760, height: 500).clipShape(RoundedRectangle(cornerRadius: 22)).modifier(FocusRing()).hoverEffect(.highlight)
                                .overlay(alignment: .topLeading) { PhotoNumber(i + 1).padding(20) }
                        }.buttonStyle(.borderless).accessibilityLabel("Photo \(i + 1)")
                    }
                }.padding(24)
            }.scrollClipDisabled()
            Button("Done") { dismiss() }.buttonStyle(PillStyle())
            Spacer(minLength: 0)
        }
        .padding(Brand.edge).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .task {
            defer { loading = false }
            if app.isDemo { return }
            await app.store.markSeen(visit: visit)
            do {
                let s = try await app.accounts.session(), http = app.store.http, v = visit
                let zip = try await FieldVisits.download(uid: s.uid, visit: v, idToken: s.idToken, http: http)
                photos = try await Task.detached {
                    try FieldVisits.extractPackage(fromPackage: zip).photoIds.prefix(24).compactMap { id in
                        guard let d = try? FieldVisits.extractPhoto(id: id, fromPackage: zip).data, let p = ImageCoding.downsample(d, maxPixels: 1520) else { return nil }
                        return (id, p)
                    }
                }.value
            } catch { problem = error.localizedDescription }
        }
    }
}

struct PhotoNumber: View {
    let n: Int
    init(_ n: Int) { self.n = n }
    var body: some View {
        Text("\(n)").font(.system(size: 30, weight: .bold)).monospacedDigit().foregroundStyle(Brand.ink).frame(minWidth: 56, minHeight: 56).background(Circle().fill(Brand.leaf)).accessibilityLabel("Photo \(n)")
    }
}

/// A website lead in full: what the AI read out of the request, and concept ranges.
struct LeadView: View {
    let lead: WebsiteLead
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        HStack(alignment: .top, spacing: 60) {
            VStack(alignment: .leading, spacing: 24) {
                Eyebrow("Website lead")
                Text(lead.name.isEmpty ? "New request" : lead.name).font(.screen).lineLimit(2)
                if !lead.service.isEmpty { Text(lead.service).font(.shelf).foregroundStyle(Brand.lime).lineLimit(2) }
                fact("mappin.and.ellipse", lead.bestAddress.address)
                fact("phone", lead.phone)
                fact("envelope", lead.email)
                fact("dollarsign.circle", lead.budget)
                fact("calendar", lead.timeline)
                Spacer()
                Text("Accept or decline this lead on the web, Mac or Windows app.").font(.small).foregroundStyle(.white.opacity(0.65))
                Button("Done") { dismiss() }.buttonStyle(PillStyle(prominent: true))
            }
            .frame(width: 560, alignment: .leading)
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    if !lead.summary.isEmpty { block("Summary", [lead.summary]) }
                    if !lead.message.isEmpty { block("In their words", [lead.message]) }
                    if !lead.requestedWork.isEmpty { block("Work they asked for", lead.requestedWork.map { "• " + $0 }) }
                    if !lead.requirements.isEmpty { block("Requirements", [lead.requirements]) }
                    if !lead.photoReadings.isEmpty { block("What their photos show", lead.photoReadings.map { "Photo \($0.index + 1): \($0.description)" }) }
                    if !lead.openQuestions.isEmpty { block("Ask them", lead.openQuestions.map { "• " + $0 }) }
                    ForEach(lead.draft?.options ?? [], id: \.name) { c in block("\(c.tier.capitalized) concept: \(c.name)", [c.rangeText, c.summary] + c.scope.map { "• " + $0 }) }
                }
                .padding(20)
            }
        }
        .padding(Brand.edge)
        .task { if !app.isDemo { await app.store.markSeen(lead: lead) } }
    }
    @ViewBuilder private func fact(_ symbol: String, _ text: String) -> some View {
        if !text.isEmpty { HStack(spacing: 18) { Image(systemName: symbol).foregroundStyle(Brand.lime).frame(width: 40); Text(text).lineLimit(2) }.font(.read) }
    }
    private func block(_ title: String, _ lines: [String]) -> some View {
        Button {} label: {
            VStack(alignment: .leading, spacing: 12) {
                Text(title).font(.cardTitle).foregroundStyle(Brand.lime)
                ForEach(Array(lines.filter { !$0.isEmpty }.enumerated()), id: \.offset) { Text($0.element).font(.read).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true) }
            }
            .padding(32).frame(maxWidth: .infinity, alignment: .leading)
        }.buttonStyle(PanelStyle())
    }
}
