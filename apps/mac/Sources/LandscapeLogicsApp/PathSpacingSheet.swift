// Space-Along-Path Tool Sheet:
// Place path lights, hedges, alternating A-B border plants, or catalog objects evenly along
// any selected walkway, driveway, wall, fence, patio edge, deck, or property line.

import LandscapeLogicsCore
import SwiftUI

struct PathSpacingSheet: View {
    private enum ContentKind: String, CaseIterable, Identifiable {
        case lightsAndItems = "Lights / Objects"
        case singlePlant = "Single Plant / Hedge"
        case alternatingPlants = "Alternating A–B Plants"
        var id: Self { self }
    }

    private enum SpacingModeTab: String, CaseIterable, Identifiable {
        case fixed = "Fixed Spacing"
        case count = "Exact Count"
        var id: Self { self }
    }

    let project: Project
    let initialObjectID: String?
    let edit: (String, (inout Project) -> Void) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var selectedObjID: String
    @State private var contentKind: ContentKind = .lightsAndItems
    @State private var selectedItemID: String
    @State private var selectedPlantA: String
    @State private var selectedPlantB: String
    @State private var containerID: String = "3gal"
    @State private var spacingTab: SpacingModeTab = .fixed
    @State private var spacingFeet: Double = 8.0
    @State private var exactCount: Int = 8
    @State private var side: PathPlacementSide = .right
    @State private var offsetFeet: Double = 1.5
    @State private var startInsetFeet: Double = 2.0
    @State private var endInsetFeet: Double = 2.0
    @State private var alignRotation = true
    @State private var edgeChoice: Int = -1 // -1 = all edges

    private let targets: [(id: String, label: String, points: [Vec2], closed: Bool)]
    private let lightingItems: [ItemDef]
    private let plantList: [PlantDef]

    init(project: Project, initialObjectID: String?, edit: @escaping (String, (inout Project) -> Void) -> Void) {
        self.project = project
        self.initialObjectID = initialObjectID
        self.edit = edit

        var found: [(id: String, label: String, points: [Vec2], closed: Bool)] = []
        for obj in project.objects where !obj.isHidden {
            if let g = PathSpacingEngine.pathGeometry(for: obj) {
                found.append((id: obj.id, label: g.label, points: g.points, closed: g.closed))
            }
        }
        self.targets = found
        let initial = found.first(where: { $0.id == initialObjectID })?.id ?? found.first?.id ?? ""
        _selectedObjID = State(initialValue: initial)

        let cat = Catalog.shared
        let lights = cat.items.filter { $0.light != nil || $0.category == "lighting" || $0.name.lowercased().contains("light") || $0.name.lowercased().contains("bollard") }
        let items = lights.isEmpty ? Array(cat.items.prefix(30)) : lights + cat.items.filter { i in !lights.contains(where: { $0.id == i.id }) }.prefix(25)
        self.lightingItems = items
        _selectedItemID = State(initialValue: lights.first?.id ?? cat.items.first?.id ?? "path-light")

        let plants = cat.plants.sorted { $0.common < $1.common }
        self.plantList = plants
        let boxwood = plants.first(where: { $0.common.localizedCaseInsensitiveContains("Boxwood") })?.id ?? plants.first?.id ?? ""
        let lavender = plants.first(where: { $0.common.localizedCaseInsensitiveContains("Lavender") || $0.common.localizedCaseInsensitiveContains("Hydrangea") })?.id ?? plants.dropFirst().first?.id ?? boxwood
        _selectedPlantA = State(initialValue: boxwood)
        _selectedPlantB = State(initialValue: lavender)
    }

    private var activeTarget: (id: String, label: String, points: [Vec2], closed: Bool)? {
        targets.first { $0.id == selectedObjID }
    }

    private var currentOptions: PathSpacingOptions {
        let content: PathPlacementContent
        switch contentKind {
        case .lightsAndItems: content = .item(itemID: selectedItemID)
        case .singlePlant: content = .plant(speciesID: selectedPlantA, container: containerID)
        case .alternatingPlants: content = .alternatingPlants(speciesA: selectedPlantA, speciesB: selectedPlantB, container: containerID)
        }
        let unitM = project.units == .imperial ? FT : 1.0
        var opt = PathSpacingOptions(content: content)
        opt.mode = spacingTab == .fixed ? .fixedSpacing(meters: max(0.3, spacingFeet * unitM)) : .exactCount(exactCount)
        opt.side = side
        opt.offsetM = max(0, offsetFeet * unitM)
        opt.startInsetM = max(0, startInsetFeet * unitM)
        opt.endInsetM = max(0, endInsetFeet * unitM)
        opt.alignRotation = alignRotation
        opt.edgeIndex = edgeChoice >= 0 ? edgeChoice : nil
        return opt
    }

