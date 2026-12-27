// The inspector: properties of the selected object, or of the project when nothing is selected.

import LandscapeLogicsCore
import ImageIO
import UniformTypeIdentifiers
import SwiftUI

struct InspectorView: View {
    let project: Project
    let model: EditorModel
    let edit: (String, (inout Project) -> Void) -> Void

    init(project: Project, model: EditorModel, edit: @escaping (String, (inout Project) -> Void) -> Void) {
        self.project = project
        self.model = model
        self.edit = edit
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("groundwork.inspectorTab") private var page: ProjectInspectorPage = .site
    private var features = FeatureFlagsStorage()

    /// The pages Settings → Features leaves on: Analysis belongs to Site analysis.
    private var pages: [ProjectInspectorPage] { ProjectInspectorPage.allCases.filter { $0 != .analysis || features.isOn(.analysis) } }
    private var shownPage: ProjectInspectorPage { pages.contains(page) ? page : .site }

    private var selection: DesignObject? {
        model.selection.flatMap { project.object(id: $0) }
    }

    var body: some View {
        let object = selection
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                heading(for: object)
                if object == nil {
                    Picker("Project settings", selection: Binding(get: { shownPage }, set: { page = $0 })) {
                        ForEach(pages) { page in
                            Text(page.rawValue).tag(page)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 13)
            .background(LandscapeLogicsStyle.surface)

            Divider()

            Form {
                if let object {
                    if project.isLocked(object) {
                        Label("Locked", systemImage: "lock")
                    }
                    ObjectInspector(obj: object, units: project.units, layers: project.markupLayers) { name, change in
                        edit(name) { project in
                            if let index = project.index(of: object.id), !project.isLocked(project.objects[index]) { change(&project.objects[index]) }
                        }
                    }
                    .disabled(project.isLocked(object))
                } else {
                    ProjectInspector(project: project, model: model, page: shownPage, edit: edit, features: features.flags)
                }
            }
            .formStyle(.grouped)
            .environment(\.importedMaterials, project.importedMaterials ?? [:])
            .id(object.map { Context.object($0.id) } ?? .project(shownPage))
            .transition(.opacity)
        }
        .background(LandscapeLogicsStyle.background)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: page)
    }

    private func heading(for object: DesignObject?) -> some View {
        let title = object.map(objectTitle) ?? "Project Settings"
        let subtitle = object.flatMap { $0.typeLabel == title ? nil : $0.typeLabel }

        return HStack(spacing: 10) {
            Image(systemName: object?.inspectorSymbol ?? "slider.horizontal.3")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(LandscapeLogicsStyle.accent)
                .frame(width: 34, height: 34)
                .background(LandscapeLogicsStyle.accent.opacity(0.12), in: .rect(cornerRadius: 9))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.headline)
                    .lineLimit(2)
                    .help(title)
                if let subtitle {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            if object != nil {
                Button {
                    model.selection = nil
                } label: {
                    Label("Deselect object", systemImage: "xmark")
                        .labelStyle(.iconOnly)
                }
                .buttonStyle(.accessoryBar)
                .accessibilityLabel("Deselect object")
                .help("Deselect and show project settings")
            }
        }
    }

    private func objectTitle(_ object: DesignObject) -> String {
        if let name = object.name, !name.isEmpty { return name }
        switch object {
        case .hardscape(let hardscape): return hardscape.water?.kind.label ?? hardscape.kind.rawValue.capitalized
        case .wall(let wall): return wall.kind.rawValue.capitalized
        case .plant(let plant): return Catalog.shared.plant(plant.species)?.common ?? object.typeLabel
        case .item(let item): return Catalog.shared.item(item.item)?.name ?? object.typeLabel
        case .other("markup", let raw): return MarkupKind(rawValue: raw["kind"]?.stringValue ?? "")?.label ?? object.typeLabel
        default: return object.typeLabel
        }
    }

    private enum Context: Hashable {
        case object(String)
        case project(ProjectInspectorPage)
    }
}

private enum ProjectInspectorPage: String, CaseIterable, Identifiable {
    case site = "Site"
    case scene = "Scene"
    case analysis = "Analysis"
    case details = "Details"

    var id: Self { self }
}

private extension DesignObject {
    var inspectorSymbol: String {
        switch self {
        case .house: "house"
        case .wall, .propertyLine: "line.diagonal"
        case .hardscape, .deck: "square.grid.2x2"
        case .plant, .planter: "leaf"
        case .terrainPoint, .terrainLine: "mountain.2"
        case .label, .other("markup", _): "pencil.line"
        case .other("section", _): "scissors"
        default: "cube"
        }
    }
}

// MARK: - Project

/// A downloaded site file to place as the overlay (the plot plan sheet's item).
private struct SiteFileOverlay: Identifiable {
    let id = UUID()
    let url: URL
}

private struct ProjectInspector: View {
    let project: Project
    let model: EditorModel
    let page: ProjectInspectorPage
    let edit: (String, (inout Project) -> Void) -> Void
    var features = StudioFeatureFlags()
    @State private var showLoadLot = false
    @State private var showPlotPlan = false
    @State private var showDXF = false
    @State private var showSurvey = false
    @State private var showModelImport = false
    @State private var showMaterialImport = false
    @State private var showDecalImport = false
    @State private var showDesignLibrary = false
    @State private var showSurveyedProperty = false
    @State private var showBearings = false
    /// A plot plan from the site files, downloaded, waiting to be placed as the overlay again.
    @State private var overlayFromSiteFiles: SiteFileOverlay?
    @Environment(\.openWindow) private var openWindow

    /// Slope angle (degrees, the direction the ground rises along) to the downhill compass side.
    static func downhill(_ angle: Double) -> String {
        switch Int(((angle.truncatingRemainder(dividingBy: 360)) + 360).truncatingRemainder(dividingBy: 360)) {
        case 270: "north"
        case 0: "west"
        case 180: "east"
        default: "south"
        }
    }
    static func drop(_ s: TerrainSlope) -> Double {
        guard let a = s.points.first, let b = s.points.last else { return 0 }
        return abs(b.h - a.h)
    }
    static func setSlope(_ p: inout Project, downhill: String, drop: Double) {
        let angle: Double = ["south": 90, "north": 270, "west": 0, "east": 180][downhill] ?? 90
        let span = downhill == "north" || downhill == "south" ? p.site.depth : p.site.width
        p.terrain.slope = TerrainSlope(enabled: true, angle: angle, points: [SlopePoint(d: -span / 2, h: -drop / 2), SlopePoint(d: span / 2, h: drop / 2)])
    }

    var body: some View {
        switch page {
        case .site:
            location
            lot
            siteFiles
            importData
            terrain
        case .scene:
            EnvironmentSection(env: project.env, lat: project.site.lat, edit: edit)
        case .analysis:
            AnalysisSections(project: project, model: model, edit: edit)
        case .details:
            ProjectCRMDetailsSection(project: project, edit: edit, showSiteVisitNotes: features.isOn(.fieldVisits))
            if features.isOn(.fieldVisits) {
                FieldSummariesSection(projectID: project.id, fieldVisit: project.fieldVisit)
            }
        }
    }

    private var lotSummary: String {
        "\(LengthFormat.format(project.site.width, units: project.units)) × \(LengthFormat.format(project.site.depth, units: project.units))"
    }

