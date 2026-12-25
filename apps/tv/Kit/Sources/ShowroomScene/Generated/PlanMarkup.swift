// Copied from apps/mac/Sources/GroundworkApp/PlanMarkup.swift by apps/tv/scripts/sync-scene.mjs. Don't edit it here.

// Construction markup on the plan (utility lines, dimensions, text, callouts, clouds, arrows,
// shapes), cross-section cut lines, and print annotations (edge dimensions, labels, plant tags).

import UIKit
import GroundworkCore

struct MarkupLayerInfo {
    var name: String
    var color: NSColor
    var dash: String
    var lineLabel: String?
    var visible: Bool
}

extension Project {
    var markupLayers: [String: MarkupLayerInfo] {
        var out: [String: MarkupLayerInfo] = [:]
        if case .array(let ls) = markupLayerList {
            for l in ls {
                guard let id = l["id"]?.stringValue else { continue }
                out[id] = MarkupLayerInfo(name: l["name"]?.stringValue ?? id, color: NSColor(hex: l["color"]?.stringValue ?? "#222222"),
                                          dash: l["dash"]?.stringValue ?? "solid", lineLabel: l["lineLabel"]?.stringValue, visible: l["visible"] != .bool(false))
            }
        }
        return out
    }

    /// Plant species in legend order (sorted by common name), numbered from 1.
    var plantKeys: [(species: String, label: String, number: Int)] {
        let species = Set(objects.compactMap { if case .plant(let p) = $0, !$0.isHidden { return p.species }; return nil })
        return species.map { ($0, Catalog.shared.plant($0)?.common ?? $0) }.sorted { $0.1 < $1.1 }.enumerated().map { ($1.0, $1.1, $0 + 1) }
    }
}

extension PlanCanvas {
    private func points(_ raw: JSONValue) -> [Vec2] {
        guard case .array(let a)? = raw["points"] else { return [] }
        return a.compactMap { p in
            guard let x = p["x"]?.doubleValue, let y = p["y"]?.doubleValue else { return nil }
            return Vec2(x, y)
        }
    }

    private func dashPattern(_ d: String, _ w: CGFloat) -> [CGFloat] {
        switch d {
        case "dash": [8 * w, 5 * w]
        case "dot": [1.5 * w, 4 * w]
        case "dashdot": [9 * w, 4 * w, 1.5 * w, 4 * w]
        default: []
        }
    }

