import LLTVCore
import SwiftUI

/// Flagship Apple TV Home Hub & Live Command Center:
/// - Full-bleed 4K hero featuring latest active project / AI landscape render
/// - Live KPI Strip (hidden automatically in Client Presentation Mode)
/// - Quick filter pills by pipeline stage + sort + Siri Remote dictation search
/// - Parallax focus shelves for Projects, Website Leads (with blue unread dots), and Field Visits (with blue unread dots)
struct HomeHubView: View {
    @Environment(TVAppStore.self) private var store

    @State private var selectedStageFilter: ProjectStage? = nil
    @State private var sortMode: SortMode = .modified
    @State private var searchText: String = ""
    @State private var selectedLead: WebsiteLead?
    @State private var selectedVisit: FieldVisitRecord?

    enum SortMode: String, CaseIterable {
        case modified = "Recent"
        case estimate = "Highest Value"
        case name = "A–Z"
    }

    private var filter: PresentationFilter { store.presentationFilter }

    private var filteredProjects: [CloudProjectRecord] {
        var list = store.projects
        if let stage = selectedStageFilter {
            list = list.filter { $0.meta.stage == stage }
        }
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !q.isEmpty {
            list = list.filter { p in
                p.meta.name.lowercased().contains(q)
                    || p.meta.displayClient.lowercased().contains(q)
                    || p.meta.displayAddress.lowercased().contains(q)
            }
        }
        switch sortMode {
        case .modified:
            return list.sorted { $0.modified > $1.modified }
        case .estimate:
            return list.sorted { ($0.meta.estimateTotal ?? 0) > ($1.meta.estimateTotal ?? 0) }
        case .name:
            return list.sorted { $0.meta.name.localizedStandardCompare($1.meta.name) == .orderedAscending }
        }
    }

