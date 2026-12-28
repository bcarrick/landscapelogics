// The document window: library sidebar, plan and 3D views, inspector, status bar.

import AppKit
import LandscapeLogicsCore
import SwiftUI

private struct EditorSidebarView: View {
    let project: Project
    let model: EditorModel
    let showDesign: Bool
    let edit: (String, (inout Project) -> Void) -> Void

    private var usedLibraryIDs: Set<String> {
        Set(project.objects.compactMap { object in
            switch object {
            case .plant(let plant): plant.species
            case .item(let item): item.item
            default: nil
            }
        })
    }

    var body: some View {
        if showDesign {
            DesignList(project: project, model: model, edit: edit)
        } else {
            LibraryView(
                model: model,
                units: project.units,
                siteZone: project.site.zone,
                plantZoneFilter: project.plantZoneFilter,
                importedModels: project.importedModels ?? [:],
                used: usedLibraryIDs
            )
        }
    }
}

private struct EditorInspectorPane: View {
    let project: Project
    let model: EditorModel
    let edit: (String, (inout Project) -> Void) -> Void

    var body: some View {
        InspectorView(project: project, model: model, edit: edit)
            .inspectorColumnWidth(min: 260, ideal: 300, max: 400)
    }
}

struct EditorView: View {
    @Binding var document: ProjectDocument
    @Environment(\.undoManager) private var undoManager
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openWindow) private var openWindow
    @State private var model = EditorModel()
    @State private var showInspector = true
    @State private var showDesign = false
    @State private var handle = EditorHandle()
    @State private var showAIDesign = false
    @State private var showChatGPT = false
    @State private var showData = false
    @State private var showProposal = false
    @State private var showPhoto = false
    @State private var showPhotoDesign = false
    @State private var showPanorama = false
    @State private var showPathTrace = false
    @State private var showVideo = false
    @State private var showMedia = false
    @State private var showVersions = false
    @State private var showConstruction = false
    @State private var showAR = false
    @State private var showExport3D = false
    @State private var showSmartPlanting = false
    @State private var showPathSpacing = false
    @State private var showPlanLayers = false
    /// Settings → Features: which feature groups' controls this window shows.
    private var features = FeatureFlagsStorage()
    @State private var shownFeatures = StudioFeatureFlags.stored()

    init(document: Binding<ProjectDocument>) {
        _document = document
    }

    var project: Project { document.project }

    private var workspaceLayoutPicker: some View {
        Picker("Workspace layout", selection: $model.viewMode) {
            ForEach(ViewMode.allCases) { mode in
                let label = mode.accessibilityTitle
                Text(mode.rawValue)
                    .accessibilityLabel(label)
                    .tag(mode)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .frame(width: 174)
        .help("Switch between the site plan, split view, and 3D preview")
    }

    // A single navigation ToolbarItem can display only its first control on macOS.
    @ToolbarContentBuilder
    private var navigationTools: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            if features.isOn(.estimates) {
                Button { openWindow(id: CRMHubView.windowID) } label: {
                    Label("Pipeline & CRM", systemImage: "rectangle.3.group")
                }
                .help("Open Projects Pipeline, Kanban, Client Directory & Follow-Ups (⇧⌘P)")
            }
        }
        ToolbarItem(placement: .navigation) {
            Button { showDesign.toggle() } label: {
                Label(showDesign ? "Show Library" : "Design Objects", systemImage: showDesign ? "books.vertical" : "list.bullet.rectangle")
            }
            .help(showDesign ? "Show the drawing tools and catalog" : "Show, hide, lock and select design objects")
        }
        ToolbarItem(placement: .navigation) {
            if features.isOn(.assistants) {
                AssistantsButton { showChatGPT = true }
            }
        }
    }

    @ViewBuilder private var presentationTools: some View {
        if features.isOn(.presentation) {
            PresentMenu(
                project: project,
                model: model,
                edit: edit,
                showPhoto: $showPhoto,
                showPhotoDesign: $showPhotoDesign,
                showPanorama: $showPanorama,
                showPathTrace: $showPathTrace,
                showVideo: $showVideo,
                showAR: $showAR,
                showProposal: $showProposal,
                showMedia: $showMedia
            )
        }
    }

    @ToolbarContentBuilder
    private var editorToolbar: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            workspaceLayoutPicker
        }
        navigationTools
        ToolbarItem {
            presentationTools
        }
        ToolbarItem {
            if features.isOn(.assistants) {
                Button { showAIDesign = true } label: {
                    Label("Design with AI", systemImage: "sparkles")
                }
                .help("Design with AI: draft Good / Better / Best proposal options from the client’s wishes, or describe a change")
            }
        }
        ToolbarItem {
            if features.isOn(.estimates) {
                Button { showProposal = true } label: {
                    Label("Proposal", systemImage: "doc.text.image")
                }
                .help("Generate a Branded Client Proposal PDF (⇧⌘B)")
            }
        }
        ToolbarItem {
            if features.isOn(.construction) {
                Button { showConstruction = true } label: {
                    Label("Construction", systemImage: "doc.richtext")
                }
                .help("Construction documents: plan sheets, legends, sections, PDF and DXF")
            }
        }
        ToolbarItem {
            if features.isOn(.estimates) {
                Button { showData = true } label: {
                    Label("Smart Data", systemImage: "tablecells")
                }
                .help("Quantities, plant schedule and cost estimate")
            }
        }
        ToolbarItem {
            Button { showInspector.toggle() } label: {
                Label("Inspector", systemImage: "sidebar.right")
            }
            .accessibilityLabel(showInspector ? "Hide Inspector" : "Show Inspector")
            .help(showInspector ? "Hide Inspector" : "Show Inspector")
        }
    }

    var body: some View {
        NavigationSplitView {
            EditorSidebarView(project: project, model: model, showDesign: showDesign, edit: edit)
            .navigationSplitViewColumnWidth(min: 220, ideal: 250, max: 340)
        } detail: {
            VStack(spacing: 0) {
                NewerInAccountBanner(projectID: project.id)
                content
                StatusBar(project: project, model: model, edit: edit, showPlan: { model.viewMode = .split }, features: features.flags)
            }
        }
        .inspector(isPresented: $showInspector) {
            EditorInspectorPane(project: project, model: model, edit: edit)
        }
        .toolbar { editorToolbar }
        .tint(LandscapeLogicsStyle.accent)
        .accentColor(LandscapeLogicsStyle.accent)
        .background(LandscapeLogicsStyle.background)
        .navigationTitle(project.name)
        .sheet(isPresented: $showChatGPT) { AssistantSetupSheet(editor: handle, projectName: project.name) }
        .sheet(isPresented: $showAIDesign) { AIDesignSheet(editor: handle) }
        .sheet(isPresented: $showData) { SmartDataView(project: project, model: model, edit: edit) }
        .sheet(isPresented: $showProposal) { ProposalSheet(project: project, edit: edit) }
        .sheet(isPresented: $showPhoto) { PhotoSheet(project: project, camera: model.camera) }
        .sheet(isPresented: $showPhotoDesign) { PhotoDesignSheet(project: project, edit: edit) }
        .sheet(isPresented: $showPanorama) { PanoramaSheet(project: project, camera: model.camera) }
        .sheet(isPresented: $showPathTrace) { PathTraceSheet(project: project, camera: model.camera) }
        .sheet(isPresented: $showVideo) { VideoSheet(project: project, camera: model.camera, edit: edit) }
        .sheet(isPresented: $showAR) { ARSheet(project: project) }
        .sheet(isPresented: $showMedia) { ProjectMediaSheet(projectID: project.id, projectName: project.name) }
        .sheet(isPresented: $showVersions) { VersionHistorySheet(project: project, edit: edit) }
        .sheet(isPresented: $showExport3D) { Export3DSheet(project: project) }
        .sheet(isPresented: $showConstruction) { ConstructionView(project: project, camera: model.camera, edit: edit) }
        .sheet(isPresented: $showSmartPlanting) { SmartPlantingSheet(project: project, initialBedID: model.selection, edit: edit) }
        .sheet(isPresented: $showPathSpacing) { PathSpacingSheet(project: project, initialObjectID: model.selection, edit: edit) }
        .focusedSceneValue(\.editorModel, model)
        .focusedSceneValue(\.editorActions, EditorActions(deleteSelection: deleteSelection, fitSite: fitSite, export3D: { showExport3D = true },
                                                           openProposal: features.isOn(.estimates) ? { showProposal = true } : nil,
                                                           versionHistory: { showVersions = true }))
        .onChange(of: features.flags) { _, now in closeFeatures(now.turnedOff(since: shownFeatures)); shownFeatures = now }
        .onDeleteCommand(perform: deleteSelection)
        .onExitCommand {
            model.tool = .select
            model.overlapStack = []
        }
        .onReceive(NotificationCenter.default.publisher(for: .landscapeLogicsDidSaveDocument), perform: handleSavedDocument)
        .task {
            if DebugSnapshots.directory != nil, ProcessInfo.processInfo.environment["LANDSCAPELOGICS_DEBUG_CONSTRUCTION"] == "1" {
                try? await Task.sleep(for: .seconds(1))
                showConstruction = true
            }
            if DebugSnapshots.directory != nil, ProcessInfo.processInfo.environment["LANDSCAPELOGICS_DEBUG_AR_SHEET"] == "1" {
                try? await Task.sleep(for: .seconds(1))
                showAR = true
            }
            if DebugSnapshots.directory != nil, ProcessInfo.processInfo.environment["LANDSCAPELOGICS_DEBUG_EXPORT_SHEET"] == "1" {
                try? await Task.sleep(for: .seconds(1))
                showExport3D = true
            }
        }
        .task { await DebugSnapshots.write(project) }
        .background(WindowReader { window in
            handle.window = window
            window.isDocumentEdited = model.hasUnsavedChanges
            WindowCloseGuard.install(on: window, handle: handle)
            EditorRegistry.shared.register(handle)
        })
        .onAppear(perform: connectHandle)
        .onChange(of: undoManager) { connectHandle() }
    }

    private func handleSavedDocument(_ note: Notification) {
        guard let savedId = note.object as? String, savedId == project.id else { return }
        model.hasUnsavedChanges = false
        handle.window?.isDocumentEdited = false
        model.flashStatus("Saved")
        EditorRegistry.shared.refreshAccountAccess(handle)
        CRMStore.shared.refreshProjects()
    }

    /// Exposes this project to the assistant bridge when authorized.
    private func connectHandle() {
        let doc = $document
        let um = undoManager
        let box = model.undoBox
        let m = model
        let h = handle
        handle.project = { doc.wrappedValue.project }
        handle.hasUnsavedChanges = { m.hasUnsavedChanges }
        handle.clearUnsavedChanges = {
            m.hasUnsavedChanges = false
            h.window?.isDocumentEdited = false
        }
        handle.apply = { name, change in
            let before = doc.wrappedValue.project
            var after = before
            change(&after)
            guard after != before else { return }
            Self.set(doc, after, undo: before, name: name, undoManager: um, box: box, model: m, window: h.window)
        }
        handle.select = { m.selection = $0 }
        handle.undoManager = um
        EditorRegistry.shared.register(handle)
    }

    @ViewBuilder private var content: some View {
        switch model.viewMode {
        case .plan: plan
        case .scene: scene
        case .split:
            HSplitView {
                plan.frame(minWidth: 250)
                scene.frame(minWidth: 285)
            }
        }
    }

    private var plan: some View {
        VStack(spacing: 0) {
            WorkspaceHeader(title: "Site plan", symbol: "map") {
                HStack(spacing: 3) {
                    WorkspaceIconButton(title: "Smart Auto-Populate Planting Bed…", symbol: "sparkles") { showSmartPlanting = true }
                    WorkspaceIconButton(title: "Space Lights / Plants Along Path…", symbol: "point.topleft.down.to.point.bottomright.curvepath") { showPathSpacing = true }
                    if features.isOn(.analysis) { siteAnalysisMenu }
                    Divider().frame(height: 16).padding(.horizontal, 4)
                    if features.isOn(.precision) { planLayersButton }
                    Menu {
                        Picker("Plan Appearance", selection: Binding(get: { project.planAppearance ?? .color }, set: { style in
                            edit("Change Plan Appearance") { $0.planAppearance = style == .color ? nil : style }
                        })) {
                            ForEach(PlanAppearance.allCases) { style in Text(style.label).tag(style) }
                        }
                    } label: { Image(systemName: "paintpalette") }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .accessibilityLabel("Plan Appearance")
                    .help("Choose the plan’s drawing style")
                    WorkspaceIconButton(title: "Zoom Out", symbol: "minus") { model.planZoomSteps -= 1 }
                    WorkspaceIconButton(title: "Zoom In", symbol: "plus") { model.planZoomSteps += 1 }
                    Divider().frame(height: 16).padding(.horizontal, 4)
                    WorkspaceIconButton(title: "Fit Site in Plan", symbol: "viewfinder") { model.fitRequest += 1 }
                }
            }
            PlanView(project: project, model: model, edit: edit)
                .overlay(alignment: .bottomTrailing) { northArrow }
                .overlay(alignment: .bottomLeading) { if features.isOn(.analysis) { PlanAnalysisLegendOverlay(model: model) } }
                .overlay(alignment: .topLeading) { if features.isOn(.precision) { overlapLayerPill } }
                .overlay(alignment: .top) { TipCoach(model: model) }
        }
    }

    private var siteAnalysisMenu: some View {
        let activeCount = (model.showSunHoursOverlay ? 1 : 0) + (model.showDrainageOverlay ? 1 : 0) + (model.showSetbacksOverlay ? 1 : 0)
        return Menu {
            Button {
                model.showSunHoursOverlay.toggle()
                model.flashStatus(model.showSunHoursOverlay ? "Sun-Hours Shade Map On" : "Sun-Hours Shade Map Off")
            } label: {
                Label("Sun-Hours Shade Map", systemImage: model.showSunHoursOverlay ? "checkmark" : "sun.max")
            }
            Menu("Sun Map Season (\(model.sunOverlaySeason.rawValue))") {
                ForEach(SunSeason.allCases) { s in
                    Button {
                        model.sunOverlaySeason = s
                        model.showSunHoursOverlay = true
                        model.flashStatus("Sun Map: \(s.rawValue)")
                    } label: {
                        Label(s.rawValue, systemImage: model.sunOverlaySeason == s ? "checkmark" : "")
                    }
                }
            }
            Divider()
            Button {
                model.showDrainageOverlay.toggle()
                model.flashStatus(model.showDrainageOverlay ? "Drainage Flow Arrows On" : "Drainage Flow Arrows Off")
            } label: {
                Label("Drainage Flow Arrows & Ponding", systemImage: model.showDrainageOverlay ? "checkmark" : "water.waves.and.arrow.down")
            }
            Button {
                model.showSetbacksOverlay.toggle()
                model.flashStatus(model.showSetbacksOverlay ? "Setback Envelope On" : "Setback Envelope Off")
            } label: {
                Label("Setback Envelope & Violations", systemImage: model.showSetbacksOverlay ? "checkmark" : "rectangle.dashed")
            }
            if activeCount > 0 {
                Divider()
                Button("Hide All Analysis Overlays") {
                    model.showSunHoursOverlay = false
                    model.showDrainageOverlay = false
                    model.showSetbacksOverlay = false
                }
            }
        } label: {
            HStack(spacing: 3) {
                Image(systemName: "waveform.path.ecg.rectangle")
                if activeCount > 0 {
                    Text("\(activeCount)")
                        .font(.system(size: 10, weight: .bold))
                        .monospacedDigit()
                }
            }
            .foregroundStyle(activeCount > 0 ? LandscapeLogicsStyle.accent : .secondary)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .accessibilityLabel("Site Engineering Analysis")
        .help("Toggle Sun-Hours Shade Map, Drainage Flow Arrows, and Setback Envelope overlays")
    }

    private var planLayersButton: some View {
        let hiddenCount = PlanLayers.hiddenGroupCount(model.hidden2dTypes)
        return Button {
            showPlanLayers.toggle()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "square.3.layers.3d")
                Text(hiddenCount > 0 ? "Layers (\(hiddenCount) off)" : "Layers")
                    .font(.system(size: 11, weight: .semibold))
            }
            .foregroundStyle(hiddenCount > 0 || showPlanLayers ? LandscapeLogicsStyle.accent : .secondary)
            .padding(.horizontal, 6)
            .frame(height: 28)
        }
        .buttonStyle(.borderless)
        .fixedSize()
        .accessibilityLabel("2D Plan Layers")
        .help("Show, hide, or solo layers in the 2D plan. The 3D view stays as it is.")
        .popover(isPresented: $showPlanLayers, arrowEdge: .top) {
            PlanLayersPopover(project: project, model: model)
        }
    }

    @ViewBuilder
    private var overlapLayerPill: some View {
        let stacked: [DesignObject] = model.overlapStack.compactMap { project.object(id: $0) }
        if stacked.count > 1 && model.tool == .select {
            HStack(spacing: 5) {
                Label("Layers", systemImage: "square.2.layers.3d.top.filled")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(stacked, id: \.id) { obj in
                            let selected = model.selection == obj.id
                            let rawName = obj.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                            let label = rawName.isEmpty ? obj.typeLabel : rawName
                            Button {
                                model.selection = obj.id
                            } label: {
                                Text(label)
                                    .font(.system(size: 11, weight: selected ? .semibold : .medium))
                                    .lineLimit(1)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(selected ? LandscapeLogicsStyle.accent : Color.primary.opacity(0.08), in: Capsule())
                                    .foregroundStyle(selected ? Color.white : Color.primary)
                            }
                            .buttonStyle(.plain)
                            .onHover { hovering in
                                model.hoveredObjectId = hovering ? obj.id : nil
                            }
                        }
                    }
                }
                .frame(maxWidth: 360)
                Button {
                    model.cycleOverlapSelection()
                } label: {
                    Text("Tab")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(Color.primary.opacity(0.1), in: RoundedRectangle(cornerRadius: 4))
                }
                .buttonStyle(.plain)
                .help("Press Tab or Option-click to cycle overlapping layers")
                Button {
                    model.overlapStack = []
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Dismiss layer switcher")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(.regularMaterial, in: Capsule())
            .overlay { Capsule().strokeBorder(.primary.opacity(0.14)) }
            .shadow(color: .black.opacity(0.18), radius: 8, y: 2)
            .padding(10)
            .transition(.opacity.combined(with: .move(edge: .top)))
        }
    }

    private var scene: some View {
        VStack(spacing: 0) {
            WorkspaceHeader(title: "3D preview", symbol: "cube") {
                if features.isOn(.camera) {
                    lookPresetMenu
                    cameraAngleMenu
                    CameraModePicker(camera: model.camera)
                }
                WorkspaceIconButton(title: "Frame 3D View", symbol: "viewfinder", action: frameScene)
            }
            SceneView(project: project, camera: model.camera, onSelect: { id in
                guard model.tool == .select else { return }
                model.selection = id
            }, onSurfaceClick: model.tool == .measure3D ? { point in
                guard let start = model.measureStart else {
                    model.measureStart = point
                    model.flashStatus("Now click the second point.")
                    return
                }
                model.measureStart = nil
                let m = Measurements.make(start, point)
                edit("Add Measurement") { $0.objects.append(m) }
            } : nil)
        }
    }

    private var lookPresetMenu: some View {
        Menu {
            Button("Crisp Morning", systemImage: "sunrise") {
                applyLookPreset(name: "Crisp Morning", time: 9.5, sky: "scattered", exposure: 1.04, lightsAuto: true, lightsOn: false)
            }
            Button("Bright Afternoon", systemImage: "sun.max") {
                applyLookPreset(name: "Bright Afternoon", time: 14.5, sky: "clear", exposure: 1.0, lightsAuto: true, lightsOn: false)
            }
            Button("Golden Hour", systemImage: "sun.horizon") {
                applyLookPreset(name: "Golden Hour", time: 18.75, sky: "scattered", exposure: 1.08, lightsAuto: true, lightsOn: true)
            }
            Button("Twilight Showcase", systemImage: "moon.stars") {
                applyLookPreset(name: "Twilight Showcase", time: 20.5, sky: "clear", exposure: 1.12, lightsAuto: false, lightsOn: true)
            }
            Button("Soft Overcast", systemImage: "cloud") {
                applyLookPreset(name: "Soft Overcast", time: 13.0, sky: "overcast", exposure: 1.06, lightsAuto: true, lightsOn: false)
            }
        } label: {
            Image(systemName: "sun.horizon")
                .foregroundStyle(.secondary)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .accessibilityLabel("3D Look Preset")
        .help("1-click 3D lighting & sky presets (Morning, Afternoon, Golden Hour, Twilight)")
    }

    private var cameraAngleMenu: some View {
        Menu {
            Button("Site Overview", systemImage: "viewfinder") { frameScene() }
            Button("Architectural 3/4 Hero", systemImage: "camera") { setArchitecturalHeroCamera() }
            Button("Eye-Level Backyard View", systemImage: "figure.stand") { setEyeLevelCamera() }
        } label: {
            Image(systemName: "camera.aperture")
                .foregroundStyle(.secondary)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .accessibilityLabel("Quick Camera Angles")
        .help("Jump to architectural hero, eye-level backyard, or full overview camera")
    }

    private func applyLookPreset(name: String, time: Double, sky: String, exposure: Double, lightsAuto: Bool, lightsOn: Bool) {
        edit("Apply \(name)") { p in
            p.env.time = time
            p.env.sky = sky
            p.env.exposure = exposure
            p.env.lightsAuto = lightsAuto
            p.env.lightsOn = lightsOn
            p.env.fireOn = true
        }
        model.flashStatus(name)
    }

    private func setArchitecturalHeroCamera() {
        let s = project.site
        let cx = Float(s.x + s.width / 2)
        let cz = Float(-(s.y + s.depth / 2))
        let span = Float(max(s.width, s.depth))
        model.camera.jumpTo(target: SIMD3(cx, 1.4, cz), distance: max(14, span * 0.58), yaw: -0.62, pitch: 0.24)
        model.flashStatus("Architectural Hero View")
    }

    private func setEyeLevelCamera() {
        let s = project.site
        let cx = Float(s.x + s.width / 2)
        let cz = Float(-(s.y + s.depth / 2))
        let span = Float(max(s.width, s.depth))
        model.camera.jumpTo(target: SIMD3(cx, 1.6, cz), distance: max(9, span * 0.36), yaw: -0.35, pitch: 0.08)
        model.flashStatus("Eye-Level Yard View")
    }

    private var northArrow: some View {
        HStack(spacing: 5) {
            Image(systemName: "location.north.fill")
                .rotationEffect(.degrees(project.site.north))
                .accessibilityHidden(true)
            Text("N")
        }
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(Color(nsColor: NSColor(hex: "#35443B")))
        .padding(.horizontal, 9)
        .frame(height: 26)
        .background(Color(nsColor: NSColor(hex: "#F9FAF5")).opacity(0.94), in: .capsule)
        .overlay { Capsule().strokeBorder(.black.opacity(0.10)) }
        .padding(12)
        .accessibilityLabel("True north")
        .allowsHitTesting(false)
    }

    private func frameScene() {
        model.camera.frame(project, force: true, animated: !reduceMotion)
    }

    /// Closes whatever a feature had open in this window when it is switched off, so nothing it owns stays on screen
    /// (Studio's closeFeature in featureState.ts).
    private func closeFeatures(_ off: [StudioFeature]) {
        for f in off {
            switch f {
            case .presentation: showPhoto = false; showPhotoDesign = false; showPanorama = false; showPathTrace = false; showVideo = false; showAR = false; showMedia = false
            case .estimates: showData = false; showProposal = false
            case .construction: showConstruction = false
            case .analysis:
                model.showSunHoursOverlay = false
                model.showDrainageOverlay = false
                model.showSetbacksOverlay = false
            case .camera: if model.camera.mode != .orbit { model.camera.setMode(.orbit) }
            case .assistants: showChatGPT = false; showAIDesign = false
            case .precision: model.overlapStack = []; model.showAllPlanLayers(); showPlanLayers = false
            case .propertyCapture, .fieldVisits: break
            }
        }
    }

    private func fitSite() {
        if model.viewMode != .scene { model.fitRequest += 1 }
        if model.viewMode != .plan { frameScene() }
    }

    // MARK: - Editing with undo

    /// Applies a change to the project as one undoable step.
    func edit(_ actionName: String, _ change: (inout Project) -> Void) {
        let before = document.project
        var after = before
        change(&after)
        guard after != before else { return }
        Self.set($document, after, undo: before, name: actionName, undoManager: undoManager, box: model.undoBox, model: model, window: handle.window)
    }

    private static func set(_ doc: Binding<ProjectDocument>, _ value: Project, undo old: Project, name: String, undoManager: UndoManager?, box: UndoBox, model: EditorModel, window: NSWindow?) {
        doc.wrappedValue.project = value
        model.hasUnsavedChanges = true
        window?.isDocumentEdited = true
        undoManager?.registerUndo(withTarget: box) { box in
            set(doc, old, undo: value, name: name, undoManager: undoManager, box: box, model: model, window: window)
            model.flashStatus("Undid \(name)")
        }
        undoManager?.setActionName(name)
    }

    func deleteSelection() {
        guard let id = model.selection, let object = project.object(id: id), !project.isLocked(object) else { return }
        edit("Delete") { $0.objects.removeAll { $0.id == id } }
        model.selection = nil
    }
}

/// The same rows as Studio's 2D Plan Layers popover: a checkbox, the count of objects still drawn, and Solo.
private struct PlanLayersPopover: View {
    let project: Project
    let model: EditorModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("2D Plan Layers")
                    .font(.system(size: 13, weight: .semibold))
                Spacer(minLength: 12)
                if !model.hidden2dTypes.isEmpty {
                    Button("Show all") { model.showAllPlanLayers() }
                        .buttonStyle(.borderless)
                        .font(.system(size: 12, weight: .semibold))
                }
            }
            Text("Hide overlapping layers in 2D while keeping them visible in 3D.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(PlanLayers.groups) { group in
                layerRow(group)
            }
        }
        .padding(12)
        .frame(width: 340)
    }

    private func layerRow(_ group: PlanLayerGroup) -> some View {
        let hidden = PlanLayers.isGroupHidden(group, hidden: model.hidden2dTypes)
        let solo = PlanLayers.isSolo(group, hidden: model.hidden2dTypes)
        return HStack(spacing: 8) {
            Toggle(isOn: Binding(get: { !hidden }, set: { _ in model.togglePlanLayer(group) })) {
                HStack(spacing: 8) {
                    Circle()
                        .fill(Color(nsColor: NSColor(hex: group.color)))
                        .frame(width: 8, height: 8)
                    Text(group.label)
                        .font(.system(size: 12))
                        .foregroundStyle(hidden ? .secondary : .primary)
                    Spacer(minLength: 4)
                    Text("\(PlanLayers.visibleCount(group, in: project))")
                        .font(.system(size: 11, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
            .toggleStyle(.checkbox)
            Button("Solo") { model.soloPlanLayer(group) }
                .buttonStyle(.borderless)
                .font(.system(size: 11, weight: solo ? .bold : .semibold))
                .foregroundStyle(solo ? LandscapeLogicsStyle.accent : .secondary)
                .help(solo ? "Exit solo" : "Solo this layer in 2D")
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(group.label)
    }
}

struct StatusBar: View {
    let project: Project
    let model: EditorModel
    let edit: (String, (inout Project) -> Void) -> Void
    let showPlan: () -> Void
    var features = StudioFeatureFlags()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var hint: String {
        if model.viewMode == .scene {
            if model.tool != .select { return "Use the site plan to place or draw." }
            if model.camera.mode == .orbit { return "Drag to orbit. Pinch or scroll to zoom." }
            return model.camera.mode.hint
        }
        if model.tool == .select {
            return project.objects.isEmpty
                ? "Choose a shape in the library to start drawing."
                : features.isOn(.precision) ? "Click to select. Option-click or Tab cycles overlapping layers." : "Click to select."
        }
        if drawsShapes {
            if model.shapeMode == .freehand && model.tool.isRibbonShape {
                return "Drag from A to B to brush a smooth curved path (or loop back to trace an outline)."
            }
            return (model.tool == .carve ? "Select the shape first. " : "") + model.shapeMode.hint
        }
        if model.tool.supportsLinePen && model.shapeMode == .freehand {
            return "Drag from A to B to brush a smooth curve."
        }
        return model.tool.hint
    }

    private var drawsShapes: Bool {
        switch model.tool {
        case .rectangle, .carve: true
        default: false
        }
    }

    var body: some View {
        HStack(spacing: 9) {
            Label(model.viewMode == .scene && model.tool == .select ? model.camera.mode.rawValue : model.tool.label,
                  systemImage: model.viewMode == .scene && model.tool == .select ? "camera" : model.tool.symbol)
                .fontWeight(.semibold)
                .foregroundStyle(LandscapeLogicsStyle.accent)
                .lineLimit(1)
                .help(model.viewMode == .scene ? hint : model.tool.hint)
            if drawsShapes && model.viewMode != .scene {
                // The web app's shape drawing modes.
                Picker("Shape drawing mode", selection: Binding(get: { model.shapeMode }, set: { model.shapeMode = $0 })) {
                    ForEach(ShapeDrawMode.allCases) { m in
                        Image(systemName: m.symbol).help(m.rawValue).tag(m)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.small)
                .fixedSize()
                .help("Shape drawing mode: rectangle/polygon, circle, curve, or smooth pen")
            } else if model.tool.supportsLinePen && model.viewMode != .scene {
                Picker("Line drawing mode", selection: Binding(
                    get: { model.shapeMode == .freehand ? ShapeDrawMode.freehand : .rectangle },
                    set: { model.shapeMode = $0 }
                )) {
                    Image(systemName: "point.topleft.down.to.point.bottomright.curvepath").help("Click points").tag(ShapeDrawMode.rectangle)
                    Image(systemName: ShapeDrawMode.freehand.symbol).help("Smooth Pen: drag from A to B").tag(ShapeDrawMode.freehand)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.small)
                .fixedSize()
                .help("Drawing mode: click points or smooth pen brush")
            }
            if model.tool.isRibbonShape && model.shapeMode == .freehand && model.viewMode != .scene {
                let choices: [(String, Double)] = project.units == .metric
                    ? [("0.9m", 0.9), ("1.2m", 1.2), ("1.5m", 1.5), ("1.8m", 1.8)]
                    : [("3'", 3 * FT), ("4'", 4 * FT), ("5'", 5 * FT), ("6'", 6 * FT)]
                Picker("Path width", selection: Binding(
                    get: { choices.min(by: { abs($0.1 - model.penWidth) < abs($1.1 - model.penWidth) })?.1 ?? choices[1].1 },
                    set: { model.penWidth = $0 }
                )) {
                    ForEach(choices, id: \.1) { label, width in
                        Text(label).tag(width)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.small)
                .fixedSize()
                .help("Brushed path width")
            }
            Text(hint)
                .lineLimit(1)
                .help(hint)
            if let status = model.statusMessage {
                Text(status)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(LandscapeLogicsStyle.accent)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(LandscapeLogicsStyle.accent.opacity(0.14), in: Capsule())
                    .transition(.opacity)
            }
            Spacer(minLength: 4)
            if features.isOn(.estimates) {
                SiteGaugesCluster(project: project, model: model, edit: edit)
                Divider().frame(height: 12)
            }
            if model.viewMode == .scene && model.tool != .select {
                Button("Show Plan", action: showPlan)
                    .controlSize(.small)
            }
            Text(project.objects.count == 1 ? "1 object" : "\(project.objects.count) objects")
                .monospacedDigit()
                .fixedSize()
            Divider().frame(height: 12)
            Label(project.units == .imperial ? "Feet & inches" : "Meters", systemImage: "ruler")
                .fixedSize()
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
        .frame(height: 36)
        .background(Color(nsColor: .controlBackgroundColor))
        .overlay(alignment: .top) { Divider() }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: model.tool)
    }
}

// MARK: - Menu commands

struct EditorActions {
    var deleteSelection: () -> Void
    var fitSite: () -> Void
    var export3D: () -> Void = {}
    /// nil while Settings → Features → Estimates & proposals is off.
    var openProposal: (() -> Void)? = {}
    var versionHistory: () -> Void = {}
}

extension FocusedValues {
    @Entry var editorModel: EditorModel?
    @Entry var editorActions: EditorActions?
}

struct EditorCommands: Commands {
    @FocusedValue(\.editorModel) private var model
    @FocusedValue(\.editorActions) private var actions

    var body: some Commands {
        CommandGroup(after: .importExport) {
            Button("Branded Client Proposal PDF…") { actions?.openProposal?() }
                .keyboardShortcut("b", modifiers: [.command, .shift])
                .disabled(actions?.openProposal == nil)
            Button("Export 3D Model…") { actions?.export3D() }
                .keyboardShortcut("e", modifiers: [.command, .shift])
                .disabled(actions == nil)
            Divider()
            Button("Version History…") { actions?.versionHistory() }
                .disabled(actions == nil)
        }
        CommandMenu("View Mode") {
            ForEach(Array(ViewMode.allCases.enumerated()), id: \.offset) { i, mode in
                Button(mode.rawValue) { model?.viewMode = mode }
                    .keyboardShortcut(KeyEquivalent(Character("\(i + 1)")), modifiers: .command)
                    .disabled(model == nil)
            }
            Divider()
            Button("Fit Site") { actions?.fitSite() }
                .keyboardShortcut("0", modifiers: .command)
                .disabled(actions == nil)
        }
    }
}
