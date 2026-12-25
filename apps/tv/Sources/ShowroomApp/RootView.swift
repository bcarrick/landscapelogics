import SwiftUI
import CoreImage.CIFilterBuiltins
import UIKit
import ShowroomCore

private enum LLTheme {
    static let ink = Color(red: 0.035, green: 0.075, blue: 0.065)
    static let pine = Color(red: 0.07, green: 0.18, blue: 0.14)
    static let leaf = Color(red: 0.71, green: 0.95, blue: 0.23)
    static let teal = Color(red: 0.04, green: 0.62, blue: 0.77)
    static let card = Color.white.opacity(0.075)
    static let secondary = Color.white.opacity(0.66)
}

private enum TVTab: Hashable { case home, projects, proposals, catalog, ambient, settings }

struct RootView: View {
    @EnvironmentObject private var store: AppStore
    @State private var selection: TVTab = .home

    var body: some View {
        Group {
            if store.session == nil {
                SignInView()
            } else {
                TabView(selection: $selection) {
                    NavigationStack { HomeHubView() }
                        .tabItem { Label("Home", systemImage: "house.fill") }.tag(TVTab.home)
                    NavigationStack { ProjectsView() }
                        .tabItem { Label("Projects", systemImage: "square.grid.2x2.fill") }.tag(TVTab.projects)
                    NavigationStack { ProposalsView() }
                        .tabItem { Label("Proposals", systemImage: "doc.text.fill") }.tag(TVTab.proposals)
                    NavigationStack { CatalogView() }
                        .tabItem { Label("Catalog", systemImage: "leaf.fill") }.tag(TVTab.catalog)
                    NavigationStack { AmbientView() }
                        .tabItem { Label("Showcase", systemImage: "sparkles.tv") }.tag(TVTab.ambient)
                    NavigationStack { SettingsView() }
                        .tabItem { Label("Settings", systemImage: "gearshape.fill") }.tag(TVTab.settings)
                }
                .tint(LLTheme.leaf)
                .task {
                    await store.refreshNow()
                    while !Task.isCancelled {
                        try? await Task.sleep(for: .seconds(30))
                        guard !Task.isCancelled else { break }
                        await store.refreshNow()
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if store.isRefreshing {
                        Label("Syncing", systemImage: "arrow.triangle.2.circlepath")
                            .font(.caption.weight(.semibold)).padding(.horizontal, 18).padding(.vertical, 10)
                            .background(.ultraThinMaterial, in: Capsule()).padding(30)
                    }
                }
            }
        }
        .preferredColorScheme(.dark)
        .background(LLTheme.ink.ignoresSafeArea())
        .alert("Landscape Logics", isPresented: Binding(get: { store.errorMessage != nil }, set: { if !$0 { store.dismissError() } })) {
            Button("OK", role: .cancel) { store.dismissError() }
        } message: { Text(store.errorMessage ?? "") }
    }
}

private struct SignInView: View {
    @EnvironmentObject private var store: AppStore
    var body: some View {
        ZStack {
            BotanicalBackdrop()
            HStack(spacing: 72) {
                VStack(alignment: .leading, spacing: 24) {
                    BrandLockup()
                    Text("Your design room,\non the big screen.")
                        .font(.system(size: 56, weight: .bold, design: .rounded)).lineSpacing(2)
                    Text("Sign in once with Google. Your private projects stay protected by the same Landscape Logics account rules used on web and Mac.")
                        .font(.system(size: 25)).foregroundStyle(LLTheme.secondary).frame(maxWidth: 680, alignment: .leading)
                    if !store.statusMessage.isEmpty { Text(store.statusMessage).font(.title3).foregroundStyle(LLTheme.leaf) }
                    HStack(spacing: 20) {
                        Button { store.signIn() } label: {
                            Label(store.isSigningIn ? "Connecting…" : "Sign in with Google", systemImage: "person.crop.circle.badge.checkmark")
                                .font(.title3.weight(.semibold)).padding(.horizontal, 28).padding(.vertical, 18)
                        }
                        .buttonStyle(.borderedProminent).tint(LLTheme.leaf).disabled(store.isSigningIn)
                        if store.challenge != nil { Button("Cancel") { store.cancelSignIn() }.buttonStyle(.bordered) }
                    }
                    Text("No password entry on the TV. Use the short code on a phone or computer.")
                        .font(.callout).foregroundStyle(LLTheme.secondary)
                }
                .frame(maxWidth: 760, alignment: .leading)
                if let challenge = store.challenge {
                    VStack(spacing: 22) {
                        TVQRCode(payload: challenge.verificationURL.absoluteString)
                            .frame(width: 250, height: 250).padding(20)
                            .background(.white, in: RoundedRectangle(cornerRadius: 28))
                        Text(challenge.userCode).font(.system(size: 38, weight: .bold, design: .monospaced)).tracking(7)
                        Text(challenge.verificationURL.absoluteString).font(.title3).foregroundStyle(LLTheme.secondary)
                            .multilineTextAlignment(.center)
                        Text("This code expires in about \(max(1, challenge.expiresIn / 60)) minutes")
                            .font(.callout).foregroundStyle(LLTheme.secondary)
                    }
                    .padding(34).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 32))
                }
            }
            .padding(.horizontal, 88).padding(.vertical, 64)
        }
    }
}

private struct HomeHubView: View {
    @EnvironmentObject private var store: AppStore
    @State private var search = ""
    @State private var leadFilter = "All"

