import SwiftUI
import UIKit

struct HomeView: View {
    @EnvironmentObject private var model: AppModel
    @FocusState private var focusedProject: String?

    var body: some View {
        NavigationStack {
        ScrollView {
            VStack(alignment: .leading, spacing: 36) {
                hero
                kpiStrip
                filters
                projectShelf
                leadShelf
            }
            .padding(.horizontal, 80)
            .padding(.vertical, 40)
        }
        .searchable(text: $model.query, prompt: "Search projects, clients, addresses")
        }
    }

    private var hero: some View {
        let project = model.heroProject
        return ZStack(alignment: .bottomLeading) {
            if let thumb = project?.meta.thumb, let image = imageFromThumb(thumb) {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                BrandTheme.inkSoft
                Image("Wordmark").resizable().scaledToFit().padding(80)
            }
            LinearGradient(colors: [.clear, BrandTheme.ink.opacity(0.92)], startPoint: .top, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 10) {
                Text("LIVE COMMAND CENTER")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(BrandTheme.lime)
                Text(project?.meta.name ?? "Landscape Logics")
                    .font(.system(size: 56, weight: .bold))
                Text(project?.meta.address ?? "Projects, Field visits and homeowner approvals, live from your account.")
                    .font(.title3)
                    .foregroundStyle(BrandTheme.mist)
            }
            .padding(40)
        }
        .frame(height: 520)
        .clipShape(RoundedRectangle(cornerRadius: 36, style: .continuous))
        .overlay(alignment: .topTrailing) {
            HStack {
                UnreadBadge(count: model.unreadVisits + model.unreadLeads)
            }
            .padding(24)
        }
    }

    private var kpiStrip: some View {
        let k = model.kpis
        return HStack(spacing: 20) {
            KPIChip(title: "Active leads", value: "\(k.leads)")
            KPIChip(title: "Pending proposals", value: "\(k.proposals)")
            KPIChip(title: "Homeowner approvals", value: "\(k.approvals)")
            KPIChip(title: "Field visits", value: "\(k.visits)")
        }
    }

    private var filters: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Projects").font(.title.weight(.bold))
                Spacer()
                Button(model.sortNewest ? "Newest" : "A–Z") { model.sortNewest.toggle() }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 16) {
                    filterPill("All", selected: model.statusFilter == nil) { model.statusFilter = nil }
                    ForEach(ProjectStatus.homeFilters) { status in
                        filterPill(status.filterLabel, selected: model.statusFilter == status) { model.statusFilter = status }
                    }
                }
            }
        }
    }

    private func filterPill(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.headline)
                .padding(.horizontal, 22)
                .padding(.vertical, 12)
                .background(selected ? BrandTheme.lime : Color.white.opacity(0.08), in: Capsule())
                .foregroundStyle(selected ? BrandTheme.ink : .white)
        }
        .buttonStyle(FocusCardButtonStyle())
    }

    private var projectShelf: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 28) {
                ForEach(model.filteredProjects) { project in
                    Button {
                        Task { await model.openProject(project) }
                    } label: {
                        ProjectCard(project: project, unread: unread(for: project), focused: focusedProject == project.id)
                    }
                    .buttonStyle(FocusCardButtonStyle())
                    .focused($focusedProject, equals: project.id)
                }
            }
            .padding(.vertical, 12)
        }
    }

    private var leadShelf: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Incoming leads").font(.title.weight(.bold))
                UnreadBadge(count: model.unreadLeads)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 24) {
                    ForEach(model.leads.filter { $0.status == .new }) { lead in
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text(lead.name.isEmpty ? lead.email : lead.name).font(.title3.weight(.semibold))
                                if lead.isUnread { Circle().fill(BrandTheme.unread).frame(width: 16, height: 16) }
                            }
                            Text(lead.address.isEmpty ? lead.message : lead.address)
                                .foregroundStyle(BrandTheme.mist)
                                .lineLimit(3)
                            Text(lead.summary).lineLimit(3).font(.callout)
                        }
                        .frame(width: 420, alignment: .leading)
                        .padding(24)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                    }
                }
            }
        }
    }

    private func unread(for project: CloudProjectRecord) -> Bool {
        model.visits.contains { visit in
            FieldVisitRules.isUnread(visit) && (visit.projectId == project.id || FieldVisitRules.fieldProjectID(visit.id) == project.id)
        }
    }
}

struct ProjectCard: View {
    var project: CloudProjectRecord
    var unread: Bool
    var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ZStack(alignment: .topTrailing) {
                if let thumb = project.meta.thumb, let image = imageFromThumb(thumb) {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    BrandTheme.inkSoft
                }
                if unread {
                    Circle().fill(BrandTheme.unread).frame(width: 22, height: 22).padding(14)
                }
            }
            .frame(width: 420, height: 236)
            .clipped()
            Text(project.meta.name).font(.title3.weight(.semibold)).lineLimit(1)
            Text(project.meta.status.label).foregroundStyle(BrandTheme.lime)
            Text(project.meta.client ?? project.meta.address ?? " ")
                .foregroundStyle(BrandTheme.mist)
                .lineLimit(1)
        }
        .frame(width: 420)
        .padding(16)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .strokeBorder(focused ? BrandTheme.lime : .clear, lineWidth: 5)
        }
        .scaleEffect(focused ? 1.06 : 1)
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: focused)
    }
}