    private var heroProject: CloudProjectRecord? {
        filteredProjects.first(where: { $0.meta.thumb != nil }) ?? filteredProjects.first ?? store.projects.first
    }

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 46) {
                heroHeader

                if filter.showsLeadPipelineChrome {
                    kpiStrip
                }

                filterBar

                projectsShelf(
                    title: selectedStageFilter.map { "\($0.label) Projects" } ?? "Active Landscape Projects",
                    subtitle: "\(filteredProjects.count) synced from landscape-logics",
                    items: filteredProjects
                )

                if filter.showsLeadPipelineChrome && !store.leads.isEmpty {
                    leadsShelf
                }

                if filter.showsLeadPipelineChrome && store.featureFlags.isOn(.fieldVisits) || !store.fieldVisits.isEmpty {
                    if filter.showsLeadPipelineChrome && !store.fieldVisits.isEmpty {
                        fieldVisitsShelf
                    }
                }

                let approved = store.projects.filter { $0.meta.stage == .approved || $0.meta.stage == .completed }
                if !approved.isEmpty {
                    projectsShelf(
                        title: "Approved & Showroom Highlights",
                        subtitle: "Ready for 4K client walkthroughs",
                        items: approved
                    )
                }
            }
            .padding(.bottom, 80)
        }
        .background(BotanicalTheme.background.ignoresSafeArea())
        .searchable(text: $searchText, prompt: "Dictate or search projects, clients, addresses")
        .sheet(item: $selectedLead) { lead in
            LeadDetailSheet(lead: lead)
        }
        .sheet(item: $selectedVisit) { visit in
            FieldVisitDetailSheet(visit: visit)
        }
    }

    // MARK: - Full-Bleed Hero Header

    private var heroHeader: some View {
        ZStack(alignment: .bottomLeading) {
            if let hero = heroProject {
                CachedProjectImageView(
                    dataURL: hero.meta.thumb,
                    remoteURL: nil,
                    rawData: nil,
                    authHeader: nil,
                    cacheKey: "hero-\(hero.id)-\(Int(hero.modified))",
                    maxPixelSize: 1920,
                    fallbackTitle: hero.meta.name
                )
                .frame(height: 540)
                .clipped()
            } else {
                BotanicalTheme.ambientBackdrop
                    .frame(height: 540)
            }

            BotanicalTheme.heroScrim

            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 16) {
                    BrandMarkView(size: 54)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("LANDSCAPE LOGICS  ·  LL TV (GEMINI)")
                            .font(.system(size: 16, weight: .bold))
                            .tracking(2.0)
                            .foregroundStyle(BotanicalTheme.lime)
                        if let email = store.session?.email, !store.isClientPresentationMode {
                            Text(email)
                                .font(.system(size: 17))
                                .foregroundStyle(BotanicalTheme.textSecondary)
                        } else if store.isClientPresentationMode {
                            Text("CLIENT PRESENTATION MODE ACTIVE")
                                .font(.system(size: 17, weight: .bold))
                                .foregroundStyle(BotanicalTheme.approvalMint)
                        }
                    }

                    Spacer()

                    // One-click Client Presentation Mode toggle right on Home
                    Button {
                        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                            store.isClientPresentationMode.toggle()
                        }
                    } label: {
                        Label(
                            store.isClientPresentationMode ? "Client Mode: ON" : "Client Mode",
                            systemImage: store.isClientPresentationMode ? "sparkles.tv.fill" : "tv"
                        )
                        .font(.system(size: 20, weight: .semibold))
                        .padding(.horizontal, 22)
                        .padding(.vertical, 12)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(store.isClientPresentationMode ? BotanicalTheme.emerald : BotanicalTheme.surfaceRaised)

                    Button {
                        Task { await store.refreshAll() }
                    } label: {
                        Label(store.isSyncing ? "Syncing…" : "Sync", systemImage: "arrow.triangle.2.circlepath")
                            .font(.system(size: 20, weight: .semibold))
                            .padding(.horizontal, 20)
                            .padding(.vertical, 12)
                    }
                    .buttonStyle(.bordered)
                }

                Spacer()

                if let hero = heroProject {
                    let visible = filter.visibleProjectMeta(hero.meta)
                    VStack(alignment: .leading, spacing: 14) {
                        HStack(spacing: 14) {
                            if filter.showsLeadPipelineChrome {
                                StagePill(stage: visible.stage)
                            }
                            if let tier = visible.tierLabel {
                                Text(tier.uppercased())
                                    .font(.system(size: 16, weight: .bold))
                                    .tracking(1.2)
                                    .foregroundStyle(BotanicalTheme.leafGold)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 6)
                                    .background(BotanicalTheme.leafGold.opacity(0.18), in: Capsule())
                            }
                            if filter.showsUnreadBadges && store.unreadProjectIDs.contains(hero.id) {
                                UnreadBlueBadge(label: "New Field Visit")
                            }
                        }

                        Text(visible.name)
                            .font(.system(size: 56, weight: .bold))
                            .foregroundStyle(BotanicalTheme.textPrimary)
                            .lineLimit(2)

                        HStack(spacing: 24) {
                            Label(visible.displayClient, systemImage: "person.fill")
                            if !visible.displayAddress.isEmpty {
                                Label(visible.displayAddress, systemImage: "mappin.and.ellipse")
                            }
                            if let total = visible.estimateTotal, total > 0, filter.showsClientFacingTotals {
                                Label(SmartDataCalculator.formatCurrency(total), systemImage: "dollarsign.circle.fill")
                                    .foregroundStyle(BotanicalTheme.lime)
                            }
                        }
                        .font(.system(size: 23, weight: .medium))
                        .foregroundStyle(BotanicalTheme.textSecondary)

                        HStack(spacing: 20) {
                            Button {
                                store.activeStudioProject = hero
                            } label: {
                                Label("Open Project Studio", systemImage: "sparkles.rectangle.stack.fill")
                                    .font(.system(size: 22, weight: .bold))
                                    .padding(.horizontal, 28)
                                    .padding(.vertical, 14)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(BotanicalTheme.emerald)

                            Button {
                                store.isClientPresentationMode = true
                                store.activeStudioProject = hero
                            } label: {
                                Label("Present to Homeowner", systemImage: "play.tv.fill")
                                    .font(.system(size: 22, weight: .semibold))
                                    .padding(.horizontal, 26)
                                    .padding(.vertical, 14)
                            }
                            .buttonStyle(.bordered)

                            Button {
                                store.selectedTab = .ambient
                            } label: {
                                Label("Ambient 4K Mode", systemImage: "photo.on.rectangle.angled")
                                    .font(.system(size: 22, weight: .semibold))
                                    .padding(.horizontal, 24)
                                    .padding(.vertical, 14)
                            }
                            .buttonStyle(.bordered)
                        }
                        .padding(.top, 6)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 14) {
                        Text("Ready for Your Live Projects")
                            .font(.system(size: 48, weight: .bold))
                            .foregroundStyle(BotanicalTheme.textPrimary)
                        Text("Projects, website leads, Field visits, and homeowner proposals from your Landscape Logics account will appear here automatically.")
                            .font(.system(size: 24))
                            .foregroundStyle(BotanicalTheme.textSecondary)
                            .frame(maxWidth: 960)
                    }
                }
            }
            .padding(.horizontal, BotanicalTheme.tvHorizontalPadding)
            .padding(.top, 42)
            .padding(.bottom, 40)
        }
        .frame(height: 540)
    }

    // MARK: - Live KPI Strip

    private var kpiStrip: some View {
        HStack(spacing: 24) {
            kpiCard(
                title: "ACTIVE LEADS",
                value: "\(store.activeLeadsCount)",
                subtitle: store.unreadLeadCount > 0 ? "\(store.unreadLeadCount) unread website leads" : "All leads reviewed",
                icon: "bolt.horizontal.circle.fill",
                tint: BotanicalTheme.unreadBlue,
                unread: store.unreadLeadCount > 0
            )
            kpiCard(
                title: "PENDING PROPOSALS",
                value: "\(store.pendingProposalsCount)",
                subtitle: SmartDataCalculator.formatCurrency(store.activePipelineValue) + " active pipeline",
                icon: "doc.richtext.fill",
                tint: BotanicalTheme.warningAmber,
                unread: false
            )
            kpiCard(
                title: "HOMEOWNER APPROVALS",
                value: "\(store.homeownerApprovalsCount)",
                subtitle: "\(store.shares.filter { !$0.revoked }.count) live proposal links",
                icon: "checkmark.seal.fill",
                tint: BotanicalTheme.approvalMint,
                unread: false
            )
            kpiCard(
                title: "RECENT FIELD VISITS",
                value: "\(store.fieldVisits.count)",
                subtitle: store.unreadFieldVisitCount > 0 ? "\(store.unreadFieldVisitCount) new site visits" : "All visits synced",
                icon: "figure.walk.motion",
                tint: BotanicalTheme.lime,
                unread: store.unreadFieldVisitCount > 0
            )
        }
        .padding(.horizontal, BotanicalTheme.tvHorizontalPadding)
    }

    private func kpiCard(title: String, value: String, subtitle: String, icon: String, tint: Color, unread: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: icon)
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(tint)
                Spacer()
                if unread {
                    UnreadBlueBadge()
                }
            }
            Text(value)
                .font(.system(size: 42, weight: .heavy, design: .rounded))
                .foregroundStyle(BotanicalTheme.textPrimary)
            Text(title)
                .font(.system(size: 15, weight: .bold))
                .tracking(1.3)
                .foregroundStyle(BotanicalTheme.sageAccent)
            Text(subtitle)
                .font(.system(size: 17))
                .foregroundStyle(BotanicalTheme.textSecondary)
                .lineLimit(1)
        }
        .padding(24)
        .frame(maxWidth: .infinity, alignment: .leading)
        .botanicalGlass(cornerRadius: 24)
    }

    // MARK: - Filter Pills & Sort

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 16) {
                filterPill(label: "All (\(store.projects.count))", active: selectedStageFilter == nil) {
                    selectedStageFilter = nil
                }
                ForEach(ProjectStage.tvQuickFilters) { stage in
                    let count = store.projects.filter { $0.meta.stage == stage }.count
                    filterPill(label: "\(stage.label) (\(count))", active: selectedStageFilter == stage) {
                        selectedStageFilter = stage
                    }
                }

                Divider()
                    .frame(height: 36)
                    .overlay(BotanicalTheme.border)
                    .padding(.horizontal, 8)

                ForEach(SortMode.allCases, id: \.self) { mode in
                    filterPill(label: "Sort: \(mode.rawValue)", active: sortMode == mode) {
                        sortMode = mode
                    }
                }
            }
            .padding(.horizontal, BotanicalTheme.tvHorizontalPadding)
            .padding(.vertical, 8)
        }
    }

    private func filterPill(label: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 20, weight: active ? .bold : .medium))
                .foregroundStyle(active ? BotanicalTheme.botanicalInk : BotanicalTheme.textPrimary)
                .padding(.horizontal, 22)
                .padding(.vertical, 12)
                .background(
                    Capsule().fill(active ? BotanicalTheme.lime : BotanicalTheme.surfaceRaised.opacity(0.85))
                )
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
    }

    // MARK: - Projects Focus Shelf

    private func projectsShelf(title: String, subtitle: String, items: [CloudProjectRecord]) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .font(.system(size: 34, weight: .bold))
                    .foregroundStyle(BotanicalTheme.textPrimary)
                Text(subtitle)
                    .font(.system(size: 20))
                    .foregroundStyle(BotanicalTheme.textSecondary)
                Spacer()
            }
            .padding(.horizontal, BotanicalTheme.tvHorizontalPadding)

            if items.isEmpty {
                Text("No projects match this filter yet.")
                    .font(.system(size: 22))
                    .foregroundStyle(BotanicalTheme.textMuted)
                    .padding(.horizontal, BotanicalTheme.tvHorizontalPadding)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 34) {
                        ForEach(items) { project in
                            ProjectFocusCard(
                                project: project,
                                filter: filter,
                                hasUnreadFieldVisit: store.unreadProjectIDs.contains(project.id),
                                optionCount: store.siblingOptions(for: project).count
                            ) {
                                store.activeStudioProject = project
                            }
                        }
                    }
                    .padding(.horizontal, BotanicalTheme.tvHorizontalPadding)
                    .padding(.vertical, 24)
                }
            }
        }
    }

    // MARK: - Incoming Leads Shelf (with Blue Unread Badges)

    private var leadsShelf: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 16) {
                Text("Incoming Website Leads")
                    .font(.system(size: 34, weight: .bold))
                    .foregroundStyle(BotanicalTheme.textPrimary)
                if store.unreadLeadCount > 0 {
                    UnreadBlueBadge(label: "\(store.unreadLeadCount) Unread")
                }
                Spacer()
            }
            .padding(.horizontal, BotanicalTheme.tvHorizontalPadding)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 30) {
                    ForEach(store.leads) { lead in
                        Button {
                            selectedLead = lead
                            Task { await store.markLeadSeen(lead) }
                        } label: {
                            VStack(alignment: .leading, spacing: 14) {
                                HStack {
                                    Text(lead.name.isEmpty ? lead.email : lead.name)
                                        .font(.system(size: 26, weight: .bold))
                                        .foregroundStyle(BotanicalTheme.textPrimary)
                                        .lineLimit(1)
                                    Spacer()
                                    if lead.isUnread {
                                        UnreadBlueBadge(label: "NEW")
                                    } else {
                                        Text(lead.status.rawValue.uppercased())
                                            .font(.system(size: 15, weight: .bold))
                                            .foregroundStyle(BotanicalTheme.sageAccent)
                                    }
                                }

                                if !lead.bestAddress.isEmpty {
                                    Label(lead.bestAddress, systemImage: "mappin.and.ellipse")
                                        .font(.system(size: 18))
                                        .foregroundStyle(BotanicalTheme.sageAccent)
                                        .lineLimit(1)
                                }

                                Text(lead.summary.isEmpty ? lead.message : lead.summary)
                                    .font(.system(size: 19))
                                    .foregroundStyle(BotanicalTheme.textSecondary)
                                    .lineLimit(3)
                                    .frame(maxWidth: .infinity, alignment: .leading)

                                Spacer(minLength: 0)

                                HStack(spacing: 12) {
                                    if !lead.budget.isEmpty {
                                        Text(lead.budget)
                                            .font(.system(size: 16, weight: .semibold))
                                            .foregroundStyle(BotanicalTheme.lime)
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 6)
                                            .background(BotanicalTheme.lime.opacity(0.15), in: Capsule())
                                    }
                                    if lead.photosAttached > 0 {
                                        Label("\(lead.photosAttached) photos", systemImage: "photo.fill")
                                            .font(.system(size: 16, weight: .medium))
                                            .foregroundStyle(BotanicalTheme.textSecondary)
                                    }
                                    if let opts = lead.draft?.options, !opts.isEmpty {
                                        Label("\(opts.count) AI concepts", systemImage: "sparkles")
                                            .font(.system(size: 16, weight: .medium))
                                            .foregroundStyle(BotanicalTheme.approvalMint)
                                    }
                                }
                            }
                            .padding(26)
                            .frame(width: 470, height: 270, alignment: .topLeading)
                            .botanicalGlass(cornerRadius: 26)
                        }
                        .buttonStyle(.card)
                    }
                }
                .padding(.horizontal, BotanicalTheme.tvHorizontalPadding)
                .padding(.vertical, 20)
            }
        }
    }

    // MARK: - Field Visits Shelf (with Blue Unread Badges)

    private var fieldVisitsShelf: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 16) {
                Text("Recent Field Visits")
                    .font(.system(size: 34, weight: .bold))
                    .foregroundStyle(BotanicalTheme.textPrimary)
                if store.unreadFieldVisitCount > 0 {
                    UnreadBlueBadge(label: "\(store.unreadFieldVisitCount) Unread")
                }
                Spacer()
            }
            .padding(.horizontal, BotanicalTheme.tvHorizontalPadding)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 30) {
                    ForEach(store.fieldVisits) { visit in
                        Button {
                            selectedVisit = visit
                            Task { await store.markFieldVisitSeen(visit) }
                        } label: {
                            VStack(alignment: .leading, spacing: 14) {
                                HStack {
                                    Image(systemName: "figure.walk.circle.fill")
                                        .font(.system(size: 32))
                                        .foregroundStyle(BotanicalTheme.emerald)
                                    Spacer()
                                    if visit.isUnread {
                                        UnreadBlueBadge(label: "REV \(visit.revision)")
                                    } else {
                                        Text("REV \(visit.revision)")
                                            .font(.system(size: 16, weight: .bold))
                                            .foregroundStyle(BotanicalTheme.textMuted)
                                    }
                                }
                                Text(visit.title.isEmpty ? "Field Site Visit" : visit.title)
                                    .font(.system(size: 25, weight: .bold))
                                    .foregroundStyle(BotanicalTheme.textPrimary)
                                    .lineLimit(2)

                                if let date = visit.updatedAt {
                                    Text(date.formatted(date: .abbreviated, time: .shortened))
                                        .font(.system(size: 18))
                                        .foregroundStyle(BotanicalTheme.textSecondary)
                                }

                                Spacer()

                                HStack {
                                    Text(visit.projectId.isEmpty ? "Unlinked Visit" : "Linked to Project")
                                        .font(.system(size: 17, weight: .semibold))
                                        .foregroundStyle(visit.projectId.isEmpty ? BotanicalTheme.warningAmber : BotanicalTheme.sageAccent)
                                    Spacer()
                                    Text(ByteCountFormatter.string(fromByteCount: Int64(visit.bytes), countStyle: .file))
                                        .font(.system(size: 16))
                                        .foregroundStyle(BotanicalTheme.textMuted)
                                }
                            }
                            .padding(26)
                            .frame(width: 420, height: 230, alignment: .topLeading)
                            .botanicalGlass(cornerRadius: 24)
                        }
                        .buttonStyle(.card)
                    }
                }
                .padding(.horizontal, BotanicalTheme.tvHorizontalPadding)
                .padding(.vertical, 20)
            }
        }
    }
}