    @ViewBuilder private var location: some View {
        if project.site.lat != nil, project.site.lon != nil {
            InspectorSection("Location", id: "site-location", open: true,
                             summary: project.info.address.isEmpty ? project.site.address : project.info.address) {
                PropertySiteMap(project: project)
                if project.info.address.isEmpty && project.site.address.isEmpty {
                    Text("The site has coordinates but no address. The red marker is at the site location.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if project.site.lat != nil, project.site.lon != nil,
                   SiteMapCoordinates.propertyOutlines(in: project).isEmpty {
                    Text("No closed property line is available to show on the map.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var lot: some View {
        InspectorSection("Lot", id: "site-lot", open: true, summary: lotSummary) {
            LengthField(label: "Width", value: project.site.width, units: project.units) { v in
                edit("Change Site Width") { p in let c = p.site.x + p.site.width / 2; p.site.width = max(3, v); p.site.x = c - p.site.width / 2 }
            }
            LengthField(label: "Depth", value: project.site.depth, units: project.units) { v in
                edit("Change Site Depth") { p in let c = p.site.y + p.site.depth / 2; p.site.depth = max(3, v); p.site.y = c - p.site.depth / 2 }
            }
            ReleaseSlider(title: "North", format: { "\(Int($0.rounded()))°" }, value: project.site.north, range: -180...180, step: 1) { v in
                edit("Change North") { $0.site.north = v }
            }
            Picker("USDA zone", selection: Binding(get: { project.site.zone.map { Int($0) } ?? 0 }, set: { zone in
                edit("Change Hardiness Zone") { $0.site.zone = zone == 0 ? nil : Double(zone) }
            })) {
                Text("Unspecified").tag(0)
                ForEach(1...13, id: \.self) { zone in Text("Zone \(zone)").tag(zone) }
            }
            Toggle("Filter plants to this zone", isOn: Binding(get: { project.plantZoneFilter }, set: { filter in
                edit("Filter Plants by Zone") { $0.plantZoneFilter = filter }
            })).disabled(project.site.zone == nil)
            MoreFold("Units & plan style", id: "site-lot.more") {
                Picker("Units", selection: Binding(get: { project.units }, set: { v in edit("Change Units") { $0.units = v } })) {
                    Text("Feet & inches").tag(Units.imperial)
                    Text("Meters").tag(Units.metric)
                }
                Picker("Plan style", selection: Binding(get: { project.planAppearance ?? .color }, set: { style in
                    edit("Change Plan Appearance") { $0.planAppearance = style == .color ? nil : style }
                })) {
                    ForEach(PlanAppearance.allCases) { style in Text(style.label).tag(style) }
                }
            }
        }
    }

    private var siteFiles: some View {
        InspectorSection("Site files", id: "site-files", open: true) {
            SiteFilesList(project: project) { url in overlayFromSiteFiles = SiteFileOverlay(url: url) }
                .sheet(item: $overlayFromSiteFiles) { item in
                    PlotPlanSheet(project: project, model: model, edit: edit, initialURL: item.url)
                }
        }
    }

    private var importData: some View {
        InspectorSection("Bring in site data", id: "site-import", open: true, summary: project.background == nil ? nil : "Overlay loaded") {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                ImportTile(title: "Load lot", symbol: "map", help: "Aerial photo, terrain and building outlines for an address") { showLoadLot = true }
                if features.isOn(.propertyCapture) {
                    ImportTile(title: "Capture", symbol: "camera.viewfinder", help: "Full Property Capture: aerials, Street View, house outline and terrain, as a new design") {
                        openWindow(id: PropertyCaptureView.windowID)
                    }
                }
                ImportTile(title: "Plot plan", symbol: "photo.on.rectangle", help: "Trace over a scanned plot plan or survey image") { showPlotPlan = true }
                ImportTile(title: "DXF", symbol: "doc.badge.plus", help: "Import a CAD drawing (.dxf)") { showDXF = true }
                ImportTile(title: "Survey CSV", symbol: "mountain.2", help: "Survey elevations from a CSV or TSV file (x, y, elevation)") { showSurvey = true }
                ImportTile(title: "Bearings", symbol: "safari", help: "Draw the property line from bearings and distances") { showBearings = true }
            }
            .padding(.vertical, 2)
            .sheet(isPresented: $showLoadLot) { LoadLotView(project: project, edit: edit) }
            .sheet(isPresented: $showPlotPlan) { PlotPlanSheet(project: project, model: model, edit: edit) }
            .sheet(isPresented: $showDXF) { DXFImportSheet(project: project, edit: edit) }
            .sheet(isPresented: $showSurvey) { SurveyImportSheet(project: project, edit: edit) }
            .sheet(isPresented: $showBearings) { BearingsSheet(project: project, edit: edit) }
            background
            MoreFold("Models, materials & libraries", id: "site-import.more") {
                Group {
                    Button { showModelImport = true } label: { Label("Import 3D Model…", systemImage: "cube") }
                    .sheet(isPresented: $showModelImport) { ModelImportSheet(project: project, model: model, edit: edit) }
                    Button { showMaterialImport = true } label: { Label("Import Surface Material…", systemImage: "square.3.layers.3d") }
                    .sheet(isPresented: $showMaterialImport) { MaterialImportSheet(units: project.units, edit: edit) }
                    Button { showDecalImport = true } label: { Label("Import Surface Decal…", systemImage: "square.dashed") }
                    .sheet(isPresented: $showDecalImport) { DecalImportSheet(project: project, model: model, edit: edit) }
                    Button { showDesignLibrary = true } label: { Label("Design Library…", systemImage: "books.vertical") }
                    .sheet(isPresented: $showDesignLibrary) { DesignLibrarySheet(project: project, model: model, edit: edit) }
                    Button { showSurveyedProperty = true } label: { Label("Surveyed Property Detail…", systemImage: "camera.viewfinder") }
                    .sheet(isPresented: $showSurveyedProperty) { SurveyedPropertySheet(project: project, model: model, edit: edit) }
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.primary)
            }
        }
    }

    @ViewBuilder private var background: some View {
        if let bg = project.background {
            Group {
                if let src = bg.source { LabeledContent("Source", value: src) }
                Toggle("Show in plan", isOn: Binding(get: { bg.visible }, set: { v in edit("Show Background") { $0.background?.visible = v } }))
                Toggle("Drape on 3D terrain", isOn: Binding(get: { bg.show3d }, set: { v in edit("Background in 3D") { $0.background?.show3d = v } }))
                InspectorSliderRow(title: "Opacity", valueText: "\(Int(bg.opacity * 100))%",
                                   value: Binding(get: { bg.opacity }, set: { v in edit("Background Opacity") { $0.background?.opacity = v } }), range: 0.1...1)
                InspectorSliderRow(title: "Rotation", valueText: "\(Int(bg.rotation))°",
                                   value: Binding(get: { bg.rotation }, set: { v in edit("Rotate Background") { $0.background?.rotation = v } }), range: -180...180)
                LabeledContent("Image width", value: LengthFormat.format(Double(NSImage(data: bg.imageData ?? Data())?.representations.first?.pixelsWide ?? 0) * bg.scale, units: project.units))
                Button("Calibrate Scale…") { model.tool = .calibrate }
                    .help("Click two points on the plan whose real distance you know")
                Button("Remove Background", role: .destructive) { edit("Remove Background") { $0.background = nil } }
            }
        }
    }

    private var terrain: some View {
        InspectorSection("Terrain", id: "site-terrain", open: false, summary: TerrainBuilder.panelSummary(project.terrain, units: project.units)) {
            MaterialMenu(label: "Ground", ref: project.terrain.material) { r in edit("Change Ground") { $0.terrain.material = r } }
            let slope = project.terrain.slope
            Toggle("Overall slope", isOn: Binding(get: { slope.enabled }, set: { on in
                edit(on ? "Add Slope" : "Remove Slope") { p in
                    p.terrain.slope.enabled = on
                    if on, p.terrain.slope.points.count < 2 || p.terrain.slope.points.allSatisfy({ $0.h == 0 }) {
                        let span = p.site.depth
                        p.terrain.slope = TerrainSlope(enabled: true, angle: 90, points: [SlopePoint(d: -span / 2, h: -0.3), SlopePoint(d: span / 2, h: 0.3)])
                    }
                }
            }))
            if slope.enabled {
                Picker("Downhill", selection: Binding(get: { ProjectInspector.downhill(slope.angle) }, set: { dir in
                    edit("Change Slope Direction") { p in ProjectInspector.setSlope(&p, downhill: dir, drop: ProjectInspector.drop(p.terrain.slope)) }
                })) {
                    ForEach(["north", "south", "east", "west"], id: \.self) { Text($0.capitalized).tag($0) }
                }
                LengthField(label: "Drop across lot", value: ProjectInspector.drop(slope), units: project.units) { v in
                    edit("Change Slope") { p in ProjectInspector.setSlope(&p, downhill: ProjectInspector.downhill(p.terrain.slope.angle), drop: v) }
                }
            }
            MoreFold(id: "site-terrain.more") {
                HStack {
                    Button("Clear Sculpting") { edit("Clear Sculpting") { $0.terrain.sculpt = nil } }
                        .disabled(project.terrain.sculpt == nil)
                    Button("Clear Paint") { edit("Clear Paint") { $0.terrain.paint = [] } }
                        .disabled(project.terrain.paint.isEmpty)
                }
            }
        }
    }
}

/// The Scene tab: sun and time, lighting, and sky and season.
private struct EnvironmentSection: View {
    let env: ProjectEnvironment
    let lat: Double?
    let edit: (String, (inout Project) -> Void) -> Void
    @State private var skyError: String?

    private static let dateFormat: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private var lightsValue: String { env.lightsAuto ? "auto" : env.lightsOn ? "on" : "off" }

    private var skyLabel: String {
        switch env.sky {
        case "scattered": "Scattered"
        case "overcast": "Overcast"
        case "custom": env.importedSky?.name ?? "Custom"
        default: "Clear"
        }
    }

    /// Day / Dusk / Night presets for the time of day.
    private var dayPart: String {
        switch env.time {
        case 6.5..<17.5: "day"
        case 17.5..<20.5: "dusk"
        default: "night"
        }
    }

    var body: some View {
        InspectorSection("Sun & Time", id: "env-sun", open: true, summary: Self.clock(env.time)) {
            Picker("Light", selection: Binding(get: { dayPart }, set: { part in
                edit("Change Time of Day") { $0.env.time = ["day": 13, "dusk": 19, "night": 21.5][part] ?? 13 }
            })) {
                Text("Day").tag("day")
                Text("Dusk").tag("dusk")
                Text("Night").tag("night")
            }
            .pickerStyle(.segmented)
            ReleaseSlider(title: "Time", format: Self.clock, value: env.time, range: 0...24, step: 0.25) { v in
                edit("Change Time of Day") { $0.env.time = v }
            }
            Toggle("True sun", isOn: Binding(get: { env.realSun }, set: { v in edit("Real Sun") { $0.env.realSun = v } }))
                .help("Place the sun for the site's latitude and the date below instead of a typical summer day")
            if env.realSun {
                DatePicker("Date", selection: Binding(get: { Self.dateFormat.date(from: env.date) ?? Date() },
                                                      set: { d in edit("Change Date") { $0.env.date = Self.dateFormat.string(from: d) } }),
                           displayedComponents: .date)
                ReleaseSlider(title: "Latitude", format: { String(format: "%.1f°", $0) }, value: lat ?? 40, range: -66...66, step: 0.1) { v in
                    edit("Change Latitude") { $0.site.lat = v }
                }
            }
        }
        InspectorSection("Lighting", id: "env-lights", open: false,
                         summary: ["auto": "Auto after sunset", "on": "On", "off": "Off"][lightsValue]) {
            Picker("Landscape lights", selection: Binding(get: { lightsValue },
                                                          set: { v in edit("Landscape Lights") { $0.env.lightsAuto = v == "auto"; $0.env.lightsOn = v == "on" } })) {
                Text("Auto (on after dusk)").tag("auto")
                Text("On").tag("on")
                Text("Off").tag("off")
            }
            Toggle("Fire features lit", isOn: Binding(get: { env.fireOn }, set: { v in edit("Fire Features") { $0.env.fireOn = v } }))
        }
        InspectorSection("Sky & Season", id: "env-sky", open: false, summary: "\(skyLabel) · \(env.season.capitalized)") {
            Picker("Sky", selection: Binding(get: { env.sky }, set: { sky in edit("Change Sky") { $0.env.sky = sky } })) {
                Text("Clear").tag("clear")
                Text("Scattered Clouds").tag("scattered")
                Text("Overcast").tag("overcast")
                if let sky = env.importedSky { Text(sky.name).tag("custom") }
            }
            Picker("Surroundings", selection: Binding(get: { env.surroundings }, set: { v in edit("Change Surroundings") { $0.env.surroundings = v } })) {
                ForEach(["suburban", "forest", "meadow", "mountains", "desert", "ocean", "none"], id: \.self) { Text($0.capitalized).tag($0) }
            }
            Picker("Season", selection: Binding(get: { env.season }, set: { v in edit("Change Season") { $0.env.season = v } })) {
                ForEach(["spring", "summer", "fall", "winter"], id: \.self) { Text($0.capitalized).tag($0) }
            }
            ReleaseSlider(title: "Plant growth", format: { years in
                if years < 0.01 { return "As placed" }
                if years < 1 { return "\(Int((years * 12).rounded())) months" }
                return "\(years.formatted(.number.precision(.fractionLength(0...2)))) yr"
            }, value: env.plantGrowthYears ?? 0, range: 0...25, step: 0.25) { years in
                edit("Change Plant Growth Preview") { $0.env.plantGrowthYears = years == 0 ? nil : years }
            }
            MoreFold("Atmosphere & effects", id: "env-sky.more") {
                ReleaseSlider(title: "Haze", format: { $0 < 0.005 ? "None" : "\(Int(($0 * 100).rounded()))%" }, value: env.fog, range: 0...1, step: 0.05) { v in
                    edit("Change Fog") { $0.env.fog = v }
                }
                ReleaseSlider(title: "Exposure", format: { String(format: "%.2f", $0) }, value: env.exposure, range: 0.5...1.6, step: 0.02) { v in
                    edit("Change Exposure") { $0.env.exposure = v }
                }
                if env.season == "winter" {
                    ReleaseSlider(title: "Snow cover", format: { "\(Int(($0 * 100).rounded()))%" },
                                  value: env.snowCover ?? 0, range: 0...1, step: 0.1) { cover in
                        edit("Change Snow Cover") { $0.env.snowCover = cover == 0 ? nil : cover }
                    }
                    ReleaseSlider(title: "Falling snow", format: { "\(Int(($0 * 100).rounded()))%" },
                                  value: env.fallingSnow ?? 0, range: 0...1, step: 0.05) { amount in
                        edit("Change Falling Snow") { $0.env.fallingSnow = amount == 0 ? nil : amount }
                    }
                }
                Toggle("Ground detail", isOn: Binding(get: { env.groundVariation == true }, set: { enabled in
                    edit("Change Ground Texture Variation") { $0.env.groundVariation = enabled ? true : nil }
                }))
                Picker("Animated wildlife", selection: Binding(get: { env.wildlife ?? "none" }, set: { value in
                    edit("Change Wildlife") { $0.env.wildlife = value == "none" ? nil : value }
                })) {
                    Text("None").tag("none")
                    Text("Birds").tag("birds")
                    Text("Butterflies").tag("butterflies")
                    Text("Mixed").tag("mixed")
                }
                Button("Import 360° Sky…", action: importSky)
                if let skyError { Text(skyError).foregroundStyle(.red) }
            }
        }
    }

    private func importSky() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image] + ["hdr", "exr"].compactMap { UTType(filenameExtension: $0) }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let bytes = try? Data(contentsOf: url), let source = CGImageSourceCreateWithData(bytes as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil), image.height > 0,
              abs(Double(image.width) / Double(image.height) - 2) < 0.02, image.width <= 8192 else {
            skyError = "Choose a readable 2:1 panoramic image up to 8192 pixels wide."
            return
        }
        skyError = nil
        let asset = ImportedSky(name: url.deletingPathExtension().lastPathComponent, image: bytes)
        edit("Import Panoramic Sky") { $0.env.importedSky = asset; $0.env.sky = "custom" }
    }

    static func clock(_ h: Double) -> String {
        let total = Int((h * 60).rounded())
        let hh = (total / 60) % 24, mm = total % 60
        return String(format: "%d:%02d %@", hh % 12 == 0 ? 12 : hh % 12, mm, hh < 12 ? "AM" : "PM")
    }
}

private struct InspectorSliderRow: View {
    let title: String
    let valueText: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var onEditingChanged: (Bool) -> Void = { _ in }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                Spacer(minLength: 8)
                Text(valueText).foregroundStyle(.secondary).monospacedDigit()
            }
            .accessibilityHidden(true)
            Slider(value: $value, in: range, label: { Text(title) }, onEditingChanged: onEditingChanged)
                .labelsHidden()
                .accessibilityValue(valueText)
        }
    }
}

/// A slider that commits once on release, so a drag is one undo step and one scene update.
struct ReleaseSlider: View {
    let title: String
    let format: (Double) -> String
    let value: Double
    let range: ClosedRange<Double>
    let step: Double
    let commit: (Double) -> Void
    @State private var draft: Double?
    @State private var isEditing = false