    private var filteredLeads: [LeadCard] {
        let all = store.showroom.leads.filter { lead in
            leadFilter == "All" || lead.status.localizedCaseInsensitiveContains(leadFilter)
        }
        guard !search.isEmpty else { return all }
        return all.filter { "\($0.name) \($0.address) \($0.email) \($0.summary)".localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        ZStack {
            BotanicalBackdrop()
            ScrollView {
                VStack(alignment: .leading, spacing: 34) {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 14) {
                            BrandLockup()
                            Text(store.presentationMode ? "Welcome to the design." : "Your design room is ready.")
                                .font(.system(size: 52, weight: .bold, design: .rounded))
                            Text(store.presentationMode ? "Explore what’s possible for your property." : "Projects, proposals and field notes. All in one place.")
                                .font(.title2).foregroundStyle(LLTheme.secondary)
                        }
                        Spacer()
                        if let featured = store.showroom.projects.first,
                           let image = store.showroom.media[featured.id]?.first {
                            RemotePhoto(media: image, caption: "\(featured.name) · \(image.name)")
                                .frame(width: 460, height: 230)
                        }
                        Menu {
                            Button(store.presentationMode ? "End client presentation" : "Client presentation mode") { store.presentationMode.toggle() }
                            Button("Refresh now") { Task { await store.refreshNow() } }
                            Button("Switch account / sign out", role: .destructive) { store.signOut() }
                        } label: {
                            Label(store.presentationMode ? "Presentation mode on" : "Account & display", systemImage: "person.crop.circle")
                                .font(.headline).padding(18).background(LLTheme.card, in: Capsule())
                        }.buttonStyle(.plain)
                    }
                    if !store.presentationMode {
                        HStack(spacing: 18) {
                            KPI(title: "Active projects", value: "\(store.showroom.projects.count)", icon: "square.grid.2x2.fill", accent: LLTheme.leaf)
                            KPI(title: "New leads", value: "\(store.showroom.leads.filter { $0.status == "new" }.count)", icon: "person.badge.plus", accent: LLTheme.teal)
                            KPI(title: "Awaiting decision", value: "\(store.showroom.pendingProposalCount)", icon: "doc.text", accent: .orange)
                            KPI(title: "Field visits", value: "\(store.showroom.visits.count)", badge: store.showroom.unreadVisitCount, icon: "camera.viewfinder", accent: LLTheme.teal)
                        }
                    }
                    ProjectShelf(title: store.presentationMode ? "Recent properties" : "Active projects", projects: Array(store.showroom.projects.prefix(8)))
                    if !store.presentationMode {
                        HStack(alignment: .center, spacing: 24) {
                            SectionHeading(title: "Incoming leads", subtitle: "Sorted newest first")
                            Spacer()
                            TextField("Search or dictate", text: $search).font(.title3).frame(width: 420)
                            FilterPills(options: ["All", "New", "Site Visit", "Designing", "Proposal Sent", "Approved"], selection: $leadFilter)
                        }
                        if filteredLeads.isEmpty { EmptyState(title: "No matching leads", detail: "New website inquiries will appear here.", icon: "tray") }
                        else {
                            ScrollView(.horizontal) {
                                HStack(spacing: 20) {
                                    ForEach(filteredLeads.prefix(8)) { lead in LeadCardView(lead: lead) }
                                }.padding(.vertical, 8)
                            }
                        }
                        FieldVisitShelf(visits: Array(store.showroom.visits.prefix(8)))
                        ProposalShelf(proposals: Array(store.showroom.proposals.prefix(4)))
                    }
                    HStack { Label(store.connectionLabel, systemImage: "checkmark.icloud"); Spacer(); Text("Updated every 30 seconds") }
                        .font(.footnote).foregroundStyle(LLTheme.secondary).padding(.top, 4)
                }
                .padding(.horizontal, 76).padding(.vertical, 50)
            }
        }
        .navigationTitle("Landscape Logics")
        .searchable(text: $search, prompt: "Search projects and leads — dictation available")
    }
}

private struct ProjectsView: View {
    @EnvironmentObject private var store: AppStore
    @State private var search = ""
    @State private var stage = "All"
    private let stages = ["All", "New Lead", "Site Visit", "Designing", "Proposal Sent", "Approved"]

    private var filtered: [ProjectCard] {
        store.showroom.projects.filter { project in
            (stage == "All" || project.stage.localizedCaseInsensitiveContains(stage)) &&
            (search.isEmpty || "\(project.name) \(project.address) \(project.clientName)".localizedCaseInsensitiveContains(search))
        }
    }

    var body: some View {
        ZStack { BotanicalBackdrop()
            ScrollView { VStack(alignment: .leading, spacing: 28) {
                SectionHeading(title: "Projects", subtitle: "Live from your private Landscape Logics account")
                TextField("Search or dictate by project, client or address", text: $search).font(.title2)
                FilterPills(options: stages, selection: $stage)
                if filtered.isEmpty { EmptyState(title: "No projects found", detail: "Try another search or filter.", icon: "magnifyingglass") }
                else { ProjectGrid(projects: filtered) }
            }.padding(.horizontal, 76).padding(.vertical, 46) }
        }.navigationTitle("Projects")
    }
}

private struct ProjectGrid: View {
    let projects: [ProjectCard]
    private let columns = [GridItem(.flexible(), spacing: 22), GridItem(.flexible(), spacing: 22), GridItem(.flexible(), spacing: 22)]
    var body: some View {
        LazyVGrid(columns: columns, alignment: .leading, spacing: 22) {
            ForEach(projects) { project in NavigationLink(destination: ProjectDetailView(project: project)) { ProjectTile(project: project) }.buttonStyle(.plain) }
        }
    }
}

private struct ProjectShelf: View {
    @EnvironmentObject private var store: AppStore
    let title: String
    let projects: [ProjectCard]
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack { SectionHeading(title: title, subtitle: "Updated most recently"); Spacer(); Text("\(projects.count) shown").foregroundStyle(LLTheme.secondary) }
            if projects.isEmpty { EmptyState(title: "Your first project is waiting", detail: "Projects saved in Studio will show up here automatically.", icon: "leaf") }
            else {
                ScrollView(.horizontal) { HStack(spacing: 20) {
                    ForEach(projects) { project in NavigationLink(destination: ProjectDetailView(project: project)) { ProjectTile(project: project) }.buttonStyle(.plain) }
                }.padding(.vertical, 8) }
            }
        }
    }
}

