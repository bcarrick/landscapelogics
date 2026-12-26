// Drawing tools and searchable plant and object catalogs.

import LandscapeLogicsCore
import SwiftUI

struct LibraryView: View {
    @Bindable var model: EditorModel
    var units: Units = .imperial
    var siteZone: Double?
    var plantZoneFilter = false
    var importedModels: [String: ImportedModel] = [:]
    var used: Set<String> = []

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var searchFocused: Bool
    @State private var section: Section = .draw
    @State private var plantSearch = ""
    @State private var objectSearch = ""
    @State private var plantCategory = ""
    @State private var objectCategory = ""

    private enum Section: String, CaseIterable, Identifiable {
        case draw = "Draw"
        case plants = "Plants"
        case objects = "Objects"

        var id: Self { self }
    }

    private let shapeColumns = [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)]

    var body: some View {
        VStack(spacing: 0) {
            Picker("Library", selection: $section) {
                ForEach(Section.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 12)
            .padding(.vertical, 10)

            switch section {
            case .draw:
                Divider()
                ScrollView {
                    drawTools
                        .padding(12)
                }
            case .plants:
                let matches = Self.plants.filter {
                    (!plantZoneFilter || siteZone.map($0.grows(in:)) != false) &&
                    included(id: $0.id, category: $0.category, terms: [$0.common, $0.botanical] + ($0.tags ?? []))
                }
                catalog(matches, categories: Self.plantCategories, name: "plant", icon: "leaf") { plant in
                    catalogTile(
                        title: plant.common, subtitle: plant.botanical, italicSubtitle: true,
                        symbol: Self.plantIcon(plant.symbol), color: plant.foliage, tool: .plant(plant.id)
                    )
                }
            case .objects:
                let imports = importedModels.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }.map {
                    ItemDef.imported($0)
                }
                let matches = (imports + Self.objects).filter {
                    included(id: $0.id, category: $0.category, terms: [$0.name, $0.subcategory ?? ""] + ($0.tags ?? []))
                }
                let categories = imports.isEmpty ? Self.objectCategories : ["imported"] + Self.objectCategories
                catalog(matches, categories: categories, name: "object", icon: "cube") { item in
                    catalogTile(
                        title: item.name, subtitle: item.subcategory ?? categoryLabel(item.category),
                        symbol: Self.objectIcon(item.category), color: item.colorSlots?.first?.default ?? "#8a8f98",
                        tool: .item(item.id)
                    )
                }
            }
        }
        .onChange(of: section) { searchFocused = false }
    }

    private let usedCategory = "__used"

    private var search: Binding<String> { section == .plants ? $plantSearch : $objectSearch }
    private var category: Binding<String> { section == .plants ? $plantCategory : $objectCategory }

    private static let plants = Catalog.shared.plants.sorted { $0.common.localizedStandardCompare($1.common) == .orderedAscending }
    private static let objects = Catalog.shared.items.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    private static let plantCategories = Set(plants.map(\.category)).sorted()
    private static let objectCategories = Set(objects.map(\.category)).sorted()

    private func included(id: String, category itemCategory: String, terms: [String]) -> Bool {
        let activeCategory = category.wrappedValue
        guard activeCategory.isEmpty || activeCategory == itemCategory || (activeCategory == usedCategory && used.contains(id)) else { return false }
        return search.wrappedValue.split(whereSeparator: \.isWhitespace).allSatisfy { word in
            let query = String(word)
            return itemCategory.localizedStandardContains(query) || categoryLabel(itemCategory).localizedStandardContains(query)
                || terms.contains { $0.localizedStandardContains(query) }
        }
    }

    private func categoryLabel(_ value: String) -> String {
        switch value {
        case "groundcover": "Ground Cover"
        case "pots": "Pots & Planters"
        default: value.replacingOccurrences(of: "-", with: " ").capitalized
        }
    }

    private func catalog<Entry: Identifiable, Row: View>(
        _ entries: [Entry], categories: [String], name: String, icon: String,
        @ViewBuilder row: @escaping (Entry) -> Row
    ) -> some View {
        VStack(spacing: 0) {
            VStack(spacing: 7) {
                searchField(prompt: "Search \(name)s")
                HStack(spacing: 8) {
                    Picker("Category", selection: category) {
                        Text("All categories").tag("")
                        Text("Currently Used").tag(usedCategory)
                        ForEach(categories, id: \.self) { Text(categoryLabel($0)).tag($0) }
                    }
                    .labelsHidden()
                    .controlSize(.small)

                    Spacer(minLength: 0)
                    Text(entries.count == 1 ? "1 \(name)" : "\(entries.count) \(name)s")
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .contentTransition(reduceMotion ? .identity : .opacity)
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: entries.count)
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 10)

            Divider()

            if entries.isEmpty {
                emptyCatalog(name: name, icon: icon)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 3) {
                            Color.clear.frame(height: 0).id("catalog-start")
                                .accessibilityHidden(true)
                            ForEach(entries) { row($0) }
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                    }
                    .onChange(of: search.wrappedValue) { proxy.scrollTo("catalog-start", anchor: .top) }
                    .onChange(of: category.wrappedValue) { proxy.scrollTo("catalog-start", anchor: .top) }
                }
            }
        }
        .id(section)
    }

    private func searchField(prompt: String) -> some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField(prompt, text: search)
                .textFieldStyle(.plain)
                .focused($searchFocused)
                .accessibilityLabel(prompt)
            if !search.wrappedValue.isEmpty {
                Button {
                    search.wrappedValue = ""
                    searchFocused = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
                .help("Clear search")
            }
        }
        .font(.callout)
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(searchFocused ? LandscapeLogicsStyle.accent : Color.primary.opacity(0.14), lineWidth: searchFocused ? 1.5 : 1)
                .allowsHitTesting(false)
        }
    }

    private func emptyCatalog(name: String, icon: String) -> some View {
        let filtered = !search.wrappedValue.isEmpty || !category.wrappedValue.isEmpty
        return VStack(spacing: 10) {
            Image(systemName: filtered ? "magnifyingglass" : icon)
                .font(.title2)
                .foregroundStyle(LandscapeLogicsStyle.accent)
                .accessibilityHidden(true)
            Text(filtered ? "No matching \(name)s" : "No \(name)s available")
                .font(.callout.weight(.semibold))
            if filtered {
                Button("Clear filters") {
                    search.wrappedValue = ""
                    category.wrappedValue = ""
                    searchFocused = true
                }
                .controlSize(.small)
            }
        }
        .multilineTextAlignment(.center)
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var drawTools: some View {
        VStack(alignment: .leading, spacing: 13) {
            toolRow("Select and Move", "cursorarrow", .select)

            toolGroup("Shapes") {
                LazyVGrid(columns: shapeColumns, spacing: 6) {
                    ForEach(ShapeKind.allCases) { kind in
                        shapeTile(kind)
                    }
                }
                toolRow("Cut Hole", Tool.carve.symbol, .carve)
                    .help("Select a patio, deck, planter or custom shape, then draw the hole: a planting pocket or an opening")
                toolRow("Score Line", Tool.score.symbol, .score)
                    .help("Draw a saw cut or joint line across a patio or walk")
                toolRow("Stairs", Tool.stairs.symbol, .stairs)
                    .help("Free-standing steps: click the top edge, then drag the way they go down")
                toolRow("Deck Stairs", Tool.deckStair.symbol, .deckStair)
                    .help("Click a deck edge to add stairs there")
            }

            toolGroup("Measure & Layout") {
                toolRow("Measure", Tool.measure.symbol, .measure)
                    .help("Read a distance without adding anything to the design")
                toolRow("3D Measure", Tool.measure3D.symbol, .measure3D)
                    .help("A saved measurement between two points on surfaces, with its rise and run, shown in 3D")
                toolRow("Guide Line", Tool.guide.symbol, .guide)
                    .help("A construction line that shapes snap to while you draw")
            }

            toolGroup("Transportation") {
                toolRow("Road Centerline", "road.lanes", .road)
            }

            toolGroup("Boundaries") {
                toolRow("Wall", "rectangle.split.1x2", .wall(.wall))
                toolRow("Retaining Wall", "square.stack.3d.down.right", .wall(.retaining))
                toolRow("Fence", "rectangle.split.3x1", .wall(.fence))
                toolRow("Gate", Tool.gate.symbol, .gate)
                    .help("Click a wall or fence to add a gate")
                toolRow("Hedge", "leaf.fill", .wall(.hedge))
            }

            toolGroup("Terrain") {
                ForEach(SculptMode.allCases) { mode in
                    toolRow(mode.label, mode.symbol, .sculpt(mode))
                }
                toolRow("Paint Ground Cover", "paintbrush", .paint)
                if model.tool.isBrush { brushControls }
                toolRow("Elevation Point", "mappin.and.ellipse", .terrainPoint)
                toolRow("Terrain Line", "point.topleft.down.to.point.bottomright.curvepath", .terrainLine)
            }

            toolGroup("Lighting") {
                toolRow("String Lights", "lightbulb", .stringLights)
            }

            toolGroup("Irrigation") {
                toolRow("Pipe", "point.3.connected.trianglepath.dotted", .markup(.irrigationPipe))
                toolRow("Sprinkler", "sprinkler", .markup(.sprinkler))
                toolRow("Valve", "diamond", .markup(.irrigationValve))
            }

            toolGroup("Construction Markup") {
                toolRow("Utility Line", "point.3.connected.trianglepath.dotted", .markup(.line))
                if model.tool == .markup(.line) {
                    Picker("Layer", selection: $model.markupLayer) {
                        Text("Electrical").tag("elec")
                        Text("Plumbing").tag("water")
                        Text("Gas").tag("gas")
                        Text("Irrigation").tag("irr")
                        Text("Notes").tag("notes")
                    }
                    .controlSize(.small)
                    .padding(8)
                }
                toolRow("Dimension", "ruler", .markup(.dimension))
                toolRow("Text", "textformat", .markup(.text))
                toolRow("Callout", "text.bubble", .markup(.callout))
                toolRow("Revision Cloud", "cloud", .markup(.cloud))
                toolRow("Arrow", "arrow.up.right", .markup(.arrow))
                toolRow("Rectangle", "rectangle", .markup(.rect))
                toolRow("Circle", "circle", .markup(.circle))
                toolRow("Cross-Section Line", "line.diagonal.arrow", .section)
            }
        }
    }

    private func toolGroup<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .accessibilityAddTraits(.isHeader)
            content()
        }
    }

    private var brushControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                brushLabel("Size", value: LengthFormat.format(model.brushRadius * 2, units: units))
                Slider(value: $model.brushRadius, in: 0.3...8) { Text("Brush size") }
                    .labelsHidden()
                    .accessibilityValue(LengthFormat.format(model.brushRadius * 2, units: units))
            }
            VStack(alignment: .leading, spacing: 2) {
                brushLabel("Strength", value: "\(Int(model.brushStrength * 100))%")
                Slider(value: $model.brushStrength, in: 0.05...1) { Text("Brush strength") }
                    .labelsHidden()
                    .accessibilityValue("\(Int(model.brushStrength * 100)) percent")
            }
            if model.tool == .paint {
                Picker("Ground Cover", selection: $model.paintMaterial) {
                    Text("Erase paint").tag("__erase__")
                    ForEach(Catalog.shared.materials.filter { ["grass", "gravel", "mulch", "sand", "soil"].contains($0.category) }) { material in
                        Text(material.name).tag(material.id)
                    }
                }
            }
        }
        .controlSize(.small)
        .padding(9)
        .background(LandscapeLogicsStyle.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
        .padding(.vertical, 2)
    }

    private func brushLabel(_ title: String, value: String) -> some View {
        HStack {
            Text(title)
            Spacer(minLength: 4)
            Text(value).monospacedDigit().foregroundStyle(.secondary)
        }
        .font(.caption)
        .accessibilityHidden(true)
    }

    private func shapeTile(_ kind: ShapeKind) -> some View {
        let tool = Tool.rectangle(kind)
        let active = model.tool == tool
        return Button {
            model.tool = tool
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                Image(systemName: kind.symbol)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(LandscapeLogicsStyle.accent)
                    .accessibilityHidden(true)
                Text(kind.label)
                    .font(.caption.weight(.medium))
            }
            .frame(maxWidth: .infinity, minHeight: 42, alignment: .leading)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .contentShape(Rectangle())
            .overlay(alignment: .topTrailing) {
                if active { selectionMark.padding(6) }
            }
        }
        .buttonStyle(LibraryTileStyle(selected: active, outlined: true))
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private func toolRow(_ title: String, _ symbol: String, _ tool: Tool) -> some View {
        let active = model.tool == tool
        return Button {
            model.tool = tool
        } label: {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                    .foregroundStyle(LandscapeLogicsStyle.accent)
                    .frame(width: 19)
                    .accessibilityHidden(true)
                Text(title)
                Spacer(minLength: 3)
                if active { selectionMark }
            }
            .font(.callout)
            .padding(.horizontal, 7)
            .padding(.vertical, 5)
            .contentShape(Rectangle())
        }
        .buttonStyle(LibraryTileStyle(selected: active))
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private func catalogTile(
        title: String, subtitle: String, italicSubtitle: Bool = false, symbol: String, color: String, tool: Tool
    ) -> some View {
        let active = model.tool == tool
        let swatch = Color(nsColor: NSColor(hex: color))
        return Button {
            model.tool = tool
        } label: {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.primary.opacity(0.72))
                    .frame(width: 32, height: 32)
                    .background(swatch.opacity(0.24), in: RoundedRectangle(cornerRadius: 8))
                    .overlay(alignment: .bottomTrailing) {
                        Circle()
                            .fill(swatch)
                            .frame(width: 8, height: 8)
                            .overlay { Circle().strokeBorder(Color.primary.opacity(0.18)) }
                            .padding(3)
                    }
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.callout.weight(.medium))
                    Text(subtitle)
                        .font(italicSubtitle ? .caption.italic() : .caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 3)
                if active { selectionMark }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(LibraryTileStyle(selected: active))
        .accessibilityAddTraits(active ? .isSelected : [])
        .accessibilityHint("Makes this item available to place in the plan.")
    }

    private var selectionMark: some View {
        Image(systemName: "checkmark.circle.fill")
            .font(.caption2.weight(.semibold))
            .foregroundStyle(LandscapeLogicsStyle.accent)
            .accessibilityHidden(true)
    }

    private static func plantIcon(_ symbol: String) -> String {
        switch symbol {
        case "canopy-branch", "canopy-scallop", "canopy-circle", "conifer-star": "tree"
        case "flower-burst": "camera.macro"
        case "grass-tuft", "groundcover-hatch": "leaf"
        default: "leaf.fill"
        }
    }

    private static func objectIcon(_ category: String) -> String {
        switch category {
        case "animals": "pawprint"
        case "decor": "sparkles"
        case "dining": "fork.knife"
        case "fire": "flame"
        case "kitchen": "cooktop"
        case "lighting": "lightbulb"
        case "lounge": "chair.lounge"
        case "people": "person"
        case "play": "basketball"
        case "pots": "leaf"
        case "rocks": "mountain.2"
        case "shade": "umbrella"
        case "structures": "house"
        case "utility": "wrench.and.screwdriver"
        case "vehicles": "car"
        default: "cube"
        }
    }
}

struct LibraryTileStyle: ButtonStyle {
    var selected: Bool
    var outlined = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 8)
        let idleFill = Color.primary.opacity(outlined ? 0.035 : 0)
        return configuration.label
            .background {
                shape.fill(selected ? LandscapeLogicsStyle.accent.opacity(0.16) : hovered ? Color.primary.opacity(0.08) : idleFill)
            }
            .overlay {
                shape.strokeBorder(selected ? LandscapeLogicsStyle.accent.opacity(0.38) : Color.primary.opacity(outlined ? 0.10 : 0))
                    .allowsHitTesting(false)
            }
            .opacity(configuration.isPressed ? 0.72 : 1)
            .onHover { hovered = $0 }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: hovered)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: selected)
    }
}