    var body: some View {
        InspectorSliderRow(title: title, valueText: format(draft ?? value), value: sliderValue, range: range) { editing in
            isEditing = editing
            if !editing, let draft {
                self.draft = nil
                if draft != value { commit(draft) }
            }
        }
    }

    private var sliderValue: Binding<Double> {
        Binding(get: { draft ?? value }, set: { raw in
            // Round without rendering a tick for each step.
            let rounded = min(range.upperBound, max(range.lowerBound, (raw / step).rounded() * step))
            if isEditing {
                draft = rounded
            } else if rounded != value {
                commit(rounded)
            }
        })
    }
}

// MARK: - Markup

struct MarkupInspector: View {
    let type: String
    let raw: JSONValue
    let units: Units
    let layers: [String: MarkupLayerInfo]
    let update: (String, (JSONValue) -> JSONValue) -> Void

    var body: some View {
        if type == "section" {
            Section("Section Line") {
                CommitTextField(label: "Label", value: raw["label"]?.stringValue ?? "A") { v in update("Rename Section") { $0.setting("label", .string(String(v.prefix(3)).uppercased())) } }
                LengthField(label: "View depth", value: raw["depth"]?.doubleValue ?? 4, units: units) { v in update("Change Section Depth") { $0.setting("depth", .number(max(0.3, v))) } }
                let pts = Markup.points(raw)
                if pts.count == 2 { LabeledContent("Length", value: LengthFormat.format(hypot(pts[1].x - pts[0].x, pts[1].y - pts[0].y), units: units)) }
                Text("Add a Cross Sections page in Construction Documents to show this profile.").font(.caption).foregroundStyle(.secondary)
            }
        } else {
            let kind = MarkupKind(rawValue: raw["kind"]?.stringValue ?? "") ?? .line
            Section(kind.label) {
                Picker("Layer", selection: Binding(get: { raw["layer"]?.stringValue ?? "" }, set: { v in update("Change Layer") { $0.setting("layer", .string(v)) } })) {
                    ForEach(layers.sorted { $0.value.name < $1.value.name }, id: \.key) { Text($0.value.name).tag($0.key) }
                }
                if [.text, .callout, .dimension, .symbol].contains(kind) {
                    CommitTextField(label: kind == .dimension ? "Text (blank = length)" : "Text", value: raw["text"]?.stringValue ?? "") { v in
                        update("Change Text") { $0.setting("text", v.isEmpty && kind == .dimension ? nil : .string(v)) }
                    }
                }
                if kind == .text || kind == .callout {
                    LengthField(label: "Text height", value: raw["fontSize"]?.doubleValue ?? 0.3, units: units) { v in update("Change Text Size") { $0.setting("fontSize", .number(max(0.05, v))) } }
                }
                if kind == .line || kind == .irrigationPipe {
                    CommitTextField(label: "Line label", value: raw["lineLabel"]?.stringValue ?? "") { v in update("Change Line Label") { $0.setting("lineLabel", v.isEmpty ? nil : .string(v)) } }
                }
                if kind == .sprinkler {
                    LengthField(label: "Coverage radius", value: raw["radius"]?.doubleValue ?? 3, units: units) { v in
                        update("Change Sprinkler Radius") { $0.setting("radius", .number(max(0.1, min(100, v)))) }
                    }
                    irrigationNumber("Head demand (gpm)", key: "flowGPM", fallback: 2, minimum: 0.01)
                    irrigationNumber("Minimum head pressure (psi)", key: "minimumPSI", fallback: 30)
                    irrigationAngle("Sweep", key: "sweep", defaultValue: 90, limits: 1...360)
                    irrigationAngle("Bearing from north", key: "bearing", defaultValue: 0, limits: 0...359)
                }
                if kind == .irrigationValve {
                    Toggle("Zone supply", isOn: Binding(get: { raw["supply"] != .bool(false) }, set: { value in
                        update("Set Irrigation Supply") { $0.setting("supply", .bool(value)) }
                    }))
                    if raw["supply"] != .bool(false) { irrigationNumber("Inlet pressure (psi)", key: "pressurePSI", fallback: 55) }
                }
                if kind == .irrigationPipe {
                    LengthField(label: "Inside diameter", value: raw["diameter"]?.doubleValue ?? 0.0254, units: units) { diameter in
                        update("Change Pipe Diameter") { $0.setting("diameter", .number(max(0.004, diameter))) }
                    }
                    irrigationNumber("Hazen–Williams coefficient", key: "coefficient", fallback: 140, minimum: 50)
                }
                let pts = Markup.points(raw)
                if kind.isPolyline || kind == .dimension, pts.count >= 2 {
                    LabeledContent("Length", value: LengthFormat.format(zip(pts, pts.dropFirst()).reduce(0) { $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) }, units: units))
                }
            }
        }
    }
    private func irrigationNumber(_ label: String, key: String, fallback: Double, minimum: Double = 0) -> some View {
        TextField(label, value: Binding(get: { raw[key]?.doubleValue ?? fallback }, set: { value in
            guard value.isFinite else { return }
            update("Change Irrigation Setting") { $0.setting(key, .number(max(minimum, value))) }
        }), format: .number)
    }

