// Visual Project Pipeline Hub (Kanban Board + Status-Filtered Grid + Follow-Ups Strip + Client Directory + Brand Settings).

import AppKit
import LandscapeLogicsCore
import SwiftUI
import UniformTypeIdentifiers

struct CRMHubView: View {
    static let windowID = "crm-hub"

    enum Tab: String, CaseIterable, Identifiable {
        case kanban = "Pipeline"
        case grid = "Projects"
        case clients = "Clients"
        case leads = "Leads"
        case fieldVisits = "Field Visits"
        var id: Self { self }
    }

    @State private var store = CRMStore.shared
    @State private var tab: Tab = .kanban
    @State private var stageFilter: ProjectStage? = nil
    @State private var search = ""
    @State private var showBrandSheet = false
    @State private var showNewProject = false
    @State private var deleting: ProjectSummary?
    /// A design being deleted together with the AI options built from it.
    @State private var deletingStack: (root: ProjectSummary, options: [ProjectSummary])?
    /// The designs whose AI options are fanned out in the grid (ids, comma-separated).
    @AppStorage("projectStacksOpen") private var openStacksRaw = ""
    /// The board column a card is being dragged over.
    @State private var dropStage: ProjectStage?
    @State private var account = AccountStore.shared
    @State private var fieldVisits = FieldVisitsStore.shared
    @State private var leads = LeadsStore.shared
    private var features = FeatureFlagsStorage()

    /// The tabs Settings → Features leaves on: the pipeline board belongs to Estimates & proposals, the inbox to Field visits.
    private var tabs: [Tab] {
        Tab.allCases.filter { t in
            switch t {
            case .kanban, .leads: features.isOn(.estimates)
            case .fieldVisits: features.isOn(.fieldVisits)
            case .grid, .clients: true
            }
        }
    }
    private var shownTab: Tab { tabs.contains(tab) ? tab : .grid }

    private var filteredProjects: [ProjectSummary] {
        let q = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return store.projects.filter { p in
            if shownTab == .grid, let f = stageFilter, p.stage != f { return false }
            guard !q.isEmpty else { return true }
            return p.name.lowercased().contains(q)
                || p.clientName.lowercased().contains(q)
                || p.address.lowercased().contains(q)
                || (p.optionLabel?.lowercased().contains(q) ?? false)
        }
    }

    var body: some View {
        Group {
            // Like the web app's Home: the projects and clients belong to the signed-in Landscape Logics account.
            if account.isSignedIn {
                hub
            } else {
                AccountSignInView()
            }
        }
        .background(WindowReader { AccountViewWindowRegistry.register($0) })
    }

