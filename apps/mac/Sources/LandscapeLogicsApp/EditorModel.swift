// Per-window editor state: selection, view mode, active tool, and undoable edits.

import LandscapeLogicsCore
import SwiftUI

enum ViewMode: String, CaseIterable, Identifiable {
    case plan = "Plan", split = "Split", scene = "3D"
    var id: String { rawValue }

    var accessibilityTitle: String {
        switch self {
        case .plan: "2D site plan"
        case .split: "Side-by-side plan and 3D"
        case .scene: "3D preview"
        }
    }
}

enum ShapeKind: String, CaseIterable, Identifiable {
    case house, patio, walkway, driveway, lawn, bed, deck, planter, custom, pergola, pool, spa, pond, stream
    var id: String { rawValue }
    var label: String {
        switch self {
        case .house: "House"
        case .patio: "Patio"
        case .walkway: "Walkway"
        case .driveway: "Driveway"
        case .lawn: "Lawn"
        case .bed: "Planting Bed"
        case .deck: "Wood Deck"
        case .planter: "Raised Planter"
        case .custom: "Custom Shape"
        case .pergola: "Pergola"
        case .pool, .spa, .pond, .stream: WaterKind(rawValue: rawValue)?.label ?? rawValue.capitalized
        }
    }
    var symbol: String {
        switch self {
        case .house: "house"
        case .patio: "square.grid.3x3"
        case .walkway: "figure.walk"
        case .driveway: "car"
        case .lawn: "leaf"
        case .bed: "camera.macro"
        case .deck: "rectangle.split.3x1"
        case .planter: "tray"
        case .custom: "cube"
        case .pergola: "square.split.diagonal"
        case .pool, .spa, .pond, .stream: "water.waves"
        }
    }

    func make(_ pts: [PathPoint]) -> DesignObject {
        switch self {
        case .house: .house(Factory.house(pts))
        case .patio: .hardscape(Factory.hardscape(pts, kind: .patio))
        case .walkway: .hardscape(Factory.hardscape(pts, kind: .walkway))
        case .driveway: .hardscape(Factory.hardscape(pts, kind: .driveway))
        case .lawn: .hardscape(Factory.hardscape(pts, kind: .lawn))
        case .bed: .hardscape(Factory.hardscape(pts, kind: .bed))
        case .deck: .deck(Factory.deck(pts))
        case .planter: .planter(Factory.planter(pts))
        case .custom: .custom(Factory.custom(pts))
        case .pergola: .pergola(Factory.pergola(pts))
        case .pool, .spa, .pond, .stream: .hardscape(Factory.water(pts, kind: WaterKind(rawValue: rawValue) ?? .pool))
        }
    }
}

enum SculptMode: String, CaseIterable, Identifiable {
    case raise, lower, smooth, flatten
    var id: String { rawValue }
    var label: String { rawValue.capitalized }
    var symbol: String {
        switch self {
        case .raise: "arrow.up.circle"
        case .lower: "arrow.down.circle"
        case .smooth: "water.waves"
        case .flatten: "minus.circle"
        }
    }
}

enum Tool: Equatable {
    case select
    case rectangle(ShapeKind)
    case wall(WallKind)
    case plant(String)
    case item(String)
    case sculpt(SculptMode)
    case paint
    case terrainPoint
    case terrainLine
    case markup(MarkupKind)
    case section
    case calibrate
    case arc(String, Int)
    case stringLights
    case road
    /// Cuts a hole in the selected patio, deck, planter or custom shape, drawn with the current shape mode.
    case carve
    /// A construction guide: a line drawing snaps to, shown across the whole plan.
    case guide
    /// A tape measure: shows a distance until the next click; adds nothing to the design.
    case measure
    /// A score line (saw cut or joint) across a patio, walk or other hardscape.
    case score
    /// A gate, clicked into a wall or fence.
    case gate
    /// Stairs, clicked onto a deck edge.
    case deckStair
    /// Free-standing stairs, dragged the way they climb.
    case stairs
    /// A saved measurement between two points on surfaces, shown in the plan and in 3D.
    case measure3D

    /// Tools that collect clicked points until a double-click or Return.
    var isPolyline: Bool {
        switch self {
        case .wall, .terrainLine, .calibrate, .stringLights, .road: true
        case .markup(let k): k.isPolyline
        default: false
        }
    }

    /// Tools that drag from one point to another.
    var isTwoPoint: Bool {
        switch self {
        case .section, .guide, .measure, .score, .measure3D: true
        case .markup(let k): !k.isPolyline && !k.isPoint
        default: false
        }
    }

    var isBrush: Bool {
        switch self {
        case .sculpt, .paint: true
        default: false
        }
    }