    private func irrigationAngle(_ label: String, key: String, defaultValue: Double, limits: ClosedRange<Double>) -> some View {
        let value = raw[key]?.doubleValue ?? defaultValue
        return LabeledContent(label) {
            TextField(label, value: Binding(get: { value }, set: { degrees in
                update("Change Sprinkler " + label) { $0.setting(key, .number(max(limits.lowerBound, min(limits.upperBound, degrees)))) }
            }), format: .number)
            .labelsHidden()
            .accessibilityLabel(label)
            .frame(width: 64)
            Text("°")
        }
    }
}

// MARK: - Objects

struct ObjectInspector: View {
    let obj: DesignObject
    let units: Units
    var layers: [String: MarkupLayerInfo] = [:]
    let update: (String, (inout DesignObject) -> Void) -> Void

    var body: some View {
        if case .other("stringLights", let raw) = obj {
            stringLightInspector(raw)
        } else if case .other(let type, let raw) = obj, type == "markup" || type == "section" {
            MarkupInspector(type: type, raw: raw, units: units, layers: layers) { name, change in
                update(name) { o in if case .other(let t, let r) = o { o = .other(type: t, raw: change(r)) } }
            }
        } else {
            standard
        }
    }

    private func stringLightInspector(_ raw: JSONValue) -> some View {
        func change(_ key: String, _ value: JSONValue) {
            update("Change String Lights") { $0 = .other(type: "stringLights", raw: raw.setting(key, value)) }
        }
        return Section("String Lights") {
            Picker("Bulb style", selection: Binding(get: { raw["bulb"]?.stringValue ?? "globe" }, set: { change("bulb", .string($0)) })) {
                Text("Globe").tag("globe")
                Text("Holiday Multicolor").tag("holiday")
                Text("Icicle").tag("icicle")
            }
            Picker("Animation", selection: Binding(get: { raw["program"]?.stringValue ?? "steady" }, set: { change("program", .string($0)) })) {
                Text("Steady").tag("steady")
                Text("Chase").tag("chase")
                Text("Twinkle").tag("twinkle")
            }
            ColorPicker("Bulb color", selection: Binding(get: { Color(nsColor: NSColor(hex: raw["color"]?.stringValue ?? "#ffd59a")) },
                                                        set: { change("color", .string(NSColor($0).hexString)) }), supportsOpacity: false)
            LengthField(label: "Bulb spacing", value: raw["spacing"]?.doubleValue ?? 0.6, units: units) { change("spacing", .number(max(0.15, $0))) }
            LengthField(label: "Cable sag", value: raw["sag"]?.doubleValue ?? 0.3, units: units) { change("sag", .number(max(0, $0))) }
            if case .array(let heights)? = raw["heights"] {
                ForEach(heights.indices, id: \.self) { i in
                    LengthField(label: "Support \(i + 1) elevation", value: heights[i].doubleValue ?? 2.44, units: units) { height in
                        var values = heights
                        values[i] = .number(height)
                        change("heights", .array(values))
                    }
                }
            }
        }
    }

    @ViewBuilder private var standard: some View {
        Section {
            CommitTextField(label: "Name", value: obj.name ?? "") { v in update("Rename") { o in o = o.renamed(v.isEmpty ? nil : v) } }
        }
        switch obj {
        case .house(let h): house(h)
        case .hardscape(let h):
            if let water = h.water { waterBasin(h, water) } else { hardscape(h) }
        case .deck(let d): deck(d)
        case .planter(let p): planter(p)
        case .custom(let c): custom(c)
        case .pergola(let g): pergola(g)
        case .wall(let w): wall(w)
        case .stairs(let s): stairs(s)
        case .kitchen(let k): kitchen(k)
        case .plant(let p): plant(p)
        case .item(let i): item(i)
        case .terrainPoint(let t):
            Section("Elevation Point") {
                len("Elevation", t.elevation) { v in { if case .terrainPoint(var x) = $0 { x.elevation = v; $0 = .terrainPoint(x) } } }
                len("Blend radius", t.radius) { v in { if case .terrainPoint(var x) = $0 { x.radius = max(0.5, v); $0 = .terrainPoint(x) } } }
                Text("The ground rises or falls to this height at the point and blends back over the radius.").font(.caption).foregroundStyle(.secondary)
            }
        case .terrainLine(let t):
            Section("Terrain Line") {
                len("Elevation", t.elevation) { v in { if case .terrainLine(var x) = $0 { x.elevation = v; $0 = .terrainLine(x) } } }
                len("Blend radius", t.radius) { v in { if case .terrainLine(var x) = $0 { x.radius = max(0.5, v); $0 = .terrainLine(x) } } }
                Toggle("Closed loop", isOn: Binding(get: { t.closed }, set: { v in update("Change Closed") { if case .terrainLine(var x) = $0 { x.closed = v; $0 = .terrainLine(x) } } }))
                LabeledContent("Length", value: LengthFormat.format(PathMath.length(t.points, closed: t.closed), units: units))
            }
        default:
            Section { Text("Editing for this object type comes in a later version. It's kept unchanged when you save.").foregroundStyle(.secondary) }
        }
    }

