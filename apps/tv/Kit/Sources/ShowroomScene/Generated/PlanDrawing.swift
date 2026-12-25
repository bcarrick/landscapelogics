// Copied from apps/mac/Sources/GroundworkApp/PlanView.swift by apps/tv/scripts/sync-scene.mjs. Don't edit it here.

import GroundworkCore
import UIKit

extension PlanCanvas {
    func toView(_ p: Vec2) -> CGPoint {
        CGPoint(x: bounds.midX + CGFloat(p.x - center.x) * scale, y: bounds.midY + CGFloat(p.y - center.y) * scale)
    }

    func toPlan(_ p: CGPoint) -> Vec2 {
        Vec2(center.x + Double((p.x - bounds.midX) / scale), center.y + Double((p.y - bounds.midY) / scale))
    }

    func cgPath(_ pts: [Vec2], closed: Bool) -> CGPath {
        let path = CGMutablePath()
        guard let f = pts.first else { return path }
        path.move(to: toView(f))
        for p in pts.dropFirst() { path.addLine(to: toView(p)) }
        if closed { path.closeSubpath() }
        return path
    }

    func planMaterial(_ ref: MatRef) -> NSColor {
        if let asset = project.importedMaterials?[ref.id] { return NSColor(hex: ref.tint ?? asset.swatch) }
        return Palette.material(ref)
    }

    var planAppearance: PlanAppearance { project.planAppearance ?? .color }

    func planInk(_ color: NSColor) -> NSColor {
        planAppearance == .drafting && color.alphaComponent > 0.01 ? NSColor(white: 0.18, alpha: color.alphaComponent) : color
    }

    func drawSiteAndGrid(_ ctx: CGContext) {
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

    func drawScreenScale(_ ctx: CGContext) {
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
        caption.drawUpright(in: ctx, at: CGPoint(x: plate.midX - labelSize.width / 2, y: plate.minY + 13))

        let bar = CGRect(x: plate.midX - width / 2, y: plate.minY + 7.5, width: width, height: 4)
        ctx.setFillColor(ink.cgColor)
        ctx.fill(CGRect(x: bar.minX, y: bar.minY, width: bar.width / 2, height: bar.height))
        ctx.setStrokeColor(ink.cgColor)
        ctx.stroke(bar, width: 0.8)
    }

    func drawBackground(_ ctx: CGContext) {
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

    func drawPaint(_ ctx: CGContext) {
        for region in paintShapes {
            let path = CGMutablePath()
            for ring in region.rings { path.addPath(cgPath(ring, closed: true)) }
            ctx.addPath(path)
            ctx.setFillColor(planMaterial(MatRef(region.material)).withAlphaComponent(0.92).cgColor)
            ctx.fillPath(using: .winding)
        }
    }

    func drawContours(_ ctx: CGContext) {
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

    func drawOrder(_ o: DesignObject) -> Int {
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

    func fillStroke(_ ctx: CGContext, _ path: CGPath, fill: NSColor, stroke: NSColor? = nil, width: CGFloat = 1) {
        ctx.addPath(path)
        let wash = planAppearance == .colorWash ? fill.mixed(with: .white, 0.48).withAlphaComponent(fill.alphaComponent) : fill
        ctx.setFillColor((planAppearance == .drafting ? NSColor.white.withAlphaComponent(fill.alphaComponent) : wash).cgColor)
        ctx.fillPath(using: .evenOdd)
        ctx.addPath(path)
        ctx.setStrokeColor(planInk(stroke ?? fill.mixed(with: .black, 0.4)).cgColor)
        ctx.setLineWidth(width)
        ctx.strokePath()
    }

    func draw(_ o: DesignObject, _ ctx: CGContext) {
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
            s.drawUpright(in: ctx, at: CGPoint(x: c.x - s.size().width / 2, y: c.y - s.size().height / 2))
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

    func ringsPath(_ points: [PathPoint], holes: [[PathPoint]]) -> CGPath {
        let path = CGMutablePath()
        for ring in [points] + holes where ring.count >= 3 {
            path.addPath(cgPath(PathMath.tessellate(ring, closed: true), closed: true))
        }
        return path
    }

    func drawScoring(_ ctx: CGContext, _ h: HardscapeObj, clip: CGPath) {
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

    func drawHatch(_ ctx: CGContext, clip: CGPath, pts: [Vec2], spacing: Double, angle: Double, color: NSColor) {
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

    func drawDimension(_ ctx: CGContext, _ meters: Double, at p: CGPoint, below: Bool) {
        let s = NSAttributedString(string: LengthFormat.format(meters, units: project.units),
                                   attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium), .foregroundColor: NSColor.white])
        let size = s.size()
        let origin = below ? CGPoint(x: p.x - size.width / 2, y: p.y - size.height - 6) : CGPoint(x: p.x + 6, y: p.y - size.height / 2)
        let bg = CGRect(origin: origin, size: size).insetBy(dx: -4, dy: -2)
        ctx.setFillColor(NSColor.black.withAlphaComponent(0.65).cgColor)
        ctx.addPath(CGPath(roundedRect: bg, cornerWidth: 4, cornerHeight: 4, transform: nil))
        ctx.fillPath()
        s.drawUpright(in: ctx, at: origin)
    }

    func plantLook(_ p: PlantObj) -> (CGFloat, NSColor) {
        let def = Catalog.shared.plant(p.species)
        let spread = (def?.spread ?? 1.5) * project.plantScale(p) * (p.crownScale ?? 1)
        return (max(3, CGFloat(spread / 2) * scale), NSColor(hex: p.tint ?? def?.foliage ?? "#4c7535"))
    }

    func itemQuad(_ i: ItemObj) -> [Vec2] {
        let size = Catalog.shared.item(i.item)?.size ?? [0.6, 0.6, 0.6]
        let hw = size[0] * i.scale / 2, hd = size[1] * i.scale / 2
        let c = cos(i.rotation), s = sin(i.rotation)
        return [(-hw, -hd), (hw, -hd), (hw, hd), (-hw, hd)].map { Vec2(i.x + $0.0 * c - $0.1 * s, i.y + $0.0 * s + $0.1 * c) }
    }

    func stairQuads(_ st: StairsObj) -> [[Vec2]] {
        let d = Vec2(cos(st.rotation), sin(st.rotation)), n = Vec2(-d.y, d.x)
        let hw = st.width / 2
        return (0..<max(1, st.steps)).map { i in
            let a = Double(i) * st.tread, b = a + st.tread
            return [Vec2(st.x + d.x * a + n.x * hw, st.y + d.y * a + n.y * hw), Vec2(st.x + d.x * b + n.x * hw, st.y + d.y * b + n.y * hw),
                    Vec2(st.x + d.x * b - n.x * hw, st.y + d.y * b - n.y * hw), Vec2(st.x + d.x * a - n.x * hw, st.y + d.y * a - n.y * hw)]
        }
    }

    func kitchenQuads(_ k: KitchenObj) -> [[Vec2]] {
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

    func inset(_ pts: [Vec2], by d: Double) -> [Vec2] {
        guard let box = Rect2(pts), box.width > 2 * d, box.height > 2 * d else { return pts }
        let c = Polygon.centroid(pts)
        let sx = 1 - 2 * d / box.width, sy = 1 - 2 * d / box.height
        return pts.map { Vec2(c.x + ($0.x - c.x) * sx, c.y + ($0.y - c.y) * sy) }
    }
}
