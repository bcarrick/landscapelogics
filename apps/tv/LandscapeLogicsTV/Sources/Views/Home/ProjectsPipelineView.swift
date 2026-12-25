import LLTVCore
import SwiftUI

/// Dedicated Projects, Leads & Field Visits command browser with full-grid layout and Siri Remote dictation search.
struct ProjectsPipelineView: View {
    @Environment(TVAppStore.self) private var store
    @State private var scope: Scope = .projects
    @State private var stageFilter: ProjectStage? = nil
    @State private var searchText: String = ""
    @State private var selectedLead: WebsiteLead?

    enum Scope: String, CaseIterable {
        case projects = "Projects"
        case leads = "Website Leads"
        case fieldVisits = "Field Visits"
    }

    private let columns = [
        GridItem(.adaptive(minimum: 460, maximum: 540), spacing: 36)
    ]

    private var filteredProjects: [CloudProjectRecord] {
        store.projects.filter { record in
            if let stageFilter, record.meta.stage != stageFilter { return false }
            let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !q.isEmpty else { return true }
            return record.meta.name.lowercased().contains(q)
                || record.meta.displayClient.lowercased().contains(q)
                || record.meta.displayAddress.lowercased().contains(q)
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 34) {
                HStack(spacing: 20) {
                    Text("Projects & Pipeline")
                        .font(.system(size: 46, weight: .bold))
                        .foregroundStyle(BotanicalTheme.textPrimary)
                    Spacer()
                    ForEach(Scope.allCases, id: \.self) { item in
                        if item == .projects || store.presentationFilter.showsLeadPipelineChrome {
                            Button {
                                scope = item
                            } label: {
                                HStack(spacing: 8) {
                                    Text(item.rawValue)
                                        .font(.system(size: 20, weight: .semibold))
                                    if item == .leads && store.unreadLeadCount > 0 {
                                        UnreadBlueBadge(label: "\(store.unreadLeadCount)")
                                    } else if item == .fieldVisits && store.unreadFieldVisitCount > 0 {
                                        UnreadBlueBadge(label: "\(store.unreadFieldVisitCount)")
                                    }
                                }
                                .padding(.horizontal, 22)
                                .padding(.vertical, 12)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(scope == item ? BotanicalTheme.emerald : BotanicalTheme.surfaceRaised)
                        }
                    }
                }
                .padding(.horizontal, BotanicalTheme.tvHorizontalPadding)

                switch scope {
                case .projects:
                    stageChips
                    LazyVGrid(columns: columns, spacing: 36) {
                        ForEach(filteredProjects) { project in
                            ProjectFocusCard(
                                project: project,
                                filter: store.presentationFilter,
                                hasUnreadFieldVisit: store.unreadProjectIDs.contains(project.id),
                                optionCount: store.siblingOptions(for: project).count
                            ) {
                                store.activeStudioProject = project
                            }
                        }
                    }
                    .padding(.horizontal, BotanicalTheme.tvHorizontalPadding)

                case .leads:
                    LazyVGrid(columns: columns, spacing: 30) {
                        ForEach(store.leads) { lead in
                            Button {
                                selectedLead = lead
                                Task { await store.markLeadSeen(lead) }
                            } label: {
                                VStack(alignment: .leading, spacing: 12) {
                                    HStack {
                                        Text(lead.name.isEmpty ? lead.email : lead.name)
                                            .font(.system(size: 26, weight: .bold))
                                            .foregroundStyle(BotanicalTheme.textPrimary)
                                        Spacer()
                                        if lead.isUnread {
                                            UnreadBlueBadge(label: "NEW")
                                        }
                                    }
                                    Text(lead.bestAddress.isEmpty ? lead.service : lead.bestAddress)
                                        .font(.system(size: 19))
                                        .foregroundStyle(BotanicalTheme.sageAccent)
                                    Text(lead.summary.isEmpty ? lead.message : lead.summary)
                                        .font(.system(size: 19))
                                        .foregroundStyle(BotanicalTheme.textSecondary)
                                        .lineLimit(4)
                                }
                                .padding(26)
                                .frame(maxWidth: .infinity, minHeight: 240, alignment: .topLeading)
                                .botanicalGlass(cornerRadius: 24)
                            }
                            .buttonStyle(.card)
                        }
                    }
                    .padding(.horizontal, BotanicalTheme.tvHorizontalPadding)

                case .fieldVisits:
                    LazyVGrid(columns: columns, spacing: 30) {
                        ForEach(store.fieldVisits) { visit in
                            Button {
                                Task { await store.markFieldVisitSeen(visit) }
                                let ids = Set(visit.candidateProjectIDs())
                                if let proj = store.projects.first(where: { ids.contains($0.id) }) {
                                    store.activeStudioProject = proj
                                }
                            } label: {
                                VStack(alignment: .leading, spacing: 12) {
                                    HStack {
                                        Text(visit.title.isEmpty ? "Field Visit" : visit.title)
                                            .font(.system(size: 25, weight: .bold))
                                            .foregroundStyle(BotanicalTheme.textPrimary)
                                        Spacer()
                                        if visit.isUnread {
                                            UnreadBlueBadge(label: "REV \(visit.revision)")
                                        }
                                    }
                                    if let date = visit.updatedAt {
                                        Text(date.formatted(date: .long, time: .shortened))
                                            .font(.system(size: 19))
                                            .foregroundStyle(BotanicalTheme.sageAccent)
                                    }
                                    Text("Package ID: \(visit.packageId)")
                                        .font(.system(size: 17, design: .monospaced))
                                        .foregroundStyle(BotanicalTheme.textMuted)
                                }
                                .padding(26)
                                .frame(maxWidth: .infinity, minHeight: 200, alignment: .topLeading)
                                .botanicalGlass(cornerRadius: 24)
                            }
                            .buttonStyle(.card)
                        }
                    }
                    .padding(.horizontal, BotanicalTheme.tvHorizontalPadding)
                }
            }
            .padding(.vertical, BotanicalTheme.tvVerticalPadding)
        }
        .background(BotanicalTheme.background.ignoresSafeArea())
        .searchable(text: $searchText, prompt: "Search projects, clients, or addresses")
        .sheet(item: $selectedLead) { lead in
            LeadDetailSheet(lead: lead)
        }
    }

    private var stageChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 14) {
                Button("All") { stageFilter = nil }
                    .buttonStyle(.borderedProminent)
                    .tint(stageFilter == nil ? BotanicalTheme.emerald : BotanicalTheme.surfaceRaised)
                ForEach(ProjectStage.tvQuickFilters) { stage in
                    Button(stage.label) { stageFilter = stage }
                        .buttonStyle(.borderedProminent)
                        .tint(stageFilter == stage ? BotanicalTheme.emerald : BotanicalTheme.surfaceRaised)
                }
            }
            .padding(.horizontal, BotanicalTheme.tvHorizontalPadding)
            .padding(.vertical, 6)
        }
    }
}