// MARK: - Parallax Project Focus Card

struct ProjectFocusCard: View {
    let project: CloudProjectRecord
    let filter: PresentationFilter
    let hasUnreadFieldVisit: Bool
    let optionCount: Int
    let action: () -> Void

    var body: some View {
        let meta = filter.visibleProjectMeta(project.meta)
        Button(action: action) {
            VStack(alignment: .leading, spacing: 0) {
                ZStack(alignment: .topTrailing) {
                    CachedProjectImageView(
                        dataURL: meta.thumb,
                        remoteURL: nil,
                        rawData: nil,
                        authHeader: nil,
                        cacheKey: "card-\(project.id)-\(Int(project.modified))",
                        maxPixelSize: 800,
                        fallbackTitle: meta.name
                    )
                    .frame(width: 480, height: 268)
                    .clipped()

                    HStack(spacing: 10) {
                        if optionCount > 1 {
                            Text("\(optionCount) OPTIONS")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(.black.opacity(0.65), in: Capsule())
                        }
                        if filter.showsUnreadBadges && hasUnreadFieldVisit {
                            UnreadBlueBadge(label: "FIELD")
                        }
                    }
                    .padding(16)
                }

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(meta.name)
                            .font(.system(size: 25, weight: .bold))
                            .foregroundStyle(BotanicalTheme.textPrimary)
                            .lineLimit(1)
                        Spacer()
                        if let total = meta.estimateTotal, total > 0, filter.showsClientFacingTotals {
                            Text(SmartDataCalculator.formatCurrency(total))
                                .font(.system(size: 21, weight: .bold))
                                .foregroundStyle(BotanicalTheme.lime)
                        }
                    }

                    Text(meta.displayAddress.isEmpty ? meta.displayClient : "\(meta.displayClient) · \(meta.displayAddress)")
                        .font(.system(size: 18))
                        .foregroundStyle(BotanicalTheme.textSecondary)
                        .lineLimit(1)

                    HStack(spacing: 10) {
                        if filter.showsLeadPipelineChrome {
                            StagePill(stage: meta.stage)
                        }
                        if let tier = meta.tierLabel {
                            Text(tier)
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(BotanicalTheme.leafGold)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(BotanicalTheme.leafGold.opacity(0.16), in: Capsule())
                        }
                        Spacer()
                        Text("\(meta.objects) items")
                            .font(.system(size: 16))
                            .foregroundStyle(BotanicalTheme.textMuted)
                    }
                    .padding(.top, 4)
                }
                .padding(22)
                .frame(width: 480, alignment: .leading)
                .background(BotanicalTheme.surface)
            }
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        }
        .buttonStyle(.card)
    }
}