    var label: String {
        switch self {
        case .select: "Select"
        case .rectangle(let kind): kind.label
        case .wall(.retaining): "Retaining Wall"
        case .wall(let kind): kind.rawValue.capitalized
        case .plant(let id): Catalog.shared.plant(id)?.common ?? "Place Plant"
        case .item(let id): Catalog.shared.item(id)?.name ?? "Place Object"
        case .sculpt(let mode): "\(mode.label) Terrain"
        case .paint: "Paint Ground Cover"
        case .terrainPoint: "Elevation Point"
        case .terrainLine: "Elevation Line"
        case .markup(let kind): kind.label
        case .section: "Cross Section"
        case .calibrate: "Calibrate Scale"
        case .arc: "Three-Point Arc"
        case .stringLights: "String Lights"
        case .road: "Road"
        case .carve: "Cut Hole"
        case .guide: "Guide Line"
        case .measure: "Measure"
        case .score: "Score Line"
        case .gate: "Gate"
        case .deckStair: "Deck Stairs"
        case .stairs: "Stairs"
        case .measure3D: "3D Measure"
        }
    }

    var symbol: String {
        switch self {
        case .select: "cursorarrow"
        case .rectangle(let kind): kind.symbol
        case .wall: "line.diagonal"
        case .plant: "leaf"
        case .item: "cube"
        case .sculpt(let mode): mode.symbol
        case .paint: "paintbrush"
        case .terrainPoint: "mappin"
        case .terrainLine: "point.topleft.down.to.point.bottomright.curvepath"
        case .markup: "pencil.tip"
        case .section: "scissors"
        case .calibrate: "ruler"
        case .arc: "arc"
        case .stringLights: "lightbulb"
        case .road: "road.lanes"
        case .carve: "scissors.circle"
        case .guide: "line.diagonal.arrow"
        case .measure: "ruler"
        case .score: "square.split.diagonal"
        case .gate: "door.left.hand.open"
        case .deckStair: "stairs"
        case .stairs: "figure.stairs"
        case .measure3D: "ruler.fill"
        }
    }

    var hint: String {
        switch self {
        case .select: "Click to select and drag to move. Drag corners or edge handles to reshape. Double-click an edge to add a point or Option-click a corner to remove it."
        case .rectangle: "Drag a rectangle or click points. Finish with Return, a double-click, or a click on the first point."
        case .wall: "Click to add points. Double-click or press Return to finish."
        case .plant: "Click to place the plant. Press Escape to stop."
        case .item: "Click to place the object. Press Escape to stop."
        case .sculpt(let m): "Drag over the ground to \(m.rawValue) it. Brush size and strength are in the sidebar."
        case .paint: "Drag to paint ground cover. Choose the material in the sidebar."
        case .terrainPoint: "Click to add an elevation point, then set its height in the inspector."
        case .terrainLine: "Click to add points. Double-click or press Return to finish."
        case .markup(let k):
            switch k {
            case .line, .arrow, .irrigationPipe: "Click to add points. Double-click or press Return to finish."
            case .text, .symbol, .sprinkler, .irrigationValve: "Click to place \(k.label.lowercased()), then edit it in the inspector."
            case .callout: "Drag from the point you're calling out to where the note goes."
            case .cloud, .rect: "Drag a rectangle."
            case .circle: "Drag from the center outward."
            case .dimension: "Drag between the two points to dimension."
            }
        case .section: "Drag a cross-section line. The view looks to the left of the direction you drag."
        case .calibrate: "Click two points on the background whose real distance you know."
        case .arc: "Click the point the selected edge should pass through."
        case .road: "Click the road centerline. Double-click or press Return to finish."
        case .stringLights: "Click the supports for the run. Double-click or press Return to finish."
        case .carve: "Draw the hole over the selected shape: drag a rectangle or click points, as with the shape tools."
        case .guide: "Drag between two points. Shapes snap to guides while you draw."
        case .measure: "Drag between two points to read the distance. Nothing is added to the design."
        case .score: "Drag a score line across a patio or walk (the selected one, or the one you start on)."
        case .gate: "Click on a wall or fence to add a gate. Set its width and style in the inspector."
        case .deckStair: "Click on a deck edge to add stairs there."
        case .stairs: "Click the top edge, then drag the way the stairs go down."
        case .measure3D: "In the 3D view, click two points on any surface (or drag between them in the plan). The measurement stays in the design."
        }
    }
}