    private var hub: some View {
        VStack(spacing: 0) {
            topBar
            Divider()
            if !fieldVisits.arrivals.isEmpty { arrivalsBanner }
            if shownTab != .clients && shownTab != .fieldVisits && shownTab != .leads {
                kpiStrip
                if !store.urgentFollowUps.isEmpty {
                    Divider()
                    followUpsStrip
                }
                Divider()
            }
            switch shownTab {
            case .kanban: kanbanBoard
            case .grid: projectsGrid
            case .clients: ClientDirectoryView(store: store)
            case .leads: LeadsListView(query: search)
            case .fieldVisits: FieldVisitsListView(query: search)
            }
        }
        .frame(minWidth: 960, minHeight: 620)
        .background(LandscapeLogicsStyle.background)
        .onAppear { store.refreshProjects() }
        // Syncing runs in the background while signed in (AccountSync.startBackground); opening this window also
        // brings everything up to date at once.
        .task {
            await AccountSync.shared.syncNow()
            await fieldVisits.refreshAndAutoImport()
            await leads.refresh()
        }
        .sheet(isPresented: $showBrandSheet) { BrandProfileSheet(store: store) }
        .confirmationDialog(
            "Delete “\(deleting?.name ?? "")”?",
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
            presenting: deleting
        ) { s in
            Button("Delete", role: .destructive) { store.deleteProject(s) }
        } message: { s in
            Text(store.isAccountProject(s)
                 ? "It’s removed from your account, so it’s gone from the web app and Landscape Logics for Windows too. This Mac’s copy goes to the Trash."
                 : "The project file goes to the Trash.")
        }
        .confirmationDialog(
            "Delete “\(deletingStack?.root.name ?? "")” and its \(ProjectStacks.countLabel(deletingStack?.options.count ?? 0))?",
            isPresented: Binding(get: { deletingStack != nil }, set: { if !$0 { deletingStack = nil } }),
            presenting: deletingStack
        ) { stack in
            Button("Delete All", role: .destructive) {
                for s in [stack.root] + stack.options where !s.isOpenInEditor { store.deleteProject(s) }
            }
        } message: { stack in
            Text(stack.options.contains(where: \.isOpenInEditor) || stack.root.isOpenInEditor
                 ? "Designs open in a window stay; close them to delete them too. The rest go to the Trash, and account designs are removed from your account."
                 : "They all go to the Trash, and account designs are removed from your account, so they’re gone from the web app and Landscape Logics for Windows too.")
        }
        .sheet(isPresented: $showNewProject) {
            NewOptionSheet(client: nil, source: nil) { name, optionLabel, stage in
                store.createProject(name: name, client: nil, optionLabel: optionLabel, stage: stage)
            }
        }
    }

    /// Projects holding a Field revision nobody has opened yet.
    private var unreadProjects: Set<String> { fieldVisits.unreadProjectIDs(in: store.projects) }

    // MARK: - Header & KPIs