private struct ProjectTile: View {
    @EnvironmentObject private var store: AppStore
    let project: ProjectCard
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ZStack(alignment: .bottomLeading) {
                RoundedRectangle(cornerRadius: 22).fill(LinearGradient(colors: [LLTheme.pine, Color(red: 0.08, green: 0.34, blue: 0.26), Color(red: 0.1, green: 0.18, blue: 0.22)], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .overlay(alignment: .topTrailing) { Image(systemName: "leaf.fill").font(.system(size: 38)).foregroundStyle(LLTheme.leaf.opacity(0.8)).padding(24) }
                    .frame(width: 330, height: 145)
                VStack(alignment: .leading, spacing: 5) {
                    Text(project.clientName.isEmpty ? "Landscape plan" : project.clientName.uppercased()).font(.caption.weight(.bold)).tracking(1.2).foregroundStyle(LLTheme.leaf)
                    Text(project.address.isEmpty ? "Property design" : project.address).font(.title3.weight(.semibold)).lineLimit(1)
                }.padding(20)
            }
            Text(project.name).font(.title2.weight(.bold)).lineLimit(1)
            if !store.presentationMode { HStack { Label(project.stage, systemImage: "circle.grid.2x2"); Spacer(); Text("\(project.objectCount) elements") }.font(.callout).foregroundStyle(LLTheme.secondary) }
        }
        .frame(width: 330, alignment: .leading)
        .padding(14).background(LLTheme.card, in: RoundedRectangle(cornerRadius: 28))
        .contentShape(RoundedRectangle(cornerRadius: 28)).hoverEffect(.highlight)
    }
}

private struct ProjectDetailView: View {
    @EnvironmentObject private var store: AppStore
    let project: ProjectCard
    @State private var showBeforeAfter = false

    private var images: [ShowroomMedia] { store.showroom.media[project.id, default: []] }
    private var notes: [FieldSummaryCard] { store.showroom.summaries[project.id, default: []] }
    private var numberedFieldPhotos: [NumberedFieldPhoto] {
        var seen = Set<String>()
        return notes.prefix(5).flatMap { FieldPhotoMapper.map(summary: $0, media: images) }
            .filter { seen.insert($0.id).inserted }
    }

    var body: some View {
        ZStack { BotanicalBackdrop()
            ScrollView { VStack(alignment: .leading, spacing: 30) {
                HStack(alignment: .top, spacing: 40) {
                    VStack(alignment: .leading, spacing: 16) {
                        BrandLockup()
                        Text(project.name).font(.system(size: 50, weight: .bold, design: .rounded))
                        Text(project.address.isEmpty ? "Address not provided" : project.address).font(.title2).foregroundStyle(LLTheme.secondary)
                        if !store.presentationMode {
                            Label("\(project.clientName.isEmpty ? "Client not linked" : project.clientName) · \(project.stage)", systemImage: "person")
                                .font(.title3).foregroundStyle(LLTheme.secondary)
                            if let amount = project.estimate { Text(amount, format: .currency(code: "USD")).font(.largeTitle.bold()).foregroundStyle(LLTheme.leaf) }
                        }
                        Toggle("Client presentation mode", isOn: $store.presentationMode).font(.title3).tint(LLTheme.leaf).frame(maxWidth: 420)
                    }.frame(maxWidth: 680, alignment: .leading)
                    VStack(alignment: .leading, spacing: 16) {
                        SectionHeading(title: "Property & plan", subtitle: "Saved design overview")
                        HStack(spacing: 22) { StatChip(label: "Design elements", value: "\(project.objectCount)", icon: "square.3.layers.3d"); StatChip(label: "Media", value: "\(images.count)", icon: "photo") }
                        Text("Site plan / aerial imagery is shown in the linked design on Landscape Logics Studio. This TV overview reports the current saved project, not an editable 3D scene.")
                            .font(.body).foregroundStyle(LLTheme.secondary).fixedSize(horizontal: false, vertical: true)
                        if !store.presentationMode {
                            Button { store.generateConcept(for: project) } label: {
                                Label(store.isGenerating ? "Asking the design assistant…" : "Design with AI", systemImage: "sparkles")
                                    .font(.title3.weight(.semibold)).padding(.horizontal, 24).padding(.vertical, 16)
                            }.buttonStyle(.borderedProminent).tint(LLTheme.leaf).disabled(store.isGenerating)
                        }
                    }.padding(28).frame(maxWidth: 650, alignment: .leading).background(LLTheme.card, in: RoundedRectangle(cornerRadius: 28))
                }
                if !store.generatedConcept.isEmpty {
                    VStack(alignment: .leading, spacing: 14) {
                        SectionHeading(title: "AI design concept", subtitle: "A written concept, not a 3D render or saved design")
                        Text(store.generatedConcept).font(.title3).lineSpacing(6)
                    }.padding(30).background(LLTheme.card, in: RoundedRectangle(cornerRadius: 26))
                }
                if !notes.isEmpty {
                    VStack(alignment: .leading, spacing: 15) {
                        SectionHeading(title: "Field walk & talk", subtitle: "Reviewed Field summaries · newest first")
                        ForEach(notes.prefix(5)) { note in
                            VStack(alignment: .leading, spacing: 8) {
                                Text(note.reviewedAt?.formatted(date: .abbreviated, time: .shortened) ?? "Reviewed field notes").font(.caption.weight(.bold)).foregroundStyle(LLTheme.leaf)
                                Text(note.text).font(.title3).lineSpacing(4)
                            }.padding(20).frame(maxWidth: .infinity, alignment: .leading).background(LLTheme.card, in: RoundedRectangle(cornerRadius: 18))
                        }
                    }
                }
                if !numberedFieldPhotos.isEmpty {
                    VStack(alignment: .leading, spacing: 16) {
                        SectionHeading(title: "Photos referenced in Field notes", subtitle: "Matched by explicit photo number in the reviewed brief and saved media name")
                        ScrollView(.horizontal) { HStack(spacing: 20) {
                            ForEach(numberedFieldPhotos) { photo in
                                RemotePhoto(media: photo.media, caption: "Field photo \(photo.number)").frame(width: 330, height: 210)
                            }
                        }.padding(.vertical, 8) }
                    }
                }
                if images.isEmpty { EmptyState(title: "No saved project photos yet", detail: "Renders and site photos synced to this project appear here.", icon: "photo") }
                else {
                    VStack(alignment: .leading, spacing: 18) {
                        HStack { SectionHeading(title: "Design gallery", subtitle: "Private project media from Firebase Storage"); Spacer(); Button(showBeforeAfter ? "Show all media" : "Compare recent media") { showBeforeAfter.toggle() }.buttonStyle(.bordered).disabled(images.count < 2) }
                        if showBeforeAfter, let latest = images.first, let previous = images.dropFirst().first {
                            HStack(spacing: 24) {
                                VStack(alignment: .leading, spacing: 10) { Text("Latest saved media").font(.headline); RemotePhoto(media: latest, caption: latest.name).frame(width: 390, height: 240) }
                                VStack(alignment: .leading, spacing: 10) { Text("Previous saved media").font(.headline); RemotePhoto(media: previous, caption: previous.name).frame(width: 390, height: 240) }
                            }
                        } else {
                            ScrollView(.horizontal) { HStack(spacing: 20) {
                                ForEach(images.prefix(12)) { image in RemotePhoto(media: image, caption: image.name).frame(width: 390, height: 240) }
                            }.padding(.vertical, 8) }
                        }
                    }
                }
                if !store.presentationMode { Label("Internal pipeline and private project notes are hidden in Client Presentation Mode.", systemImage: "lock.shield").font(.callout).foregroundStyle(LLTheme.secondary) }
            }.padding(.horizontal, 76).padding(.vertical, 42) }
        }.navigationTitle(project.name)
    }
}