/// How shapes are drawn, as in the web app's shape drawing modes: drag a rectangle (or click points for a polygon),
/// drag a circle from its center, click points for a smooth curve, or brush with the Smooth Pen.
enum ShapeDrawMode: String, CaseIterable, Identifiable {
    case rectangle = "Rectangle", circle = "Circle", curve = "Curve", freehand = "Pen"
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .rectangle: "rectangle"
        case .circle: "circle"
        case .curve: "point.bottomleft.forward.to.point.topright.scurvepath"
        case .freehand: "scribble.variable"
        }
    }
    var hint: String {
        switch self {
        case .rectangle: "Drag a rectangle or click points. Finish with Return, a double-click, or a click on the first point."
        case .circle: "Drag from the center outward."
        case .curve: "Click points the curve passes through. Finish with Return, a double-click, or a click on the first point."
        case .freehand: "Drag like a brush to sketch a smooth curve — close the loop or drag A → B for a straight back edge."
        }
    }
}

extension Tool {
    /// True for closed hardscape tools where an open A → B Pen drag expands into a uniform-width curved path.
    var isRibbonShape: Bool {
        switch self {
        case .rectangle(.walkway), .rectangle(.stream): true
        default: false
        }
    }

    /// True for open linear tools that support both click-point drawing and Smooth Pen brushing.
    var supportsLinePen: Bool {
        switch self {
        case .wall, .road, .terrainLine, .stringLights: true
        default: false
        }
    }
}

/// Box used as the undo manager's target (it needs a class instance).
final class UndoBox {}

@MainActor
@Observable
final class EditorModel {
    /// The 3D view's camera.
    let camera = OrbitCamera()
    var selection: String?
    var viewMode: ViewMode = .split
    var tool: Tool = .select {
        // Cut Hole and Score Line work on the shape selected when they're chosen (as the web app keeps the selection
        // for its carve tool), even if a stray click deselects it while drawing.
        didSet {
            guard tool != oldValue else { return }
            toolTarget = (tool == .carve || tool == .score) ? selection : nil
            switch tool {
            case .rectangle(.walkway):
                shapeMode = .freehand
                penWidth = 4 * FT
            case .rectangle(.stream):
                shapeMode = .freehand
                penWidth = 3 * FT
            case .rectangle(.bed), .rectangle(.pond):
                shapeMode = .freehand
            default:
                break
            }
        }
    }
    /// The shape Cut Hole or Score Line applies to: the selection when the tool was chosen.
    var toolTarget: String?
    /// How the shape tools (and Cut Hole / Smooth Pen linear tools) draw.
    var shapeMode: ShapeDrawMode = .rectangle
    /// Path brush width in meters when brushing an open walkway or stream with the Smooth Pen.
    var penWidth: Double = 4 * FT
    /// The 3D Measure's first point, clicked in the 3D view (plan x, y and height).
    var measureStart: SIMD3<Double>?
    /// Bumped to ask the plan to fit the site.
    var fitRequest = 0
    /// Cumulative steps from the plan toolbar's zoom buttons.
    var planZoomSteps = 0
    /// Terrain brush settings (meters, 0 to 1, material id).
    var brushRadius = 2.0
    var brushStrength = 0.6
    var paintMaterial = "mulch-brown"
    /// Layer for new utility lines.
    var markupLayer = "elec"
    /// Object types hidden on the 2D plan only (PlanLayers). Not saved. The 3D view keeps drawing them.
    var hidden2dTypes: Set<String> = []
    /// Overlapping object IDs under the last 2D click (top-to-bottom), for 1-click layer switching.
    var overlapStack: [String] = []
    /// Object currently hovered in 2D or in the overlap layer pill.
    var hoveredObjectId: String?
    /// Live 2D engineering & compliance overlays.
    var showSetbacksOverlay = false
    var showDrainageOverlay = false
    var showSunHoursOverlay = false
    var sunOverlaySeason: SunSeason = .summer
    /// Tracks whether the document has edits not yet written to disk.
    var hasUnsavedChanges = false
    /// Brief user feedback message shown in the status bar.
    var statusMessage: String?
    private var statusTask: Task<Void, Never>?
    let undoBox = UndoBox()

    func togglePlanLayer(_ group: PlanLayerGroup) {
        hidden2dTypes = PlanLayers.toggle(group, hidden: hidden2dTypes)
        overlapStack = []
    }

    func soloPlanLayer(_ group: PlanLayerGroup) {
        hidden2dTypes = PlanLayers.solo(group, hidden: hidden2dTypes)
        overlapStack = []
    }

    func showAllPlanLayers() {
        hidden2dTypes = []
    }

    func cycleOverlapSelection(step: Int = 1) {
        guard overlapStack.count > 1 else { return }
        if let cur = selection, let idx = overlapStack.firstIndex(of: cur) {
            let next = (idx + step + overlapStack.count) % overlapStack.count
            selection = overlapStack[next]
            flashStatus("Layer \(next + 1) of \(overlapStack.count)")
        } else {
            selection = overlapStack.first
        }
    }

    func flashStatus(_ message: String) {
        statusMessage = message
        statusTask?.cancel()
        statusTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(2.4))
            guard !Task.isCancelled else { return }
            self?.statusMessage = nil
        }
    }
}