// MARK: - Lead & Field Visit Detail Sheets

struct LeadDetailSheet: View {
    @Environment(TVAppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let lead: WebsiteLead

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 30) {
                HStack {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(lead.name.isEmpty ? lead.email : lead.name)
                            .font(.system(size: 44, weight: .bold))
                            .foregroundStyle(BotanicalTheme.textPrimary)
                        Text([lead.bestAddress, lead.phone, lead.email].filter { !$0.isEmpty }.joined(separator: "  ·  "))
                            .font(.system(size: 22))
                            .foregroundStyle(BotanicalTheme.sageAccent)
                    }
                    Spacer()
                    Button("Accept Lead") {
                        Task {
                            await store.decideLead(lead, status: .accepted)
                            dismiss()
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(BotanicalTheme.emerald)

                    Button("Archive") {
                        Task {
                            await store.decideLead(lead, status: .rejected)
                            dismiss()
                        }
                    }
                    .buttonStyle(.bordered)
                }

                if !lead.summary.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("AI LEAD SUMMARY")
                            .font(.system(size: 16, weight: .bold))
                            .tracking(1.5)
                            .foregroundStyle(BotanicalTheme.lime)
                        Text(lead.summary)
                            .font(.system(size: 24))
                            .foregroundStyle(BotanicalTheme.textPrimary)
                    }
                    .padding(28)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .botanicalGlass(cornerRadius: 24)
                }