private struct ProposalsView: View {
    @EnvironmentObject private var store: AppStore
    var body: some View {
        ZStack { BotanicalBackdrop()
            ScrollView { VStack(alignment: .leading, spacing: 28) {
                SectionHeading(title: "Proposals & approvals", subtitle: "The homeowner’s decision snapshot is live across devices")
                if store.showroom.proposals.isEmpty { EmptyState(title: "No active proposal links", detail: "Share with Homeowner links created in Studio appear here.", icon: "doc.text") }
                else {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 24), GridItem(.flexible(), spacing: 24)], spacing: 24) {
                        ForEach(store.showroom.proposals) { proposal in NavigationLink(destination: ProposalDetailView(proposal: proposal)) { ProposalTile(proposal: proposal) }.buttonStyle(.plain) }
                    }
                }
            }.padding(.horizontal, 76).padding(.vertical, 46) }
        }.navigationTitle("Proposals")
    }
}

private struct ProposalShelf: View {
    let proposals: [ProposalCard]
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SectionHeading(title: "Homeowner decisions", subtitle: "Share links, favorites and approvals")
            if proposals.isEmpty { EmptyState(title: "No active proposal links", detail: "Share a design from Studio to enable instant phone handoff.", icon: "paperplane") }
            else { ScrollView(.horizontal) { HStack(spacing: 18) { ForEach(proposals) { proposal in NavigationLink(destination: ProposalDetailView(proposal: proposal)) { ProposalTile(proposal: proposal).frame(width: 470) }.buttonStyle(.plain) } }.padding(.vertical, 8) } }
        }
    }
}

private struct ProposalTile: View {
    let proposal: ProposalCard
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack { Image(systemName: "doc.text.image").font(.largeTitle).foregroundStyle(LLTheme.leaf); Spacer(); if proposal.revoked { StatusPill(label: "Off", tint: .gray) } else if proposal.decisionKind == "approve" { StatusPill(label: "Approved", tint: LLTheme.leaf) } else { StatusPill(label: proposal.decisionKind == "favorite" ? "Favorite selected" : "Awaiting choice", tint: LLTheme.teal) } }
            Text(proposal.title).font(.title2.bold()).lineLimit(2)
            Text(proposal.clientName.isEmpty ? "Client proposal" : proposal.clientName).font(.title3).foregroundStyle(LLTheme.secondary)
            HStack { Text("\(proposal.options.count) options"); Spacer(); Text(proposal.showPrices ? "Prices shown" : "Private pricing") }.font(.callout).foregroundStyle(LLTheme.secondary)
        }.padding(24).frame(maxWidth: .infinity, alignment: .leading).background(LLTheme.card, in: RoundedRectangle(cornerRadius: 26)).hoverEffect(.highlight)
    }
}

