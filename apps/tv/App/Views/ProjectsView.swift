// Every project: stage pills, sorting, and search by dictation.

import ShowroomKit
import SwiftUI

struct StagePills: View {
    @Binding var filter: StageFilter
    let projects: [ProjectCard]
    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 20) {
                ForEach(StageFilter.allCases) { f in
                    let n = projects.count { f.includes($0.stage) }
                    Button { filter = f } label: { HStack(spacing: 14) { Text(f.label); Text("\(n)").monospacedDigit().opacity(0.6) } }
                        .buttonStyle(PillStyle(selected: filter == f)).accessibilityAddTraits(filter == f ? .isSelected : []).accessibilityIdentifier("filter-\(f.rawValue)")
                }
            }.padding(.horizontal, Brand.edge).padding(.vertical, 14)
        }
        .scrollClipDisabled().shelfFocus()
    }
}

struct ProjectGrid: View {
    let list: [ProjectCard]
    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(550), spacing: 55), count: 3), alignment: .leading, spacing: 52) {
            ForEach(list) { ProjectTile(card: $0, width: 550) }
        }
        .padding(.horizontal, Brand.edge).padding(.bottom, 80)
        .shelfFocus()
    }
}

struct ProjectsView: View {
    @Environment(AppModel.self) private var app
    @State private var filter = StageFilter.all
    @State private var sort = ProjectSort.recent
    var body: some View {
        let list = ProjectList.apply(app.store.projects, filter: filter, sort: sort)
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                HStack(spacing: 20) {
                    Text("Projects").font(.screen)
                    Spacer()
                    Text("Sort by").font(.small).foregroundStyle(.white.opacity(0.7))
                    ForEach(ProjectSort.allCases) { s in Button(s.rawValue) { sort = s }.buttonStyle(PillStyle(selected: sort == s)) }
                }
                .padding(.horizontal, Brand.edge).shelfFocus()
                StagePills(filter: $filter, projects: app.store.projects)
                if list.isEmpty { Notice(symbol: "line.3.horizontal.decrease.circle", title: "Nothing in \(filter.label)", message: "Projects move here when their stage changes on any of your devices.") }
                else { ProjectGrid(list: list) }
            }
            .animation(Brand.spring, value: list.map(\.id))
        }
        .scrollClipDisabled()
        .ignoresSafeArea(edges: .horizontal)
    }
}

struct SearchView: View {
    @Environment(AppModel.self) private var app
    @State private var query = ""
    @State private var filter = StageFilter.all
    var body: some View {
        NavigationStack {
            let list = ProjectList.apply(app.store.projects, filter: filter, sort: .recent, query: query)
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    StagePills(filter: $filter, projects: app.store.projects)
                    if list.isEmpty { Notice(symbol: "magnifyingglass", title: "No match for “\(query)”", message: "Try a client’s name, a street, or part of a project’s name.") }
                    else { ProjectGrid(list: list) }
                }
            }
            .scrollClipDisabled()
            .ignoresSafeArea(edges: .horizontal)
            .searchable(text: $query, prompt: "Client, address or project. Hold the mic button to dictate.")
        }
    }
}