                if let draft = lead.draft, !draft.options.isEmpty {
                    VStack(alignment: .leading, spacing: 18) {
                        Text("AI CONCEPT OPTIONS")
                            .font(.system(size: 18, weight: .bold))
                            .tracking(1.5)
                            .foregroundStyle(BotanicalTheme.sageAccent)
                        HStack(alignment: .top, spacing: 24) {
                            ForEach(draft.options) { concept in
                                VStack(alignment: .leading, spacing: 12) {
                                    Text(concept.tier.uppercased())
                                        .font(.system(size: 16, weight: .bold))
                                        .foregroundStyle(BotanicalTheme.leafGold)
                                    Text(concept.name)
                                        .font(.system(size: 25, weight: .bold))
                                        .foregroundStyle(BotanicalTheme.textPrimary)
                                    if !concept.rangeText.isEmpty {
                                        Text(concept.rangeText)
                                            .font(.system(size: 22, weight: .bold))
                                            .foregroundStyle(BotanicalTheme.lime)
                                    }
                                    Text(concept.summary)
                                        .font(.system(size: 19))
                                        .foregroundStyle(BotanicalTheme.textSecondary)
                                    ForEach(concept.scope.prefix(5), id: \.self) { bullet in
                                        Label(bullet, systemImage: "checkmark.circle.fill")
                                            .font(.system(size: 18))
                                            .foregroundStyle(BotanicalTheme.textPrimary)
                                    }
                                }
                                .padding(26)
                                .frame(maxWidth: .infinity, alignment: .topLeading)
                                .botanicalGlass(cornerRadius: 24)
                            }
                        }
                    }
                }

