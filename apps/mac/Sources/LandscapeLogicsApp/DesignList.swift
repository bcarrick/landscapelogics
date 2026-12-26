import LandscapeLogicsCore
import SwiftUI

struct DesignList: View {
    let project: Project
    let model: EditorModel
    let edit: (String, (inout Project) -> Void) -> Void
    @State private var query = ""
    @State private var byLayer = false

    private func title(_ object: DesignObject) -> String {
        if let name = object.name, !name.isEmpty { return name }
        switch object {
        case .plant(let plant): return Catalog.shared.plant(plant.species)?.common ?? object.typeLabel
        case .item(let item): return Catalog.shared.item(item.item)?.name ?? object.typeLabel
        case .hardscape(let slab): return slab.water?.kind.label ?? slab.kind.rawValue.capitalized
        case .wall(let wall): return wall.kind.rawValue.capitalized
        case .other("markup", let raw): return MarkupKind(rawValue: raw["kind"]?.stringValue ?? "")?.label ?? object.typeLabel
        default: return object.typeLabel
        }
    }

    private func group(_ object: DesignObject) -> String {
        if byLayer {
            if case .other("markup", let raw) = object, let layer = raw["layer"]?.stringValue {
                return project.markupLayers[layer]?.name ?? layer
            }
            return "Design"
        }
        if case .hardscape(let slab) = object, slab.water != nil { return "Water Features" }
        return object.typeLabel
    }

    var body: some View {
        let groups = Dictionary(grouping: project.objects) { group($0) }
        VStack(spacing: 8) {
            TextField("Find design objects", text: $query)
                .padding(.horizontal, 10)
                .padding(.top, 8)
            Picker("Group by", selection: $byLayer) {
                Text("Object Type").tag(false)
                Text("Layer").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 10)

            if project.objects.isEmpty {
                ContentUnavailableView("No Design Objects", systemImage: "list.bullet.rectangle")
            } else {
                List {
                    ForEach(groups.keys.sorted(), id: \.self) { name in
                        let all = groups[name] ?? []
                        let matches = all.filter { query.isEmpty || name.localizedStandardContains(query) || title($0).localizedStandardContains(query) }
                        if !matches.isEmpty {
                            Section {
                                ForEach(matches) { row($0) }
                            } header: {
                                HStack {
                                    Text(name)
                                    Spacer()
                                    controls(all)
                                }
                            }
                        }
                    }
                }
                .listStyle(.sidebar)
            }
        }
    }

    private func row(_ object: DesignObject) -> some View {
        HStack(spacing: 4) {
            Button {
                model.tool = .select
                model.selection = object.id
            } label: {
                HStack {
                    Text(title(object)).lineLimit(1)
                    Spacer()
                    if model.selection == object.id {
                        Image(systemName: "checkmark")
                            .foregroundStyle(.tint)
                            .accessibilityLabel("Selected")
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(project.isVisible(object) ? .primary : .secondary)
            controls([object])
        }
    }

    private func controls(_ objects: [DesignObject]) -> some View {
        let hide = objects.contains { !$0.isHidden }
        let lock = objects.contains { !$0.isLocked }
        return HStack(spacing: 7) {
            Button {
                change(hide ? "Hide Objects" : "Show Objects", objects) { $0.settingHidden(hide) }
            } label: { Image(systemName: hide ? "eye" : "eye.slash") }
            .help(hide ? "Hide" : "Show")
            .accessibilityLabel(hide ? "Hide" : "Show")
            Button {
                change(lock ? "Lock Objects" : "Unlock Objects", objects) { $0.settingLocked(lock) }
            } label: { Image(systemName: lock ? "lock.open" : "lock") }
            .help(lock ? "Lock" : "Unlock")
            .accessibilityLabel(lock ? "Lock" : "Unlock")
        }
        .buttonStyle(.borderless)
        .foregroundStyle(.secondary)
        .font(.caption)
    }

    private func change(_ name: String, _ objects: [DesignObject], _ transform: (DesignObject) -> DesignObject) {
        let ids = Set(objects.map(\.id))
        edit(name) { project in
            for index in project.objects.indices where ids.contains(project.objects[index].id) {
                project.objects[index] = transform(project.objects[index])
            }
        }
    }
}
