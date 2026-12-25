// The 2D plan. The drawing itself is the Mac's (Generated/PlanDrawing.swift and PlanMarkup.swift); this holds what it
// reads and puts it on a bitmap. Plan coordinates are meters with y up, so the context is flipped to match.

import GroundworkCore
import UIKit

final class PlanCanvas {
    static let draftingPaper = NSColor(hex: "#EAEFE3")
    static let draftingMargin = NSColor(hex: "#DCE4D9")
    static let draftingInk = NSColor(hex: "#35443B")

    let project: Project
    let bounds: CGRect
    var printMode = false
    var showsWorkspaceGuides = false
    var showBackground = true
    var showDims = false
    var showLabels = false
    var plantTags = false
    /// Moves labels apart instead of letting them cover each other, for a plan read from across the room.
    var spacesLabels = false
    var hidden2dTypes: Set<String> = []
    /// Pixels per meter, and the plan point shown at the center.
    var scale: CGFloat = 20
    var center = Vec2(0, 0)

    var contourLines: [(level: Double, segments: [(Vec2, Vec2)])] = []
    var backgroundKey: String?
    var backgroundImage: CGImage?
    var paintShapes: [(material: String, rings: [[Vec2]])] = []

    init(_ project: Project, size: CGSize, fit: Rect2? = nil) {
        self.project = project
        bounds = CGRect(origin: .zero, size: size)
        let field = SiteModel(project).terrain
        contourLines = field.isFlat ? [] : TerrainBuilder.contours(field, interval: project.units == .imperial ? FT : 0.25)
        paintShapes = TerrainEdit.paintRegions(project)
        let s = project.site
        let r = fit ?? Rect2(minX: s.x - s.width * 0.075, minY: s.y - s.depth * 0.075, maxX: s.x + s.width * 1.075, maxY: s.y + s.depth * 1.075)
        scale = min(size.width / CGFloat(max(0.5, r.width)), size.height / CGFloat(max(0.5, r.height)))
        center = r.center
    }

    /// Draws the whole plan into a y-up context.
    func draw(in ctx: CGContext) {
        if printMode {
            ctx.setFillColor(UIColor.white.cgColor)
            ctx.fill(bounds)
            if showBackground { drawBackground(ctx) }
        } else {
            ctx.setFillColor((showsWorkspaceGuides ? Self.draftingMargin : Palette.outside).cgColor)
            ctx.fill(bounds)
            drawSiteAndGrid(ctx)
            if showBackground { drawBackground(ctx) }
        }
        if planAppearance != .drafting { drawPaint(ctx) }
        drawContours(ctx)
        for o in project.objects.sorted(by: { drawOrder($0) < drawOrder($1) }) where !o.isHidden && !hidden2dTypes.contains(o.type) { draw(o, ctx) }
        drawMarkup(ctx)
        if showDims { drawDimensions(ctx) }
        if showLabels { if spacesLabels { drawSpacedLabels(ctx) } else { drawObjectLabels(ctx) } }
        if plantTags { drawPlantTags(ctx) }
        if showsWorkspaceGuides, !printMode { drawScreenScale(ctx) }
    }

    /// The same names the Mac puts on a plan, each on the nearest free spot to the middle of its shape.
    private func drawSpacedLabels(_ ctx: CGContext) {
        var taken: [CGRect] = []
        for o in project.objects where !o.isHidden && !hidden2dTypes.contains(o.type) {
            let name: String?
            switch o {
            case .house(let h): name = h.name ?? "House"
            case .hardscape(let h): name = h.name ?? Catalog.shared.material(h.surface.id)?.name ?? h.kind.rawValue.capitalized
            case .deck(let d): name = d.name ?? "Deck"
            case .planter(let p): name = p.name ?? "Planter"
            case .pergola(let g): name = g.name ?? "Pergola"
            default: name = nil
            }
            guard let name, let b = o.bounds, CGFloat(min(b.width, b.height)) * scale > 24 else { continue }
            let text = NSAttributedString(string: name, attributes: [.font: UIFont.systemFont(ofSize: 10, weight: .semibold), .foregroundColor: Self.draftingInk])
            let size = text.size(), at = toView(o.type == "house" ? b.center : Polygon.centroid(PathMath.tessellate(o.points ?? [], closed: true)))
            let home = CGRect(x: at.x - size.width / 2 - 5, y: at.y - size.height / 2 - 2, width: size.width + 10, height: size.height + 4)
            let step = home.height + 3
            let spots = [0, 1, -1, 2, -2, 3, -3, 4, -4].map { home.offsetBy(dx: 0, dy: CGFloat($0) * step) }
            let box = spots.first { s in !taken.contains { $0.insetBy(dx: -2, dy: -1).intersects(s) } } ?? home
            taken.append(box)
            ctx.setFillColor(UIColor.white.withAlphaComponent(0.94).cgColor)
            ctx.addPath(CGPath(roundedRect: box, cornerWidth: 4, cornerHeight: 4, transform: nil))
            ctx.fillPath()
            text.drawUpright(in: ctx, at: CGPoint(x: box.minX + 5, y: box.minY + 2))
        }
    }

    func image(ruler: Bool = false, sharpness: CGFloat = 1) -> CGImage? {
        let f = UIGraphicsImageRendererFormat()
        f.scale = sharpness
        f.opaque = true
        f.preferredRange = .standard
        return UIGraphicsImageRenderer(size: bounds.size, format: f).image { c in
            let ctx = c.cgContext
            ctx.translateBy(x: 0, y: bounds.height)
            ctx.scaleBy(x: 1, y: -1)
            draw(in: ctx)
            if ruler { drawRuler(ctx) }
        }.cgImage
    }

    /// Plan coordinates along the edges, which the AI designer reads positions from (as on the Mac).
    private func drawRuler(_ ctx: CGContext) {
        let unit = project.units == .metric ? 1.0 : FT, u = project.units == .metric ? "m" : "ft"
        func label(_ text: String, x: CGFloat, y: CGFloat, centered: Bool, size: CGFloat = 12) {
            let s = NSAttributedString(string: text, attributes: [.font: UIFont.systemFont(ofSize: size, weight: .semibold), .foregroundColor: UIColor.black])
            let w = s.size().width + 6
            let r = CGRect(x: centered ? x - w / 2 : x, y: y, width: w, height: size + 4)
            ctx.setFillColor(UIColor.white.withAlphaComponent(0.9).cgColor)
            ctx.fill(r)
            s.drawUpright(in: ctx, at: CGPoint(x: r.minX + 3, y: r.minY + 1))
        }
        func num(_ m: Double) -> String {
            let v = ((m / unit) * 100).rounded() / 100
            return v == v.rounded() ? String(Int(v)) : String(v)
        }
        let steps: [Double] = [1, 2, 5, 10, 20, 25, 50, 100, 200, 250, 500, 1000, 2000, 5000]
        let step = (steps.first { $0 * unit * Double(scale) >= 70 } ?? 5000) * unit
        let lo = toPlan(.zero), hi = toPlan(CGPoint(x: bounds.maxX, y: bounds.maxY))
        var x = (lo.x / step).rounded(.up) * step
        while x <= hi.x { label(num(x), x: toView(Vec2(x, 0)).x, y: 4, centered: true); x += step }
        var y = (lo.y / step).rounded(.up) * step
        while y <= hi.y { label(num(y), x: 2, y: toView(Vec2(0, y)).y - 8, centered: false); y += step }
        label("North is up. Edge labels = x (bottom) and y (left) in \(u). Origin = site center.", x: 8, y: bounds.height - 30, centered: false, size: 13)
    }
}