    private func len(_ label: String, _ v: Double, _ apply: @escaping (Double) -> (inout DesignObject) -> Void) -> some View {
        LengthField(label: label, value: v, units: units) { nv in update("Change \(label)", apply(nv)) }
    }

    @ViewBuilder private func house(_ h: HouseObj) -> some View {
        Section("Walls") {
            len("Wall height", h.wallHeight) { v in { if case .house(var x) = $0 { x.wallHeight = max(0.5, v); $0 = .house(x) } } }
            len("Floor height", h.floorHeight) { v in { if case .house(var x) = $0 { x.floorHeight = max(0, v); $0 = .house(x) } } }
            Toggle("Roof only (patio cover)", isOn: Binding(get: { h.roofOnly }, set: { v in update("Change Roof Only") { if case .house(var x) = $0 { x.roofOnly = v; $0 = .house(x) } } }))
            MaterialMenu(label: "Siding", ref: h.wall) { r in update("Change Siding") { if case .house(var x) = $0 { x.wall = r; $0 = .house(x) } } }
        }
        if !h.roofOnly {
            Section("Façade") {
                Toggle("Architectural trim", isOn: Binding(get: { h.facadeDetail == true }, set: { flag in
                    changeHouse("Change Architectural Trim") { $0.facadeDetail = flag ? true : nil }
                }))
                Menu("Add Opening") {
                    ForEach(["window", "picture", "door", "french", "slider", "garage"], id: \.self) { kind in
                        Button(kind.capitalized) { addOpening(kind, house: h) }
                    }
                }
                ForEach(Array(h.openings.enumerated()), id: \.element.id) { entry in
                    let op = entry.element
                    DisclosureGroup("\(op.kind.capitalized) \(entry.offset + 1) · Edge \(op.edge + 1)") {
                        openingEditor(op, house: h)
                    }
                }
            }
        }
        Section("Roof") {
            Picker("Style", selection: Binding(get: { h.roof.style }, set: { v in update("Change Roof Style") { if case .house(var x) = $0 { x.roof.style = v; $0 = .house(x) } } })) {
                ForEach(RoofStyle.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
            }
            Stepper("Pitch \(Int((h.roof.pitch * 12).rounded()))/12", value: Binding(get: { (h.roof.pitch * 12).rounded() }, set: { v in update("Change Pitch") { if case .house(var x) = $0 { x.roof.pitch = max(0, min(24, v)) / 12; $0 = .house(x) } } }), in: 0...24)
            len("Overhang", h.roof.overhang) { v in { if case .house(var x) = $0 { x.roof.overhang = max(0, v); $0 = .house(x) } } }
            MaterialMenu(label: "Roofing", ref: h.roofMat) { r in update("Change Roofing") { if case .house(var x) = $0 { x.roofMat = r; $0 = .house(x) } } }
        }
    }

    private func changeHouse(_ label: String, _ change: (inout HouseObj) -> Void) {
        update(label) { object in
            guard case .house(var house) = object else { return }
            change(&house)
            object = .house(house)
        }
    }

    private func addOpening(_ kind: String, house: HouseObj) {
        guard let edge = house.points.indices.max(by: { wallLength(house, $0) < wallLength(house, $1) }) else { return }
        let length = wallLength(house, edge)
        guard length >= 0.40 else { return }
        var op = Factory.opening(kind: kind, edge: edge, offset: length / 2)
        op.width = min(op.width, length - 0.1)
        op.sill = min(op.sill, max(0, house.wallHeight - 0.2))
        op.height = min(op.height, house.wallHeight - op.sill)
        op.recess = min(0.12, house.wallThickness)
        changeHouse("Add Opening") { $0.openings.append(op) }
    }

    private func wallLength(_ house: HouseObj, _ edge: Int) -> Double {
        guard house.points.indices.contains(edge) else { return 0 }
        let a = house.points[edge], b = house.points[(edge + 1) % house.points.count]
        return hypot(b.x - a.x, b.y - a.y)
    }

    private func changeOpening(_ opening: Opening, _ label: String, _ change: (inout Opening) -> Void) {
        changeHouse(label) { house in
            guard let i = house.openings.firstIndex(where: { $0.id == opening.id }) else { return }
            change(&house.openings[i])
        }
    }

    @ViewBuilder private func openingEditor(_ op: Opening, house h: HouseObj) -> some View {
        let length = wallLength(h, op.edge)
        Picker("Wall edge", selection: Binding(get: { op.edge }, set: { edge in
            changeOpening(op, "Change Wall Edge") {
                $0.edge = edge
                $0.offset = wallLength(h, edge) / 2
                $0.width = min($0.width, max(0.15, wallLength(h, edge) - 0.04))
            }
        })) {
            ForEach(h.points.indices, id: \.self) { i in Text("Edge \(i + 1)").tag(i) }
        }
        LengthField(label: "Offset", value: op.offset, units: units) { v in
            changeOpening(op, "Move Opening") { $0.offset = max(op.width / 2, min(length - op.width / 2, v)) }
        }
        LengthField(label: "Width", value: op.width, units: units) { v in
            changeOpening(op, "Change Opening Width") { $0.width = max(0.15, min(length - 0.03, v)) }
        }
        LengthField(label: "Height", value: op.height, units: units) { v in
            changeOpening(op, "Change Opening Height") { $0.height = max(0.15, min(h.wallHeight - op.sill, v)) }
        }
        LengthField(label: "Sill height", value: op.sill, units: units) { v in
            changeOpening(op, "Change Sill Height") { $0.sill = max(0, min(h.wallHeight - op.height, v)) }
        }
        LengthField(label: "Recess", value: op.recess ?? 0, units: units) { v in
            changeOpening(op, "Change Recess") { $0.recess = max(0, min(h.wallThickness, v)) }
        }
        if op.kind == "window" {
            Toggle("Shutters", isOn: Binding(get: { op.shutters == true }, set: { value in
                changeOpening(op, "Change Shutters") { $0.shutters = value }
            }))
        }
        Button("Remove Opening", role: .destructive) {
            changeHouse("Remove Opening") { $0.openings.removeAll { $0.id == op.id } }
        }
    }

    private func changeWater(_ label: String, _ change: (inout WaterFeature) -> Void) {
        update(label) { object in
            guard case .hardscape(var basin) = object, var water = basin.water else { return }
            change(&water)
            basin.water = water
            object = .hardscape(basin)
        }
    }

    private func basinEdge(_ title: String, value: Int?, basin: HardscapeObj, change: @escaping (Int?) -> Void) -> some View {
        Picker(title, selection: Binding(get: { value ?? -1 }, set: { change($0 < 0 ? nil : $0) })) {
            Text("None").tag(-1)
            ForEach(basin.points.indices, id: \.self) { i in
                if abs(basin.points[i].b ?? 0) < 0.001 || i == value {
                    Text("Edge \(i + 1)").tag(i)
                }
            }
        }
    }

    @ViewBuilder private func waterBasin(_ basin: HardscapeObj, _ water: WaterFeature) -> some View {
        Section(water.kind.label) {
            len("Rim elevation", basin.height) { v in
                { if case .hardscape(var b) = $0 { b.height = v; $0 = .hardscape(b) } }
            }
            Picker("Elevation reference", selection: Binding(get: { basin.elevationMode }, set: { mode in
                update("Change Elevation Reference") { if case .hardscape(var b) = $0 { b.elevationMode = mode; $0 = .hardscape(b) } }
            })) {
                Text("Relative to terrain").tag(ElevationMode.relative)
                Text("Absolute").tag(ElevationMode.absolute)
            }
            LengthField(label: "Water depth", value: water.depth, units: units) { v in changeWater("Change Water Depth") { $0.depth = max(0.12, min(8, v)) } }
            ColorPicker("Water tint", selection: Binding(get: { Color(nsColor: NSColor(hex: water.color)) }, set: { v in
                changeWater("Change Water Tint") { $0.color = NSColor(v).hexString }
            }), supportsOpacity: false)
            MaterialMenu(label: "Liner", ref: basin.surface) { ref in
                update("Change Liner") { if case .hardscape(var b) = $0 { b.surface = ref; $0 = .hardscape(b) } }
            }
            Toggle("Coping", isOn: Binding(get: { basin.coping.enabled }, set: { v in
                update("Change Coping") { if case .hardscape(var b) = $0 { b.coping.enabled = v; $0 = .hardscape(b) } }
            }))
            if basin.coping.enabled {
                MaterialMenu(label: "Coping Material", ref: basin.coping.material) { ref in
                    update("Change Coping Material") { if case .hardscape(var b) = $0 { b.coping.material = ref; $0 = .hardscape(b) } }
                }
            }
            basinEdge("Entry stairs", value: water.entryEdge, basin: basin) { v in changeWater("Change Entry Edge") { $0.entryEdge = v } }
            basinEdge("Spillover", value: water.spilloverEdge, basin: basin) { v in changeWater("Change Spillover Edge") { $0.spilloverEdge = v } }
            Toggle("Night lighting", isOn: Binding(get: { water.light }, set: { v in changeWater("Change Water Lighting") { $0.light = v } }))
            Toggle("Fountain jets", isOn: Binding(get: { water.fountain }, set: { v in changeWater("Change Fountain") { $0.fountain = v } }))
            Toggle("Animate water", isOn: Binding(get: { water.motion == true }, set: { v in changeWater("Change Water Motion") { $0.motion = v } }))
            Toggle("Steam", isOn: Binding(get: { water.steam == true }, set: { v in changeWater("Change Water Steam") { $0.steam = v } }))
            AreaRow(points: basin.points, units: units)
        }
        if water.kind == .pool || water.kind == .spa { poolConstruction(basin, water) }
    }

    private func poolConstruction(_ basin: HardscapeObj, _ water: WaterFeature) -> some View {
        Section("Pool Construction") {
            Stepper("Profile bearing \(Int(water.gradeBearing ?? 0))°", value: Binding(
                get: { Int(water.gradeBearing ?? 0) },
                set: { bearing in changeWater("Change Pool Profile Direction") { $0.gradeBearing = Double(bearing) } }
            ), in: 0...359, step: 5)
            ForEach(Array((water.grades ?? []).indices), id: \.self) { index in
                let grade = (water.grades ?? [])[index]
                HStack {
                    Stepper("\(Int(grade.fraction * 100))%", value: Binding(
                        get: { Int(grade.fraction * 100) },
                        set: { percent in changeWater("Move Pool Depth Station") { $0.grades?[index].fraction = Double(percent) / 100 } }
                    ), in: 0...100, step: 5)
                    LengthField(label: "Depth", value: grade.depth, units: units) { value in
                        changeWater("Set Station Depth") { $0.grades?[index].depth = min(8, max(0.12, value)) }
                    }
                    Button("Remove") { changeWater("Remove Depth Station") { $0.grades?.remove(at: index) } }
                }
            }
            Button("Add Depth Station") {
                changeWater("Add Pool Depth Station") { spec in
                    var stations = spec.grades ?? []
                    let candidates = [0.0, 1.0, 0.5, 0.25, 0.75] + (1..<20).map { Double($0) / 20 }
                    if let next = candidates.first(where: { f in !stations.contains(where: { abs($0.fraction - f) < 0.001 }) }) {
                        stations.append(BasinGrade(fraction: next, depth: spec.depth))
                        spec.grades = stations
                    }
                }
            }
            Menu("Glass Walls") {
                ForEach(basin.points.indices, id: \.self) { edge in
                    if abs(basin.points[edge].b ?? 0) < 0.001 {
                        Toggle("Edge \(edge + 1)", isOn: Binding(get: { water.glassEdges?.contains(edge) == true }, set: { visible in
                            changeWater("Change Pool Glass") { spec in
                                var edges = Set(spec.glassEdges ?? [])
                                if visible { edges.insert(edge) } else { edges.remove(edge) }
                                spec.glassEdges = edges.sorted()
                            }
                        }))
                    }
                }
            }
            ForEach(water.entries ?? []) { entry in
                DisclosureGroup(entry.kind == .seat ? "Seat" : "Custom Stairs") {
                    entryEditor(entry, basin: basin)
                }
            }
            HStack {
                Button("Add Seat") { addBasinEntry(.seat, basin: basin) }
                Button("Add Custom Stairs") { addBasinEntry(.stairs, basin: basin) }
            }
        }
    }

    private func addBasinEntry(_ kind: BasinEntry.Kind, basin: HardscapeObj) {
        guard let edge = basin.points.indices.first(where: { abs(basin.points[$0].b ?? 0) < 0.001 }) else { return }
        changeWater("Add Basin Entry") { $0.entries = ($0.entries ?? []) + [BasinEntry(kind: kind, edge: edge)] }
    }

    private func entryEditor(_ entry: BasinEntry, basin: HardscapeObj) -> some View {
        func change(_ edit: (inout BasinEntry) -> Void) {
            changeWater("Edit Basin Entry") { spec in
                guard let index = spec.entries?.firstIndex(where: { $0.id == entry.id }) else { return }
                if var current = spec.entries?[index] {
                    edit(&current)
                    spec.entries?[index] = current
                }
            }
        }
        return VStack(alignment: .leading) {
            basinEdge("Edge", value: entry.edge, basin: basin) { edge in if let edge { change { $0.edge = edge } } }
            ReleaseSlider(title: "Along edge", format: { "\(Int($0 * 100))%" }, value: entry.offset, range: 0...1, step: 0.05) { value in change { $0.offset = value } }
            LengthField(label: "Width", value: entry.width, units: units) { value in change { $0.width = max(0.12, value) } }
            LengthField(label: entry.kind == .seat ? "Seat projection" : "Tread", value: entry.tread, units: units) { value in change { $0.tread = max(0.07, value) } }
            LengthField(label: entry.kind == .seat ? "Drop from rim" : "Rise per step", value: entry.rise, units: units) { value in change { $0.rise = max(0.025, value) } }
            if entry.kind == .stairs {
                Stepper("Treads \(entry.count)", value: Binding(get: { entry.count }, set: { count in change { $0.count = count } }), in: 1...30)
            }
            Button("Remove", role: .destructive) { changeWater("Remove Basin Entry") { $0.entries?.removeAll { $0.id == entry.id } } }
        }
    }

    private func roadSettings(_ h: HardscapeObj, _ road: RoadSpec) -> some View {
        func commit(_ apply: (inout RoadSpec) -> Void) {
            update("Change Road") { object in
                guard case .hardscape(var existing) = object, var config = existing.road else { return }
                apply(&config)
                guard let layout = Factory.road(config) else { return }
                existing.road = config
                existing.points = layout.points
                object = .hardscape(existing)
            }
        }
        return Section("Road") {
            Stepper("Lanes \(road.laneCount)", value: Binding(get: { road.laneCount }, set: { value in commit { $0.laneCount = value } }), in: 1...8)
            LengthField(label: "Lane width", value: road.laneWidth, units: units) { value in commit { $0.laneWidth = min(8, max(0.7, value)) } }
            LengthField(label: "Shoulder", value: road.shoulder, units: units) { value in commit { $0.shoulder = min(5, max(0, value)) } }
            LengthField(label: "Sidewalk", value: road.sidewalk, units: units) { value in commit { $0.sidewalk = min(5, max(0, value)) } }
            Toggle("Raised curb", isOn: Binding(get: { road.curb }, set: { value in commit { $0.curb = value } }))
            Picker("Lane marking", selection: Binding(get: { road.marking }, set: { value in commit { $0.marking = value } })) {
                ForEach(RoadSpec.Marking.allCases, id: \.self) { marking in Text(marking.rawValue.capitalized).tag(marking) }
            }
            Toggle("Crosswalk at end", isOn: Binding(get: { road.crosswalk }, set: { value in commit { $0.crosswalk = value } }))
        }
    }

    @ViewBuilder private func hardscape(_ h: HardscapeObj) -> some View {
        if let road = h.road { roadSettings(h, road) }
        Section("Hardscape") {
            Picker("Kind", selection: Binding(get: { h.kind }, set: { v in update("Change Kind") { if case .hardscape(var x) = $0 { x.kind = v; $0 = .hardscape(x) } } })) {
                ForEach(HardscapeKind.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
            }
            len("Height", h.height) { v in { if case .hardscape(var x) = $0 { x.height = v; $0 = .hardscape(x) } } }
            len("Thickness", h.thickness) { v in { if case .hardscape(var x) = $0 { x.thickness = max(0.01, v); $0 = .hardscape(x) } } }
            MaterialMenu(label: "Surface", ref: h.surface) { r in update("Change Surface") { if case .hardscape(var x) = $0 { x.surface = r; $0 = .hardscape(x) } } }
            AreaRow(points: h.points, units: units)
        }
    }

    @ViewBuilder private func deck(_ d: DeckObj) -> some View {
        Section("Deck") {
            len("Height", d.height) { v in { if case .deck(var x) = $0 { x.height = max(0.05, v); $0 = .deck(x) } } }
            MaterialMenu(label: "Boards", ref: d.boards.material) { r in update("Change Boards") { if case .deck(var x) = $0 { x.boards.material = r; $0 = .deck(x) } } }
            Toggle("Railing", isOn: Binding(get: { d.railing.enabled }, set: { v in update("Change Railing") { if case .deck(var x) = $0 { x.railing.enabled = v; $0 = .deck(x) } } }))
            Toggle("Skirt", isOn: Binding(get: { d.skirt.enabled }, set: { v in update("Change Skirt") { if case .deck(var x) = $0 { x.skirt.enabled = v; $0 = .deck(x) } } }))
            AreaRow(points: d.points, units: units)
        }
    }

    @ViewBuilder private func planter(_ p: PlanterObj) -> some View {
        Section("Planter") {
            len("Height", p.height) { v in { if case .planter(var x) = $0 { x.height = v; $0 = .planter(x) } } }
            len("Wall thickness", p.wallThickness) { v in { if case .planter(var x) = $0 { x.wallThickness = max(0.03, v); $0 = .planter(x) } } }
            MaterialMenu(label: "Wall", ref: p.wall) { r in update("Change Wall") { if case .planter(var x) = $0 { x.wall = r; $0 = .planter(x) } } }
            MaterialMenu(label: "Fill", ref: p.fill) { r in update("Change Fill") { if case .planter(var x) = $0 { x.fill = r; $0 = .planter(x) } } }
        }
    }

    @ViewBuilder private func custom(_ c: CustomObj) -> some View {
        if let decal = c.decal {
            Section("Surface Decal") {
                ReleaseSlider(title: "Opacity", format: { "\(Int($0 * 100))%" }, value: decal.opacity, range: 0...1, step: 0.05) { value in
                    update("Change Decal Opacity") { if case .custom(var x) = $0 { x.decal?.opacity = value; $0 = .custom(x) } }
                }
                LengthField(label: "Offset above surface", value: decal.lift, units: units) { value in
                    update("Lift Decal") { if case .custom(var x) = $0 { x.decal?.lift = max(0.003, min(0.5, value)); $0 = .custom(x) } }
                }
            }
        } else {
            Section("Shape") {
                Picker("Primitive", selection: Binding(get: { c.primitive ?? .extrusion }, set: { value in
                    update("Change Modeling Primitive") { if case .custom(var x) = $0 { x.primitive = value; $0 = .custom(x) } }
                })) {
                    ForEach(SolidPrimitive.allCases, id: \.self) { value in Text(value.rawValue.capitalized).tag(value) }
                }
                if (c.primitive ?? .extrusion) == .extrusion {
                    ReleaseSlider(title: "Top scale", format: { "\(Int($0 * 100))%" }, value: c.taper ?? 1, range: 0.10...2, step: 0.05) { value in
                        update("Taper Solid") { if case .custom(var x) = $0 { x.taper = value; $0 = .custom(x) } }
                    }
                    if c.holes.isEmpty {
                        Button("Add Inset Cutout") {
                            let outer = PreparedShape(points: c.points).outer
                            guard let bounds = Rect2(outer) else { return }
                            let cuts = Offset.polygon(outer, by: -min(bounds.width, bounds.height) * 0.23)
                            update("Cut Solid") {
                                if case .custom(var x) = $0 { x.holes = cuts.map { $0.map { PathPoint(x: $0.x, y: $0.y) } }; $0 = .custom(x) }
                            }
                        }
                    } else {
                        Button("Fill Cutouts") { update("Fill Cutouts") { if case .custom(var x) = $0 { x.holes = []; $0 = .custom(x) } } }
                    }
                }
                len("Height", c.height) { v in { if case .custom(var x) = $0 { x.height = max(0.01, v); $0 = .custom(x) } } }
                len("Elevation", c.elevation) { v in { if case .custom(var x) = $0 { x.elevation = v; $0 = .custom(x) } } }
                MaterialMenu(label: "Material", ref: c.material) { r in update("Change Material") { if case .custom(var x) = $0 { x.material = r; $0 = .custom(x) } } }
                Toggle("Fire feature", isOn: Binding(get: { c.fire == true }, set: { v in update("Change Fire") { if case .custom(var x) = $0 { x.fire = v; $0 = .custom(x) } } }))
            }
        }
    }

    @ViewBuilder private func pergola(_ g: PergolaObj) -> some View {
        Section("Pergola") {
            len("Height", g.height) { v in { if case .pergola(var x) = $0 { x.height = max(1, v); $0 = .pergola(x) } } }
            len("Rafter spacing", g.rafters.spacing) { v in { if case .pergola(var x) = $0 { x.rafters.spacing = max(0.1, v); $0 = .pergola(x) } } }
            Stepper("Rafter angle \(Int(g.angle))°", value: Binding(get: { g.angle }, set: { v in update("Change Angle") { if case .pergola(var x) = $0 { x.angle = v; $0 = .pergola(x) } } }), in: -180...180, step: 15)
            MaterialMenu(label: "Wood", ref: g.material) { r in update("Change Wood") { if case .pergola(var x) = $0 { x.material = r; $0 = .pergola(x) } } }
        }
    }

    @ViewBuilder private func wall(_ w: WallObj) -> some View {
        Section("Wall") {
            Picker("Kind", selection: Binding(get: { w.kind }, set: { v in update("Change Kind") { if case .wall(var x) = $0 { x.kind = v; $0 = .wall(x) } } })) {
                ForEach(WallKind.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
            }
            len("Height", w.height) { v in { if case .wall(var x) = $0 { x.height = max(0.1, v); $0 = .wall(x) } } }
            len("Thickness", w.thickness) { v in { if case .wall(var x) = $0 { x.thickness = max(0.02, v); $0 = .wall(x) } } }
            if w.kind == .fence || w.kind == .railing {
                ColorPicker("Color", selection: Binding(get: { Color(nsColor: NSColor(hex: w.fence.color)) }, set: { c in
                    update("Change Color") { if case .wall(var x) = $0 { x.fence.color = NSColor(c).hexString; $0 = .wall(x) } }
                }), supportsOpacity: false)
            } else if w.kind != .hedge {
                MaterialMenu(label: "Material", ref: w.material) { r in update("Change Material") { if case .wall(var x) = $0 { x.material = r; $0 = .wall(x) } } }
                Toggle("Cap", isOn: Binding(get: { w.cap.enabled }, set: { v in update("Change Cap") { if case .wall(var x) = $0 { x.cap.enabled = v; $0 = .wall(x) } } }))
            }
            LabeledContent("Length", value: LengthFormat.format(PathMath.length(w.points, closed: w.closed), units: units))
        }
    }

    @ViewBuilder private func stairs(_ s: StairsObj) -> some View {
        Section("Steps") {
            Stepper("Steps: \(s.steps)", value: Binding(get: { s.steps }, set: { v in update("Change Steps") { if case .stairs(var x) = $0 { x.steps = max(1, v); $0 = .stairs(x) } } }), in: 1...30)
            len("Riser", s.riser) { v in { if case .stairs(var x) = $0 { x.riser = max(0.05, v); $0 = .stairs(x) } } }
            len("Tread", s.tread) { v in { if case .stairs(var x) = $0 { x.tread = max(0.15, v); $0 = .stairs(x) } } }
            len("Width", s.width) { v in { if case .stairs(var x) = $0 { x.width = max(0.3, v); $0 = .stairs(x) } } }
            MaterialMenu(label: "Material", ref: s.material) { r in update("Change Material") { if case .stairs(var x) = $0 { x.material = r; $0 = .stairs(x) } } }
        }
    }

    @ViewBuilder private func kitchen(_ k: KitchenObj) -> some View {
        Section("Kitchen Island") {
            len("Height", k.height) { v in { if case .kitchen(var x) = $0 { x.height = max(0.3, v); $0 = .kitchen(x) } } }
            len("Depth", k.depth) { v in { if case .kitchen(var x) = $0 { x.depth = max(0.3, v); $0 = .kitchen(x) } } }
            MaterialMenu(label: "Base", ref: k.base) { r in update("Change Base") { if case .kitchen(var x) = $0 { x.base = r; $0 = .kitchen(x) } } }
            MaterialMenu(label: "Counter", ref: k.counter) { r in update("Change Counter") { if case .kitchen(var x) = $0 { x.counter = r; $0 = .kitchen(x) } } }
        }
    }

    @ViewBuilder private func plant(_ p: PlantObj) -> some View {
        let def = Catalog.shared.plant(p.species)
        Section("Plant") {
            LabeledContent("Species", value: def?.common ?? p.species)
            if let def { LabeledContent("Botanical", value: def.botanical) }
            if let source = p.identifiedBy { LabeledContent("Identification source", value: source) }
            else if p.estimatedExisting == true { LabeledContent("Identification", value: "Estimated") }
            if let def { LabeledContent("Mature size", value: "\(LengthFormat.format(def.height, units: units)) × \(LengthFormat.format(def.spread, units: units))") }
            InspectorSliderRow(title: "Size", valueText: "\(Int((p.scale * 100).rounded()))% of mature",
                               value: Binding(get: { p.scale }, set: { v in update("Change Size") { if case .plant(var x) = $0 { x.scale = v; $0 = .plant(x) } } }), range: 0.05...1.5)
            Picker("Container", selection: Binding(get: { p.container }, set: { v in update("Change Container") { if case .plant(var x) = $0 { x.container = v; $0 = .plant(x) } } })) {
                ForEach(Catalog.shared.containers) { Text($0.label).tag($0.id) }
            }
        }
    }

    @ViewBuilder private func item(_ i: ItemObj) -> some View {
        let def = Catalog.shared.item(i.item)
        if i.modelAsset != nil {
            Section("Model Animation") {
                Toggle("Loop embedded animation", isOn: Binding(get: { i.animateModel == true }, set: { value in
                    update("Change Model Playback") { if case .item(var x) = $0 { x.animateModel = value; $0 = .item(x) } }
                }))
            }
        }
        Section("Object") {
            LabeledContent("Object", value: def?.name ?? i.name ?? i.item)
            len("Elevation offset", i.elevation) { v in { if case .item(var x) = $0 { x.elevation = v; $0 = .item(x) } } }
            Stepper("Rotation \(Int((i.rotation * 180 / .pi).rounded()))°", value: Binding(get: { (i.rotation * 180 / .pi).rounded() }, set: { v in update("Rotate") { if case .item(var x) = $0 { x.rotation = v * .pi / 180; $0 = .item(x) } } }), in: -360...360, step: 15)
            InspectorSliderRow(title: "Scale", valueText: "\(Int((i.scale * 100).rounded()))%",
                               value: Binding(get: { i.scale }, set: { v in update("Change Scale") { if case .item(var x) = $0 { x.scale = v; $0 = .item(x) } } }), range: 0.25...3)
            ForEach(def?.colorSlots ?? [], id: \.key) { slot in
                ColorPicker(slot.label, selection: Binding(get: { Color(nsColor: NSColor(hex: i.colors[slot.key] ?? slot.default)) }, set: { c in
                    update("Change Color") { if case .item(var x) = $0 { x.colors[slot.key] = NSColor(c).hexString; $0 = .item(x) } }
                }), supportsOpacity: false)
            }
        }
    }
}

// MARK: - Controls

struct AreaRow: View {
    let points: [PathPoint]
    let units: Units
    var body: some View {
        let a = Polygon.area(PathMath.tessellate(points, closed: true))
        LabeledContent("Area", value: units == .imperial ? String(format: "%.0f sq ft", a / (FT * FT)) : String(format: "%.1f m²", a))
    }
}

/// A text field that applies its value on Return or when it loses focus.
struct CommitTextField: View {
    let label: String
    let value: String
    let onCommit: (String) -> Void
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField(label, text: $text)
            .focused($focused)
            .onAppear { text = value }
            .onChange(of: value) { if !focused { text = value } }
            .onSubmit { commit() }
            .onChange(of: focused) { if !focused { commit() } }
    }

    private func commit() { if text != value { onCommit(text) } }
}

/// A length in project units ("12' 6\"" or "3.81 m"); accepts any unit when typing.
struct LengthField: View {
    let label: String
    let value: Double
    let units: Units
    let onCommit: (Double) -> Void
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField(label, text: $text)
            .multilineTextAlignment(.trailing)
            .focused($focused)
            .onAppear { text = LengthFormat.format(value, units: units) }
            .onChange(of: value) { if !focused { text = LengthFormat.format(value, units: units) } }
            .onChange(of: units) { text = LengthFormat.format(value, units: units) }
            .onSubmit { commit() }
            .onChange(of: focused) { if !focused { commit() } }
    }

    private func commit() {
        if let v = LengthFormat.parse(text, units: units), abs(v - value) > 1e-6 { onCommit(v) }
        text = LengthFormat.format(LengthFormat.parse(text, units: units) ?? value, units: units)
    }
}

/// Material chooser grouped by category.
extension EnvironmentValues {
    @Entry var importedMaterials: [String: ImportedMaterial] = [:]
}

struct MaterialMenu: View {
    @Environment(\.importedMaterials) private var importedMaterials
    let label: String
    let ref: MatRef
    let onPick: (MatRef) -> Void

