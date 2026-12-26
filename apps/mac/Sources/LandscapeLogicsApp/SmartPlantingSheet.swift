// Interactive Smart Auto-Populate Planting Bed studio:
// 8 curated design styles, 5 layout patterns, 7 height-tier orientations, live Sun-Hours Shade Map
// microclimate matching, USDA zone filter, spacing & evergreen sliders, budget ceiling,
// custom species pinning/exclusion, live 2D preview canvas, and 4-season bloom readout.

import LandscapeLogicsCore
import SwiftUI

struct SmartPlantingSheet: View {
    let project: Project
    let initialBedID: String?
    let edit: (String, (inout Project) -> Void) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var selectedBedID: String
    @State private var options = AutoPopulateOptions()
    @State private var enableBudgetCap = false
    @State private var budgetCapValue: Double = 3500
    @State private var speciesSearch = ""
    @State private var cachedSunMap: SunHoursMap?
    @State private var result: AutoPopulateResult?

    private let beds: [(id: String, name: String, areaM2: Double, points: [PathPoint], holes: [[PathPoint]])]
    private let site: SiteModel

    init(project: Project, initialBedID: String?, edit: @escaping (String, (inout Project) -> Void) -> Void) {
        self.project = project
        self.initialBedID = initialBedID
        self.edit = edit
        let siteModel = SiteModel(project)
        self.site = siteModel
        let eligible = SmartPlantingEngine.eligibleBeds(in: project)
        self.beds = eligible
        let initial = eligible.first(where: { $0.id == initialBedID })?.id ?? eligible.first?.id ?? ""
        _selectedBedID = State(initialValue: initial)
    }

    private var activeBed: (id: String, name: String, areaM2: Double, points: [PathPoint], holes: [[PathPoint]])? {
        beds.first { $0.id == selectedBedID }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                WorkflowSheetHeader(
                    title: "Smart Auto-Populate Planting Bed",
                    subtitle: "Generate 3-tier layered, collision-free, horticulturally matched planting layouts.",
                    systemImage: "sparkles"
                )
                Button {
                    options.seed += 1
                    recompute()
                } label: {
                    Label("Re-Roll Variation", systemImage: "dice")
                }
                .disabled(activeBed == nil)
                .help("Generate a fresh layout & species mix with the same rules")
            }
            .padding(20)

            Divider()

