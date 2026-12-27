// The 2D plan: an AppKit view drawn with Core Graphics. Plan coordinates are meters with y up,
// which matches AppKit's unflipped view coordinates.

import AppKit
import LandscapeLogicsCore
import SwiftUI

struct PlanView: NSViewRepresentable {
    let project: Project
    let model: EditorModel
    let edit: (String, (inout Project) -> Void) -> Void

    func makeNSView(context: Context) -> PlanCanvas {
        let v = PlanCanvas()
        v.model = model
        v.showsWorkspaceGuides = true
        v.zoomRequest = model.planZoomSteps
        v.setAccessibilityLabel("2D site plan")
        v.setAccessibilityHelp("Click to select. Drag to pan; drag a selected object to move it. Use the plan toolbar to zoom or fit the site.")
        return v
    }

    func updateNSView(_ v: PlanCanvas, context: Context) {
        v.edit = edit
        v.model = model
        v.hidden2dTypes = model.hidden2dTypes
        v.hoveredObjectId = model.hoveredObjectId
        v.showSetbacksOverlay = model.showSetbacksOverlay
        v.showDrainageOverlay = model.showDrainageOverlay
        v.showSunHoursOverlay = model.showSunHoursOverlay
        v.sunOverlaySeason = model.sunOverlaySeason
        v.update(project: project, selection: model.selection, tool: model.tool, fitRequest: model.fitRequest)
        v.applyZoomRequest(model.planZoomSteps)
    }
}

final class PlanCanvas: NSView {
    var model: EditorModel?
    var edit: ((String, (inout Project) -> Void) -> Void)?
    /// Print mode for construction pages: white paper, no grid, optional dimensions and labels.
    var printMode = false
    var showDims = false
    var showLabels = false
    var plantTags = false
    var showBackground = true
    var showsWorkspaceGuides = false
    var zoomRequest = 0
    /// Object types hidden on this plan. Print and page output leave this empty so every layer is drawn.
    var hidden2dTypes: Set<String> = []
    var hoveredObjectId: String?
    var showSetbacksOverlay = false
    var showDrainageOverlay = false
    var showSunHoursOverlay = false
    var sunOverlaySeason: SunSeason = .summer
    var cachedSunKey: SunCacheKey?
    var cachedSunMap: SunHoursMap?
    var cachedSunImage: CGImage?
    var cachedDrainageKey: DrainageCacheKey?
    var cachedDrainage: DrainageAnalysis?

    private func isLayerVisible(_ o: DesignObject) -> Bool {
        printMode || !hidden2dTypes.contains(o.type)
    }

    private static let draftingPaper = NSColor(hex: "#EAEFE3")
    private static let draftingMargin = NSColor(hex: "#DCE4D9")
    private static let draftingInk = NSColor(hex: "#35443B")

    /// Sets the view exactly (pages at a fixed scale).
    func setView(center c: Vec2, scale s: CGFloat) {
        center = c
        scale = s
        fitted = true
        needsDisplay = true
    }

    var project: Project = .new()
    private var selection: String?
    private var tool: Tool = .select
    private var fitRequest = -1
    private var fitted = false

    /// Pixels per meter, and the plan point shown at the view's center.
    var scale: CGFloat = 20
    var center = Vec2(0, 0)

    private enum Drag {
        case none
        case pan(last: NSPoint)
        case move(id: String, start: Vec2, current: Vec2)
        case rect(start: Vec2, current: Vec2)
        /// Dragging a corner of the selected path.
        case vertex(id: String, index: Int, current: Vec2)
        /// Dragging an edge's middle handle to curve it.
        case bulge(id: String, edge: Int, current: Vec2)
        /// Drawing a shape freehand (the shape tools' Freehand mode).
        case freehand(points: [Vec2])
    }
    private var drag: Drag = .none
    /// Set when a press on an unselected object starts a pan: a click without dragging selects it on mouse up.
    private var pendingSelect: (id: String, start: NSPoint)?
    private var snapper = Snapper([])
    private var snapperObjects: [DesignObject]?
    private var snapperHidden: Set<String> = []
    /// The last snap, for the marker the web app shows while drawing.
    private var lastSnap: SnapResult?
    /// The tape measure's last reading, shown until the next click or another tool.
    private var measured: (a: Vec2, b: Vec2)?
    /// The shape tools and Cut Hole draw with the shape mode (rectangle, circle, curve, freehand).
    private var drawsShapes: Bool {
        switch tool {
        case .rectangle, .carve: true
        default: false
        }
    }
    private var shapeMode: ShapeDrawMode { model?.shapeMode ?? .rectangle }
    /// Contour lines, recomputed when the terrain or grading objects change.
    private var contourKey: (TerrainData, Site, [DesignObject])?
    private var contourLines: [(level: Double, segments: [(Vec2, Vec2)])] = []
    private var wallPoints: [Vec2] = []
    private var hover: Vec2?
    /// Terrain brush stroke in progress.
    private var strokePath: [Vec2] = []
    private var strokeField: TerrainField?
    private var flattenTarget = 0.0
    /// Decoded background (aerial or plot plan) image.
    private var backgroundKey: String?
    private var backgroundImage: CGImage?
    /// Painted ground cover, recomputed when the paint strokes change.
    private var paintKey: [PaintStroke]?
    private var paintShapes: [(material: String, rings: [[Vec2]])] = []

    override var acceptsFirstResponder: Bool { true }
    override var isFlipped: Bool { false }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    func update(project: Project, selection: String?, tool: Tool, fitRequest: Int) {
        self.project = project
        let grading = project.objects.filter { ["terrainPoint", "terrainLine", "house", "hardscape", "deck", "planter", "wall"].contains($0.type) }
        if contourKey == nil || contourKey!.0 != project.terrain || contourKey!.1 != project.site || contourKey!.2 != grading {
            contourKey = (project.terrain, project.site, grading)
            let field = SiteModel(project).terrain
            contourLines = field.isFlat ? [] : TerrainBuilder.contours(field, interval: project.units == .imperial ? FT : 0.25)
        }
        self.selection = selection
        if tool != self.tool { wallPoints = []; drag = .none; pendingSelect = nil; strokePath = []; measured = nil }
        if paintKey != project.terrain.paint {
            paintKey = project.terrain.paint
            paintShapes = TerrainEdit.paintRegions(project)
        }
        self.tool = tool
        if fitRequest != self.fitRequest {
            self.fitRequest = fitRequest
            fitted = false
        }
        if !fitted { fit() }
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        if !fitted { fit() }
    }

    /// Fits a plan rectangle in the view with a small margin (used by offscreen renders).
    func fit(to r: Rect2) {
        guard bounds.width > 10, bounds.height > 10, r.width > 0, r.height > 0 else { return }
        scale = min(bounds.width * 0.92 / CGFloat(r.width), bounds.height * 0.92 / CGFloat(r.height))
        center = r.center
        fitted = true
        needsDisplay = true
    }

    /// Plan point to view coordinates (y up).
    func viewPoint(_ p: Vec2) -> CGPoint { toView(p) }

    private func fit() {
        guard bounds.width > 10, bounds.height > 10 else { return }
        let s = project.site
        scale = min(bounds.width / CGFloat(s.width * 1.15), bounds.height / CGFloat(s.depth * 1.15))
        center = Vec2(s.x + s.width / 2, s.y + s.depth / 2)
        fitted = true
        needsDisplay = true
    }

    // MARK: - Coordinates

    func toView(_ p: Vec2) -> CGPoint {
        CGPoint(x: bounds.midX + CGFloat(p.x - center.x) * scale, y: bounds.midY + CGFloat(p.y - center.y) * scale)
    }

    private func toPlan(_ p: CGPoint) -> Vec2 {
        Vec2(center.x + Double((p.x - bounds.midX) / scale), center.y + Double((p.y - bounds.midY) / scale))
    }

    private var snapStep: Double { project.units == .imperial ? 6 * IN : 0.1 }

    /// A drawn point, snapped as the web app snaps (Snapper): corners, midpoints and centers, the angle from the
    /// previous point, edges, guides, then the grid, within 7 px. Option turns snapping off; Shift locks to 15°.
    /// `from` defaults to the last point placed; the shape being drawn snaps to its own points.
    private func snap(_ p: Vec2, from: Vec2?? = nil, excluding: String? = nil) -> Vec2 {
        let flags = NSEvent.modifierFlags
        guard !flags.contains(.option) else { lastSnap = nil; return p }
        if snapperObjects != project.objects || snapperHidden != hidden2dTypes {
            snapperObjects = project.objects
            snapperHidden = hidden2dTypes
            snapper = Snapper(project.objects.filter { project.isVisible($0) && isLayerVisible($0) })
        }
        let r = snapper.snap(p, tol: Double(7 / scale), grid: snapStep, from: from ?? wallPoints.last, shift: flags.contains(.shift),
                             excludeId: excluding, extra: wallPoints)
        lastSnap = r
        return r.p
    }

    private func snapToGrid(_ p: Vec2) -> Vec2 {
        let s = snapStep
        return Vec2((p.x / s).rounded() * s, (p.y / s).rounded() * s)
    }

    func cgPath(_ pts: [Vec2], closed: Bool) -> CGPath {
        let path = CGMutablePath()
        guard let f = pts.first else { return path }
        path.move(to: toView(f))
        for p in pts.dropFirst() { path.addLine(to: toView(p)) }
        if closed { path.closeSubpath() }
        return path
    }

    private func planMaterial(_ ref: MatRef) -> NSColor {
        if let asset = project.importedMaterials?[ref.id] { return NSColor(hex: ref.tint ?? asset.swatch) }
        return Palette.material(ref)
    }

    var planAppearance: PlanAppearance { project.planAppearance ?? .color }

    func planInk(_ color: NSColor) -> NSColor {
        planAppearance == .drafting && color.alphaComponent > 0.01 ? NSColor(white: 0.18, alpha: color.alphaComponent) : color
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        if printMode {
            ctx.setFillColor(NSColor.white.cgColor)
            ctx.fill(bounds)
            if showBackground { drawBackground(ctx) }
        } else {
            ctx.setFillColor((showsWorkspaceGuides ? Self.draftingMargin : Palette.outside).cgColor)
            ctx.fill(bounds)
            drawSiteAndGrid(ctx)
            drawBackground(ctx)
        }
        if planAppearance != .drafting { drawPaint(ctx) }
        drawSunHoursOverlay(ctx)
        drawContours(ctx)

        let moving: (String, Double, Double)? = {
            if case .move(let id, let s, let c) = drag { return (id, c.x - s.x, c.y - s.y) }
            return nil
        }()
        for obj in project.objects.sorted(by: { drawOrder($0) < drawOrder($1) }) where !obj.isHidden && isLayerVisible(obj) {
            var o = obj
            if let m = moving, m.0 == obj.id { o = obj.translated(dx: m.1, dy: m.2) }
            o = pathPreview(o)
            draw(o, ctx)
            if o.id == hoveredObjectId, o.id != selection, !printMode, project.isVisible(o) {
                drawHoverOutline(o, ctx)
            }
            if o.id == selection, project.isVisible(o) { drawSelection(o, ctx) }
        }
        drawMarkup(ctx)
        drawDrainageOverlay(ctx)
        drawSetbacksOverlay(ctx)
        // Construction pages and PDFs (print mode) and the assistants' plan renders turn dimensions on.
        if showDims { drawDimensions(ctx) }
        if printMode {
            if showLabels { drawObjectLabels(ctx) }
            if plantTags { drawPlantTags(ctx) }
        }
        drawToolPreview(ctx)
        if showsWorkspaceGuides, !printMode { drawScreenScale(ctx) }
    }