    private func label(_ text: String, at p: CGPoint, size: CGFloat, color: NSColor, angle: CGFloat = 0, box: Bool = false, ctx: CGContext) {
        let a = NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: size, weight: .semibold), .foregroundColor: color])
        let sz = a.size()
        ctx.saveGState()
        ctx.translateBy(x: p.x, y: p.y)
        var ang = angle
        if ang > .pi / 2 { ang -= .pi } else if ang < -.pi / 2 { ang += .pi }
        ctx.rotate(by: ang)
        if box {
            let r = CGRect(x: -sz.width / 2 - 3, y: -sz.height / 2 - 1, width: sz.width + 6, height: sz.height + 2)
            ctx.setFillColor(NSColor.white.cgColor)
            ctx.fill(r)
        }
        a.drawUpright(in: ctx, at: CGPoint(x: -sz.width / 2, y: -sz.height / 2))
        ctx.restoreGState()
    }

    func drawMarkup(_ ctx: CGContext) {
        let layers = project.markupLayers
        let fontScale = max(0.6, min(2.5, scale / 20))
        for o in project.objects where !o.isHidden {
            guard case .other(let type, let raw) = o else { continue }
            if !printMode && hidden2dTypes.contains(type) { continue }
            if type == "section" { drawSection(raw, ctx); continue }
            guard type == "markup" else { continue }
            let layer = layers[raw["layer"]?.stringValue ?? ""]
            if layer?.visible == false { continue }
            let color = planInk(raw["color"]?.stringValue.map { NSColor(hex: $0) } ?? layer?.color ?? .black)
            let width = CGFloat(raw["width"]?.doubleValue ?? 1.5)
            let dash = raw["dash"]?.stringValue ?? layer?.dash ?? "solid"
            let pts = points(raw)
            let fs = max(8, CGFloat(raw["fontSize"]?.doubleValue ?? 0.3) * scale)
            let text = raw["text"]?.stringValue ?? ""
            ctx.saveGState()
            ctx.setStrokeColor(color.cgColor)
            ctx.setLineWidth(width)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            switch raw["kind"]?.stringValue ?? "" {
            case "line", "irrigationPipe":
                guard pts.count >= 2 else { break }
                ctx.setLineDash(phase: 0, lengths: dashPattern(dash, width))
                ctx.addPath(cgPath(pts, closed: raw["closed"] == .bool(true)))
                ctx.strokePath()
                ctx.setLineDash(phase: 0, lengths: [])
                if let tag = raw["lineLabel"]?.stringValue ?? layer?.lineLabel {
                    // Repeat the utility label (G, E, W...) along the run.
                    let every = 140 / max(1, scale / 20)
                    for i in 0..<(pts.count - 1) {
                        let a = toView(pts[i]), b = toView(pts[i + 1])
                        let len = hypot(b.x - a.x, b.y - a.y)
                        let n = max(1, Int(len / CGFloat(every * 20 / max(1, scale)) / 6))
                        for k in 0..<n {
                            let t = (CGFloat(k) + 0.5) / CGFloat(n)
                            label(tag, at: CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t), size: 9 * fontScale, color: color, angle: atan2(b.y - a.y, b.x - a.x), box: true, ctx: ctx)
                        }
                    }
                }
            case "dimension":
                guard pts.count >= 2 else { break }
                let a = toView(pts[0]), b = toView(pts[1])
                let ang = atan2(b.y - a.y, b.x - a.x), n = CGPoint(x: -sin(ang), y: cos(ang))
                ctx.move(to: a); ctx.addLine(to: b)
                for p in [a, b] {
                    ctx.move(to: CGPoint(x: p.x - n.x * 6, y: p.y - n.y * 6)); ctx.addLine(to: CGPoint(x: p.x + n.x * 6, y: p.y + n.y * 6))
                    ctx.move(to: CGPoint(x: p.x - 4 * cos(ang + .pi / 4), y: p.y - 4 * sin(ang + .pi / 4))); ctx.addLine(to: CGPoint(x: p.x + 4 * cos(ang + .pi / 4), y: p.y + 4 * sin(ang + .pi / 4)))
                }
                ctx.strokePath()
                let len = hypot(pts[1].x - pts[0].x, pts[1].y - pts[0].y)
                let mid = CGPoint(x: (a.x + b.x) / 2 + n.x * 9 * fontScale, y: (a.y + b.y) / 2 + n.y * 9 * fontScale)
                label(text.isEmpty ? LengthFormat.format(len, units: project.units) : text, at: mid, size: 10 * fontScale, color: color, angle: ang, ctx: ctx)
            case "text":
                if let p = pts.first { label(text, at: toView(p), size: fs, color: color, ctx: ctx) }
            case "callout":
                guard pts.count >= 2 else { break }
                let a = toView(pts[0]), b = toView(pts[1])
                ctx.move(to: a); ctx.addLine(to: b); ctx.strokePath()
                ctx.fillEllipse(in: CGRect(x: a.x - 2.5, y: a.y - 2.5, width: 5, height: 5))
                let att = NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: fs, weight: .medium), .foregroundColor: color])
                let sz = att.size()
                let r = CGRect(x: b.x + (b.x >= a.x ? 4 : -sz.width - 12), y: b.y - sz.height / 2 - 3, width: sz.width + 8, height: sz.height + 6)
                ctx.setFillColor(NSColor.white.cgColor); ctx.fill(r); ctx.stroke(r)
                att.drawUpright(in: ctx, at: CGPoint(x: r.minX + 4, y: r.minY + 3))
            case "rect", "cloud":
                guard pts.count >= 2 else { break }
                let a = toView(pts[0]), b = toView(pts[1])
                let r = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
                if raw["kind"]?.stringValue == "cloud" {
                    // Revision cloud: scallops around the rectangle.
                    let corners = [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY)]
                    let arc: CGFloat = 12
                    for i in 0..<4 {
                        let p = corners[i], q = corners[(i + 1) % 4]
                        let len = hypot(q.x - p.x, q.y - p.y)
                        let n = max(1, Int(len / arc))
                        for k in 0..<n {
                            let s0 = CGFloat(k) / CGFloat(n), s1 = CGFloat(k + 1) / CGFloat(n)
                            let c = CGPoint(x: p.x + (q.x - p.x) * (s0 + s1) / 2, y: p.y + (q.y - p.y) * (s0 + s1) / 2)
                            let rad = len / CGFloat(n) / 2
                            let ang = atan2(q.y - p.y, q.x - p.x)
                            ctx.addArc(center: c, radius: rad, startAngle: ang + .pi, endAngle: ang, clockwise: true)
                            ctx.strokePath()
                        }
                    }
                } else {
                    if let f = raw["fill"]?.stringValue { ctx.setFillColor(NSColor(hex: f, alpha: 0.25).cgColor); ctx.fill(r) }
                    ctx.setLineDash(phase: 0, lengths: dashPattern(dash, width))
                    ctx.stroke(r)
                }
            case "circle":
                guard pts.count >= 2 else { break }
                let c = toView(pts[0]), e = toView(pts[1])
                let rad = hypot(e.x - c.x, e.y - c.y)
                ctx.strokeEllipse(in: CGRect(x: c.x - rad, y: c.y - rad, width: 2 * rad, height: 2 * rad))
            case "arrow":
                guard pts.count >= 2 else { break }
                let a = toView(pts[pts.count - 2]), b = toView(pts[pts.count - 1])
                ctx.addPath(cgPath(pts, closed: false)); ctx.strokePath()
                let ang = atan2(b.y - a.y, b.x - a.x), hl = 10 * fontScale
                ctx.move(to: b); ctx.addLine(to: CGPoint(x: b.x - hl * cos(ang - 0.4), y: b.y - hl * sin(ang - 0.4)))
                ctx.addLine(to: CGPoint(x: b.x - hl * cos(ang + 0.4), y: b.y - hl * sin(ang + 0.4))); ctx.closePath()
                ctx.setFillColor(color.cgColor); ctx.fillPath()
            case "sprinkler", "irrigationValve":
                guard let head = pts.first else { break }
                if raw["kind"]?.stringValue == "sprinkler" {
                    let sector = Markup.sprinklerCoverage(raw, north: project.site.north)
                    ctx.setFillColor(color.withAlphaComponent(0.13).cgColor)
                    ctx.setLineDash(phase: 0, lengths: [3, 3])
                    ctx.addPath(cgPath(sector, closed: true))
                    ctx.drawPath(using: .fillStroke)
                    ctx.setLineDash(phase: 0, lengths: [])
                }
                let point = toView(head)
                ctx.setFillColor(color.cgColor)
                if raw["kind"]?.stringValue == "irrigationValve" {
                    ctx.move(to: CGPoint(x: point.x - 5, y: point.y))
                    ctx.addLine(to: CGPoint(x: point.x, y: point.y + 5))
                    ctx.addLine(to: CGPoint(x: point.x + 5, y: point.y))
                    ctx.addLine(to: CGPoint(x: point.x, y: point.y - 5))
                    ctx.closePath()
                    ctx.fillPath()
                } else {
                    ctx.fillEllipse(in: CGRect(x: point.x - 3, y: point.y - 3, width: 6, height: 6))
                }
            case "symbol":
                if let p = pts.first {
                    if let id = raw["symbolID"]?.stringValue, let symbol = project.planSymbols.first(where: { $0.id == id }) {
                        let width = raw["size"]?.doubleValue ?? 0.9
                        for path in symbol.paths {
                            ctx.addPath(cgPath(path.map { Vec2(p.x + width * $0.x, p.y + width * $0.y) }, closed: false))
                        }
                        ctx.strokePath()
                    } else {
                        label(raw["symbol"]?.stringValue ?? raw["text"]?.stringValue ?? "●", at: toView(p), size: fs * 1.4, color: color, ctx: ctx)
                    }
                }
            default: break
            }
            ctx.restoreGState()
        }
    }

    private func drawSection(_ raw: JSONValue, _ ctx: CGContext) {
        guard let a = raw["a"], let b = raw["b"], let ax = a["x"]?.doubleValue, let ay = a["y"]?.doubleValue, let bx = b["x"]?.doubleValue, let by = b["y"]?.doubleValue else { return }
        let p = toView(Vec2(ax, ay)), q = toView(Vec2(bx, by))
        let tag = raw["label"]?.stringValue ?? "A"
        ctx.saveGState()
        ctx.setStrokeColor(NSColor(srgbRed: 0.7, green: 0.1, blue: 0.1, alpha: 1).cgColor)
        ctx.setLineWidth(2)
        ctx.setLineDash(phase: 0, lengths: [14, 4, 3, 4])
        ctx.move(to: p); ctx.addLine(to: q); ctx.strokePath()
        ctx.setLineDash(phase: 0, lengths: [])
        let ang = atan2(q.y - p.y, q.x - p.x), n = CGPoint(x: -sin(ang), y: cos(ang))
        for e in [p, q] {
            // View direction arrows and the section letter.
            ctx.move(to: e); ctx.addLine(to: CGPoint(x: e.x - n.x * 14, y: e.y - n.y * 14)); ctx.strokePath()
            let c = CGPoint(x: e.x + n.x * 12, y: e.y + n.y * 12)
            ctx.setFillColor(NSColor.white.cgColor)
            ctx.fillEllipse(in: CGRect(x: c.x - 9, y: c.y - 9, width: 18, height: 18))
            ctx.strokeEllipse(in: CGRect(x: c.x - 9, y: c.y - 9, width: 18, height: 18))
            label(tag, at: c, size: 10, color: NSColor(srgbRed: 0.7, green: 0.1, blue: 0.1, alpha: 1), ctx: ctx)
        }
        ctx.restoreGState()
    }

    /// Edge lengths on houses, hardscape, decks, planters and pergolas.
    func drawDimensions(_ ctx: CGContext) {
        let fs = max(7, min(12, scale * 0.28))
        for o in project.objects where !o.isHidden {
            switch o {
            case .house, .hardscape, .deck, .planter, .pergola:
                guard let pts = o.points, pts.count >= 3 else { continue }
                let ring = Polygon.signedArea(pts.map(\.vec)) >= 0 ? pts : pts.reversed()
                for i in ring.indices {
                    let a = ring[i], b = ring[(i + 1) % ring.count]
                    let len = PathMath.segLength(a.vec, b.vec, a.b)
                    guard len > 0.6, CGFloat(len) * scale > 34 else { continue }
                    let m = PathMath.segPoint(a.vec, b.vec, a.b, 0.5)
                    let dx = b.x - a.x, dy = b.y - a.y, l = max(1e-9, hypot(dx, dy))
                    let out = Vec2(m.x + dy / l * Double(fs * 1.1 / scale), m.y - dx / l * Double(fs * 1.1 / scale))
                    let pa = toView(a.vec), pb = toView(b.vec)
                    label(LengthFormat.format(len, units: project.units), at: toView(out), size: fs, color: NSColor(white: 0.15, alpha: 1), angle: atan2(pb.y - pa.y, pb.x - pa.x),
                          box: !printMode, ctx: ctx) // on white paper the text alone reads; over lawn or an aerial it needs a backing
                }
            default: continue
            }
        }
    }

    /// Names of houses, hardscape, decks and other large objects at their centers.
    func drawObjectLabels(_ ctx: CGContext) {
        let fs = max(7, min(13, scale * 0.32))
        for o in project.objects where !o.isHidden {
            var text: String?
            switch o {
            case .house(let h): text = h.name ?? "HOUSE"
            case .hardscape(let h): text = h.name ?? (Catalog.shared.material(h.surface.id)?.name ?? h.kind.rawValue).uppercased()
            case .deck(let d): text = d.name ?? "DECK"
            case .planter(let p): text = p.name ?? "PLANTER"
            case .pergola(let g): text = g.name ?? "PERGOLA"
            default: break
            }
            guard let text, let b = o.bounds, CGFloat(min(b.width, b.height)) * scale > 40 else { continue }
            let c = o.type == "house" ? b.center : Polygon.centroid(PathMath.tessellate(o.points ?? [], closed: true))
            label(text, at: toView(c), size: fs, color: NSColor(white: 0.1, alpha: 0.85), box: o.type != "house", ctx: ctx)
        }
    }

    /// Numbered tags on plants matching the plant legend.
    func drawPlantTags(_ ctx: CGContext) {
        let keys = Dictionary(uniqueKeysWithValues: project.plantKeys.map { ($0.species, $0.number) })
        for case .plant(let p) in project.objects where p.hidden != true {
            guard let n = keys[p.species] else { continue }
            let c = toView(Vec2(p.x, p.y))
            let r: CGFloat = 7
            ctx.setFillColor(NSColor.white.cgColor)
            ctx.fillEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
            ctx.setStrokeColor(NSColor(white: 0.2, alpha: 1).cgColor)
            ctx.setLineWidth(0.8)
            ctx.strokeEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
            label("\(n)", at: c, size: 8, color: .black, ctx: ctx)
        }
    }
}
