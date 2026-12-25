import SwiftUI

struct HomeHubView: View {
    @EnvironmentObject private var store: TVStore
    @State private var path = NavigationPath()

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 38) {
                    HStack(alignment: .center, spacing: 28) {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("LandscapeLogics")
                                .font(.system(size: 72, weight: .bold, design: .rounded))
                                .foregroundStyle(LinearGradient(colors: [Color.llLime, Color.llEmerald], startPoint: .leading, endPoint: .trailing))
                            Text("Studio & Client Showroom")
                                .font(.title.weight(.medium)).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if store.isLoading { ProgressView().tint(.llLime) }
                        Toggle("Client Presentation", isOn: Binding(get: { store.presentationMode }, set: store.togglePresentation))
                    }
                    .padding(.horizontal, 90)

                    if let hero = store.filteredProjects.first {
                        NavigationLink(value: hero) {
                            ZStack(alignment: .bottomLeading) {
                                RemoteImage(url: hero.firstImage?.url, token: store.session?.idToken)
                                    .frame(height: 520).clipped()
                                LinearGradient(colors: [.clear, .clear, .black.opacity(0.88)], startPoint: .top, endPoint: .bottom)
                                VStack(alignment: .leading, spacing: 10) {
                                    Text(hero.stage.title.uppercased()).font(.caption.weight(.bold)).foregroundStyle(Color.llLime)
                                    Text(hero.name).font(.system(size: 56, weight: .semibold, design: .rounded))
                                    Text(hero.address.isEmpty ? hero.clientName : hero.address).font(.title3)
                                    Label("Open Studio", systemImage: "arrow.right.circle.fill").padding(.top, 10)
                                }
                                .padding(58)
                            }
                            .frame(height: 520)
                            .clipShape(RoundedRectangle(cornerRadius: 34, style: .continuous))
                        }
                        .buttonStyle(.plain).hoverEffect(.highlight).padding(.horizontal, 90)
                    }

                    HStack(spacing: 26) {
                        KPI(value: "\(store.projects.filter { $0.stage != .completed }.count)", title: "Active Projects", symbol: "folder.fill", color: .llEmerald)
                        KPI(value: "\(store.leads.filter { $0.status == "new" }.count)", title: "Incoming Leads", symbol: "person.badge.plus", color: .blue)
                        KPI(value: "\(store.proposals.filter { $0.approvedOptionID == nil }.count)", title: "Pending Proposals", symbol: "doc.text", color: .orange)
                        KPI(value: "\(store.fieldVisits.filter { $0.unread }.count)", title: "Field Visits", symbol: "figure.walk", color: .llTeal)
                    }
                    .padding(.horizontal, 90)

                    VStack(alignment: .leading, spacing: 22) {
                        HStack {
                            SectionHeading(title: "Projects")
                            Spacer()
                            TextField("Search projects, clients, or addresses", text: $store.searchText)
                                .frame(width: 680)
                            Button("Sort: \(store.sortNewestFirst ? "Newest" : "Name")") {
                                store.sortNewestFirst.toggle()
                            }
                        }
                        .padding(.horizontal, 90)
                        ScrollView(.horizontal) {
                            HStack(spacing: 28) {
                                ForEach(store.filteredProjects) { ProjectCard(project: $0) }
                            }.padding(.horizontal, 90).padding(.vertical, 28)
                        }
                        HStack(spacing: 16) {
                            FilterPill(title: "All", selected: store.statusFilter == nil) { store.statusFilter = nil }
                            ForEach([PipelineStage.newLead, .siteVisit, .designing, .proposalSent, .approved], id: \.self) { stage in
                                FilterPill(title: stage.title, selected: store.statusFilter == stage) { store.statusFilter = stage }
                            }
                        }.padding(.horizontal, 90)
                    }

                    if !store.presentationMode && !store.leads.isEmpty {
                        SectionHeading(title: "Incoming Leads").padding(.horizontal, 90)
                        ScrollView(.horizontal) {
                            HStack(spacing: 24) {
                                ForEach(store.leads.sorted { $0.receivedAt ?? .distantPast > $1.receivedAt ?? .distantPast }) { lead in
                                    LeadCard(lead: lead)
                                }
                            }.padding(.horizontal, 90).padding(.vertical, 16)
                        }
                    }

                    if !store.presentationMode && !store.fieldVisits.isEmpty {
                        SectionHeading(title: "Field Visits").padding(.horizontal, 90)
                        ScrollView(.horizontal) {
                            HStack(spacing: 24) {
                                ForEach(store.fieldVisits) { visit in
                                    Button {
                                        if let project = store.projects.first(where: { $0.id == visit.projectID }) { path.append(project) }
                                        if visit.unread { Task { await store.markVisitSeen(visit) } }
                                    } label: {
                                        GlassPanel {
                                            VStack(alignment: .leading, spacing: 14) {
                                                HStack {
                                                    Image(systemName: "figure.walk").foregroundStyle(Color.llTeal)
                                                    Spacer()
                                                    if visit.unread { Circle().fill(.blue).frame(width: 16, height: 16) }
                                                }
                                                Text(visit.title).font(.title3.weight(.semibold)).lineLimit(2)
                                                Text("Revision \(visit.revision) · \(visit.updatedAt?.formatted(date: .abbreviated, time: .shortened) ?? "Just synced")")
                                                    .foregroundStyle(.secondary).font(.callout)
                                            }.frame(width: 340, height: 180, alignment: .leading)
                                        }
                                    }
                                    .buttonStyle(.card).hoverEffect(.highlight)
                                }
                            }.padding(.horizontal, 90).padding(.vertical, 16)
                        }
                    }
                    Color.clear.frame(height: 60)
                }
            }
            .navigationDestination(for: TVProject.self) { ProjectStudioView(project: $0) }
            .ignoresSafeArea(edges: .horizontal)
        }
    }
}

struct FilterPill: View {
    let title: String
    let selected: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title).font(.callout.weight(.semibold))
                .padding(.horizontal, 26).padding(.vertical, 15)
                .background(selected ? Color.llEmerald : Color.white.opacity(0.09), in: Capsule())
        }
        .buttonStyle(.plain).hoverEffect(.highlight)
    }
}

struct SectionHeading: View {
    let title: String
    var body: some View { Text(title).font(.system(size: 38, weight: .semibold, design: .rounded)) }
}

struct LeadCard: View {
    let lead: Lead
    var body: some View {
        Button {} label: {
            GlassPanel {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text(lead.service.isEmpty ? "Estimate Request" : lead.service).font(.headline).foregroundStyle(Color.llLime)
                        Spacer()
                        if lead.unread { Circle().fill(.blue).frame(width: 16, height: 16) }
                    }
                    Text(lead.name).font(.title3.weight(.semibold))
                    Text(lead.address).foregroundStyle(.secondary)
                    Text(lead.summary).lineLimit(3).foregroundStyle(.secondary).font(.body)
                }
                .frame(width: 430, height: 220, alignment: .topLeading)
            }
        }
        .buttonStyle(.card).hoverEffect(.highlight)
    }
}