    private func drawSiteAndGrid(_ ctx: CGContext) {
        let s = project.site
        let site = CGRect(origin: toView(Vec2(s.x, s.y)), size: CGSize(width: CGFloat(s.width) * scale, height: CGFloat(s.depth) * scale))
        ctx.setFillColor((planAppearance == .drafting ? NSColor.white : showsWorkspaceGuides ? Self.draftingPaper : Palette.siteFill).cgColor)
        ctx.fill(site)
        // Grid: 1 ft / 10 ft (imperial) or 1 m / 5 m (metric).
        let minor = project.units == .imperial ? FT : 1.0
        let majorEvery = project.units == .imperial ? 10 : 5
        let tl = toPlan(.zero), br = toPlan(CGPoint(x: bounds.maxX, y: bounds.maxY))
        let gridInk = showsWorkspaceGuides ? Self.draftingInk : NSColor.white
        let gridColors = (gridInk.withAlphaComponent(0.07), gridInk.withAlphaComponent(0.16))
        for (step, color, width) in [(minor, gridColors.0, 0.5), (minor * Double(majorEvery), gridColors.1, 1.0)] {
            guard CGFloat(step) * scale > 5 else { continue }
            ctx.setStrokeColor(color.cgColor)
            ctx.setLineWidth(width)
            var x = (min(tl.x, br.x) / step).rounded(.down) * step
            while x <= max(tl.x, br.x) { let v = toView(Vec2(x, 0)).x; ctx.move(to: CGPoint(x: v, y: 0)); ctx.addLine(to: CGPoint(x: v, y: bounds.maxY)); x += step }
            var y = (min(tl.y, br.y) / step).rounded(.down) * step
            while y <= max(tl.y, br.y) { let v = toView(Vec2(0, y)).y; ctx.move(to: CGPoint(x: 0, y: v)); ctx.addLine(to: CGPoint(x: bounds.maxX, y: v)); y += step }
            ctx.strokePath()
        }
        ctx.setStrokeColor(gridInk.withAlphaComponent(showsWorkspaceGuides ? 0.46 : 0.5).cgColor)
        ctx.setLineWidth(1)
        ctx.setLineDash(phase: 0, lengths: [6, 4])
        ctx.stroke(site)
        ctx.setLineDash(phase: 0, lengths: [])
    }