private struct ProposalDetailView: View {
    let proposal: ProposalCard
    var body: some View {
        ZStack { BotanicalBackdrop()
            ScrollView { HStack(alignment: .top, spacing: 56) {
                VStack(alignment: .leading, spacing: 24) {
                    Text(proposal.title).font(.system(size: 46, weight: .bold, design: .rounded))
                    Text(proposal.clientName).font(.title2).foregroundStyle(LLTheme.secondary)
                    if let decision = proposal.decisionKind {
                        Label(decision == "approve" ? "Homeowner approved" : "Homeowner favorite", systemImage: decision == "approve" ? "checkmark.seal.fill" : "heart.fill")
                            .font(.title2.weight(.bold)).foregroundStyle(LLTheme.leaf)
                        if let id = proposal.decisionOptionID, let option = proposal.options.first(where: { $0.id == id }) { Text(option.label).font(.title3) }
                        if let date = proposal.decisionUpdatedAt { Text(date.formatted(date: .abbreviated, time: .shortened)).font(.callout).foregroundStyle(LLTheme.secondary) }
                    } else { Text("No homeowner decision yet").font(.title2).foregroundStyle(LLTheme.secondary) }
                    if !proposal.feedback.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Homeowner feedback").font(.title2.bold())
                            ForEach(Array(proposal.feedback.prefix(8).enumerated()), id: \.offset) { _, comment in
                                Text(comment).font(.title3).lineSpacing(4).padding(16)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(LLTheme.card, in: RoundedRectangle(cornerRadius: 16))
                            }
                        }.frame(maxWidth: 760, alignment: .leading)
                    }
                    ForEach(proposal.options) { option in
                        VStack(alignment: .leading, spacing: 9) {
                            HStack { Text(option.label).font(.title2.bold()); Spacer(); Text(option.tier.capitalized).font(.callout).foregroundStyle(LLTheme.leaf) }
                            if proposal.showPrices, let total = option.total { Text(total, format: .currency(code: "USD")).font(.title3.weight(.semibold)) }
                            ForEach(option.highlights, id: \.self) { row in Text("•  \(row)").font(.callout).foregroundStyle(LLTheme.secondary) }
                        }.padding(20).frame(maxWidth: 760, alignment: .leading).background(LLTheme.card, in: RoundedRectangle(cornerRadius: 20))
                    }
                }.frame(maxWidth: 800, alignment: .leading)
                VStack(spacing: 20) {
                    TVQRCode(payload: proposal.url.absoluteString).frame(width: 260, height: 260).padding(16).background(.white, in: RoundedRectangle(cornerRadius: 28))
                    Text("Scan to open the proposal on your phone").font(.title3.weight(.semibold)).multilineTextAlignment(.center)
                    Text(proposal.url.absoluteString).font(.caption).foregroundStyle(LLTheme.secondary).multilineTextAlignment(.center)
                    Button("Open proposal link") { UIApplication.shared.open(proposal.url) }.buttonStyle(.bordered)
                    Text("The QR opens the existing secure homeowner page. Homeowners can choose an option, leave feedback, and use the proposal’s available download actions.").font(.callout).foregroundStyle(LLTheme.secondary).multilineTextAlignment(.center).frame(maxWidth: 360)
                }.padding(28).frame(maxWidth: 430).background(LLTheme.card, in: RoundedRectangle(cornerRadius: 28))
            }.padding(.horizontal, 76).padding(.vertical, 44) }
        }.navigationTitle("Homeowner handoff")
    }

}

private struct FieldVisitShelf: View {
    let visits: [FieldVisitCard]
    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            SectionHeading(title: "Field visits", subtitle: "Notes from the site, synced from Landscape Logics Field")
            if visits.isEmpty { EmptyState(title: "No Field visits yet", detail: "Phone visits synced to your account will appear here.", icon: "camera.viewfinder") }
            else { ScrollView(.horizontal) { HStack(spacing: 18) {
                ForEach(visits) { visit in
                    VStack(alignment: .leading, spacing: 13) {
                        HStack { Image(systemName: "camera.viewfinder").font(.title); Spacer(); if visit.unread { Circle().fill(LLTheme.teal).frame(width: 15, height: 15).shadow(color: LLTheme.teal, radius: 8) } }
                        Text(visit.title).font(.title2.bold()).lineLimit(1)
                        Text("Revision \(visit.revision) · \(visit.updatedAt?.formatted(date: .abbreviated, time: .shortened) ?? "Recently updated")").font(.callout).foregroundStyle(LLTheme.secondary)
                        if let id = visit.linkedProjectID { Text("Linked project \(id)").font(.caption).foregroundStyle(LLTheme.secondary).lineLimit(1) }
                    }.padding(22).frame(width: 410, height: 170, alignment: .leading).background(LLTheme.card, in: RoundedRectangle(cornerRadius: 24))
                }
            }.padding(.vertical, 8) } }
        }
    }
}

private struct LeadCardView: View {
    let lead: LeadCard
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack { Text(lead.status.replacingOccurrences(of: "_", with: " ").capitalized).font(.caption.weight(.bold)).foregroundStyle(LLTheme.leaf); Spacer(); Image(systemName: "person.crop.circle.badge.plus").foregroundStyle(LLTheme.teal) }
            Text(lead.name).font(.title2.bold()).lineLimit(1)
            Text(lead.address.isEmpty ? lead.email : lead.address).font(.callout).foregroundStyle(LLTheme.secondary).lineLimit(1)
            Text(lead.summary.isEmpty ? lead.request : lead.summary).font(.callout).lineLimit(3).foregroundStyle(.white.opacity(0.84))
            if let created = lead.createdAt { Text(created.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(LLTheme.secondary) }
        }.padding(22).frame(width: 440, height: 220, alignment: .leading).background(LLTheme.card, in: RoundedRectangle(cornerRadius: 24))
    }
}