    var body: some View {
        let name = importedMaterials[ref.id]?.name ?? Catalog.shared.material(ref.id)?.name ?? ref.id
        let cats = Dictionary(grouping: Catalog.shared.materials, by: \.category)
        LabeledContent(label) {
            Menu {
                if !importedMaterials.isEmpty {
                    Menu("Imported") {
                        ForEach(importedMaterials.values.sorted { $0.name < $1.name }) { material in
                            Button {
                                var picked = ref
                                picked.id = material.id
                                onPick(picked)
                            } label: {
                                if material.id == ref.id { Label(material.name, systemImage: "checkmark") }
                                else { Text(material.name) }
                            }
                        }
                    }
                }
                ForEach(cats.keys.sorted(), id: \.self) { cat in
                    Menu(cat.replacingOccurrences(of: "-", with: " ").capitalized) {
                        ForEach(cats[cat] ?? []) { material in
                            Button {
                                var picked = ref
                                picked.id = material.id
                                onPick(picked)
                            } label: {
                                if material.id == ref.id {
                                    Label(material.name, systemImage: "checkmark")
                                } else {
                                    Text(material.name)
                                }
                            }
                        }
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 3)
                        .fill(Color(nsColor: importedMaterials[ref.id].map { NSColor(hex: ref.tint ?? $0.swatch) } ?? Palette.material(ref)))
                        .strokeBorder(.primary.opacity(0.18), lineWidth: 1)
                        .frame(width: 14, height: 14)
                        .accessibilityHidden(true)
                    Text(name).lineLimit(1)
                }
            }
            .help(name)
            .accessibilityLabel(label)
            .accessibilityValue(name)
        }
    }
}

extension NSColor {
    var hexString: String {
        guard let c = usingColorSpace(.sRGB) else { return "#9a9a9a" }
        return String(format: "#%02x%02x%02x", Int((c.redComponent * 255).rounded()), Int((c.greenComponent * 255).rounded()), Int((c.blueComponent * 255).rounded()))
    }
}

extension DesignObject {
    func renamed(_ name: String?) -> DesignObject {
        switch self {
        case .house(var o): o.name = name; return .house(o)
        case .wall(var o): o.name = name; return .wall(o)
        case .hardscape(var o): o.name = name; return .hardscape(o)
        case .deck(var o): o.name = name; return .deck(o)
        case .planter(var o): o.name = name; return .planter(o)
        case .custom(var o): o.name = name; return .custom(o)
        case .pergola(var o): o.name = name; return .pergola(o)
        case .stairs(var o): o.name = name; return .stairs(o)
        case .kitchen(var o): o.name = name; return .kitchen(o)
        case .plant(var o): o.name = name; return .plant(o)
        case .item(var o): o.name = name; return .item(o)
        case .terrainLine(var o): o.name = name; return .terrainLine(o)
        case .terrainPoint(var o): o.name = name; return .terrainPoint(o)
        case .propertyLine(var o): o.name = name; return .propertyLine(o)
        case .label(var o): o.name = name; return .label(o)
        case .other: return self
        }
    }
}