    /// The longest standard scale that fits the view, measured at the current zoom.
    private func drawScreenScale(_ ctx: CGContext) {
        guard bounds.width > 140, bounds.height > 52, scale.isFinite, scale > 0 else { return }
        let metric = project.units == .metric
        let unit = metric ? 1.0 : IN
        let lengths: [Double] = metric
            ? [0.1, 0.2, 0.5, 1, 2, 5, 10, 20, 50, 100, 200, 500, 1000]
            : [3, 6, 12, 24, 60, 120, 240, 600, 1200, 2400, 6000, 12000, 24000, 60000]
        guard let length = lengths.last(where: { $0 * unit * Double(scale) <= 76 }) else { return }
        let width = CGFloat(length * unit) * scale
        let label: String
        if metric {
            label = "\(length.formatted()) m"
        } else if length < 12 {
            label = "\(Int(length)) in"
        } else {
            label = "\(Int(length / 12)) ft"
        }
        let ink = Self.draftingInk
        let caption = NSAttributedString(string: label, attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .semibold),
            .foregroundColor: ink,
        ])
        let labelSize = caption.size()
        let plate = CGRect(x: 12, y: 12, width: max(width, labelSize.width) + 18, height: 32)
        let outline = CGPath(roundedRect: plate, cornerWidth: 7, cornerHeight: 7, transform: nil)
        ctx.setFillColor(NSColor(hex: "#F9FAF5", alpha: 0.94).cgColor)
        ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.10).cgColor)
        ctx.setLineWidth(1)
        ctx.addPath(outline)
        ctx.drawPath(using: .fillStroke)
        caption.draw(at: CGPoint(x: plate.midX - labelSize.width / 2, y: plate.minY + 13))

        let bar = CGRect(x: plate.midX - width / 2, y: plate.minY + 7.5, width: width, height: 4)
        ctx.setFillColor(ink.cgColor)
        ctx.fill(CGRect(x: bar.minX, y: bar.minY, width: bar.width / 2, height: bar.height))
        ctx.setStrokeColor(ink.cgColor)
        ctx.stroke(bar, width: 0.8)
    }

    private func drawBackground(_ ctx: CGContext) {
        guard planAppearance != .drafting else { return }
        guard let bg = project.background, bg.visible else { return }
        let key = String(bg.image.count) + String(bg.image.prefix(64)) + String(bg.image.suffix(64))
        if key != backgroundKey {
            backgroundKey = key
            backgroundImage = bg.imageData.flatMap { NSImage(data: $0)?.cgImage(forProposedRect: nil, context: nil, hints: nil) }
        }
        guard let img = backgroundImage else { return }
        let w = CGFloat(Double(img.width) * bg.scale) * scale, h = CGFloat(Double(img.height) * bg.scale) * scale
        let tl = toView(Vec2(bg.x, bg.y))
        ctx.saveGState()
        ctx.setAlpha(CGFloat(bg.opacity))
        ctx.translateBy(x: tl.x, y: tl.y)
        ctx.rotate(by: CGFloat(bg.rotation * .pi / 180))
        ctx.interpolationQuality = .high
        ctx.draw(img, in: CGRect(x: 0, y: -h, width: w, height: h))
        ctx.restoreGState()
    }

    private func drawPaint(_ ctx: CGContext) {
        for region in paintShapes {
            let path = CGMutablePath()
            for ring in region.rings { path.addPath(cgPath(ring, closed: true)) }
            ctx.addPath(path)
            ctx.setFillColor(planMaterial(MatRef(region.material)).withAlphaComponent(0.92).cgColor)
            ctx.fillPath(using: .winding)
        }
    }

    private func drawContours(_ ctx: CGContext) {
        guard !contourLines.isEmpty else { return }
        let major = project.units == .imperial ? 5 * FT : 1.0
        for c in contourLines {
            let isMajor = abs((c.level / major).rounded() * major - c.level) < 1e-6
            ctx.setStrokeColor(NSColor(srgbRed: 0.35, green: 0.24, blue: 0.12, alpha: isMajor ? 0.6 : 0.3).cgColor)
            ctx.setLineWidth(isMajor ? 1.2 : 0.7)
            for (a, b) in c.segments { ctx.move(to: toView(a)); ctx.addLine(to: toView(b)) }
            ctx.strokePath()
        }
    }

    private func drawOrder(_ o: DesignObject) -> Int {
        switch o {
        case .terrainLine, .terrainPoint: 0
        case .hardscape(let h): [.lawn, .bed, .gravel].contains(h.kind) ? 1 : 2
        case .planter: 3
        case .deck: 4
        case .custom, .stairs, .kitchen: 5
        case .house: 6
        case .wall: 7
        case .item: 8
        case .pergola: 9
        case .plant: 10
        case .propertyLine: 11
        case .label: 12
        case .other("stringLights", _): 9
        case .other: -1
        }
    }

    private func fillStroke(_ ctx: CGContext, _ path: CGPath, fill: NSColor, stroke: NSColor? = nil, width: CGFloat = 1) {
        ctx.addPath(path)
        let wash = planAppearance == .colorWash ? fill.mixed(with: .white, 0.48).withAlphaComponent(fill.alphaComponent) : fill
        ctx.setFillColor((planAppearance == .drafting ? NSColor.white.withAlphaComponent(fill.alphaComponent) : wash).cgColor)
        ctx.fillPath(using: .evenOdd)
        ctx.addPath(path)
        ctx.setStrokeColor(planInk(stroke ?? fill.mixed(with: .black, 0.4)).cgColor)
        ctx.setLineWidth(width)
        ctx.strokePath()
    }

    private func draw(_ o: DesignObject, _ ctx: CGContext) {
        switch o {
        case .house(let h):
            let pts = PathMath.tessellate(h.points, closed: true)
            fillStroke(ctx, cgPath(pts, closed: true), fill: planMaterial(h.roofMat).mixed(with: .white, 0.15), width: 1.5)
            // Roof hint: lines from corners to the centroid.
            if h.roof.style == .hip, pts.count <= 8 {
                let c = toView(Polygon.centroid(pts))
                ctx.setStrokeColor((planAppearance == .drafting ? NSColor.gray : NSColor.white.withAlphaComponent(0.35)).cgColor)
                ctx.setLineWidth(0.8)
                for p in pts { ctx.move(to: toView(p)); ctx.addLine(to: c) }
                ctx.strokePath()
            }
        case .hardscape(let h) where h.road != nil:
            guard let road = h.road else { break }
            for shape in road.outline(extra: road.sidewalk) {
                fillStroke(ctx, cgPath(shape.outer, closed: true), fill: NSColor(hex: "#b8b4a9"))
            }
            for shape in road.outline() { fillStroke(ctx, cgPath(shape.outer, closed: true), fill: planMaterial(h.surface)) }
            for ring in road.markings() { fillStroke(ctx, cgPath(ring, closed: true), fill: NSColor(hex: "#e5ce71"), stroke: .clear) }
        case .hardscape(let h) where h.water != nil:
            let ring = PathMath.tessellate(h.points, closed: true)
            let path = cgPath(ring, closed: true)
            let water = NSColor(hex: h.water?.color ?? "#318fae")
            fillStroke(ctx, path, fill: water.withAlphaComponent(0.55), stroke: water, width: 1.4)
            if h.coping.enabled {
                for inner in Offset.polygon(Mesh.ccw(ring), by: -h.coping.width) {
                    ctx.addPath(cgPath(inner, closed: true))
                    ctx.setStrokeColor(planInk(water).cgColor)
                    ctx.setLineWidth(0.7)
                    ctx.strokePath()
                }
            }
        case .hardscape(let h):
            let surface = ringsPath(h.points, holes: h.holes)
            fillStroke(ctx, surface, fill: planMaterial(h.surface))
            drawScoring(ctx, h, clip: surface)
        case .deck(let d):
            let pts = PathMath.tessellate(d.points, closed: true)
            let path = ringsPath(d.points, holes: d.holes)
            fillStroke(ctx, path, fill: planMaterial(d.boards.material))
            drawHatch(ctx, clip: path, pts: pts, spacing: d.boards.width + d.boards.gap, angle: d.boards.angle, color: NSColor.black.withAlphaComponent(0.12))
        case .planter(let p):
            let pts = PathMath.tessellate(p.points, closed: true)
            fillStroke(ctx, ringsPath(p.points, holes: p.holes), fill: planMaterial(p.wall))
            let soil = CGMutablePath()
            soil.addPath(cgPath(inset(pts, by: p.wallThickness), closed: true))
            for hole in p.holes where hole.count >= 3 { soil.addPath(cgPath(PathMath.tessellate(hole, closed: true), closed: true)) }
            fillStroke(ctx, soil, fill: planMaterial(p.fill), stroke: .clear)
        case .custom(let c) where c.decal != nil:
            let ring = PathMath.tessellate(c.points, closed: true)
            ctx.saveGState()
            ctx.addPath(cgPath(ring, closed: true))
            ctx.setStrokeColor(planInk(NSColor.systemPurple).cgColor)
            ctx.setLineDash(phase: 0, lengths: [5, 4])
            ctx.strokePath()
            ctx.restoreGState()
        case .custom(let c):
            fillStroke(ctx, ringsPath(c.points, holes: c.holes), fill: planMaterial(c.material))
        case .pergola(let g):
            let pts = PathMath.tessellate(g.points, closed: true)
            let path = cgPath(pts, closed: true)
            let wood = planMaterial(g.material)
            fillStroke(ctx, path, fill: wood.withAlphaComponent(0.18), stroke: wood.mixed(with: .black, 0.3), width: 2)
            drawHatch(ctx, clip: path, pts: pts, spacing: g.rafters.spacing, angle: g.angle + 90, color: wood.mixed(with: .black, 0.2).withAlphaComponent(0.8))
        case .wall(let w):
            let pts = PathMath.tessellate(w.points, closed: w.closed)
            let color: NSColor = switch w.kind {
            case .fence, .railing: NSColor(hex: w.fence.color)
            case .hedge: NSColor(srgbRed: 0.18, green: 0.36, blue: 0.16, alpha: 1)
            default: planMaterial(w.material)
            }
            ctx.addPath(cgPath(pts, closed: w.closed))
            ctx.setStrokeColor(planInk(color.mixed(with: .black, 0.35)).cgColor)
            ctx.setLineWidth(max(2, CGFloat(w.thickness) * scale + 1.5))
            ctx.setLineJoin(.miter)
            ctx.strokePath()
            ctx.addPath(cgPath(pts, closed: w.closed))
            ctx.setStrokeColor((planAppearance == .drafting ? NSColor.white : color).cgColor)
            ctx.setLineWidth(max(1, CGFloat(w.thickness) * scale))
            ctx.strokePath()
        case .kitchen(let k):
            for quad in kitchenQuads(k) { fillStroke(ctx, cgPath(quad, closed: true), fill: planMaterial(k.counter)) }
        case .stairs(let s):
            for quad in stairQuads(s) { fillStroke(ctx, cgPath(quad, closed: true), fill: planMaterial(s.material)) }
        case .plant(let p):
            let (r, color) = plantLook(p)
            let c = toView(Vec2(p.x, p.y))
            let rect = CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)
            if planAppearance == .color {
                ctx.setFillColor(color.withAlphaComponent(0.88).cgColor)
                ctx.fillEllipse(in: rect)
                ctx.setStrokeColor(color.mixed(with: .black, 0.45).cgColor)
                ctx.setLineWidth(1)
                ctx.strokeEllipse(in: rect)
            } else {
                let seed = abs(p.seed.truncatingRemainder(dividingBy: 360)) * .pi / 180
                let canopy = CGMutablePath()
                let symbol = p.symbol ?? Catalog.shared.plant(p.species)?.symbol ?? ""
                let waves = symbol.contains("star") || symbol.contains("frond") ? 7.0 : 11.0
                for i in 0...64 {
                    let angle = Double(i) * 2 * .pi / 64
                    let edge = r * (0.91 + 0.06 * sin(angle * waves + seed) + 0.035 * cos(angle * 5 - seed))
                    let point = CGPoint(x: c.x + cos(angle) * edge, y: c.y + sin(angle) * edge)
                    if i == 0 { canopy.move(to: point) } else { canopy.addLine(to: point) }
                }
                canopy.closeSubpath()
                if planAppearance == .colorWash {
                    ctx.saveGState()
                    ctx.addPath(canopy)
                    ctx.clip()
                    let colors = [color.mixed(with: .white, 0.48).cgColor, color.withAlphaComponent(0.32).cgColor] as CFArray
                    if let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors, locations: [0, 1]) {
                        ctx.drawRadialGradient(gradient, startCenter: c, startRadius: 0, endCenter: c, endRadius: r, options: [.drawsAfterEndLocation])
                    }
                    ctx.restoreGState()
                }
                ctx.addPath(canopy)
                ctx.setStrokeColor(planInk(color.mixed(with: .black, 0.45)).cgColor)
                ctx.setLineWidth(1)
                ctx.strokePath()
            }
            if r > 6 {
                ctx.setFillColor(planInk(color.mixed(with: .black, 0.5)).cgColor)
                ctx.fillEllipse(in: CGRect(x: c.x - 1.5, y: c.y - 1.5, width: 3, height: 3))
            }
        case .item(let i):
            let quad = itemQuad(i)
            let def = Catalog.shared.item(i.item)
            let slot = def?.colorSlots?.first
            let color = NSColor(hex: slot.map { i.colors[$0.key] ?? $0.default } ?? "#8a8f98")
            fillStroke(ctx, cgPath(quad, closed: true), fill: color)
        case .propertyLine(let p):
            ctx.addPath(cgPath(PathMath.tessellate(p.points, closed: p.closed), closed: p.closed))
            ctx.setStrokeColor(Palette.property.cgColor)
            ctx.setLineWidth(2)
            ctx.setLineDash(phase: 0, lengths: [10, 5])
            ctx.strokePath()
            ctx.setLineDash(phase: 0, lengths: [])
        case .terrainLine(let t):
            ctx.addPath(cgPath(PathMath.tessellate(t.points, closed: t.closed), closed: t.closed))
            ctx.setStrokeColor(NSColor.brown.cgColor)
            ctx.setLineWidth(1.2)
            ctx.setLineDash(phase: 0, lengths: [4, 3])
            ctx.strokePath()
            ctx.setLineDash(phase: 0, lengths: [])
        case .terrainPoint(let t):
            let c = toView(Vec2(t.x, t.y))
            ctx.setFillColor(NSColor.brown.cgColor)
            ctx.fillEllipse(in: CGRect(x: c.x - 3, y: c.y - 3, width: 6, height: 6))
        case .label(let l):
            let size = max(8, CGFloat(l.size) * scale)
            let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: size, weight: .semibold), .foregroundColor: NSColor(hex: l.color)]
            let s = NSAttributedString(string: l.text, attributes: attrs)
            let c = toView(Vec2(l.x, l.y))
            s.draw(at: CGPoint(x: c.x - s.size().width / 2, y: c.y - s.size().height / 2))
        case .other("measure", _):
            guard let m = Measurements.ends(o) else { break }
            let a = Vec2(m.a.x, m.a.y), b = Vec2(m.b.x, m.b.y)
            ctx.saveGState()
            ctx.setStrokeColor(NSColor(red: 232 / 255, green: 89 / 255, blue: 12 / 255, alpha: 1).cgColor)
            ctx.setLineWidth(1.5)
            ctx.move(to: toView(a))
            ctx.addLine(to: toView(b))
            ctx.strokePath()
            ctx.restoreGState()
            drawDimension(ctx, m.length, at: toView(Vec2((a.x + b.x) / 2, (a.y + b.y) / 2)), below: true)
        case .other("guide", _):
            // Construction lines, across the whole plan, only while editing (not in plans or PDFs).
            guard !printMode, let l = Guides.line(o) else { break }
            let len = hypot(l.b.x - l.a.x, l.b.y - l.a.y), dx = (l.b.x - l.a.x) / len, dy = (l.b.y - l.a.y) / len
            ctx.saveGState()
            ctx.setStrokeColor(NSColor(red: 214 / 255, green: 51 / 255, blue: 108 / 255, alpha: 0.7).cgColor)
            ctx.setLineDash(phase: 0, lengths: [6, 4])
            ctx.setLineWidth(1)
            ctx.move(to: toView(Vec2(l.a.x - dx * 1000, l.a.y - dy * 1000)))
            ctx.addLine(to: toView(Vec2(l.a.x + dx * 1000, l.a.y + dy * 1000)))
            ctx.strokePath()
            ctx.restoreGState()
        case .other("stringLights", let raw):
            let points = Markup.points(raw)
            ctx.addPath(cgPath(points, closed: false))
            ctx.setStrokeColor(planInk(NSColor(hex: "#946a39")).cgColor)
            ctx.setLineDash(phase: 0, lengths: [3, 4])
            ctx.setLineWidth(1.8)
            ctx.strokePath()
            ctx.setLineDash(phase: 0, lengths: [])
        case .other:
            break
        }
    }

    /// A shape's outline and its holes as one path; filled even-odd, the holes stay open.
    private func ringsPath(_ points: [PathPoint], holes: [[PathPoint]]) -> CGPath {
        let path = CGMutablePath()
        for ring in [points] + holes where ring.count >= 3 {
            path.addPath(cgPath(PathMath.tessellate(ring, closed: true), closed: true))
        }
        return path
    }

    /// A hardscape's score lines and score grid, clipped to its surface, as the web app draws them.
    private func drawScoring(_ ctx: CGContext, _ h: HardscapeObj, clip: CGPath) {
        let grid = h.scoring.grid
        guard !h.scoring.lines.isEmpty || grid > 0.3 else { return }
        ctx.saveGState()
        ctx.addPath(clip)
        ctx.clip(using: .evenOdd)
        ctx.setStrokeColor(planInk(NSColor(white: 0.16, alpha: 0.55)).cgColor)
        ctx.setLineWidth(0.8)
        for l in h.scoring.lines {
            ctx.move(to: toView(l.a))
            ctx.addLine(to: toView(l.b))
        }
        if grid > 0.3, let box = Rect2(PathMath.tessellate(h.points, closed: true)), CGFloat(grid) * scale > 2 {
            let c = box.center, r = hypot(box.width, box.height) / 2 + 1
            let a = h.scoring.gridAngle * .pi / 180, ux = cos(a), uy = sin(a)
            let n = Int((r / grid).rounded(.up))
            for k in -n...n {
                let off = Double(k) * grid
                ctx.move(to: toView(Vec2(c.x - uy * off - ux * r, c.y + ux * off - uy * r)))
                ctx.addLine(to: toView(Vec2(c.x - uy * off + ux * r, c.y + ux * off + uy * r)))
                ctx.move(to: toView(Vec2(c.x + ux * off + uy * r, c.y + uy * off - ux * r)))
                ctx.addLine(to: toView(Vec2(c.x + ux * off - uy * r, c.y + uy * off + ux * r)))
            }
        }
        ctx.strokePath()
        ctx.restoreGState()
    }

    private func drawHatch(_ ctx: CGContext, clip: CGPath, pts: [Vec2], spacing: Double, angle: Double, color: NSColor) {
        guard spacing > 0, CGFloat(spacing) * scale > 3, let box = Rect2(pts) else { return }
        ctx.saveGState()
        ctx.addPath(clip)
        ctx.clip(using: .evenOdd)
        let a = angle * .pi / 180
        let d = Vec2(cos(a), sin(a)), n = Vec2(-sin(a), cos(a))
        let c = box.center
        let r = hypot(box.width, box.height) / 2 + spacing
        ctx.setStrokeColor(planInk(color).cgColor)
        ctx.setLineWidth(0.7)
        var t = -r
        while t <= r {
            let o = Vec2(c.x + n.x * t, c.y + n.y * t)
            ctx.move(to: toView(Vec2(o.x - d.x * r, o.y - d.y * r)))
            ctx.addLine(to: toView(Vec2(o.x + d.x * r, o.y + d.y * r)))
            t += spacing
        }
        ctx.strokePath()
        ctx.restoreGState()
    }

    private func drawSelection(_ o: DesignObject, _ ctx: CGContext) {
        ctx.setStrokeColor(Palette.selection.cgColor)
        ctx.setLineWidth(2.5)
        switch o {
        case .plant(let p):
            let (r, _) = plantLook(p)
            let c = toView(Vec2(p.x, p.y))
            ctx.strokeEllipse(in: CGRect(x: c.x - r - 2, y: c.y - r - 2, width: 2 * r + 4, height: 2 * r + 4))
        case .item(let i):
            ctx.addPath(cgPath(itemQuad(i), closed: true)); ctx.strokePath()
        case .stairs(let s):
            for q in stairQuads(s) { ctx.addPath(cgPath(q, closed: true)) }
            ctx.strokePath()
        case .kitchen(let k):
            for q in kitchenQuads(k) { ctx.addPath(cgPath(q, closed: true)) }
            ctx.strokePath()
        case .label(let l):
            let c = toView(Vec2(l.x, l.y))
            ctx.stroke(CGRect(x: c.x - 30, y: c.y - 10, width: 60, height: 20))
        case .terrainPoint(let t):
            let c = toView(Vec2(t.x, t.y))
            ctx.strokeEllipse(in: CGRect(x: c.x - 6, y: c.y - 6, width: 12, height: 12))
        case .other("measure", _):
            if let m = Measurements.ends(o) {
                for q in [Vec2(m.a.x, m.a.y), Vec2(m.b.x, m.b.y)] {
                    let c = toView(q)
                    ctx.strokeEllipse(in: CGRect(x: c.x - 5, y: c.y - 5, width: 10, height: 10))
                }
            }
        case .other("guide", _):
            if let l = Guides.line(o) {
                for q in [l.a, l.b] {
                    let c = toView(q)
                    ctx.strokeEllipse(in: CGRect(x: c.x - 5, y: c.y - 5, width: 10, height: 10))
                }
            }
        case .other(_, let raw):
            for q in Markup.points(raw) {
                let c = toView(q)
                ctx.strokeEllipse(in: CGRect(x: c.x - 5, y: c.y - 5, width: 10, height: 10))
            }
        default:
            guard let pts = o.points else { return }
            let poly = PathMath.tessellate(pts, closed: o.isClosed)
            ctx.addPath(cgPath(poly, closed: o.isClosed))
            ctx.strokePath()
            ctx.setFillColor(NSColor.white.cgColor)
            for p in pts {
                let v = toView(p.vec)
                let r = CGRect(x: v.x - 3.5, y: v.y - 3.5, width: 7, height: 7)
                ctx.fill(r)
                ctx.stroke(r)
            }
            // Round handles in the middle of each edge: drag to curve it.
            guard tool == .select, !printMode else { break }
            ctx.setLineWidth(1.5)
            for e in 0..<PathEdit.edgeCount(o) {
                guard let m = PathEdit.edgeMidpoint(o, edge: e) else { continue }
                let v = toView(m)
                let r = CGRect(x: v.x - 3, y: v.y - 3, width: 6, height: 6)
                ctx.fillEllipse(in: r)
                ctx.strokeEllipse(in: r)
            }
        }
    }

    private func drawToolPreview(_ ctx: CGContext) {
        drawSnapMarker(ctx)
        if let m = measured { drawMeasurement(ctx, m.a, m.b) }
        if case .rect(let a, let b) = drag, tool == .measure { drawMeasurement(ctx, a, b); return }
        ctx.setStrokeColor(Palette.selection.cgColor)
        ctx.setLineWidth(2)
        ctx.setLineDash(phase: 0, lengths: [6, 4])
        if case .rect(let a, let b) = drag, tool.isTwoPoint, tool != .markup(.cloud), tool != .markup(.rect) {
            if tool == .markup(.circle) {
                let c = toView(a), r = hypot(b.x - a.x, b.y - a.y) * Double(scale)
                ctx.strokeEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
            } else {
                ctx.addPath(cgPath([a, b], closed: false))
                ctx.strokePath()
            }
            drawDimension(ctx, hypot(b.x - a.x, b.y - a.y), at: toView(Vec2((a.x + b.x) / 2, (a.y + b.y) / 2)), below: true)
        } else if case .rect(let a, let b) = drag, drawsShapes, shapeMode == .circle {
            let c = toView(a), r = hypot(b.x - a.x, b.y - a.y) * Double(scale)
            ctx.strokeEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
            drawDimension(ctx, hypot(b.x - a.x, b.y - a.y), at: toView(Vec2((a.x + b.x) / 2, (a.y + b.y) / 2)), below: true)
        } else if case .freehand(let points) = drag, points.count > 1 {
            let fitTol = max(0.07, 5.5 / Double(scale))
            let seamTol = max(0.65, fitTol * 5.0)
            let closedLoop = PathMath.isClosedFreehandLoop(points, seamTol: seamTol)
            let ribbonPreview = tool.isRibbonShape && !closedLoop
            ctx.saveGState()
            if ribbonPreview {
                let width = model?.penWidth ?? (tool == .rectangle(.stream) ? 3 * FT : 4 * FT)
                ctx.setLineDash(phase: 0, lengths: [])
                ctx.setStrokeColor(Palette.selection.withAlphaComponent(0.22).cgColor)
                ctx.setLineWidth(max(4, CGFloat(width) * scale))
                ctx.setLineCap(.butt)
                ctx.setLineJoin(.round)
                ctx.addPath(cgPath(points, closed: false))
                ctx.strokePath()

                ctx.setStrokeColor(Palette.selection.cgColor)
                ctx.setLineWidth(2)
                ctx.setLineCap(.round)
                ctx.setLineDash(phase: 0, lengths: [6, 4])
                ctx.addPath(cgPath(points, closed: false))
                ctx.strokePath()
            } else {
                if drawsShapes && points.count >= 3 {
                    ctx.setFillColor(Palette.selection.withAlphaComponent(0.12).cgColor)
                    ctx.addPath(cgPath(points, closed: true))
                    ctx.fillPath()
                }
                ctx.setLineDash(phase: 0, lengths: [])
                ctx.setStrokeColor(Palette.selection.cgColor)
                ctx.setLineWidth(2.5)
                ctx.setLineCap(.round)
                ctx.setLineJoin(.round)
                ctx.addPath(cgPath(points, closed: false))
                ctx.strokePath()
                if drawsShapes && points.count >= 3 && !closedLoop, let first = points.first, let last = points.last {
                    ctx.setStrokeColor(Palette.selection.withAlphaComponent(0.45).cgColor)
                    ctx.setLineWidth(1.5)
                    ctx.setLineDash(phase: 0, lengths: [5, 5])
                    ctx.addPath(cgPath([last, first], closed: false))
                    ctx.strokePath()
                }
            }
            if let first = points.first {
                let v = toView(first)
                let snapClose = drawsShapes && closedLoop
                let r: CGFloat = snapClose ? 6.5 : 4
                ctx.setLineDash(phase: 0, lengths: [])
                ctx.setFillColor((snapClose ? NSColor.systemGreen : NSColor.white).cgColor)
                ctx.setStrokeColor((snapClose ? NSColor.white : Palette.selection).cgColor)
                ctx.setLineWidth(2)
                ctx.fillEllipse(in: CGRect(x: v.x - r, y: v.y - r, width: 2 * r, height: 2 * r))
                ctx.strokeEllipse(in: CGRect(x: v.x - r, y: v.y - r, width: 2 * r, height: 2 * r))
            }
            ctx.restoreGState()
            let total = PathMath.strokeLength(points, closed: false)
            if total >= 0.15, let last = points.last {
                drawDimension(ctx, total, at: toView(last), below: false)
            }
        } else if case .rect(let a, let b) = drag {
            let pts = [a, Vec2(b.x, a.y), b, Vec2(a.x, b.y)]
            ctx.addPath(cgPath(pts, closed: true))
            ctx.strokePath()
            drawDimension(ctx, abs(b.x - a.x), at: toView(Vec2((a.x + b.x) / 2, min(a.y, b.y))), below: true)
            drawDimension(ctx, abs(b.y - a.y), at: toView(Vec2(max(a.x, b.x), (a.y + b.y) / 2)), below: false)
        }
        if tool.isBrush, let model {
            let r = CGFloat(model.brushRadius) * scale
            if strokePath.count > 1 {
                ctx.setLineDash(phase: 0, lengths: [])
                ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.25).cgColor)
                ctx.setLineWidth(2 * r)
                ctx.setLineCap(.round)
                ctx.setLineJoin(.round)
                ctx.addPath(cgPath(strokePath, closed: false))
                ctx.strokePath()
                ctx.setLineDash(phase: 0, lengths: [6, 4])
                ctx.setLineWidth(2)
            }
            if let c = hover ?? strokePath.last {
                let v = toView(c)
                ctx.setStrokeColor((showsWorkspaceGuides ? Self.draftingInk : NSColor.white).cgColor)
                ctx.strokeEllipse(in: CGRect(x: v.x - r, y: v.y - r, width: 2 * r, height: 2 * r))
            }
            ctx.setStrokeColor(Palette.selection.cgColor)
        }
        if tool.isPolyline, !wallPoints.isEmpty {
            var pts = wallPoints
            if let hover { pts.append(hover) }
            ctx.addPath(cgPath(pts, closed: false))
            ctx.strokePath()
        }
        if drawsShapes, !wallPoints.isEmpty {
            // Free polygon in progress: the outline so far, closing back to the first point (smoothed in Curve mode).
            var pts = wallPoints
            if let hover { pts.append(hover) }
            if shapeMode == .curve, pts.count >= 3 { pts = PathMath.catmullRom(pts, closed: true) }
            ctx.addPath(cgPath(pts, closed: pts.count >= 3))
            ctx.strokePath()
            ctx.setLineDash(phase: 0, lengths: [])
            ctx.setFillColor(NSColor.white.cgColor)
            let f = toView(wallPoints[0])
            let r = CGRect(x: f.x - 5, y: f.y - 5, width: 10, height: 10)
            ctx.fillEllipse(in: r)
            ctx.strokeEllipse(in: r)
            if let hover, let last = wallPoints.last {
                drawDimension(ctx, hypot(hover.x - last.x, hover.y - last.y), at: toView(Vec2((hover.x + last.x) / 2, (hover.y + last.y) / 2)), below: true)
            }
        }
        ctx.setLineDash(phase: 0, lengths: [])
    }

    /// Where the next point will snap, marked as the web app marks it: a square on a corner, a triangle on a
    /// midpoint, a circle on a center, an × on an edge, the locked direction for an angle, and a plus otherwise.
    private func drawSnapMarker(_ ctx: CGContext) {
        let dragging: Bool = { if case .vertex = drag { return true }; if case .rect = drag { return true }; return false }()
        guard !printMode, let s = lastSnap, let kind = s.kind, tool != .select || dragging, !tool.isBrush else { return }
        let c = toView(s.p), x = c.x, y = c.y
        ctx.saveGState()
        ctx.setStrokeColor(NSColor(red: 247 / 255, green: 103 / 255, blue: 7 / 255, alpha: 1).cgColor)
        ctx.setLineWidth(2)
        ctx.setLineDash(phase: 0, lengths: [])
        switch kind {
        case .endpoint:
            ctx.stroke(CGRect(x: x - 6, y: y - 6, width: 12, height: 12))
        case .midpoint:
            // Plan y runs up the screen here, so the triangle's point is at +y.
            ctx.move(to: CGPoint(x: x, y: y + 7))
            ctx.addLine(to: CGPoint(x: x + 7, y: y - 5))
            ctx.addLine(to: CGPoint(x: x - 7, y: y - 5))
            ctx.closePath()
            ctx.strokePath()
        case .center:
            ctx.strokeEllipse(in: CGRect(x: x - 7, y: y - 7, width: 14, height: 14))
        case .edge:
            ctx.move(to: CGPoint(x: x - 6, y: y - 6)); ctx.addLine(to: CGPoint(x: x + 6, y: y + 6))
            ctx.move(to: CGPoint(x: x + 6, y: y - 6)); ctx.addLine(to: CGPoint(x: x - 6, y: y + 6))
            ctx.strokePath()
        case .angle:
            guard let ref = s.ref else { break }
            let r = toView(ref)
            ctx.setLineDash(phase: 0, lengths: [4, 4])
            ctx.move(to: r)
            ctx.addLine(to: CGPoint(x: r.x + (x - r.x) * 50, y: r.y + (y - r.y) * 50))
            ctx.strokePath()
        case .grid, .guide:
            ctx.move(to: CGPoint(x: x - 5, y: y)); ctx.addLine(to: CGPoint(x: x + 5, y: y))
            ctx.move(to: CGPoint(x: x, y: y - 5)); ctx.addLine(to: CGPoint(x: x, y: y + 5))
            ctx.strokePath()
        }
        ctx.restoreGState()
    }

    /// The tape measure, as the web app shows it: an orange line and "length   Δh change in ground height".
    private func drawMeasurement(_ ctx: CGContext, _ a: Vec2, _ b: Vec2) {
        let orange = NSColor(red: 232 / 255, green: 89 / 255, blue: 12 / 255, alpha: 1)
        ctx.saveGState()
        ctx.setLineDash(phase: 0, lengths: [])
        ctx.setStrokeColor(orange.cgColor)
        ctx.setLineWidth(2)
        ctx.move(to: toView(a))
        ctx.addLine(to: toView(b))
        ctx.strokePath()
        let terrain = SiteModel(project).terrain
        let dz = terrain.heightAt(b.x, b.y) - terrain.heightAt(a.x, a.y)
        let text = "\(LengthFormat.format(hypot(b.x - a.x, b.y - a.y), units: project.units))   Δh \(LengthFormat.format(dz, units: project.units))"
        let s = NSAttributedString(string: text, attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold), .foregroundColor: NSColor.white])
        let size = s.size(), mid = toView(Vec2((a.x + b.x) / 2, (a.y + b.y) / 2))
        let origin = CGPoint(x: mid.x - size.width / 2, y: mid.y + 8)
        ctx.setFillColor(orange.cgColor)
        ctx.addPath(CGPath(roundedRect: CGRect(origin: origin, size: size).insetBy(dx: -6, dy: -3), cornerWidth: 8, cornerHeight: 8, transform: nil))
        ctx.fillPath()
        s.draw(at: origin)
        ctx.restoreGState()
    }

    private func drawDimension(_ ctx: CGContext, _ meters: Double, at p: CGPoint, below: Bool) {
        let s = NSAttributedString(string: LengthFormat.format(meters, units: project.units),
                                   attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium), .foregroundColor: NSColor.white])
        let size = s.size()
        let origin = below ? CGPoint(x: p.x - size.width / 2, y: p.y - size.height - 6) : CGPoint(x: p.x + 6, y: p.y - size.height / 2)
        let bg = CGRect(origin: origin, size: size).insetBy(dx: -4, dy: -2)
        ctx.setFillColor(NSColor.black.withAlphaComponent(0.65).cgColor)
        ctx.addPath(CGPath(roundedRect: bg, cornerWidth: 4, cornerHeight: 4, transform: nil))
        ctx.fillPath()
        s.draw(at: origin)
    }

    // MARK: - Shapes for point objects

    func plantLook(_ p: PlantObj) -> (CGFloat, NSColor) {
        let def = Catalog.shared.plant(p.species)
        let spread = (def?.spread ?? 1.5) * project.plantScale(p) * (p.crownScale ?? 1)
        return (max(3, CGFloat(spread / 2) * scale), NSColor(hex: p.tint ?? def?.foliage ?? "#4c7535"))
    }

    private func itemQuad(_ i: ItemObj) -> [Vec2] {
        let size = Catalog.shared.item(i.item)?.size ?? [0.6, 0.6, 0.6]
        let hw = size[0] * i.scale / 2, hd = size[1] * i.scale / 2
        let c = cos(i.rotation), s = sin(i.rotation)
        return [(-hw, -hd), (hw, -hd), (hw, hd), (-hw, hd)].map { Vec2(i.x + $0.0 * c - $0.1 * s, i.y + $0.0 * s + $0.1 * c) }
    }

    private func stairQuads(_ st: StairsObj) -> [[Vec2]] {
        let d = Vec2(cos(st.rotation), sin(st.rotation)), n = Vec2(-d.y, d.x)
        let hw = st.width / 2
        return (0..<max(1, st.steps)).map { i in
            let a = Double(i) * st.tread, b = a + st.tread
            return [Vec2(st.x + d.x * a + n.x * hw, st.y + d.y * a + n.y * hw), Vec2(st.x + d.x * b + n.x * hw, st.y + d.y * b + n.y * hw),
                    Vec2(st.x + d.x * b - n.x * hw, st.y + d.y * b - n.y * hw), Vec2(st.x + d.x * a - n.x * hw, st.y + d.y * a - n.y * hw)]
        }
    }

    private func kitchenQuads(_ k: KitchenObj) -> [[Vec2]] {
        let line = PathMath.tessellate(k.points, closed: false)
        guard line.count > 1 else { return [] }
        let sign: Double = k.side == "left" ? 1 : -1
        return (0..<(line.count - 1)).map { i in
            let a = line[i], b = line[i + 1]
            let l = max(1e-9, hypot(b.x - a.x, b.y - a.y))
            let n = Vec2(-(b.y - a.y) / l * sign * k.depth, (b.x - a.x) / l * sign * k.depth)
            return [a, b, Vec2(b.x + n.x, b.y + n.y), Vec2(a.x + n.x, a.y + n.y)]
        }
    }

    /// Approximate inward offset by scaling toward the centroid (true offsets come with Clipper in phase 2).
    private func inset(_ pts: [Vec2], by d: Double) -> [Vec2] {
        guard let box = Rect2(pts), box.width > 2 * d, box.height > 2 * d else { return pts }
        let c = Polygon.centroid(pts)
        let sx = 1 - 2 * d / box.width, sy = 1 - 2 * d / box.height
        return pts.map { Vec2(c.x + ($0.x - c.x) * sx, c.y + ($0.y - c.y) * sy) }
    }

    private func drawHoverOutline(_ o: DesignObject, _ ctx: CGContext) {
        ctx.saveGState()
        ctx.setStrokeColor(NSColor(srgbRed: 0.24, green: 0.62, blue: 0.44, alpha: 0.82).cgColor)
        ctx.setLineWidth(2.0)
        ctx.setLineDash(phase: 0, lengths: [5, 3])
        switch o {
        case .plant(let p):
            let (r, _) = plantLook(p)
            let c = toView(Vec2(p.x, p.y))
            ctx.strokeEllipse(in: CGRect(x: c.x - r - 2, y: c.y - r - 2, width: 2 * r + 4, height: 2 * r + 4))
        case .item(let i):
            ctx.addPath(cgPath(itemQuad(i), closed: true)); ctx.strokePath()
        case .stairs(let s):
            for q in stairQuads(s) { ctx.addPath(cgPath(q, closed: true)) }
            ctx.strokePath()
        case .kitchen(let k):
            for q in kitchenQuads(k) { ctx.addPath(cgPath(q, closed: true)) }
            ctx.strokePath()
        case .terrainPoint(let t):
            let c = toView(Vec2(t.x, t.y))
            ctx.strokeEllipse(in: CGRect(x: c.x - 7, y: c.y - 7, width: 14, height: 14))
        default:
            if let pts = o.points {
                ctx.addPath(cgPath(PathMath.tessellate(pts, closed: o.isClosed), closed: o.isClosed))
                ctx.strokePath()
            }
        }
        ctx.restoreGState()
    }

    // MARK: - Hit testing

    private func hitMatches(_ o: DesignObject, at p: Vec2, tol: Double) -> Bool {
        switch o {
        case .plant(let pl):
            let (r, _) = plantLook(pl)
            return hypot(p.x - pl.x, p.y - pl.y) <= Double(r / scale) + tol
        case .item(let i):
            return Polygon.contains(itemQuad(i), p)
        case .stairs(let s):
            return stairQuads(s).contains(where: { Polygon.contains($0, p) })
        case .kitchen(let k):
            return kitchenQuads(k).contains(where: { Polygon.contains($0, p) })
        case .label(let l):
            return abs(p.x - l.x) < max(1, l.size * Double(l.text.count) * 0.3) && abs(p.y - l.y) < l.size
        case .terrainPoint(let t):
            return hypot(p.x - t.x, p.y - t.y) < tol * 2
        case .wall(let w):
            let pts = PathMath.tessellate(w.points, closed: w.closed)
            return Polygon.distanceToPolyline(p, pts, closed: w.closed) <= w.thickness / 2 + tol
        case .propertyLine, .terrainLine:
            if let pts = o.points {
                return Polygon.distanceToPolyline(p, PathMath.tessellate(pts, closed: o.isClosed), closed: o.isClosed) <= tol
            }
            return false
        case .hardscape(let h) where h.road != nil:
            if let road = h.road {
                return road.outline(extra: road.sidewalk).contains(where: { shape in
                    Polygon.contains(shape.outer, p) && !shape.holes.contains(where: { Polygon.contains($0, p) })
                })
            }
            return false
        case .other("measure", _):
            guard let m = Measurements.ends(o) else { return false }
            return Polygon.distanceToPolyline(p, [Vec2(m.a.x, m.a.y), Vec2(m.b.x, m.b.y)], closed: false) <= tol
        case .other("guide", _):
            guard let l = Guides.line(o) else { return false }
            return Polygon.distanceToPolyline(p, [l.a, l.b], closed: false) <= tol
        case .other(let type, let raw):
            guard ["markup", "section", "stringLights"].contains(type) else { return false }
            let pts = Markup.points(raw)
            guard !pts.isEmpty else { return false }
            let kind = raw["kind"]?.stringValue
            if MarkupKind(rawValue: kind ?? "")?.isPoint == true {
                return hypot(p.x - pts[0].x, p.y - pts[0].y) < max(tol * 3, (raw["fontSize"]?.doubleValue ?? 0.3) * 2)
            } else if (kind == "rect" || kind == "cloud"), pts.count >= 2, let r = Rect2(pts) {
                let ring = [Vec2(r.minX, r.minY), Vec2(r.maxX, r.minY), Vec2(r.maxX, r.maxY), Vec2(r.minX, r.maxY)]
                return Polygon.distanceToPolyline(p, ring, closed: true) <= tol * 1.5
            } else if kind == "circle", pts.count >= 2 {
                return abs(hypot(p.x - pts[0].x, p.y - pts[0].y) - hypot(pts[1].x - pts[0].x, pts[1].y - pts[0].y)) <= tol * 1.5
            } else {
                return Polygon.distanceToPolyline(p, pts, closed: false) <= tol * 1.5
            }
        default:
            if let pts = o.points {
                return Polygon.contains(PathMath.tessellate(pts, closed: true), p)
            }
            return false
        }
    }

    private func approxArea(_ o: DesignObject) -> Double {
        guard let pts = o.points, pts.count >= 3 else { return 0 }
        return abs(Polygon.signedArea(PathMath.tessellate(pts, closed: true)))
    }

    /// Returns all visible objects under `p` ordered top-to-bottom (smaller polygons win ties).
    private func hitTestAll(_ p: Vec2) -> [String] {
        let tol = Double(6 / scale)
        let ordered = project.objects.enumerated().sorted { a, b in
            let da = drawOrder(a.element), db = drawOrder(b.element)
            if da != db { return da > db }
            let aa = approxArea(a.element), ab = approxArea(b.element)
            if abs(aa - ab) > 0.25 { return aa < ab }
            return a.offset > b.offset
        }
        return ordered.compactMap { _, o in
            guard project.isVisible(o), isLayerVisible(o), hitMatches(o, at: p, tol: tol) else { return nil }
            return o.id
        }
    }

    private func hitTest(_ p: Vec2) -> String? {
        hitTestAll(p).first
    }

    // MARK: - Mouse and keyboard

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        if measured != nil { measured = nil; needsDisplay = true }
        let vp = convert(event.locationInWindow, from: nil)
        let p = toPlan(vp)
        switch tool {
        case .arc(let id, let edge):
            if let obj = project.object(id: id), !project.isLocked(obj), let points = obj.points, points.indices.contains(edge),
               let bulge = PathMath.arcBulge(from: points[edge].vec, through: p, to: points[(edge + 1) % points.count].vec) {
                edit?("Create Three-Point Arc") { pr in if let i = pr.index(of: id) { pr.objects[i] = PathEdit.setBulge(pr.objects[i], edge: edge, bulge) } }
            } else { NSSound.beep() }
            model?.tool = .select
        case .road:
            if shapeMode == .freehand {
                drag = .freehand(points: [snap(p)])
            } else if event.clickCount >= 2 {
                finishRoad()
            } else {
                wallPoints.append(snap(p))
            }
        case .stringLights:
            if shapeMode == .freehand {
                drag = .freehand(points: [snap(p)])
            } else if event.clickCount >= 2 {
                finishStringLights()
            } else {
                wallPoints.append(snap(p))
            }
        case .select:
            if let handled = pathHandleDown(event, vp: vp, p: p), handled { break }
            let hits = hitTestAll(p)
            // Cycling through overlapping objects belongs to Settings → Features → Precision drawing aids.
            let precision = StudioFeatureFlags.stored().isOn(.precision)
            model?.overlapStack = precision && hits.count > 1 ? hits : []
            if !hits.isEmpty {
                let chosen: String
                if precision, event.modifierFlags.contains(.option), hits.count > 1,
                   let cur = model?.selection, let idx = hits.firstIndex(of: cur) {
                    let next = (idx + 1) % hits.count
                    chosen = hits[next]
                    model?.flashStatus("Layer \(next + 1) of \(hits.count)")
                } else if let cur = model?.selection, hits.contains(cur) {
                    // Keep the already-selected layer so users can drag an underlying object directly.
                    chosen = cur
                } else {
                    chosen = hits[0]
                }
                if PlanZoom.dragPans, chosen != model?.selection, !event.modifierFlags.contains(.option) {
                    // Like Studio: dragging an object that isn't selected pans; a plain click selects it (mouseUp).
                    pendingSelect = (chosen, vp)
                    drag = .pan(last: vp)
                    break
                }
                model?.selection = chosen
                let locked: Bool = {
                    if let object = project.object(id: chosen) { return project.isLocked(object) }
                    return false
                }()
                drag = locked ? .none : .move(id: chosen, start: p, current: p)
            } else {
                model?.selection = nil
                model?.overlapStack = []
                drag = .pan(last: vp)
            }
        case .rectangle, .carve:
            let s = snap(p)
            switch shapeMode {
            case .circle:
                drag = .rect(start: s, current: s)
            case .freehand:
                drag = .freehand(points: [p])
            case .rectangle, .curve:
                if wallPoints.isEmpty {
                    if shapeMode == .rectangle { drag = .rect(start: s, current: s) } else { wallPoints = [s]; hover = s }
                } else if event.clickCount >= 2 {
                    finishClickedShape()
                } else if wallPoints.count >= 3, hypot(toView(wallPoints[0]).x - vp.x, toView(wallPoints[0]).y - vp.y) < 9 {
                    finishClickedShape()
                } else {
                    wallPoints.append(s)
                }
            }
        case .wall(let kind):
            let s = snap(p)
            if shapeMode == .freehand {
                drag = .freehand(points: [s])
            } else if event.clickCount >= 2 {
                finishWall(kind)
            } else {
                wallPoints.append(s)
            }
        case .sculpt:
            let field = SiteModel(project).terrain
            strokeField = field
            flattenTarget = field.baseAt(p.x, p.y)
            strokePath = [p]
        case .paint:
            strokePath = [p]
        case .terrainPoint:
            let ground = SiteModel(project).terrain.heightAt(p.x, p.y)
            let obj = DesignObject.terrainPoint(Factory.terrainPoint(x: p.x, y: p.y, elevation: ground + 1 * FT))
            edit?("Add Elevation Point") { $0.objects.append(obj) }
            model?.selection = obj.id
        case .terrainLine:
            let s = snap(p)
            if shapeMode == .freehand {
                drag = .freehand(points: [s])
            } else if event.clickCount >= 2 {
                finishTerrainLine()
            } else {
                wallPoints.append(s)
            }
        case .calibrate:
            wallPoints.append(p)
            if wallPoints.count == 2 {
                let a = wallPoints[0], b = wallPoints[1]
                wallPoints = []
                model?.tool = .select
                let measured = hypot(b.x - a.x, b.y - a.y)
                if measured > 0.05, let real = Calibration.ask(measured: measured, units: project.units) {
                    edit?("Calibrate Background") { $0.background?.rescale(by: real / measured, about: a) }
                }
            }
        case .markup(let k) where k.isPolyline:
            let s = snap(p)
            if event.clickCount >= 2 { finishMarkupLine(k) } else { wallPoints.append(s) }
        case .markup(let k) where k.isPoint:
            let layer = k == .sprinkler || k == .irrigationValve ? "irr" : k == .text ? "text" : "notes"
            let obj = Markup.make(k, layer: layer, points: [p], text: k == .text ? "NOTE" : nil, fontSize: 0.3)
            edit?("Add \(k.label)") { $0.objects.append(obj) }
            model?.selection = obj.id
            model?.tool = .select
        case .markup, .section, .guide, .measure, .score, .stairs, .measure3D:
            let s = snap(p)
            drag = .rect(start: s, current: s)
        case .gate:
            if let (id, wall) = PathPlacement.gate(at: p, in: project.objects.filter { project.isVisible($0) && !project.isLocked($0) }, tol: Double(8 / scale)) {
                edit?("Add Gate") { if let i = $0.index(of: id) { $0.objects[i] = wall } }
                model?.selection = id
            } else {
                model?.flashStatus("Click on a wall or fence to add a gate.")
            }
        case .deckStair:
            if let (id, deck) = PathPlacement.deckStair(at: p, in: project.objects.filter { project.isVisible($0) && !project.isLocked($0) }, tol: Double(8 / scale)) {
                edit?("Add Deck Stairs") { if let i = $0.index(of: id) { $0.objects[i] = deck } }
                model?.selection = id
            } else {
                model?.flashStatus("Click on a deck edge to add stairs.")
            }
        case .plant(let id):
            let obj = DesignObject.plant(Factory.plant(id, x: p.x, y: p.y))
            edit?("Add Plant") { $0.objects.append(obj) }
            model?.selection = obj.id
        case .item(let id):
            var item = Factory.item(id, x: p.x, y: p.y)
            if let asset = project.importedModels?[id] {
                item.name = asset.name
                item.modelAsset = id
                item.modelSize = asset.size
            }
            let obj = DesignObject.item(item)
            edit?("Add Object") { $0.objects.append(obj) }
            model?.selection = obj.id
        }
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        let vp = convert(event.locationInWindow, from: nil)
        if tool.isBrush, !strokePath.isEmpty {
            strokePath.append(toPlan(vp))
            hover = strokePath.last
            needsDisplay = true
            return
        }
        switch drag {
        case .pan(let last):
            if let pending = pendingSelect {
                guard hypot(vp.x - pending.start.x, vp.y - pending.start.y) > 4 else { return }
                pendingSelect = nil
            }
            center = Vec2(center.x - Double((vp.x - last.x) / scale), center.y - Double((vp.y - last.y) / scale))
            drag = .pan(last: vp)
        case .move(let id, let start, _):
            let p = toPlan(vp)
            let d = snapToGrid(Vec2(p.x - start.x, p.y - start.y))
            drag = .move(id: id, start: start, current: Vec2(start.x + d.x, start.y + d.y))
        case .rect(let start, _):
            drag = .rect(start: start, current: snap(toPlan(vp), from: tool.isTwoPoint ? start : .some(nil)))
        case .vertex(let id, let index, _):
            // As the web app: the shape's own points don't count, and the angle locks from the previous corner.
            let pts = project.object(id: id)?.points ?? []
            let previous = pts.isEmpty ? nil : pts[(index - 1 + pts.count) % pts.count].vec
            drag = .vertex(id: id, index: index, current: snap(toPlan(vp), from: .some(previous), excluding: id))
        case .bulge(let id, let edge, _):
            drag = .bulge(id: id, edge: edge, current: toPlan(vp))
        case .freehand(var points):
            let q = toPlan(vp)
            if let last = points.last, hypot(q.x - last.x, q.y - last.y) * Double(scale) >= 2 { points.append(q) }
            drag = .freehand(points: points)
        case .none:
            break
        }
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        if tool.isBrush, !strokePath.isEmpty, let model {
            let r = model.brushRadius, k = model.brushStrength
            let dabs = TerrainEdit.dabs(strokePath, radius: r)
            switch tool {
            case .sculpt(let mode):
                if let field = strokeField {
                    let target = flattenTarget
                    edit?("\(mode.label) Terrain") { TerrainEdit.sculpt(&$0, mode: mode.rawValue, points: dabs, radius: r, strength: k, field: field, flattenTarget: target) }
                }
            case .paint:
                let mat = model.paintMaterial
                edit?(mat == "__erase__" ? "Erase Paint" : "Paint Ground") { TerrainEdit.paint(&$0, material: mat, points: dabs, radius: r, strength: k) }
            default: break
            }
            strokePath = []
            strokeField = nil
            needsDisplay = true
            return
        }
        if let pending = pendingSelect {
            pendingSelect = nil
            model?.selection = pending.id
        }
        switch drag {
        case .move(let id, let start, let current):
            let dx = current.x - start.x, dy = current.y - start.y
            if abs(dx) > 1e-6 || abs(dy) > 1e-6 {
                edit?("Move") { p in
                    if let i = p.index(of: id) { p.objects[i] = p.objects[i].translated(dx: dx, dy: dy) }
                }
            }
        case .rect(let a, let b) where tool.isTwoPoint:
            finishTwoPoint(a, b)
        case .vertex(let id, let index, let current):
            edit?("Move Point") { p in
                if let i = p.index(of: id) { p.objects[i] = PathEdit.movePoint(p.objects[i], index: index, to: current) }
            }
        case .bulge(let id, let edge, _):
            if let o = project.object(id: id) {
                let updated = pathPreview(o)
                let before = o.points?[edge].b ?? 0, after = updated.points?[edge].b ?? 0
                guard abs(before - after) > 1e-3 else { break }
                edit?(after == 0 ? "Straighten Edge" : "Curve Edge") { p in
                    if let i = p.index(of: id) { p.objects[i] = updated }
                }
            }
        case .rect(let a, let b) where tool == .stairs:
            let st = PathPlacement.stairs(from: a, to: b)
            edit?("Add Stairs") { $0.objects.append(st) }
            model?.selection = st.id
            model?.tool = .select
        case .rect(let a, let b) where drawsShapes && shapeMode == .circle:
            let r = hypot(b.x - a.x, b.y - a.y)
            if r > 0.1 { finishShape(PathMath.circle(cx: a.x, cy: a.y, r: r)) }
        case .rect(let a, let b) where abs(b.x - a.x) <= 0.2 && abs(b.y - a.y) <= 0.2:
            // A click without a drag starts a free polygon.
            if drawsShapes { wallPoints = [a]; hover = a }
        case .rect(let a, let b):
            if drawsShapes, abs(b.x - a.x) > 0.2, abs(b.y - a.y) > 0.2 {
                finishShape(Factory.rect(cx: (a.x + b.x) / 2, cy: (a.y + b.y) / 2, width: abs(b.x - a.x), depth: abs(b.y - a.y)))
            }
        case .freehand(let points):
            let fitTol = max(0.07, 5.5 / Double(scale))
            let seamTol = max(0.65, fitTol * 5.0)
            switch tool {
            case .rectangle(let kind) where tool.isRibbonShape:
                if PathMath.isClosedFreehandLoop(points, seamTol: seamTol) {
                    let loop = PathMath.fitFreehand(points, closed: true, tol: fitTol, seamTol: seamTol)
                    if loop.count >= 3 { finishShape(loop) }
                } else {
                    let center = PathMath.fitFreehand(points, closed: false, tol: fitTol)
                    let width = model?.penWidth ?? (kind == .stream ? 3 * FT : 4 * FT)
                    let poly = PathMath.ribbon(along: center, width: width, fitTol: min(0.05, fitTol * 0.45))
                    if poly.count >= 3 { finishShape(poly) }
                }
            case .rectangle, .carve:
                let pts = PathMath.fitFreehand(points, closed: true, tol: fitTol, seamTol: seamTol)
                if pts.count >= 3 { finishShape(pts) }
            case .wall(let kind):
                let pts = PathMath.fitFreehand(points, closed: false, tol: fitTol)
                if pts.count >= 2 {
                    let obj = DesignObject.wall(Factory.wall(pts, kind: kind))
                    edit?("Add \(kind.rawValue.capitalized)") { $0.objects.append(obj) }
                    model?.selection = obj.id
                    model?.tool = .select
                }
            case .road:
                let pts = PathMath.fitFreehand(points, closed: false, tol: fitTol)
                if pts.count >= 2, let road = Factory.road(RoadSpec(centerline: pts)) {
                    edit?("Add Road") { $0.objects.append(.hardscape(road)) }
                    model?.selection = road.id
                    model?.tool = .select
                }
            case .terrainLine:
                let pts = PathMath.fitFreehand(points, closed: false, tol: fitTol)
                if pts.count >= 2 {
                    let field = SiteModel(project).terrain
                    let avg = pts.reduce(0) { $0 + field.heightAt($1.x, $1.y) } / Double(pts.count)
                    let obj = DesignObject.terrainLine(Factory.terrainLine(pts, elevation: avg + 1 * FT))
                    edit?("Add Terrain Line") { $0.objects.append(obj) }
                    model?.selection = obj.id
                    model?.tool = .select
                }
            case .stringLights:
                let pts = PathMath.fitFreehand(points, closed: false, tol: fitTol)
                if pts.count >= 2 {
                    let obj = Factory.stringLights(pts)
                    edit?("Add String Lights") { $0.objects.append(obj) }
                    model?.selection = obj.id
                    model?.tool = .select
                }
            default:
                break
            }
        default:
            break
        }
        drag = .none
        needsDisplay = true
    }

    override func mouseMoved(with event: NSEvent) {
        let vp = convert(event.locationInWindow, from: nil)
        let p = toPlan(vp)
        if tool == .select {
            let hit = hitTest(p)
            if hoveredObjectId != hit {
                hoveredObjectId = hit
                model?.hoveredObjectId = hit
                needsDisplay = true
            }
            return
        }
        if hoveredObjectId != nil {
            hoveredObjectId = nil
            model?.hoveredObjectId = nil
        }
        if tool.isBrush {
            hover = p
            needsDisplay = true
            return
        }
        let drawingPolygon = drawsShapes && !wallPoints.isEmpty
        let s = snap(p)
        if tool.isPolyline || drawingPolygon { hover = s }
        needsDisplay = true
    }

    private func finishRoad() {
        let points = wallPoints.map { PathPoint(x: $0.x, y: $0.y) }
        wallPoints.removeAll()
        guard let road = Factory.road(RoadSpec(centerline: points)) else { return }
        edit?("Add Road") { $0.objects.append(.hardscape(road)) }
        model?.selection = road.id
        model?.tool = .select
    }

    private func finishStringLights() {
        let points = wallPoints
        wallPoints = []
        guard points.count > 1 else { return }
        let obj = Factory.stringLights(points.map { PathPoint(x: $0.x, y: $0.y) })
        edit?("Add String Lights") { $0.objects.append(obj) }
        model?.selection = obj.id
        model?.tool = .select
    }

    private func finishTerrainLine() {
        var pts = wallPoints
        if pts.count >= 2, pts[pts.count - 1] == pts[pts.count - 2] { pts.removeLast() }
        wallPoints = []
        guard pts.count >= 2 else { return }
        let field = SiteModel(project).terrain
        let avg = pts.reduce(0) { $0 + field.heightAt($1.x, $1.y) } / Double(pts.count)
        let obj = DesignObject.terrainLine(Factory.terrainLine(pts.map { PathPoint(x: $0.x, y: $0.y) }, elevation: avg + 1 * FT))
        edit?("Add Terrain Line") { $0.objects.append(obj) }
        model?.selection = obj.id
        model?.tool = .select
    }

    private func finishMarkupLine(_ kind: MarkupKind) {
        var pts = wallPoints
        if pts.count >= 2, pts[pts.count - 1] == pts[pts.count - 2] { pts.removeLast() }
        wallPoints = []
        guard pts.count >= 2 else { return }
        let layer = kind == .irrigationPipe ? "irr" : kind == .line ? (model?.markupLayer ?? "elec") : "notes"
        let obj = Markup.make(kind, layer: layer, points: pts)
        edit?("Add \(kind.label)") { $0.objects.append(obj) }
        model?.selection = obj.id
    }

    private func finishTwoPoint(_ a: Vec2, _ b: Vec2) {
        guard hypot(b.x - a.x, b.y - a.y) > 0.15 else { return }
        switch tool {
        case .measure:
            measured = (a, b)
            return
        case .measure3D:
            let site = SiteModel(project)
            let m = Measurements.make(SIMD3(a.x, a.y, site.surfaceAt(a.x, a.y)), SIMD3(b.x, b.y, site.surfaceAt(b.x, b.y)))
            edit?("Add Measurement") { $0.objects.append(m) }
            return
        case .guide:
            let g = Guides.make(a, b)
            edit?("Add Guide") { $0.objects.append(g) }
            return
        case .score:
            // The selected hardscape, else the one the line starts on, as in the web app.
            let target = [model?.selection, model?.toolTarget].compactMap { $0 }.first { project.object(id: $0)?.withScoreLine(a, b) != nil }
                ?? hitTestAll(a).first { id in project.object(id: id)?.withScoreLine(a, b) != nil }
            guard let id = target else {
                model?.flashStatus("Start the score line on a patio, walk or other hardscape.")
                return
            }
            edit?("Add Score Line") { p in
                if let i = p.index(of: id), let scored = p.objects[i].withScoreLine(a, b) { p.objects[i] = scored }
            }
            return
        default:
            break
        }
        let obj: DesignObject
        switch tool {
        case .section:
            let used = Set(project.sectionLines.map(\.label))
            let label = "ABCDEFGHJKLMNPQRSTUVWXYZ".map(String.init).first { !used.contains($0) } ?? "Z"
            obj = SectionLine(a: a, b: b, label: label).object
        case .markup(let k):
            let layer = k == .dimension ? "dim" : k == .callout ? "text" : "notes"
            obj = Markup.make(k, layer: layer, points: [a, b], text: k == .callout ? "NOTE" : nil, fontSize: k == .callout ? 0.3 : nil)
        default: return
        }
        edit?("Add \(tool == .section ? "Section Line" : obj.typeLabel)") { $0.objects.append(obj) }
        model?.selection = obj.id
    }

    private func finishWall(_ kind: WallKind) {
        var pts = wallPoints
        // A double-click adds the last point twice.
        if pts.count >= 2, pts[pts.count - 1] == pts[pts.count - 2] { pts.removeLast() }
        wallPoints = []
        guard pts.count >= 2 else { return }
        let obj = DesignObject.wall(Factory.wall(pts.map { PathPoint(x: $0.x, y: $0.y) }, kind: kind))
        edit?("Add \(kind.rawValue.capitalized)") { $0.objects.append(obj) }
        model?.selection = obj.id
        model?.tool = .select
    }

    // MARK: - Free polygons and point editing

    /// Finishes a shape drawn by clicking points: a polygon, or in Curve mode a smooth curve through them.
    private func finishClickedShape() {
        var pts: [Vec2] = []
        for q in wallPoints where pts.last.map({ hypot($0.x - q.x, $0.y - q.y) > 0.01 }) ?? true { pts.append(q) }
        if pts.count > 3, let f = pts.first, let l = pts.last, hypot(f.x - l.x, f.y - l.y) < 0.01 { pts.removeLast() }
        wallPoints = []
        hover = nil
        if shapeMode == .curve, pts.count >= 3 { pts = PathMath.curve(through: pts) }
        finishShape(pts.map { PathPoint(x: $0.x, y: $0.y) })
    }

    /// The object for a finished outline (a shape tool), or a hole in the selected shape (Cut Hole).
    private func finishShape(_ outline: [PathPoint]) {
        guard outline.count >= 3, abs(PathOps.signedArea(outline)) > 0.05 else { return }
        // Same winding as the rectangle tool, which the roof and offset code expect.
        let reference = PathOps.signedArea(Factory.rect(cx: 0, cy: 0, width: 2, depth: 1)) > 0
        var pts = outline
        if (PathOps.signedArea(pts) > 0) != reference { pts = PathMath.reversed(pts) }
        switch tool {
        case .rectangle(let kind):
            let obj = kind.make(pts)
            edit?("Add \(kind.label)") { $0.objects.append(obj) }
            model?.selection = obj.id
            model?.tool = .select
        case .carve:
            // Holes wind clockwise, as the web app stores them.
            let hole = PathOps.signedArea(pts) > 0 ? PathMath.reversed(pts) : pts
            let chosen = [model?.selection, model?.toolTarget].compactMap { $0 }.first { project.object(id: $0)?.withHole(hole) != nil }
            guard let id = chosen else {
                model?.flashStatus("Select a patio, deck, planter or custom shape before cutting a hole.")
                return
            }
            edit?("Cut Hole") { p in
                if let i = p.index(of: id), let cut = p.objects[i].withHole(hole) { p.objects[i] = cut }
            }
            model?.tool = .select
            model?.selection = id
        default:
            break
        }
    }

    /// The selected object as it looks mid-drag (a moved point or a curved edge).
    private func pathPreview(_ o: DesignObject) -> DesignObject {
        switch drag {
        case .vertex(let id, let index, let current) where id == o.id:
            return PathEdit.movePoint(o, index: index, to: current)
        case .bulge(let id, let edge, let current) where id == o.id:
            guard let pts = o.points, edge < PathEdit.edgeCount(o) else { return o }
            let a = pts[edge].vec, b = pts[(edge + 1) % pts.count].vec
            var bulge = PathEdit.bulge(from: a, to: b, through: current)
            // Close to the chord snaps straight.
            let chord = hypot(b.x - a.x, b.y - a.y)
            if abs(bulge) * chord / 2 * Double(scale) < 6 { bulge = 0 }
            return PathEdit.setBulge(o, edge: edge, bulge)
        default:
            return o
        }
    }

    private enum PathHandle {
        case vertex(Int)
        case edgeMiddle(Int)
        case edge(Int, Vec2)
    }

    /// The handle of the selected path under a view point: a corner, an edge's middle handle,
    /// or the edge itself.
    private func pathHandle(at vp: CGPoint) -> (DesignObject, PathHandle)? {
        guard let id = selection, let o = project.object(id: id), let pts = o.points else { return nil }
        if project.isLocked(o) || !project.isVisible(o) { return nil }
        if case .other = o { return nil }
        let reach: CGFloat = 7
        for (i, q) in pts.enumerated() {
            let v = toView(q.vec)
            if hypot(v.x - vp.x, v.y - vp.y) <= reach { return (o, .vertex(i)) }
        }
        for e in 0..<PathEdit.edgeCount(o) {
            guard let m = PathEdit.edgeMidpoint(o, edge: e) else { continue }
            let v = toView(m)
            if hypot(v.x - vp.x, v.y - vp.y) <= reach { return (o, .edgeMiddle(e)) }
        }
        let p = toPlan(vp)
        for e in 0..<PathEdit.edgeCount(o) {
            let seg = PathMath.tessellate([pts[e], PathPoint(x: pts[(e + 1) % pts.count].x, y: pts[(e + 1) % pts.count].y)], closed: false)
            if Polygon.distanceToPolyline(p, seg, closed: false) * Double(scale) <= 5 { return (o, .edge(e, p)) }
        }
        return nil
    }

    /// Mouse down on the selected path's handles. Returns true when it handled the click.
    private func pathHandleDown(_ event: NSEvent, vp: CGPoint, p: Vec2) -> Bool? {
        guard let (o, handle) = pathHandle(at: vp) else { return nil }
        switch handle {
        case .vertex(let i):
            if event.modifierFlags.contains(.option) {
                deletePoint(o, i)
            } else {
                drag = .vertex(id: o.id, index: i, current: o.points![i].vec)
            }
            return true
        case .edgeMiddle(let e):
            if event.clickCount >= 2 {
                edit?("Straighten Edge") { pr in if let k = pr.index(of: o.id) { pr.objects[k] = PathEdit.setBulge(pr.objects[k], edge: e, 0) } }
            } else {
                drag = .bulge(id: o.id, edge: e, current: PathEdit.edgeMidpoint(o, edge: e) ?? p)
            }
            return true
        case .edge(let e, let at):
            // A single click on the selected shape's edge grabs the shape (the edge may test
            // as just outside it), so a double-click there keeps the selection.
            guard event.clickCount >= 2 else {
                drag = .move(id: o.id, start: p, current: p)
                return true
            }
            edit?("Add Point") { pr in if let k = pr.index(of: o.id) { pr.objects[k] = PathEdit.insertPoint(pr.objects[k], onEdge: e, at: at) } }
            return true
        }
    }

    private func deletePoint(_ o: DesignObject, _ i: Int) {
        guard let updated = PathEdit.deletePoint(o, index: i) else { NSSound.beep(); return }
        edit?("Delete Point") { pr in if let k = pr.index(of: o.id) { pr.objects[k] = updated } }
    }

    private var menuTarget: (id: String, handle: PathHandle)?
    private var contextObjectId: String?

    override func menu(for event: NSEvent) -> NSMenu? {
        let vp = convert(event.locationInWindow, from: nil)
        let p = toPlan(vp)
        guard tool == .select else { return super.menu(for: event) }
        let menu = NSMenu()
        if let (o, handle) = pathHandle(at: vp) {
            menuTarget = (o.id, handle)
            switch handle {
            case .vertex:
                let item = menu.addItem(withTitle: "Delete Point", action: #selector(menuDeletePoint), keyEquivalent: "")
                item.target = self
                item.isEnabled = (o.points?.count ?? 0) > PathEdit.minimumPoints(o)
            case .edgeMiddle(let e), .edge(let e, _):
                menu.addItem(withTitle: "Add Point Here", action: #selector(menuAddPoint), keyEquivalent: "").target = self
                let straighten = menu.addItem(withTitle: "Straighten Edge", action: #selector(menuStraighten), keyEquivalent: "")
                straighten.target = self
                straighten.isEnabled = o.points?[e].b != nil
                menu.addItem(withTitle: "Arc through Point…", action: #selector(menuThreePointArc), keyEquivalent: "").target = self
                let tangent = menu.addItem(withTitle: "Tangent Arc from Previous Edge", action: #selector(menuTangentArc), keyEquivalent: "")
                tangent.target = self
                tangent.isEnabled = e > 0 || o.isClosed
            }
        }
        let hits = hitTestAll(p)
        if !hits.isEmpty {
            if !menu.items.isEmpty { menu.addItem(.separator()) }
            if hits.count > 1 {
                let header = menu.addItem(withTitle: "Select Overlapping (\(hits.count))", action: nil, keyEquivalent: "")
                header.isEnabled = false
                for id in hits {
                    guard let obj = project.object(id: id) else { continue }
                    let objName = obj.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    let label = objName.isEmpty ? obj.typeLabel : "\(objName) (\(obj.typeLabel))"
                    let mi = menu.addItem(withTitle: label, action: #selector(menuSelectObject(_:)), keyEquivalent: "")
                    mi.target = self
                    mi.representedObject = id
                    mi.state = id == selection ? .on : .off
                }
                menu.addItem(.separator())
            }
            let targetId = (selection != nil && hits.contains(selection!)) ? selection! : hits[0]
            contextObjectId = targetId
            if let obj = project.object(id: targetId) {
                let objName = obj.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let label = objName.isEmpty ? obj.typeLabel : objName
                let locked = project.isLocked(obj)
                menu.addItem(withTitle: "Bring “\(label)” to Front", action: #selector(menuBringToFront), keyEquivalent: "").target = self
                menu.addItem(withTitle: "Send “\(label)” to Back", action: #selector(menuSendToBack), keyEquivalent: "").target = self
                menu.addItem(.separator())
                menu.addItem(withTitle: locked ? "Unlock “\(label)”" : "Lock “\(label)”", action: #selector(menuToggleLock), keyEquivalent: "").target = self
                menu.addItem(withTitle: "Hide “\(label)”", action: #selector(menuHideObject), keyEquivalent: "").target = self
                let del = menu.addItem(withTitle: "Delete “\(label)”", action: #selector(menuDeleteObject), keyEquivalent: "")
                del.target = self
                del.isEnabled = !locked
            }
        }
        return menu.items.isEmpty ? super.menu(for: event) : menu
    }

    @objc private func menuSelectObject(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        model?.selection = id
        needsDisplay = true
    }

    @objc private func menuBringToFront() {
        guard let id = contextObjectId else { return }
        edit?("Bring to Front") { pr in
            guard let i = pr.index(of: id) else { return }
            let obj = pr.objects.remove(at: i)
            pr.objects.append(obj)
        }
    }

    @objc private func menuSendToBack() {
        guard let id = contextObjectId else { return }
        edit?("Send to Back") { pr in
            guard let i = pr.index(of: id) else { return }
            let obj = pr.objects.remove(at: i)
            pr.objects.insert(obj, at: 0)
        }
    }

    @objc private func menuToggleLock() {
        guard let id = contextObjectId else { return }
        edit?("Toggle Lock") { pr in
            guard let i = pr.index(of: id) else { return }
            let was = pr.objects[i].isLocked
            pr.objects[i] = pr.objects[i].settingLocked(!was)
        }
    }

    @objc private func menuHideObject() {
        guard let id = contextObjectId else { return }
        edit?("Hide Object") { pr in
            guard let i = pr.index(of: id) else { return }
            pr.objects[i] = pr.objects[i].settingHidden(true)
        }
        if model?.selection == id { model?.selection = nil }
    }

    @objc private func menuDeleteObject() {
        guard let id = contextObjectId, let obj = project.object(id: id), !project.isLocked(obj) else { return }
        edit?("Delete") { $0.objects.removeAll { $0.id == id } }
        if model?.selection == id { model?.selection = nil }
    }

    private var edgeMenuTarget: (String, Int)? {
        guard let target = menuTarget else { return nil }
        switch target.handle {
        case .edge(let edge, _), .edgeMiddle(let edge): return (target.id, edge)
        case .vertex: return nil
        }
    }

    @objc private func menuThreePointArc() {
        guard let (id, edge) = edgeMenuTarget else { return }
        model?.tool = .arc(id, edge)
    }

    @objc private func menuTangentArc() {
        guard let (id, edge) = edgeMenuTarget, let object = project.object(id: id), !project.isLocked(object),
              let modified = PathEdit.tangentFromPrevious(object, edge: edge) else { NSSound.beep(); return }
        edit?("Create Tangent Arc") { pr in if let i = pr.index(of: id) { pr.objects[i] = modified } }
    }

    @objc private func menuDeletePoint() {
        guard let t = menuTarget, case .vertex(let i) = t.handle, let o = project.object(id: t.id) else { return }
        deletePoint(o, i)
    }

    @objc private func menuAddPoint() {
        guard let t = menuTarget, let o = project.object(id: t.id) else { return }
        switch t.handle {
        case .edge(let e, let at):
            edit?("Add Point") { pr in if let k = pr.index(of: o.id) { pr.objects[k] = PathEdit.insertPoint(pr.objects[k], onEdge: e, at: at) } }
        case .edgeMiddle(let e):
            guard let m = PathEdit.edgeMidpoint(o, edge: e) else { return }
            edit?("Add Point") { pr in if let k = pr.index(of: o.id) { pr.objects[k] = PathEdit.insertPoint(pr.objects[k], onEdge: e, at: m) } }
        case .vertex: break
        }
    }

    @objc private func menuStraighten() {
        guard let t = menuTarget, let o = project.object(id: t.id) else { return }
        let e: Int
        switch t.handle {
        case .edge(let x, _), .edgeMiddle(let x): e = x
        case .vertex: return
        }
        edit?("Straighten Edge") { pr in if let k = pr.index(of: o.id) { pr.objects[k] = PathEdit.setBulge(pr.objects[k], edge: e, 0) } }
    }

    override func scrollWheel(with event: NSEvent) {
        let vp = convert(event.locationInWindow, from: nil)
        if event.modifierFlags.contains(.command) || event.modifierFlags.contains(.control) || !event.hasPreciseScrollingDeltas {
            zoom(by: pow(1.0025, event.scrollingDeltaY * (PlanZoom.inverted ? -1 : 1) * (event.hasPreciseScrollingDeltas ? 1 : 10)), at: vp)
        } else {
            center = Vec2(center.x - Double(event.scrollingDeltaX / scale), center.y + Double(event.scrollingDeltaY / scale))
            needsDisplay = true
        }
    }

    override func magnify(with event: NSEvent) {
        zoom(by: 1 + event.magnification, at: convert(event.locationInWindow, from: nil))
    }

    func applyZoomRequest(_ steps: Int) {
        guard steps != zoomRequest else { return }
        let delta = CGFloat(steps - zoomRequest)
        zoomRequest = steps
        zoom(by: pow(1.25, delta), at: CGPoint(x: bounds.midX, y: bounds.midY))
    }

    private func zoom(by factor: CGFloat, at vp: CGPoint) {
        let before = toPlan(vp)
        scale = min(400, max(1, scale * factor))
        let after = toPlan(vp)
        center = Vec2(center.x + before.x - after.x, center.y + before.y - after.y)
        needsDisplay = true
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 48: // Tab — cycle through overlapping objects at the last click
            if tool == .select, let model, model.overlapStack.count > 1 {
                model.cycleOverlapSelection(step: event.modifierFlags.contains(.shift) ? -1 : 1)
            } else {
                super.keyDown(with: event)
            }
        case 51, 117: // delete, forward delete
            if let id = model?.selection, let object = project.object(id: id), !project.isLocked(object) {
                edit?("Delete") { $0.objects.removeAll { $0.id == id } }
                model?.selection = nil
                model?.overlapStack = []
            }
        case 53: // escape
            wallPoints = []
            strokePath = []
            model?.tool = .select
            model?.overlapStack = []
        case 36, 76: // return, enter
            if case .wall(let kind) = tool { finishWall(kind) }
            if tool == .terrainLine { finishTerrainLine() }
            if tool == .stringLights { finishStringLights() }
            if tool == .road { finishRoad() }
            if case .markup(let k) = tool, k.isPolyline { finishMarkupLine(k) }
            if drawsShapes { finishClickedShape() }
        default:
            super.keyDown(with: event)
        }
        needsDisplay = true
    }
}