private struct CatalogView: View {
    @State private var category = CatalogKind.plants
    @State private var query = ""
    private var entries: [CatalogEntry] { CatalogLoader.load(category: category).filter { query.isEmpty || "\($0.title) \($0.subtitle) \($0.detail)".localizedCaseInsensitiveContains(query) } }
    var body: some View {
        ZStack { BotanicalBackdrop()
            ScrollView { VStack(alignment: .leading, spacing: 26) {
                SectionHeading(title: "Landscape Logics catalog", subtitle: "Native procedural catalogs · 403 plants · 220 objects · 270 materials")
                Picker("Catalog", selection: $category) { ForEach(CatalogKind.allCases) { Text($0.label).tag($0) } }.pickerStyle(.segmented).frame(maxWidth: 780)
                TextField("Search the catalog", text: $query).font(.title2)
                if entries.isEmpty { EmptyState(title: "Catalog data unavailable", detail: "The native catalog exports need to be bundled with this build.", icon: "leaf") }
                else {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 20), GridItem(.flexible(), spacing: 20), GridItem(.flexible(), spacing: 20)], spacing: 20) {
                        ForEach(entries) { entry in CatalogTile(entry: entry, symbol: category.symbol) }
                    }
                }
            }.padding(.horizontal, 76).padding(.vertical, 45) }
        }.navigationTitle("Catalog")
    }
}

private enum CatalogKind: String, CaseIterable, Identifiable { case plants, objects, materials
    var id: String { rawValue }; var label: String { rawValue.capitalized }
    var symbol: String { switch self { case .plants: "leaf.fill"; case .objects: "chair.lounge.fill"; case .materials: "square.3.layers.3d" } }
}

private struct CatalogEntry: Identifiable {
    let id: String; let title: String; let subtitle: String; let detail: String
}

private enum CatalogLoader {
    static func load(category: CatalogKind) -> [CatalogEntry] {
        let file: String = switch category { case .plants: "plants"; case .objects: "items"; case .materials: "materials" }
        guard let url = Bundle.main.url(forResource: file, withExtension: "json", subdirectory: "Catalogs"),
              let data = try? Data(contentsOf: url), let raw = try? JSONSerialization.jsonObject(with: data) else { return [] }
        let rows: [[String: Any]]
        if let object = raw as? [String: Any], let plants = object["plants"] as? [[String: Any]] { rows = plants }
        else if let list = raw as? [[String: Any]] { rows = list }
        else { return [] }
        return rows.compactMap { item in
            switch category {
            case .plants:
                guard let id = item["id"] as? String, let name = item["common"] as? String else { return nil }
                let botanical = item["botanical"] as? String ?? ""
                let zones = (item["zones"] as? [Int]).map { "Zones \($0.first ?? 0)–\($0.last ?? 0)" } ?? ""
                let sun = item["sun"] as? String ?? ""
                return CatalogEntry(id: id, title: name, subtitle: botanical, detail: [zones, sun.capitalized].filter { !$0.isEmpty }.joined(separator: " · "))
            case .objects:
                guard let id = item["id"] as? String, let name = item["name"] as? String else { return nil }
                let category = item["subcategory"] as? String ?? item["category"] as? String ?? "Object"
                let size = (item["size"] as? [Double]).map { $0.map { String(format: "%.1f", $0) }.joined(separator: " × ") + " m" } ?? ""
                return CatalogEntry(id: id, title: name, subtitle: category, detail: size)
            case .materials:
                let def = item["def"] as? [String: Any] ?? item
                guard let id = def["id"] as? String, let name = def["name"] as? String else { return nil }
                return CatalogEntry(id: id, title: name, subtitle: def["category"] as? String ?? "Material", detail: (def["tags"] as? [String] ?? []).prefix(4).joined(separator: " · "))
            }
        }.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }
}

private struct CatalogTile: View {
    let entry: CatalogEntry; let symbol: String
    var body: some View {
        HStack(alignment: .top, spacing: 18) {
            Image(systemName: symbol).font(.system(size: 28)).foregroundStyle(LLTheme.leaf).frame(width: 46, height: 46).background(LLTheme.pine, in: RoundedRectangle(cornerRadius: 13))
            VStack(alignment: .leading, spacing: 7) {
                Text(entry.title).font(.title3.bold()).lineLimit(2)
                Text(entry.subtitle).font(.callout).foregroundStyle(LLTheme.secondary).lineLimit(1)
                if !entry.detail.isEmpty { Text(entry.detail).font(.caption).foregroundStyle(LLTheme.leaf.opacity(0.9)).lineLimit(2) }
            }
        }.padding(18).frame(maxWidth: .infinity, minHeight: 118, alignment: .leading).background(LLTheme.card, in: RoundedRectangle(cornerRadius: 20)).hoverEffect(.highlight)
    }
}

private struct AmbientView: View {
    @EnvironmentObject private var store: AppStore
    @State private var running = false
        var items: [ShowroomMedia] { store.showroom.projects.flatMap { store.showroom.media[$0.id, default: []] }.filter { $0.kind == "photo" || $0.kind == "image" } }
    var body: some View {
        ZStack { BotanicalBackdrop()
            if running, !items.isEmpty {
                TimelineShowcase(items: items, running: $running)
            } else {
                VStack(spacing: 28) {
                    BrandLockup()
                    Text("Ambient showroom").font(.system(size: 58, weight: .bold, design: .rounded))
                    Text("A quiet, full-screen cycle of saved project imagery for a client room or office.").font(.title2).foregroundStyle(LLTheme.secondary).multilineTextAlignment(.center).frame(maxWidth: 900)
                    HStack(spacing: 20) {
                        Button { running = true } label: { Label("Start showcase", systemImage: "play.fill").font(.title2.weight(.semibold)).padding(20) }.buttonStyle(.borderedProminent).tint(LLTheme.leaf).disabled(items.isEmpty)
                        Text("\(items.count) photos and renders available").font(.callout).foregroundStyle(LLTheme.secondary)
                    }
                    if items.isEmpty { Text("Sync favorite or completed project imagery to Firebase Storage to begin.").font(.callout).foregroundStyle(LLTheme.secondary) }
                }.padding(72).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }.navigationTitle("Ambient showcase")
    }
}

private struct TimelineShowcase: View {
    let items: [ShowroomMedia]
    @Binding var running: Bool
    @State private var index = 0
    @State private var paused = false
    var body: some View {
        ZStack(alignment: .bottomLeading) {
            if !items.isEmpty { RemotePhoto(media: items[index % items.count], scale: 1.08, caption: "").ignoresSafeArea() }
            LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .center, endPoint: .bottom).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 9) {
                Text(items.isEmpty ? "Landscape Logics" : items[index % items.count].name).font(.system(size: 42, weight: .bold, design: .rounded))
                Text(paused ? "Showcase paused" : "Landscape Logics · Press Play/Pause to pause or resume").font(.title3).foregroundStyle(.white.opacity(0.78))
            }.padding(80)
            VStack {
                HStack {
                    Spacer()
                    Button(paused ? "Resume showcase" : "Pause showcase") { paused.toggle() }.buttonStyle(.bordered).padding(.top, 42)
                    Button("Exit showcase") { running = false }.buttonStyle(.bordered).padding(42)
                }
                Spacer()
            }
        }
        .onPlayPauseCommand { paused.toggle() }
        .task {
            while !Task.isCancelled && running {
                try? await Task.sleep(for: .seconds(12))
                guard !Task.isCancelled, running else { break }
                if !paused { withAnimation(.easeInOut(duration: 1.2)) { index = (index + 1) % max(items.count, 1) } }
            }
        }
    }
}