            if beds.isEmpty {
                ContentUnavailableView(
                    "No Planting Beds Found",
                    systemImage: "camera.macro",
                    description: Text("Draw a Planting Bed, Raised Planter, or Lawn shape in the 2D Site Plan first, then open Smart Auto-Populate.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HSplitView {
                    controlsPane
                        .frame(minWidth: 365, idealWidth: 395, maxWidth: 440)
                    previewPane
                        .frame(minWidth: 480, idealWidth: 580)
                }
            }

            Divider()

            footer
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
                .background(.bar)
        }
        .frame(minWidth: 920, idealWidth: 1060, minHeight: 650, idealHeight: 740)
        .task {
            cachedSunMap = SiteAnalysis.computeSunHours(project, site: site, season: .summer, resolution: 34)
            recompute()
        }
        .onChange(of: selectedBedID) { recompute() }
        .onChange(of: options) { recompute() }
        .onChange(of: enableBudgetCap) { syncBudgetCap() }
        .onChange(of: budgetCapValue) { syncBudgetCap() }
    }

    // MARK: - Left Controls Panel

    private var controlsPane: some View {
        Form {
            Section("Target Planting Bed") {
                Picker("Bed / Planter", selection: $selectedBedID) {
                    ForEach(beds, id: \.id) { b in
                        Text("\(b.name) (\(DataValue.area(b.areaM2).formatted(project.units)))").tag(b.id)
                    }
                }
                Toggle("Replace existing plants inside bed", isOn: $options.replaceExistingInBed)
            }

            Section("Design Style & Structure") {
                Picker("Style Preset", selection: Binding(
                    get: { options.style },
                    set: { newStyle in
                        options.style = newStyle
                        options.pattern = newStyle.defaultPattern
                        options.evergreenRatio = newStyle.defaultEvergreenRatio
                        if newStyle == .shadeWoodland && options.sunMode == .fullSun {
                            options.sunMode = .partShade
                        }
                        if newStyle == .droughtXeriscape {
                            options.lowWaterOnly = true
                        }
                        if newStyle == .pollinatorNative {
                            options.pollinatorFocus = true
                            options.nativePreferred = true
                        }
                    }
                )) {
                    ForEach(PlantingStyle.allCases) { st in
                        Text(st.label).tag(st)
                    }
                }
                Text(options.style.subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Picker("Layout Pattern", selection: $options.pattern) {
                    ForEach(PlantingPattern.allCases) { pat in
                        Text(pat.label).tag(pat)
                    }
                }

                Picker("Height Layering", selection: $options.tierOrientation) {
                    ForEach(TierOrientation.allCases) { ori in
                        Text(ori.label).tag(ori)
                    }
                }

                Picker("Sun Matching", selection: $options.sunMode) {
                    ForEach(PlantingSunMode.allCases) { sm in
                        Text(sm.label).tag(sm)
                    }
                }
            }

            Section("Density, Palette & Budget") {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Planting Density")
                        Spacer()
                        Text(densityLabel)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(LandscapeLogicsStyle.accent)
                    }
                    Slider(value: $options.spacingFactor, in: 0.65...1.30, step: 0.05)
                    HStack {
                        Text("Lush Instant").font(.caption2).foregroundStyle(.secondary)
                        Spacer()
                        Text("Mature Spread").font(.caption2).foregroundStyle(.secondary)
                        Spacer()
                        Text("Open").font(.caption2).foregroundStyle(.secondary)
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Evergreen Backbone")
                        Spacer()
                        Text("\(Int((options.evergreenRatio * 100).rounded()))%")
                            .font(.caption.weight(.semibold))
                            .monospacedDigit()
                    }
                    Slider(value: $options.evergreenRatio, in: 0...1, step: 0.05)
                }

                Stepper("Max Species Variety: \(options.maxSpeciesCount)", value: $options.maxSpeciesCount, in: 3...10)

                Picker("Container Sizes", selection: $options.containerTier) {
                    ForEach(ContainerTier.allCases) { tier in
                        Text(tier.label).tag(tier)
                    }
                }

                Toggle("Cap Bed Planting Budget", isOn: $enableBudgetCap)
                if enableBudgetCap {
                    HStack {
                        Text("Max Budget")
                        Spacer()
                        TextField("3500", value: $budgetCapValue, format: .currency(code: "USD"))
                            .multilineTextAlignment(.trailing)
                            .frame(width: 110)
                    }
                }
            }

            Section("Horticultural Rules") {
                Toggle("Filter by Hardiness Zone", isOn: $options.respectHardinessZone)
                if options.respectHardinessZone {
                    Picker("USDA Zone", selection: Binding<Int>(
                        get: { options.overrideZone ?? Int((project.site.zone ?? 6).rounded()) },
                        set: { options.overrideZone = $0 }
                    )) {
                        ForEach(3...11, id: \.self) { z in Text("Zone \(z)").tag(z) }
                    }
                }
                Toggle("4-Season Bloom & Color Balance", isOn: $options.fourSeasonInterest)
                Toggle("Include Focal Accent Trees (Large Beds)", isOn: $options.includeAccentTrees)
                Toggle("Pollinator & Hummingbird Focus", isOn: $options.pollinatorFocus)
                Toggle("Prefer Regional Native Species", isOn: $options.nativePreferred)
                Toggle("Deer-Resistant Species Only", isOn: $options.deerResistantOnly)
                Toggle("Low-Water / Drought-Tolerant Only", isOn: $options.lowWaterOnly)
            }

            Section("Pin Must-Include Species") {
                TextField("Search 403 catalog plants to pin…", text: $speciesSearch)
                    .textFieldStyle(.roundedBorder)

                if !speciesSearch.trimmingCharacters(in: .whitespaces).isEmpty {
                    let q = speciesSearch.lowercased()
                    let matches = Catalog.shared.plants.filter {
                        $0.common.lowercased().contains(q) || $0.botanical.lowercased().contains(q)
                    }.prefix(6)
                    ForEach(Array(matches)) { def in
                        let isPinned = options.pinnedSpeciesIDs.contains(def.id)
                        HStack {
                            Circle()
                                .fill(Color(nsColor: NSColor(hex: def.foliage)))
                                .frame(width: 10, height: 10)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(def.common).font(.callout)
                                Text(def.botanical).font(.caption2).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button(isPinned ? "Unpin" : "Pin") {
                                if isPinned {
                                    options.pinnedSpeciesIDs.removeAll { $0 == def.id }
                                } else {
                                    options.excludedSpeciesIDs.removeAll { $0 == def.id }
                                    options.pinnedSpeciesIDs.append(def.id)
                                }
                            }
                            .controlSize(.small)
                        }
                    }
                }

                if !options.pinnedSpeciesIDs.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Pinned (\(options.pinnedSpeciesIDs.count))").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                        ForEach(options.pinnedSpeciesIDs, id: \.self) { pid in
                            HStack {
                                Image(systemName: "pin.fill").font(.caption2).foregroundStyle(LandscapeLogicsStyle.accent)
                                Text(Catalog.shared.plant(pid)?.common ?? pid).font(.caption)
                                Spacer()
                                Button { options.pinnedSpeciesIDs.removeAll { $0 == pid } } label: {
                                    Image(systemName: "xmark").font(.caption2)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                if !options.excludedSpeciesIDs.isEmpty {
                    HStack {
                        Text("\(options.excludedSpeciesIDs.count) species excluded").font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button("Reset Exclusions") { options.excludedSpeciesIDs.removeAll() }
                            .controlSize(.small)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - Right Live Preview & Telemetry Pane

    private var previewPane: some View {
        VStack(spacing: 0) {
            // Live KPI Strip
            if let res = result {
                HStack(spacing: 14) {
                    kpiPill(title: "PLANTS", value: "\(res.plants.count)", tint: LandscapeLogicsStyle.accent)
                    kpiPill(title: "EST. COST", value: currency(res.estimatedCostUSD), tint: .primary)
                    kpiPill(title: "EVERGREEN", value: "\(Int(res.evergreenPercent.rounded()))%", tint: .green)
                    Divider().frame(height: 26)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("4-SEASON INTEREST").font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary)
                        HStack(spacing: 6) {
                            seasonBadge("Spr", count: res.seasonCounts.spring, color: .pink)
                            seasonBadge("Sum", count: res.seasonCounts.summer, color: .orange)
                            seasonBadge("Fall", count: res.seasonCounts.fall, color: .brown)
                            seasonBadge("Win", count: res.seasonCounts.winter, color: .teal)
                        }
                    }
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(Color(nsColor: .controlBackgroundColor))

                Divider()
            }

            // Live 2D Bed Preview Canvas
            if let bed = activeBed, let res = result {
                VStack(spacing: 0) {
                    ZStack(alignment: .bottomLeading) {
                        BedPreviewCanvas(
                            bedPoints: bed.points,
                            bedHoles: bed.holes,
                            plants: res.plants,
                            sunMap: options.sunMode == .autoFromSunMap ? cachedSunMap : nil
                        )
                        .frame(minHeight: 270, maxHeight: 330)
                        .background(Color(nsColor: NSColor(hex: "#F4F6F1")))

                        Text(res.sunSummary)
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(.regularMaterial, in: Capsule())
                            .padding(10)
                    }

                    Divider()

                    // Generated Palette Breakdown with Pin / Exclude actions
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Generated Palette (\(res.palette.count) species)")
                                .font(.callout.weight(.semibold))
                            Spacer()
                            Text("Click × to swap out any species")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 10)

                        ScrollView {
                            LazyVStack(spacing: 6) {
                                ForEach(res.palette) { item in
                                    paletteRow(item)
                                }
                            }
                            .padding(.horizontal, 16)
                            .padding(.bottom, 12)
                        }
                    }
                }
            }
        }
    }

    private func paletteRow(_ item: PaletteSpeciesSummary) -> some View {
        let isPinned = options.pinnedSpeciesIDs.contains(item.speciesID)
        return HStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill(Color(nsColor: NSColor(hex: item.foliageHex)))
                    .frame(width: 22, height: 22)
                if let fl = item.flowerHex {
                    Circle()
                        .fill(Color(nsColor: NSColor(hex: fl)))
                        .frame(width: 8, height: 8)
                }
            }

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(item.common).font(.callout.weight(.semibold))
                    Text(item.role.rawValue)
                        .font(.system(size: 9.5, weight: .semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(roleColor(item.role).opacity(0.16), in: Capsule())
                        .foregroundStyle(roleColor(item.role))
                    if item.evergreen {
                        Text("Evergreen")
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                }
                Text("\(item.botanical) · \(Catalog.shared.container(item.container)?.label ?? item.container)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Text("×\(item.count)")
                .font(.callout.weight(.bold))
                .monospacedDigit()
                .foregroundStyle(LandscapeLogicsStyle.accent)

            Button {
                if isPinned {
                    options.pinnedSpeciesIDs.removeAll { $0 == item.speciesID }
                } else {
                    options.pinnedSpeciesIDs.append(item.speciesID)
                }
            } label: {
                Image(systemName: isPinned ? "pin.fill" : "pin")
                    .font(.caption)
                    .foregroundStyle(isPinned ? LandscapeLogicsStyle.accent : .secondary)
            }
            .buttonStyle(.borderless)
            .help(isPinned ? "Unpin species" : "Pin species to keep on re-roll")

            Button {
                options.pinnedSpeciesIDs.removeAll { $0 == item.speciesID }
                options.excludedSpeciesIDs.append(item.speciesID)
            } label: {
                Image(systemName: "xmark.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .help("Exclude this species and replace automatically")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Color(nsColor: .separatorColor).opacity(0.6)) }
    }

    // MARK: - Footer

    private var footer: some View {
        HStack {
            if let res = result, !res.removedExistingIDs.isEmpty {
                Label("Will replace \(res.removedExistingIDs.count) existing plant(s) in this bed", systemImage: "arrow.triangle.2.circlepath")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Cancel") { dismiss() }
                .keyboardShortcut(.cancelAction)
            Button {
                applyPlants()
            } label: {
                Label("Populate Bed (\(result?.plants.count ?? 0) Plants)", systemImage: "sparkles")
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.defaultAction)
            .disabled((result?.plants.isEmpty ?? true))
        }
    }

    // MARK: - Logic

    private var densityLabel: String {
        if options.spacingFactor <= 0.78 { return "Lush Instant Fill" }
        if options.spacingFactor <= 1.02 { return "Balanced Mature" }
        return "Open / Minimal"
    }

    private func syncBudgetCap() {
        options.maxBudgetUSD = enableBudgetCap ? max(100, budgetCapValue) : nil
    }

    private func recompute() {
        guard let bed = activeBed else { result = nil; return }
        result = SmartPlantingEngine.populateBed(
            bedID: bed.id,
            points: bed.points,
            holes: bed.holes,
            in: project,
            site: site,
            sunMap: cachedSunMap,
            options: options
        )
    }

    private func applyPlants() {
        guard let res = result, !res.plants.isEmpty else { return }
        let removeSet = Set(res.removedExistingIDs)
        let newObjs = res.plants.map { DesignObject.plant($0) }
        edit("Auto-Populate Planting Bed") { p in
            if !removeSet.isEmpty {
                p.objects.removeAll { removeSet.contains($0.id) }
            }
            p.objects.append(contentsOf: newObjs)
        }
        dismiss()
    }

    private func kpiPill(title: String, value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary)
            Text(value).font(.callout.weight(.bold)).monospacedDigit().foregroundStyle(tint)
        }
    }

    private func seasonBadge(_ name: String, count: Int, color: Color) -> some View {
        HStack(spacing: 3) {
            Circle().fill(count > 0 ? color : Color.secondary.opacity(0.25)).frame(width: 6, height: 6)
            Text("\(name) \(count)").font(.caption2).monospacedDigit().foregroundStyle(count > 0 ? .primary : .secondary)
        }
    }

    private func roleColor(_ role: PlantingTierRole) -> Color {
        switch role {
        case .backFocal: .indigo
        case .midground: LandscapeLogicsStyle.accent
        case .frontBorder: .orange
        }
    }

    private func currency(_ v: Double) -> String {
        v.formatted(.currency(code: "USD").precision(.fractionLength(0)))
    }
}

// MARK: - Live 2D Bed Preview Canvas

private struct BedPreviewCanvas: View {
    let bedPoints: [PathPoint]
    let bedHoles: [[PathPoint]]
    let plants: [PlantObj]
    let sunMap: SunHoursMap?

    var body: some View {
        Canvas { ctx, size in
            let outer = PathMath.tessellate(bedPoints, closed: true)
            guard outer.count >= 3, let b = Rect2(outer) else { return }
            let pad: CGFloat = 24
            let scale = min((size.width - pad * 2) / CGFloat(max(0.5, b.width)),
                            (size.height - pad * 2) / CGFloat(max(0.5, b.height)))
            func pt(_ v: Vec2) -> CGPoint {
                CGPoint(
                    x: size.width / 2 + CGFloat(v.x - b.center.x) * scale,
                    y: size.height / 2 - CGFloat(v.y - b.center.y) * scale
                )
            }

            // Bed polygon path
            var bedPath = SwiftUI.Path()
            bedPath.move(to: pt(outer[0]))
            for v in outer.dropFirst() { bedPath.addLine(to: pt(v)) }
            bedPath.closeSubpath()

            // Fill mulch bed background
            ctx.fill(bedPath, with: .color(Color(red: 0.42, green: 0.31, blue: 0.22).opacity(0.24)))

            // Optional subtle Sun-Hours heatmap clipped inside the bed!
            if let sunMap {
                ctx.drawLayer { layer in
                    layer.clip(to: bedPath)
                    let cols = 18, rows = 18
                    let cw = b.width / Double(cols), ch = b.height / Double(rows)
                    for iy in 0..<rows {
                        for ix in 0..<cols {
                            let wx = b.minX + (Double(ix) + 0.5) * cw
                            let wy = b.minY + (Double(iy) + 0.5) * ch
                            let h = sunMap.hoursAt(Vec2(wx, wy))
                            let col: Color = h >= 6 ? .yellow.opacity(0.22) : h >= 4 ? .orange.opacity(0.18) : h >= 2 ? .teal.opacity(0.20) : .indigo.opacity(0.25)
                            let p0 = pt(Vec2(wx - cw * 0.5, wy + ch * 0.5))
                            let p1 = pt(Vec2(wx + cw * 0.5, wy - ch * 0.5))
                            let rect = CGRect(x: p0.x, y: p0.y, width: max(1, p1.x - p0.x + 1), height: max(1, p1.y - p0.y + 1))
                            layer.fill(SwiftUI.Path(rect), with: .color(col))
                        }
                    }
                }
            }

            ctx.stroke(bedPath, with: .color(Color(red: 0.35, green: 0.25, blue: 0.16).opacity(0.65)), lineWidth: 1.5)

            // Draw holes
            for hole in bedHoles {
                let hp = PathMath.tessellate(hole, closed: true)
                guard hp.count >= 3 else { continue }
                var hPath = SwiftUI.Path()
                hPath.move(to: pt(hp[0]))
                for v in hp.dropFirst() { hPath.addLine(to: pt(v)) }
                hPath.closeSubpath()
                ctx.fill(hPath, with: .color(Color(nsColor: NSColor(hex: "#F4F6F1"))))
                ctx.stroke(hPath, with: .color(.secondary.opacity(0.5)), lineWidth: 1)
            }

            // Draw plants sorted largest first so small front perennials sit visibly on top
            let cat = Catalog.shared
            let sorted = plants.sorted { (cat.plant($0.species)?.spread ?? 1) > (cat.plant($1.species)?.spread ?? 1) }
            for p in sorted {
                let def = cat.plant(p.species)
                let spread = def?.spread ?? 1.0
                let r = max(5, CGFloat(spread * 0.45) * scale)
                let center = pt(Vec2(p.x, p.y))
                let circle = SwiftUI.Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))
                let fillCol = Color(nsColor: NSColor(hex: def?.foliage ?? "#4A7C59"))
                ctx.fill(circle, with: .color(fillCol.opacity(0.84)))
                ctx.stroke(circle, with: .color(.black.opacity(0.32)), lineWidth: 0.9)
                if let fl = def?.flower {
                    let fr = max(2.5, r * 0.26)
                    let dot = SwiftUI.Path(ellipseIn: CGRect(x: center.x - fr, y: center.y - fr, width: fr * 2, height: fr * 2))
                    ctx.fill(dot, with: .color(Color(nsColor: NSColor(hex: fl))))
                }
            }
        }
    }
}