                if !lead.message.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("HOMEOWNER MESSAGE")
                            .font(.system(size: 16, weight: .bold))
                            .tracking(1.5)
                            .foregroundStyle(BotanicalTheme.textMuted)
                        Text(lead.message)
                            .font(.system(size: 22))
                            .foregroundStyle(BotanicalTheme.textSecondary)
                    }
                    .padding(28)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .botanicalGlass(cornerRadius: 24)
                }
            }
            .padding(BotanicalTheme.tvHorizontalPadding)
        }
        .background(BotanicalTheme.background.ignoresSafeArea())
    }
}

struct FieldVisitDetailSheet: View {
    @Environment(TVAppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let visit: FieldVisitRecord

    private var linkedProject: CloudProjectRecord? {
        let candidates = Set(visit.candidateProjectIDs())
        return store.projects.first { candidates.contains($0.id) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            HStack {
                VStack(alignment: .leading, spacing: 8) {
                    Text(visit.title.isEmpty ? "Field Site Visit" : visit.title)
                        .font(.system(size: 44, weight: .bold))
                        .foregroundStyle(BotanicalTheme.textPrimary)
                    Text("Revision \(visit.revision)  ·  Package \(ByteCountFormatter.string(fromByteCount: Int64(visit.bytes), countStyle: .file))")
                        .font(.system(size: 22))
                        .foregroundStyle(BotanicalTheme.sageAccent)
                }
                Spacer()
                if let linked = linkedProject {
                    Button("Open in Project Studio") {
                        dismiss()
                        store.activeStudioProject = linked
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(BotanicalTheme.emerald)
                }
            }

            Text("This visit package is synced from Landscape Logics Field at `users/{uid}/fieldVisits/\(visit.id)/\(visit.packageId)`. Opening its project loads the AI-sorted walk-and-talk brief and numbered site photos directly in the split-screen viewer.")
                .font(.system(size: 22))
                .foregroundStyle(BotanicalTheme.textSecondary)
                .padding(28)
                .botanicalGlass(cornerRadius: 24)

            Spacer()
        }
        .padding(BotanicalTheme.tvHorizontalPadding)
        .background(BotanicalTheme.background.ignoresSafeArea())
    }
}