private struct SettingsView: View {
    @EnvironmentObject private var store: AppStore
    var body: some View {
        ZStack { BotanicalBackdrop()
            ScrollView { VStack(alignment: .leading, spacing: 26) {
                SectionHeading(title: "Settings & diagnostics", subtitle: "Account and routing information · read-only")
                HStack(spacing: 24) {
                    StatusCard(title: "Account", value: store.accountLabel, detail: "Verified Google account", icon: "person.crop.circle.fill", healthy: store.session?.emailVerified == true)
                    StatusCard(title: "Firebase", value: store.connectionLabel, detail: "Landscape Logics · \(TVCloudConfig.projectID)", icon: "checkmark.icloud.fill", healthy: store.lastRefresh != nil)
                    StatusCard(title: "AI callable", value: store.appCheckConfigured ? "App Check configured" : "Setup required", detail: "Live designGenerate uses Firebase auth and limited-use App Check.", icon: "sparkles", healthy: store.appCheckConfigured)
                }
                VStack(alignment: .leading, spacing: 16) {
                    Text("Studio features").font(.title2.bold())
                    Text("Uses your account’s saved feature flags where available. TV presentation controls do not modify account settings.").font(.callout).foregroundStyle(LLTheme.secondary)
                    ForEach(AccountSettingsSummary.featureLabels, id: \.0) { id, label in
                        let enabled = store.showroom.settings.featureToggles[id] ?? Self.defaults[id] ?? false
                        HStack { Image(systemName: enabled ? "checkmark.circle.fill" : "minus.circle").foregroundStyle(enabled ? LLTheme.leaf : LLTheme.secondary); Text(label).font(.title3); Spacer(); Text(enabled ? "On" : "Off").foregroundStyle(LLTheme.secondary) }
                            .padding(.vertical, 5)
                    }
                }.padding(26).frame(maxWidth: 950, alignment: .leading).background(LLTheme.card, in: RoundedRectangle(cornerRadius: 24))
                VStack(alignment: .leading, spacing: 16) {
                    Text("AI routing").font(.title2.bold())
                    ForEach(store.showroom.settings.routes, id: \.feature) { route in
                        HStack { Text(route.feature).font(.headline); Spacer(); Text("\(route.route.capitalized) · \(route.model)").foregroundStyle(LLTheme.secondary) }
                    }
                    Text("Fallback to Gemini: \(store.showroom.settings.fallbackToGemini ? "On" : "Off") · local timeout \(store.showroom.settings.localTimeoutMilliseconds / 1000)s")
                        .font(.callout).foregroundStyle(LLTheme.secondary)
                    Text("The local AI endpoint and API key stay server-side; this app does not read or store them.").font(.callout).foregroundStyle(LLTheme.secondary)
                }.padding(26).frame(maxWidth: 950, alignment: .leading).background(LLTheme.card, in: RoundedRectangle(cornerRadius: 24))
                HStack {
                    Button("Refresh data") { Task { await store.refreshNow() } }.buttonStyle(.bordered)
                    Button("Switch account / sign out", role: .destructive) { store.signOut() }.buttonStyle(.bordered)
                    Spacer(); Text("LL TV (Manus) · tvOS 18+").font(.footnote).foregroundStyle(LLTheme.secondary)
                }
            }.padding(.horizontal, 76).padding(.vertical, 44) }
        }.navigationTitle("Settings")
    }
    private static let defaults: [String: Bool] = ["propertyCapture": true, "presentation": true, "estimates": true, "construction": false, "analysis": false, "camera": false, "assistants": true, "precision": true, "fieldVisits": false]
}