    private var previewObjects: [DesignObject] {
        guard let t = activeTarget else { return [] }
        return PathSpacingEngine.generate(along: t.points, closed: t.closed, options: currentOptions)
    }

    var body: some View {
        VStack(spacing: 0) {
            WorkflowSheetHeader(
                title: "Space Along Path",
                subtitle: "Array path lights, hedges, alternating borders, or fixtures cleanly along any edge or path.",
                systemImage: "point.topleft.down.to.point.bottomright.curvepath"
            )
            .padding(20)

            Divider()

            if targets.isEmpty {
                ContentUnavailableView(
                    "No Path or Shape Available",
                    systemImage: "line.diagonal",
                    description: Text("Draw a walkway, driveway, fence, wall, patio, or property line first.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HSplitView {
                    controls
                        .frame(minWidth: 340, idealWidth: 375, maxWidth: 420)
                    preview
                        .frame(minWidth: 420, idealWidth: 500)
                }
            }

            Divider()

            HStack {
                Text("\(previewObjects.count) object\(previewObjects.count == 1 ? "" : "s") ready to place")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button {
                    let objs = previewObjects
                    guard !objs.isEmpty else { return }
                    edit("Space Objects Along Path") { p in
                        p.objects.append(contentsOf: objs)
                    }
                    dismiss()
                } label: {
                    Label("Place \(previewObjects.count) Objects", systemImage: "checkmark.circle.fill")
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(previewObjects.isEmpty)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            .background(.bar)
        }
        .frame(minWidth: 820, idealWidth: 920, minHeight: 580, idealHeight: 650)
    }

    private var controls: some View {
        let uLbl = project.units == .imperial ? "ft" : "m"
        return Form {
            Section("Target Path or Edge") {
                Picker("Object", selection: $selectedObjID) {
                    ForEach(targets, id: \.id) { t in
                        Text(t.label).tag(t.id)
                    }
                }
                .onChange(of: selectedObjID) { edgeChoice = -1 }

                if let t = activeTarget, t.closed, t.points.count <= 16 {
                    Picker("Target Edge", selection: $edgeChoice) {
                        Text("Entire Perimeter (\(t.points.count) edges)").tag(-1)
                        ForEach(0..<t.points.count, id: \.self) { idx in
                            Text("Edge \(idx + 1) only").tag(idx)
                        }
                    }
                }
            }

            Section("What to Place") {
                Picker("Type", selection: $contentKind) {
                    ForEach(ContentKind.allCases) { k in Text(k.rawValue).tag(k) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                switch contentKind {
                case .lightsAndItems:
                    Picker("Light / Object", selection: $selectedItemID) {
                        ForEach(lightingItems) { item in
                            Text(item.name).tag(item.id)
                        }
                    }
                case .singlePlant:
                    Picker("Plant Species", selection: $selectedPlantA) {
                        ForEach(plantList) { p in Text(p.common).tag(p.id) }
                    }
                    Picker("Container", selection: $containerID) {
                        ForEach(Catalog.shared.containers) { c in Text(c.label).tag(c.id) }
                    }
                case .alternatingPlants:
                    Picker("Species A", selection: $selectedPlantA) {
                        ForEach(plantList) { p in Text(p.common).tag(p.id) }
                    }
                    Picker("Species B", selection: $selectedPlantB) {
                        ForEach(plantList) { p in Text(p.common).tag(p.id) }
                    }
                    Picker("Container", selection: $containerID) {
                        ForEach(Catalog.shared.containers) { c in Text(c.label).tag(c.id) }
                    }
                }
            }

            Section("Spacing & Offset") {
                Picker("Mode", selection: $spacingTab) {
                    ForEach(SpacingModeTab.allCases) { m in Text(m.rawValue).tag(m) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                if spacingTab == .fixed {
                    HStack {
                        Text("On-Center Spacing (\(uLbl))")
                        Spacer()
                        TextField("8", value: $spacingFeet, format: .number)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 70)
                    }
                } else {
                    Stepper("Count: \(exactCount)", value: $exactCount, in: 1...120)
                }

                Picker("Side", selection: $side) {
                    ForEach(PathPlacementSide.allCases) { s in Text(s.rawValue).tag(s) }
                }

                if side != .onPath {
                    HStack {
                        Text("Offset from Edge (\(uLbl))")
                        Spacer()
                        TextField("1.5", value: $offsetFeet, format: .number)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 70)
                    }
                }

                HStack {
                    Text("Start / End Inset (\(uLbl))")
                    Spacer()
                    TextField("2", value: $startInsetFeet, format: .number)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 56)
                    Text("/")
                    TextField("2", value: $endInsetFeet, format: .number)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 56)
                }

                Toggle("Align rotation to path direction", isOn: $alignRotation)
            }
        }
        .formStyle(.grouped)
    }

    private var preview: some View {
        VStack(spacing: 0) {
            HStack {
                Label("Live Path Preview", systemImage: "eye")
                    .font(.callout.weight(.semibold))
                Spacer()
                Text("\(previewObjects.count) placed")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(LandscapeLogicsStyle.accent)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Color(nsColor: .controlBackgroundColor))

            Divider()

            Canvas { ctx, size in
                guard let target = activeTarget else { return }
                var allPts = target.points
                for obj in previewObjects {
                    if case .plant(let p) = obj { allPts.append(Vec2(p.x, p.y)) }
                    if case .item(let i) = obj { allPts.append(Vec2(i.x, i.y)) }
                }
                guard let b = Rect2(allPts) else { return }
                let pad: CGFloat = 34
                let scale = min((size.width - pad * 2) / CGFloat(max(1, b.width)),
                                (size.height - pad * 2) / CGFloat(max(1, b.height)))
                func pt(_ v: Vec2) -> CGPoint {
                    CGPoint(
                        x: size.width / 2 + CGFloat(v.x - b.center.x) * scale,
                        y: size.height / 2 - CGFloat(v.y - b.center.y) * scale
                    )
                }

                // Draw base shape / path
                var basePath = SwiftUI.Path()
                basePath.move(to: pt(target.points[0]))
                for v in target.points.dropFirst() { basePath.addLine(to: pt(v)) }
                if target.closed { basePath.closeSubpath() }
                if target.closed {
                    ctx.fill(basePath, with: .color(Color.secondary.opacity(0.12)))
                }
                ctx.stroke(basePath, with: .color(.secondary.opacity(0.75)), style: StrokeStyle(lineWidth: 2, dash: [5, 4]))

                // Highlight selected single edge if chosen
                if edgeChoice >= 0 && edgeChoice < target.points.count {
                    var edgeP = SwiftUI.Path()
                    edgeP.move(to: pt(target.points[edgeChoice]))
                    edgeP.addLine(to: pt(target.points[(edgeChoice + 1) % target.points.count]))
                    ctx.stroke(edgeP, with: .color(LandscapeLogicsStyle.accent), lineWidth: 3)
                }

                // Draw previewed objects
                let cat = Catalog.shared
                for obj in previewObjects {
                    switch obj {
                    case .plant(let p):
                        let def = cat.plant(p.species)
                        let r = max(6, CGFloat((def?.spread ?? 0.9) * 0.42) * scale)
                        let c = pt(Vec2(p.x, p.y))
                        let circle = SwiftUI.Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
                        ctx.fill(circle, with: .color(Color(nsColor: NSColor(hex: def?.foliage ?? "#4A7C59")).opacity(0.85)))
                        ctx.stroke(circle, with: .color(.black.opacity(0.35)), lineWidth: 1)
                    case .item(let i):
                        let c = pt(Vec2(i.x, i.y))
                        let glow = SwiftUI.Path(ellipseIn: CGRect(x: c.x - 10, y: c.y - 10, width: 20, height: 20))
                        ctx.fill(glow, with: .color(.yellow.opacity(0.32)))
                        let dot = SwiftUI.Path(ellipseIn: CGRect(x: c.x - 4.5, y: c.y - 4.5, width: 9, height: 9))
                        ctx.fill(dot, with: .color(.orange))
                        ctx.stroke(dot, with: .color(.white), lineWidth: 1.2)
                    default: break
                    }
                }
            }
            .background(Color(nsColor: NSColor(hex: "#F4F6F1")))
        }
    }
}