    private var topBar: some View {
        HStack(spacing: 12) {
            // The title gives up its words first when the window is narrow.
            ViewThatFits(in: .horizontal) {
                Label("Projects & CRM", systemImage: "rectangle.3.group").fixedSize()
                Image(systemName: "rectangle.3.group").help("Projects & CRM")
            }
            .font(.headline)
            .foregroundStyle(LandscapeLogicsStyle.accent)

            AccountMenu()
            AccountSyncStatusView()

            Picker("View", selection: Binding(get: { shownTab }, set: { tab = $0 })) {
                ForEach(tabs) { t in
                    let count = t == .fieldVisits ? fieldVisits.newCount(in: store.projects) : t == .leads ? leads.unreadCount : 0
                    Text(count > 0 ? "\(t.rawValue) (\(count) new)" : t.rawValue).tag(t)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(minWidth: 360, maxWidth: 460)
            .help(fieldVisits.newCount(in: store.projects) > 0 || leads.unreadCount > 0 ? "Blue dots mark what’s new: projects from Field and website leads you haven’t opened yet" : "")

            Spacer()

            if shownTab != .clients {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Search projects, clients, addresses…", text: $search)
                        .textFieldStyle(.plain)
                        .frame(minWidth: 90, maxWidth: 210)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(LandscapeLogicsStyle.raisedSurface, in: RoundedRectangle(cornerRadius: 7))
                .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(LandscapeLogicsStyle.border) }
            }

            Button { store.refreshProjects() } label: {
                Image(systemName: "arrow.clockwise")
            }
            .help("Rescan project folders")
            .disabled(store.isScanning)

            Button { showBrandSheet = true } label: {
                Label("Brand & Folders…", systemImage: "building.2")
            }

            Button { showNewProject = true } label: {
                Label("New Project", systemImage: "plus")
            }
            .buttonStyle(.borderedProminent)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(LandscapeLogicsStyle.bar)
    }

    private var kpiStrip: some View {
        let active = store.projects.filter { $0.stage.isActivePipeline }
        let proposals = store.projects.filter { $0.stage == .proposalSent }
        let approved = store.projects.filter { $0.stage == .approved || $0.stage == .inConstruction }
        let urgent = store.urgentFollowUps

        return HStack(spacing: 12) {
            kpiCard(
                title: "Active Pipeline",
                value: currency(active.reduce(0) { $0 + $1.estimateTotal }),
                subtitle: "\(active.count) active project\(active.count == 1 ? "" : "s")",
                accent: LandscapeLogicsStyle.accent
            ) {
                tab = .grid
                stageFilter = nil
            }
            kpiCard(
                title: "Proposals Sent",
                value: currency(proposals.reduce(0) { $0 + $1.estimateTotal }),
                subtitle: "\(proposals.count) awaiting decision",
                accent: Color(nsColor: NSColor(hex: ProjectStage.proposalSent.hexColor))
            ) {
                tab = .grid
                stageFilter = .proposalSent
            }
            kpiCard(
                title: "Approved & Building",
                value: currency(approved.reduce(0) { $0 + $1.estimateTotal }),
                subtitle: "\(approved.count) won project\(approved.count == 1 ? "" : "s")",
                accent: Color(nsColor: NSColor(hex: ProjectStage.approved.hexColor))
            ) {
                tab = .grid
                stageFilter = .approved
            }
            kpiCard(
                title: "Follow-Ups Due",
                value: "\(urgent.count)",
                subtitle: urgent.isEmpty ? "All leads up to date" : "Needs attention today",
                accent: urgent.isEmpty ? .secondary : .orange
            ) {}
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private func kpiCard(title: String, value: String, subtitle: String, accent: Color, onTap: @escaping () -> Void) -> some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Text(value).font(.title3.weight(.bold)).monospacedDigit().foregroundStyle(accent)
                Text(subtitle).font(.caption2).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(LandscapeLogicsStyle.surface, in: RoundedRectangle(cornerRadius: 10))
            .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(LandscapeLogicsStyle.border) }
        }
        .buttonStyle(.plain)
    }

    // MARK: - Overdue / Due-Today Follow-Ups Strip

    private var followUpsStrip: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "bell.badge.fill").foregroundStyle(.orange)
                Text("Follow-Ups Needed (\(store.urgentFollowUps.count))")
                    .font(.caption.weight(.bold))
                Spacer()
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(store.urgentFollowUps) { item in
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    if let st = item.followUpStatus {
                                        Text(st.label)
                                            .font(.caption2.weight(.bold))
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 1.5)
                                            .background(isOverdue(st) ? Color.red.opacity(0.22) : Color.orange.opacity(0.22), in: Capsule())
                                            .foregroundStyle(isOverdue(st) ? .red : .orange)
                                    }
                                    Text(item.displayClient).font(.caption.weight(.semibold)).lineLimit(1)
                                }
                                Text("\(item.name)\(item.nextFollowUpNote.map { " · \($0)" } ?? "")")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            HStack(spacing: 4) {
                                Button("Open") { store.openProject(item) }.controlSize(.mini)
                                Button("+3d") { store.snoozeFollowUp(item, days: 3) }
                                    .controlSize(.mini)
                                    .help("Snooze follow-up 3 days")
                                Button { store.clearFollowUp(item) } label: {
                                    Image(systemName: "checkmark")
                                }
                                .controlSize(.mini)
                                .help("Mark follow-up done")
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 9))
                        .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(Color.orange.opacity(0.3)) }
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(LandscapeLogicsStyle.raisedSurface.opacity(0.8))
    }

    private func isOverdue(_ st: FollowUpStatus) -> Bool {
        if case .overdue = st { return true }
        return false
    }

    // MARK: - Kanban Pipeline Board

    private var kanbanBoard: some View {
        ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: 12) {
                ForEach(ProjectStage.allCases) { stage in
                    let col = filteredProjects.filter { $0.stage == stage }
                    let colTotal = col.reduce(0) { $0 + $1.estimateTotal }
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 6) {
                            Circle().fill(Color(nsColor: NSColor(hex: stage.hexColor))).frame(width: 8, height: 8)
                            Text(stage.label).font(.subheadline.weight(.semibold))
                            Text("\(col.count)")
                                .font(.caption2.weight(.bold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1)
                                .background(Color.primary.opacity(0.08), in: Capsule())
                            Spacer()
                            if colTotal > 0 {
                                Text(currency(colTotal))
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                        }
                        .padding(.horizontal, 4)

                        ScrollView {
                            LazyVStack(spacing: 8) {
                                ForEach(col) { summary in
                                    projectCard(summary, compact: true)
                                        // Drag a card to another column to move it to that stage, as in the web app.
                                        .draggable(summary.id) {
                                            Label(summary.name, systemImage: "rectangle.portrait.on.rectangle.portrait")
                                                .padding(8)
                                                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                                        }
                                }
                                if col.isEmpty {
                                    Text("No projects")
                                        .font(.caption)
                                        .foregroundStyle(.tertiary)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 24)
                                }
                            }
                        }
                    }
                    .padding(10)
                    .frame(width: 248)
                    .frame(maxHeight: .infinity)
                    .background(dropStage == stage ? LandscapeLogicsStyle.accent.opacity(0.12) : LandscapeLogicsStyle.surface.opacity(0.78),
                                in: RoundedRectangle(cornerRadius: 12))
                    .overlay {
                        RoundedRectangle(cornerRadius: 12)
                            .strokeBorder(dropStage == stage ? LandscapeLogicsStyle.accent : LandscapeLogicsStyle.border, lineWidth: dropStage == stage ? 2 : 1)
                    }
                    .dropDestination(for: String.self) { ids, _ in
                        dropStage = nil
                        let moved = ids.compactMap { id in store.projects.first { $0.id == id } }.filter { $0.stage != stage }
                        for s in moved { store.updateProjectStage(s, to: stage) }
                        return !moved.isEmpty
                    } isTargeted: { over in
                        if over { dropStage = stage } else if dropStage == stage { dropStage = nil }
                    }
                }
            }
            .padding(16)
        }
    }

    // MARK: - Filterable Projects Grid

    private var projectsGrid: some View {
        VStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    filterPill(label: "All (\(store.projects.count))", active: stageFilter == nil) { stageFilter = nil }
                    ForEach(ProjectStage.allCases) { st in
                        let c = store.projects.filter { $0.stage == st }.count
                        filterPill(label: "\(st.label) (\(c))", active: stageFilter == st) { stageFilter = st }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 9)
            }
            Divider()

            if filteredProjects.isEmpty {
                ContentUnavailableView(
                    "No Projects Found",
                    systemImage: "folder",
                    description: Text("Create a new project or add folders under Brand & Folders… to see your .landscapelogics designs here.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 270, maximum: 340), spacing: 12)], spacing: 12) {
                        ForEach(gridCells) { cell in
                            projectCard(cell.summary, compact: false, stack: cell.stack, inStack: cell.inStack)
                        }
                    }
                    .padding(16)
                }
            }
        }
    }

    // MARK: - Stacks of AI options

    private struct GridCell: Identifiable {
        var summary: ProjectSummary
        /// the AI options built from this design, when it heads a stack
        var stack: [ProjectSummary]?
        var inStack = false
        var id: String { summary.id }
    }

    private var openStacks: Set<String> { Set(openStacksRaw.split(separator: ",").map(String.init)) }

    private func setStack(_ id: String, open: Bool) {
        var ids = openStacks
        if open { ids.insert(id) } else { ids.remove(id) }
        openStacksRaw = ids.sorted().joined(separator: ",")
    }

    /// The grid's cards: a design and the AI options built from it make one stacked card that fans out, as on the web
    /// app's Projects page (ProjectStacks).
    private var gridCells: [GridCell] {
        let list = filteredProjects
        var parentOfBuilt: [String: String] = [:]
        for s in list { for d in s.builtDesignIDs { parentOfBuilt[d] = s.projectID } }
        var byID: [String: ProjectSummary] = [:]
        for s in list where byID[s.projectID] == nil { byID[s.projectID] = s }
        let members = list.map { ProjectStacks.Member(id: $0.projectID, name: $0.name, stackOf: $0.stackOf ?? parentOfBuilt[$0.projectID], tier: $0.optionTier) }
        var cells: [GridCell] = []
        var used = Set<String>()
        for item in ProjectStacks.group(members) {
            switch item {
            case .single(let id):
                // Two files of one design (in two watched folders) each keep their card.
                for s in list where s.projectID == id && used.insert(s.id).inserted { cells.append(GridCell(summary: s)) }
            case .stack(let root, let optionIDs):
                guard let r = byID[root] else { continue }
                let options = optionIDs.compactMap { byID[$0] }
                used.insert(r.id)
                cells.append(GridCell(summary: r, stack: options))
                for o in options {
                    used.insert(o.id)
                    if openStacks.contains(root) { cells.append(GridCell(summary: o, inStack: true)) }
                }
            }
        }
        return cells
    }

    private func filterPill(label: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.caption.weight(active ? .semibold : .medium))
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(active ? LandscapeLogicsStyle.accentFill : LandscapeLogicsStyle.raisedSurface, in: Capsule())
                .foregroundStyle(active ? LandscapeLogicsStyle.onAccent : Color.primary)
                .overlay { Capsule().strokeBorder(LandscapeLogicsStyle.border.opacity(active ? 0 : 1)) }
        }
        .buttonStyle(.plain)
    }

    // MARK: - New from Field

    /// What just arrived from Field on this Mac, with Open. The blue dot on the project stays until it's opened.
    private var arrivalsBanner: some View {
        VStack(spacing: 0) {
            ForEach(fieldVisits.arrivals) { arrival in
                HStack(spacing: 8) {
                    Circle().fill(Self.unreadBlue).frame(width: 8, height: 8)
                    Text(arrival.text).font(.callout).lineLimit(2)
                    Spacer(minLength: 8)
                    if let summary = store.projects.first(where: { $0.projectID == arrival.projectID }) {
                        Button("Open") { store.openProject(summary) }.controlSize(.small)
                    }
                    Button {
                        fieldVisits.dismissArrival(arrival)
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .help("Dismiss")
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
            }
        }
        .background(Self.unreadBlue.opacity(0.12))
        .overlay(alignment: .bottom) { Divider() }
    }

    /// The blue the web app uses for unread dots.
    static let unreadBlue = Color(red: 0.184, green: 0.486, blue: 0.965)

    // MARK: - Shared Project Card

    private func projectCard(_ s: ProjectSummary, compact: Bool, stack: [ProjectSummary]? = nil, inStack: Bool = false) -> some View {
        let stackOpen = stack != nil && openStacks.contains(s.projectID)
        return VStack(alignment: .leading, spacing: 7) {
            // The project's picture, as the web app's cards show it (76 pt on the board, larger in the grid).
            if let image = ProjectThumbnails.shared.image(for: s) {
                Color.clear
                    .frame(height: compact ? 76 : 120)
                    .overlay { Image(nsImage: image).resizable().scaledToFill() }
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .accessibilityHidden(true)
            }
            HStack(alignment: .top, spacing: 6) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        if unreadProjects.contains(s.projectID) {
                            Circle()
                                .fill(Self.unreadBlue)
                                .frame(width: 8, height: 8)
                                .help("New from Field. Opening it clears the dot.")
                                .accessibilityLabel("New from Field")
                        }
                        Text(s.name)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                    }
                    Text(s.displayClient)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                if !compact {
                    StageBadge(stage: s.stage)
                } else if s.isOpenInEditor {
                    Text("Open")
                        .font(.system(size: 9.5, weight: .bold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(LandscapeLogicsStyle.accent.opacity(0.22), in: Capsule())
                        .foregroundStyle(LandscapeLogicsStyle.accent)
                }
            }

            if let opt = s.optionLabel, !opt.isEmpty {
                Text(opt)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(LandscapeLogicsStyle.accent)
                    .lineLimit(1)
            }

            if !s.address.isEmpty && s.address.compare(s.name, options: [.caseInsensitive, .diacriticInsensitive]) != .orderedSame {
                Text(s.address)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }

            HStack(alignment: .firstTextBaseline) {
                Text(s.estimateTotal > 0 ? currency(s.estimateTotal) : "$0")
                    .font(.headline.weight(.bold))
                    .monospacedDigit()
                Spacer()
                if s.openRevisions > 0 {
                    Label("\(s.openRevisions)", systemImage: "checklist")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.orange)
                        .help("\(s.openRevisions) open revision checklist item(s)")
                }
                if let fu = s.followUpStatus {
                    Label(fu.label, systemImage: "bell")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(fu.isUrgent ? .orange : .secondary)
                }
            }

            Divider()

            HStack(spacing: 6) {
                Button("Open") { store.openProject(s) }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                if let stack, !stack.isEmpty {
                    Button {
                        setStack(s.projectID, open: !stackOpen)
                    } label: {
                        Label(stackOpen ? "Stack" : ProjectStacks.countLabel(stack.count),
                              systemImage: stackOpen ? "rectangle.compress.vertical" : "square.stack")
                            .font(.caption)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help(stackOpen ? "Stack the AI options under this design again" : "Fan out the \(ProjectStacks.countLabel(stack.count)) built from this design")
                }

                Menu {
                    ForEach(ProjectStage.allCases) { st in
                        Button {
                            store.updateProjectStage(s, to: st)
                        } label: {
                            Label(st.label, systemImage: st == s.stage ? "checkmark" : st.symbol)
                        }
                    }
                } label: {
                    Label("Move", systemImage: "arrow.right.circle")
                        .font(.caption)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()

                Spacer()

                if let url = s.url {
                    Button {
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                    } label: {
                        Image(systemName: "folder")
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .help("Reveal file in Finder")

                    Button {
                        if let stack, !stack.isEmpty { deletingStack = (s, stack) } else { deleting = s }
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .disabled(s.isOpenInEditor)
                    .help(s.isOpenInEditor ? "Close the project’s window to delete it" : "Delete project…")
                }
            }
        }
        .contextMenu {
            Button("Open") { store.openProject(s) }
            if let url = s.url {
                Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                Divider()
                if let stack, !stack.isEmpty {
                    Button("Delete with Its \(ProjectStacks.countLabel(stack.count))…", role: .destructive) { deletingStack = (s, stack) }
                        .disabled(s.isOpenInEditor)
                    Button("Delete Only This Design…", role: .destructive) { deleting = s }
                        .disabled(s.isOpenInEditor)
                } else {
                    Button("Delete Project…", role: .destructive) { deleting = s }
                        .disabled(s.isOpenInEditor)
                }
            }
        }
        .padding(11)
        .background(LandscapeLogicsStyle.surface, in: RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(inStack || stackOpen ? LandscapeLogicsStyle.accent.opacity(0.6) : LandscapeLogicsStyle.border)
        }
        // Folded: two card edges behind this one, so it reads as a stack of designs.
        .background {
            if let stack, !stack.isEmpty, !stackOpen {
                ZStack {
                    ForEach([10.0, 5.0], id: \.self) { d in
                        RoundedRectangle(cornerRadius: 10)
                            .fill(LandscapeLogicsStyle.raisedSurface)
                            .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(LandscapeLogicsStyle.border) }
                            .offset(x: d, y: d)
                    }
                }
            }
        }
        .padding(.trailing, stack != nil && !stackOpen ? 10 : 0)
        .padding(.bottom, stack != nil && !stackOpen ? 10 : 0)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { store.openProject(s) }
    }

    private func currency(_ v: Double) -> String {
        v.formatted(.currency(code: "USD").precision(.fractionLength(0)))
    }
}

// MARK: - Company Brand Profile & Watched Folders Sheet

struct BrandProfileSheet: View {
    let store: CRMStore
    @Environment(\.dismiss) private var dismiss
    @State private var brand: CompanyBrandProfile

    @MainActor
    init(store: CRMStore) {
        self.store = store
        _brand = State(initialValue: store.brand)
    }

    @MainActor
    init() {
        let s = CRMStore.shared
        self.store = s
        _brand = State(initialValue: s.brand)
    }

    var body: some View {
        VStack(spacing: 0) {
            WorkflowSheetHeader(
                title: "Company Brand & Project Folders",
                subtitle: "Your logo, contact details, and default terms appear on every Branded Client Proposal PDF.",
                systemImage: "building.2"
            )
            .padding(20)
            Divider()
            Form {
                Section("Company Branding") {
                    HStack(spacing: 12) {
                        if let data = brand.logoData, let img = NSImage(data: data) {
                            Image(nsImage: img)
                                .resizable()
                                .scaledToFit()
                                .frame(width: 64, height: 42)
                                .padding(4)
                                .background(Color.white, in: RoundedRectangle(cornerRadius: 6))
                        } else {
                            RoundedRectangle(cornerRadius: 6)
                                .fill(Color.secondary.opacity(0.15))
                                .frame(width: 64, height: 42)
                                .overlay { Image(systemName: "photo").foregroundStyle(.secondary) }
                        }
                        Button("Choose Logo…") { pickLogo() }
                        if brand.logoData != nil {
                            Button("Remove", role: .destructive) { brand.logoData = nil }
                        }
                    }
                    TextField("Company Name", text: $brand.companyName)
                    TextField("Tagline", text: $brand.tagline)
                    TextField("Phone", text: $brand.phone)
                    TextField("Email", text: $brand.email)
                    TextField("Website", text: $brand.website)
                    TextField("Office Address", text: $brand.address)
                    TextField("License #", text: $brand.licenseNumber)
                }
                Section("Proposal Defaults") {
                    HStack {
                        Text("Default Deposit %")
                        Spacer()
                        TextField("30", value: $brand.defaultDepositPercent, format: .number)
                            .frame(width: 64)
                            .multilineTextAlignment(.trailing)
                    }
                    TextField("Payment Schedule", text: $brand.defaultPaymentSchedule, axis: .vertical).lineLimit(2...3)
                    TextField("Standard Terms", text: $brand.defaultTerms, axis: .vertical).lineLimit(3...6)
                }
                Section("Watched Project Folders") {
                    ForEach(store.watchedFolders, id: \.self) { path in
                        HStack {
                            Text(path).font(.caption).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Button { store.removeWatchedFolder(path) } label: { Image(systemName: "minus.circle") }
                                .buttonStyle(.borderless)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Button("Add Folder…") { addFolder() }
                }
            }
            .formStyle(.grouped)
            Divider()
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                Button("Save Branding") {
                    store.updateBrand { $0 = brand }
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
            }
            .padding(16)
            .background(LandscapeLogicsStyle.bar)
        }
        .frame(width: 560, height: 600)
    }

    private func pickLogo() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.png, .jpeg, .tiff]
        guard p.runModal() == .OK, let url = p.url, let data = try? Data(contentsOf: url) else { return }
        brand.logoData = data
    }

    private func addFolder() {
        let p = NSOpenPanel()
        p.canChooseFiles = false
        p.canChooseDirectories = true
        guard p.runModal() == .OK, let url = p.url else { return }
        store.addWatchedFolder(url)
    }
}

struct CRMHubCommands: Commands {
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(after: .windowArrangement) {
            Button("Projects & CRM Pipeline") {
                openWindow(id: CRMHubView.windowID)
            }
            .keyboardShortcut("p", modifiers: [.command, .shift])
        }
    }
}