private struct RemotePhoto: View {
    @EnvironmentObject private var store: AppStore
    let media: ShowroomMedia; var scale: CGFloat = 1; var caption: String
    @State private var data: Data?
    @State private var failed = false
    var body: some View {
        ZStack(alignment: .bottomLeading) {
            if let data, let image = UIImage(data: data) {
                Image(uiImage: image).resizable().scaledToFill().scaleEffect(scale).clipped()
            } else {
                RoundedRectangle(cornerRadius: 24).fill(LinearGradient(colors: [LLTheme.pine, LLTheme.ink], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .overlay { if failed { Image(systemName: "photo.badge.exclamationmark").font(.largeTitle).foregroundStyle(LLTheme.secondary) } else { ProgressView().tint(LLTheme.leaf) } }
            }
            if !caption.isEmpty { Text(caption).font(.headline).padding(16).frame(maxWidth: .infinity, alignment: .leading).background(.black.opacity(0.55)) }
        }.clipShape(RoundedRectangle(cornerRadius: 24))
            .task(id: media.id) { data = await store.imageData(for: media); failed = data == nil }
    }
}

private struct QRCodeSheet: View {
    let url: URL
    var body: some View { VStack(spacing: 18) { TVQRCode(payload: url.absoluteString).frame(width: 280, height: 280); Text(url.absoluteString).font(.caption).multilineTextAlignment(.center) }.padding(32) }
}

private struct TVQRCode: View {
    let payload: String
    private let context = CIContext()
    var body: some View {
        Group {
            if let data = payload.data(using: .utf8), let filter = CIFilter(name: "CIQRCodeGenerator") {
                let _ = filter.setValue(data, forKey: "inputMessage")
                let _ = filter.setValue("H", forKey: "inputCorrectionLevel")
                if let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 12, y: 12)) {
                    Image(uiImage: UIImage(ciImage: output)).interpolation(.none).resizable().scaledToFit().padding(8)
                } else { Image(systemName: "qrcode") }
            } else { Image(systemName: "qrcode") }
        }.accessibilityLabel("QR code for \(payload)")
    }
}

private struct FilterPills: View {
    let options: [String]; @Binding var selection: String
    var body: some View { ScrollView(.horizontal) { HStack(spacing: 12) { ForEach(options, id: \.self) { option in Button { selection = option } label: { Text(option).font(.callout.weight(.semibold)).padding(.horizontal, 18).padding(.vertical, 10).background(selection == option ? LLTheme.leaf.opacity(0.22) : LLTheme.card, in: Capsule()).overlay(Capsule().stroke(selection == option ? LLTheme.leaf : .clear, lineWidth: 1.5)) }.buttonStyle(.plain) } }.padding(.vertical, 4) } }
}

private struct KPI: View {
    let title: String; let value: String; var badge = 0; let icon: String; let accent: Color
    var body: some View { VStack(alignment: .leading, spacing: 12) { HStack { Image(systemName: icon).foregroundStyle(accent); Spacer(); if badge > 0 { Text("\(badge) new").font(.caption.bold()).foregroundStyle(.white).padding(.horizontal, 10).padding(.vertical, 5).background(LLTheme.teal, in: Capsule()) } }; Text(value).font(.system(size: 38, weight: .bold, design: .rounded)); Text(title).font(.callout).foregroundStyle(LLTheme.secondary) }.padding(22).frame(maxWidth: .infinity, alignment: .leading).background(LLTheme.card, in: RoundedRectangle(cornerRadius: 24)) }
}

private struct StatChip: View {
    let label: String; let value: String; let icon: String
    var body: some View { VStack(alignment: .leading, spacing: 8) { Image(systemName: icon).foregroundStyle(LLTheme.leaf); Text(value).font(.title.bold()); Text(label).font(.caption).foregroundStyle(LLTheme.secondary) }.padding(18).frame(maxWidth: .infinity, alignment: .leading).background(LLTheme.ink.opacity(0.65), in: RoundedRectangle(cornerRadius: 17)) }
}

private struct StatusCard: View {
    let title: String; let value: String; let detail: String; let icon: String; let healthy: Bool
    var body: some View { VStack(alignment: .leading, spacing: 11) { HStack { Image(systemName: icon).foregroundStyle(healthy ? LLTheme.leaf : .orange); Spacer(); Circle().fill(healthy ? LLTheme.leaf : .orange).frame(width: 10, height: 10) }; Text(title).font(.callout).foregroundStyle(LLTheme.secondary); Text(value).font(.title3.bold()).lineLimit(2); Text(detail).font(.caption).foregroundStyle(LLTheme.secondary).lineLimit(3) }.padding(20).frame(maxWidth: .infinity, minHeight: 175, alignment: .leading).background(LLTheme.card, in: RoundedRectangle(cornerRadius: 22)) }
}

private struct SectionHeading: View {
    let title: String; let subtitle: String
    var body: some View { VStack(alignment: .leading, spacing: 6) { Text(title).font(.system(size: 31, weight: .bold, design: .rounded)); Text(subtitle).font(.callout).foregroundStyle(LLTheme.secondary) } }
}

private struct EmptyState: View {
    let title: String; let detail: String; let icon: String
    var body: some View { HStack(spacing: 20) { Image(systemName: icon).font(.system(size: 30)).foregroundStyle(LLTheme.leaf); VStack(alignment: .leading, spacing: 5) { Text(title).font(.title3.bold()); Text(detail).font(.callout).foregroundStyle(LLTheme.secondary) } }.padding(24).frame(maxWidth: .infinity, alignment: .leading).background(LLTheme.card, in: RoundedRectangle(cornerRadius: 22)) }
}

private struct StatusPill: View {
    let label: String; let tint: Color
    var body: some View { Text(label).font(.caption.bold()).foregroundStyle(tint).padding(.horizontal, 12).padding(.vertical, 8).background(tint.opacity(0.12), in: Capsule()) }
}

private struct BrandLockup: View {
    var body: some View { HStack(spacing: 13) { Image(systemName: "leaf.fill").font(.title2).foregroundStyle(LLTheme.leaf); Text("LANDSCAPE LOGICS").font(.headline.weight(.heavy)).tracking(1.9) } }
}

private struct BotanicalBackdrop: View {
    var body: some View { ZStack { LinearGradient(colors: [LLTheme.ink, LLTheme.pine.opacity(0.88), LLTheme.ink], startPoint: .topLeading, endPoint: .bottomTrailing).ignoresSafeArea(); Circle().fill(LLTheme.teal.opacity(0.12)).frame(width: 700).blur(radius: 100).offset(x: 520, y: -300); Circle().fill(LLTheme.leaf.opacity(0.08)).frame(width: 600).blur(radius: 100).offset(x: -500, y: 420) }.ignoresSafeArea() }
}
