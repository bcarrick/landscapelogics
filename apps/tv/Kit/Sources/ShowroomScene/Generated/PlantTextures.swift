// Copied from apps/mac/Sources/GroundworkApp/Plants/PlantTextures.swift by apps/tv/scripts/sync-scene.mjs. Don't edit it here.

// Procedural plant textures drawn with Core Graphics (port of src/plants/gen/textures.ts).
// Leaf and flower atlases are drawn in light grays, exactly as the web version draws them on a
// canvas. RealityKit has no vertex colors, so each atlas is stored as 8 copies at different
// brightness levels (a 4 x 2 grid of sub-atlases); a card picks the copy closest to its shading
// and the material tint supplies the hue. Mipmaps keep alpha-test coverage like the web app.

import CoreGraphics
import Foundation
import ImageIO
import Metal

// MARK: - Canvas wrapper (y-down, like an HTML canvas)

private final class Canvas {
    let ctx: CGContext
    let w: Int, h: Int
    private var path = CGMutablePath()

    init?(_ w: Int, _ h: Int) {
        self.w = w; self.h = h
        guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx = c
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: 1, y: -1)
        ctx.setLineCap(.butt)
        ctx.interpolationQuality = .high
    }

    func save() { ctx.saveGState() }
    func restore() { ctx.restoreGState() }
    func translate(_ x: Double, _ y: Double) { ctx.translateBy(x: x, y: y) }
    func rotate(_ a: Double) { ctx.rotate(by: a) }
    func beginPath() { path = CGMutablePath() }
    func moveTo(_ x: Double, _ y: Double) { path.move(to: CGPoint(x: x, y: y)) }
    func lineTo(_ x: Double, _ y: Double) {
        if path.isEmpty { path.move(to: CGPoint(x: x, y: y)) } else { path.addLine(to: CGPoint(x: x, y: y)) }
    }
    func quadTo(_ cx: Double, _ cy: Double, _ x: Double, _ y: Double) { path.addQuadCurve(to: CGPoint(x: x, y: y), control: CGPoint(x: cx, y: cy)) }
    func bezierTo(_ c1x: Double, _ c1y: Double, _ c2x: Double, _ c2y: Double, _ x: Double, _ y: Double) {
        path.addCurve(to: CGPoint(x: x, y: y), control1: CGPoint(x: c1x, y: c1y), control2: CGPoint(x: c2x, y: c2y))
    }
    func closePath() { if !path.isEmpty { path.closeSubpath() } }
    func arc(_ x: Double, _ y: Double, _ r: Double, _ a0: Double, _ a1: Double) {
        path.addArc(center: CGPoint(x: x, y: y), radius: r, startAngle: a0, endAngle: a1, clockwise: false)
    }
    /// Full ellipse rotated by `rot`, added in the current transform.
    func ellipse(_ x: Double, _ y: Double, _ rx: Double, _ ry: Double, _ rot: Double) {
        let t = CGAffineTransform(translationX: x, y: y).rotated(by: rot)
        path.addEllipse(in: CGRect(x: -rx, y: -ry, width: 2 * rx, height: 2 * ry), transform: t)
    }

    func fill(_ c: CGColor) {
        ctx.addPath(path)
        ctx.setFillColor(c)
        ctx.fillPath()
    }
    func fillLinear(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double, _ stops: [(Double, CGColor)]) {
        guard let g = gradient(stops) else { return }
        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()
        ctx.drawLinearGradient(g, start: CGPoint(x: x0, y: y0), end: CGPoint(x: x1, y: y1), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        ctx.restoreGState()
    }
    func fillRadial(_ x0: Double, _ y0: Double, _ r0: Double, _ x1: Double, _ y1: Double, _ r1: Double, _ stops: [(Double, CGColor)]) {
        guard let g = gradient(stops) else { return }
        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()
        ctx.drawRadialGradient(g, startCenter: CGPoint(x: x0, y: y0), startRadius: r0, endCenter: CGPoint(x: x1, y: y1), endRadius: r1,
                               options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        ctx.restoreGState()
    }
    func strokePath(_ c: CGColor, _ width: Double, round: Bool = false) {
        ctx.addPath(path)
        ctx.setStrokeColor(c)
        ctx.setLineWidth(width)
        ctx.setLineCap(round ? .round : .butt)
        ctx.strokePath()
    }
    private func gradient(_ stops: [(Double, CGColor)]) -> CGGradient? {
        CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: stops.map(\.1) as CFArray, locations: stops.map { CGFloat($0.0) })
    }

    /// Straight RGBA bytes (alpha not premultiplied), top row first.
    func pixels() -> [UInt8] {
        guard let data = ctx.data else { return [] }
        let n = w * h * 4
        let src = data.bindMemory(to: UInt8.self, capacity: n)
        var out = [UInt8](repeating: 0, count: n)
        out.withUnsafeMutableBufferPointer { o in
            var i = 0
            while i < n {
                let a = src[i + 3]
                o[i + 3] = a
                if a == 255 {
                    o[i] = src[i]; o[i + 1] = src[i + 1]; o[i + 2] = src[i + 2]
                } else if a > 0 {
                    let k = 255 / Float(a)
                    o[i] = UInt8(min(255, Float(src[i]) * k + 0.5))
                    o[i + 1] = UInt8(min(255, Float(src[i + 1]) * k + 0.5))
                    o[i + 2] = UInt8(min(255, Float(src[i + 2]) * k + 0.5))
                }
                i += 4
            }
        }
        return out
    }
}

private func gray(_ v: Double, _ a: Double = 1) -> CGColor {
    let x = (max(0, min(255, (v * 255).rounded()))) / 255
    return CGColor(srgbRed: x, green: x, blue: x, alpha: a)
}
private func rgba(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) -> CGColor {
    CGColor(srgbRed: r / 255, green: g / 255, blue: b / 255, alpha: a)
}

private enum Shape { case ovate, lance, round, obovate, palmate, oak, cordate, linear }

/// Leaf outline with base at (0, 0) and tip at (0, -L).
private func leafPath(_ c: Canvas, _ shape: Shape, _ L: Double, _ W: Double) {
    c.beginPath()
    if shape == .palmate {
        let R = L * 0.55, cy = -L * 0.45
        c.moveTo(0, -L * 0.08)
        for i in 0...60 {
            let phi = -0.85 * .pi + 1.7 * .pi * Double(i) / 60
            let t = (phi + 0.85 * .pi) / (1.7 * .pi) * 5
            let fr = t - t.rounded(.down)
            let r = R * (0.42 + 0.58 * pow(sin(fr * .pi), 0.75))
            c.lineTo(sin(phi) * r * (W / (L * 0.5)), cy - cos(phi) * r)
        }
        c.closePath()
        return
    }
    if shape == .oak {
        var pts: [(Double, Double)] = []
        for i in 0...28 {
            let t = Double(i) / 28
            let w = W * pow(sin(.pi * t), 0.7) * (0.55 + 0.45 * abs(sin(t * .pi * 4.5)))
            pts.append((w, -L * t))
        }
        c.moveTo(0, 0)
        for (x, y) in pts { c.lineTo(x, y) }
        for p in pts.reversed() { c.lineTo(-p.0, p.1) }
        c.closePath()
        return
    }
    let k: [Double] = switch shape {
    case .ovate: [0.95, 0.12, 0.75, 0.72]
    case .lance: [0.7, 0.15, 0.45, 0.6]
    case .round: [1.15, 0.05, 1.05, 0.85]
    case .obovate: [0.35, 0.2, 1.15, 0.85]
    case .cordate: [1.25, -0.08, 0.9, 0.8]
    default: [0.5, 0.1, 0.45, 0.85]
    }
    let a = k[0], b = k[1], cc = k[2], d = k[3]
    let y0 = shape == .cordate || shape == .round ? -L * 0.07 : 0
    c.moveTo(0, y0)
    c.bezierTo(W * a, -L * b, W * cc, -L * d, 0, -L)
    c.bezierTo(-W * cc, -L * d, -W * a, -L * b, 0, y0)
    c.closePath()
}

private func fillLeaf(_ c: Canvas, _ shape: Shape, _ L: Double, _ W: Double, _ v: Double, vein: Bool = true) {
    leafPath(c, shape, L, W)
    c.fillLinear(0, 0, W * 0.3, -L, [(0, gray(v * 0.8)), (1, gray(min(1, v * 1.05)))])
    if vein && L > 14 {
        c.beginPath()
        c.moveTo(0, 0)
        c.lineTo(0, -L * 0.85)
        c.strokePath(gray(v * 0.65, 0.8), max(0.8, L * 0.03))
    }
}

private func stroke(_ c: Canvas, _ pts: [Double], _ w: Double, _ v: Double, _ a: Double = 1) {
    c.beginPath()
    c.moveTo(pts[0], pts[1])
    if pts.count == 6 { c.quadTo(pts[2], pts[3], pts[4], pts[5]) } else {
        var i = 2
        while i < pts.count { c.lineTo(pts[i], pts[i + 1]); i += 2 }
    }
    c.strokePath(gray(v, a), w, round: true)
}

/// Cluster of leaves on a twig rising from the bottom center of a cell.
private func leafCluster(_ c: Canvas, _ x: Double, _ y: Double, _ s: Double, _ rng: Rng, _ shape: Shape, _ n: Int, _ lf: Double, _ wf: Double) {
    let tx = x + rng.range(-0.08, 0.08) * s, ty = y - s * 0.86
    let mx = x + rng.range(-0.12, 0.12) * s, my = y - s * 0.45
    stroke(c, [x, y, mx, my, tx, ty], s * 0.02, 0.35)
    for pass in 0..<2 {
        var i = 0
        while Double(i) < Double(n) / 2 {
            i += 1
            let t = rng.range(0.12, 1)
            let u = 1 - t
            let px = u * u * x + 2 * u * t * mx + t * t * tx
            let py = u * u * y + 2 * u * t * my + t * t * ty
            let side: Double = rng.chance(0.5) ? 1 : -1
            let ang = side * rng.range(0.35, 1.25) * (1 - t * 0.5) + rng.range(-0.15, 0.15)
            let L = s * lf * rng.range(0.75, 1.1) * (1 - t * 0.25)
            c.save()
            c.translate(px, py)
            c.rotate(ang)
            fillLeaf(c, shape, L, L * wf, pass == 0 ? rng.range(0.62, 0.75) : rng.range(0.82, 1))
            c.restore()
        }
    }
}

private func petals(_ c: Canvas, _ x: Double, _ y: Double, _ r: Double, _ n: Int, _ rot: Double, _ v: Double, _ width: Double = 0.55, _ center: Double = 0.25) {
    for i in 0..<n {
        c.save()
        c.translate(x, y)
        c.rotate(rot + Double(i) / Double(n) * .pi * 2)
        leafPath(c, .obovate, r, r * width)
        c.fill(gray(v * (0.9 + 0.1 * Double((i * 7) % 3) / 2)))
        c.restore()
    }
    if center > 0 {
        c.beginPath()
        c.arc(x, y, r * center, 0, .pi * 2)
        c.fill(gray(v * 0.7))
    }
}

private func dot(_ c: Canvas, _ x: Double, _ y: Double, _ r: Double, _ fill: CGColor) {
    c.beginPath()
    c.arc(x, y, max(0.5, r), 0, .pi * 2)
    c.fill(fill)
}

// MARK: - Leaf atlases

private func drawLeaf(_ c: Canvas, _ kind: LeafKind, _ cell: Int, _ x0: Double, _ y0: Double, _ w: Double, _ h: Double, _ rng: Rng) {
    let cx = x0 + w / 2, by = y0 + h - 4
    switch kind {
    case .broadleaf, .lobed, .narrow, .round:
        let shape: Shape = kind == .broadleaf ? (cell % 2 == 1 ? .ovate : .obovate)
            : kind == .narrow ? .lance
            : kind == .round ? (cell % 2 == 1 ? .round : .cordate)
            : cell < 2 ? .palmate : .oak
        let wf = kind == .narrow ? 0.22 : kind == .round ? 0.5 : kind == .lobed ? 0.5 : 0.36
        let lf = kind == .narrow ? 0.36 : kind == .lobed ? 0.3 : 0.28
        leafCluster(c, cx, by, h * 0.98, rng, shape, kind == .narrow ? 26 : 20, lf, wf)
    case .compound:
        for _ in 0..<4 {
            let ang = rng.range(-0.9, 0.9)
            let L = h * rng.range(0.6, 0.85)
            c.save()
            c.translate(cx + rng.range(-10, 10), by)
            c.rotate(ang)
            stroke(c, [0, 0, 0, -L], 2, 0.4)
            let n = 9
            for i in 1...n {
                let yy = -L * (0.2 + 0.78 * Double(i) / Double(n))
                let ll = h * 0.09 * (1 - Double(i) / Double(n + 4))
                for sgn in [-1.0, 1.0] {
                    c.save()
                    c.translate(0, yy)
                    c.rotate(sgn * 1.15)
                    fillLeaf(c, .ovate, ll, ll * 0.42, rng.range(0.7, 1), vein: false)
                    c.restore()
                }
            }
            c.save()
            c.translate(0, -L)
            fillLeaf(c, .ovate, h * 0.08, h * 0.035, 0.9, vein: false)
            c.restore()
            c.restore()
        }
    case .smallleaf, .succulent:
        let R = min(w, h) * 0.46
        let n = kind == .smallleaf ? 360 : 70
        let ls = kind == .smallleaf ? R * 0.11 : R * 0.22
        stroke(c, [cx, by, cx + 10, y0 + h * 0.5, cx - 5, y0 + h * 0.15], 3, 0.35)
        for _ in 0..<n {
            let a = rng.range(0, .pi * 2)
            let rr = R * rng.float().squareRoot() * (0.85 + 0.15 * sin(a * 5 + Double(cell)))
            let px = cx + cos(a) * rr, py = y0 + h * 0.52 + sin(a) * rr
            c.save()
            c.translate(px, py)
            c.rotate(rng.range(0, .pi * 2))
            let v = rng.range(0.6, 1) * (0.8 + 0.2 * (1 - rr / R))
            if kind == .succulent {
                leafPath(c, .obovate, ls, ls * 0.6)
                c.fillRadial(0, -ls * 0.5, 0, 0, -ls * 0.5, ls * 0.6, [(0, gray(min(1, v * 1.1))), (1, gray(v * 0.7))])
            } else {
                fillLeaf(c, cell % 2 == 1 ? .ovate : .round, ls, ls * 0.5, v, vein: false)
            }
            c.restore()
        }
    case .needle:
        var tufts: [(Double, Double, Double)] = [(cx, y0 + h * 0.42, 1)]
        if cell % 2 == 1 { tufts += [(cx - w * 0.22, y0 + h * 0.62, 0.65), (cx + w * 0.24, y0 + h * 0.58, 0.7)] }
        stroke(c, [cx, by, cx, y0 + h * 0.6, tufts[0].0, tufts[0].1], 4, 0.3)
        for (tx, ty, sc) in tufts {
            let n = Int((110 * sc).rounded())
            for i in 0..<n {
                let a = -Double.pi / 2 + rng.range(-1.6, 1.6) * (i % 3 == 0 ? 1.25 : 1)
                let L = h * 0.42 * sc * rng.range(0.7, 1)
                let ex = tx + cos(a) * L, ey = ty + sin(a) * L * 0.95
                let mx = (tx + ex) / 2 + rng.range(-4, 4)
                stroke(c, [tx, ty, mx, (ty + ey) / 2 + 3, ex, ey], 1.7, rng.range(0.62, 1))
            }
        }
    case .conifer:
        let soft = cell >= 2
        let top = y0 + 8
        stroke(c, [cx, by, cx + rng.range(-8, 8), (by + top) / 2, cx, top], 3, 0.35)
        let nb = soft ? 7 : 6
        for i in 0..<nb {
            let t = 0.12 + 0.8 * Double(i) / Double(nb)
            let py = by - (by - top) * t
            for sgn in [-1.0, 1.0] {
                let L = w * 0.42 * (1 - t * 0.55) * rng.range(0.85, 1.1)
                let ang = sgn * (soft ? 1.15 : 0.9)
                let ex = cx + sin(ang) * L, ey = py - cos(ang) * L
                stroke(c, [cx, py, ex, ey], 2, 0.4)
                let nn = Int((L / (soft ? 3 : 2.4)).rounded())
                for j in 0..<max(0, nn) {
                    let q = Double(j) / Double(nn)
                    let px = cx + (ex - cx) * q, qy = py + (ey - py) * q
                    let nl = (soft ? 11.0 : 9.0) * (1 - q * 0.4)
                    for s2 in [-1.0, 1.0] {
                        let na = ang + s2 * (soft ? 1.35 : 0.75)
                        stroke(c, [px, qy, px + sin(na) * nl, qy - cos(na) * nl], soft ? 2 : 1.6, rng.range(0.65, 1))
                    }
                }
            }
        }
        for j in 0..<30 {
            let py = top + (by - top) * (Double(j) / 30) * 0.3
            for s2 in [-1.0, 1.0] { stroke(c, [cx, py, cx + s2 * 9, py - 6], 1.6, rng.range(0.7, 1)) }
        }
    case .scale:
        func spray(_ x: Double, _ y: Double, _ ang: Double, _ len: Double, _ depth: Int) {
            let n = max(3, Int((len / 5).rounded()))
            var px = x, py = y
            for i in 0..<n {
                let t = Double(i) / Double(n)
                px += sin(ang) * (len / Double(n))
                py -= cos(ang) * (len / Double(n))
                let r = (Double(depth) + 1.5) * 2.2 * (1 - t * 0.5)
                let col = gray(rng.range(0.66, 1))
                c.beginPath()
                c.ellipse(px, py, r * 0.7, r, ang)
                c.fill(col)
                if depth > 0 && i % 2 == 1 && t < 0.85 {
                    let s2: Double = i % 4 == 1 ? 1 : -1
                    spray(px, py, ang + s2 * rng.range(0.6, 0.95), len * 0.45 * (1 - t * 0.5), depth - 1)
                }
            }
        }
        for _ in 0..<2 {
            let sx = cx + rng.range(-12, 12)
            spray(sx, by, rng.range(-0.35, 0.35), h * 0.85, 2)
        }
    case .grass:
        if cell == 3 {
            c.beginPath()
            c.moveTo(cx - w * 0.36, by)
            c.quadTo(cx - w * 0.3, y0 + h * 0.4, cx, y0 + 4)
            c.quadTo(cx + w * 0.3, y0 + h * 0.4, cx + w * 0.36, by)
            c.closePath()
            c.fillLinear(cx - w * 0.4, 0, cx + w * 0.4, 0, [(0, gray(0.72)), (0.5, gray(1)), (1, gray(0.78))])
            return
        }
        let n = 5
        for i in 0..<n {
            let off = Double(i) - Double(n - 1) / 2
            let bx = cx + off * w * 0.08
            let tipX = cx + off * w * rng.range(0.12, 0.2)
            let tipY = y0 + rng.range(4, h * 0.22)
            let bw = w * rng.range(0.07, 0.1)
            c.beginPath()
            c.moveTo(bx - bw, by)
            c.quadTo((bx + tipX) / 2 - bw * 0.6, (by + tipY) / 2, tipX, tipY)
            c.quadTo((bx + tipX) / 2 + bw * 0.6, (by + tipY) / 2, bx + bw, by)
            c.closePath()
            c.fill(gray(rng.range(0.72, 1)))
        }
    case .palmFeather, .fern:
        let top = y0 + 6
        let len = by - top
        let fern = kind == .fern
        stroke(c, [cx, by, cx, top], fern ? 2.5 : 4, 0.45)
        let n = fern ? 30 : 46
        for i in 0..<n {
            let t = 0.08 + 0.9 * Double(i) / Double(n)
            let py = by - len * t
            let prof = fern ? pow(sin(.pi * min(1, t * 1.15)), 0.8) : pow(sin(.pi * (0.06 + 0.92 * t)), 0.75)
            let L = (w / 2 - 6) * prof * (fern ? 0.98 : 1)
            for sgn in [-1.0, 1.0] {
                let ang = sgn * (fern ? 1.3 : cell == 0 ? 0.95 + rng.range(-0.2, 0.2) : 0.85)
                c.save()
                c.translate(cx, py)
                c.rotate(ang)
                if fern && cell == 1 {
                    stroke(c, [0, 0, 0, -L], 1, 0.5)
                    let m2 = max(2, Int((L / 7).rounded()))
                    for j in 0..<m2 {
                        let q = (Double(j) + 0.5) / Double(m2)
                        let pl = 7 * (1 - q * 0.6)
                        for s3 in [-1.0, 1.0] {
                            c.save()
                            c.translate(0, -L * q)
                            c.rotate(s3 * 1.0)
                            fillLeaf(c, .ovate, pl, pl * 0.6, rng.range(0.72, 1), vein: false)
                            c.restore()
                        }
                    }
                } else if fern {
                    fillLeaf(c, .lance, L, max(3, L * 0.16), rng.range(0.75, 1), vein: false)
                } else {
                    let droop = cell == 0 ? rng.range(4, 14) : 0
                    c.beginPath()
                    c.moveTo(-2.2, 0)
                    c.quadTo(-3.5 + droop, -L * 0.5, droop * 1.4, -L)
                    c.quadTo(3.5 + droop, -L * 0.5, 2.2, 0)
                    c.closePath()
                    c.fill(gray(rng.range(0.7, 1)))
                }
                c.restore()
            }
        }
    case .palmFan:
        let fcx = x0 + w / 2, fcy = y0 + h * 0.97, R = min(w * 0.47, h * 0.92)
        let n = cell == 0 ? 56 : 44
        c.beginPath()
        c.arc(fcx, fcy, R * 0.25, .pi, .pi * 2)
        c.fill(gray(0.8))
        for i in 0..<n {
            let a0 = Double.pi * (10.0 / 180 + (160.0 / 180) * Double(i) / Double(n))
            let a1 = Double.pi * (10.0 / 180 + (160.0 / 180) * Double(i + 1) / Double(n))
            let am = (a0 + a1) / 2
            let split = cell == 0 ? 0.72 : 0.5
            let rr = R * rng.range(0.9, 1)
            func p(_ a: Double, _ r: Double) -> (Double, Double) { (fcx + cos(a) * r, fcy - sin(a) * r) }
            c.beginPath()
            var q = p(a0, R * 0.1); c.moveTo(q.0, q.1)
            q = p(a0 + (a1 - a0) * 0.05, R * split); c.lineTo(q.0, q.1)
            q = p(am - (a1 - a0) * 0.12, rr); c.lineTo(q.0, q.1)
            q = p(am, rr * 0.88); c.lineTo(q.0, q.1)
            q = p(am + (a1 - a0) * 0.12, rr); c.lineTo(q.0, q.1)
            q = p(a1 - (a1 - a0) * 0.05, R * split); c.lineTo(q.0, q.1)
            q = p(a1, R * 0.1); c.lineTo(q.0, q.1)
            c.closePath()
            c.fill(gray(i % 2 == 1 ? 0.88 : 0.98))
        }
    case .bigleaf:
        let L = h * 0.9, W = w * 0.42
        c.save()
        c.translate(cx, by)
        let shape: Shape = cell == 0 ? .cordate : cell == 2 ? .round : .ovate
        if cell == 1 {
            c.beginPath()
            c.moveTo(0, -L * 0.2)
            c.bezierTo(W * 0.6, -L * 0.05, W * 1.0, -L * 0.15, W * 0.55, -4)
            c.bezierTo(W * 1.3, -L * 0.45, W * 0.6, -L * 0.85, 0, -L)
            c.bezierTo(-W * 0.6, -L * 0.85, -W * 1.3, -L * 0.45, -W * 0.55, -4)
            c.bezierTo(-W * 1.0, -L * 0.15, -W * 0.6, -L * 0.05, 0, -L * 0.2)
            c.closePath()
            c.fill(gray(0.9))
        } else if cell == 3 {
            leafPath(c, .oak, L, W * 1.05)
            c.fill(gray(0.9))
        } else {
            leafPath(c, shape, L, W)
            c.fill(gray(0.92))
        }
        c.beginPath()
        c.moveTo(0, 0)
        c.lineTo(0, -L * 0.9)
        c.strokePath(gray(0.62, 0.9), 3)
        for i in 1..<8 {
            let yy = -L * (0.1 + Double(i) * 0.1)
            for s in [-1.0, 1.0] {
                c.beginPath()
                c.moveTo(0, yy)
                c.quadTo(s * W * 0.45, yy - L * 0.05, s * W * 0.7 * sin(.pi * Double(i) / 8.5), yy - L * 0.16)
                c.strokePath(gray(0.62, 0.9), 1.5)
            }
        }
        c.restore()
    case .banana:
        let L = h - 12, W = w * 0.44
        c.save()
        c.translate(cx, by)
        c.beginPath()
        c.moveTo(-W * 0.25, 0)
        c.bezierTo(-W * 1.05, -L * 0.1, -W * 1.05, -L * 0.85, 0, -L)
        c.bezierTo(W * 1.05, -L * 0.85, W * 1.05, -L * 0.1, W * 0.25, 0)
        c.closePath()
        c.fill(gray(0.92))
        for i in 0..<40 {
            let yy = -L * (0.05 + Double(i) * 0.023)
            c.beginPath()
            c.moveTo(0, yy)
            c.lineTo(-W, yy - L * 0.06)
            c.moveTo(0, yy)
            c.lineTo(W, yy - L * 0.06)
            c.strokePath(gray(0.75, 0.6), 1)
        }
        stroke(c, [0, 0, 0, -L * 0.97], 5, 1)
        if cell == 0 {
            c.ctx.setBlendMode(.destinationOut)
            for _ in 0..<14 {
                let yy = -L * rng.range(0.1, 0.9)
                let s: Double = rng.chance(0.5) ? 1 : -1
                c.beginPath()
                c.moveTo(s * W * 1.1, yy - 3)
                c.lineTo(s * rng.range(5, W * 0.5), yy - L * 0.03)
                c.lineTo(s * W * 1.1, yy - 1)
                c.closePath()
                c.fill(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
            }
            c.ctx.setBlendMode(.normal)
        }
        c.restore()
    }
}

// MARK: - Flower atlases

private let YELLOW = rgba(232, 184, 48)

private func drawFlower(_ c: Canvas, _ kind: FlowerKind, _ cell: Int, _ x0: Double, _ y0: Double, _ w: Double, _ h: Double, _ rng: Rng) {
    let cx = x0 + w / 2, cy = y0 + h / 2
    switch kind {
    case .blossom:
        if cell == 0 || cell == 1 {
            let n = cell == 0 ? 34 : 7
            let R = w * 0.42
            for _ in 0..<n {
                let a = rng.range(0, .pi * 2), rr = R * rng.float().squareRoot() * (cell == 0 ? 1 : 0.75)
                let r = cell == 0 ? rng.range(14, 22) : rng.range(30, 40)
                let rot = rng.range(0, 6), v = rng.range(0.85, 1)
                petals(c, cx + cos(a) * rr, cy + sin(a) * rr, r, cell == 0 ? 5 : 6, rot, v, 0.85, 0)
                dot(c, cx + cos(a) * rr, cy + sin(a) * rr, r * 0.22, rgba(236, 204, 96))
            }
        } else if cell == 2 {
            for _ in 0..<5 {
                let sx = x0 + w * rng.range(0.2, 0.8), sy = y0 + h - 4
                let ex = x0 + w * rng.range(0.1, 0.9), ey = y0 + rng.range(8, 40)
                stroke(c, [sx, sy, ex, ey], 2.5, 0.3)
                for _ in 0..<26 {
                    let t = rng.range(0.15, 1)
                    let px = sx + (ex - sx) * t + rng.range(-7, 7), py = sy + (ey - sy) * t + rng.range(-5, 5)
                    let r = rng.range(4, 7)
                    dot(c, px, py, r, gray(rng.range(0.82, 1)))
                }
            }
        } else {
            for _ in 0..<8 {
                let a = rng.range(0, .pi * 2), rr = w * 0.3 * rng.float().squareRoot()
                let x = cx + cos(a) * rr, y = cy + sin(a) * rr, r = rng.range(28, 38)
                let rot = rng.range(0, 6), v = rng.range(0.88, 1)
                petals(c, x, y, r, 4, rot, v, 0.95, 0)
                dot(c, x, y, r * 0.2, rgba(176, 190, 96))
            }
        }
    case .daisy:
        if cell == 3 {
            for _ in 0..<9 {
                let a = rng.range(0, .pi * 2), rr = w * 0.3 * rng.float().squareRoot()
                let x = cx + cos(a) * rr, y = cy + sin(a) * rr, r = rng.range(24, 34)
                let rot = rng.range(0, 6), v = rng.range(0.85, 1)
                petals(c, x, y, r, 12, rot, v, 0.35, 0)
                dot(c, x, y, r * 0.3, YELLOW)
            }
            return
        }
        let R = w * 0.46
        petals(c, cx, cy, R, cell == 2 ? 22 : 16, rng.range(0, 1), 1, cell == 1 ? 0.3 : 0.32, 0)
        let cr = R * (cell == 1 ? 0.34 : 0.3)
        let base: [Double] = cell == 0 ? [236, 188, 40] : cell == 1 ? [176, 92, 30] : [58, 34, 20]
        c.beginPath()
        c.arc(cx, cy, cr, 0, .pi * 2)
        c.fillRadial(cx - cr * 0.3, cy - cr * 0.3, 0, cx, cy, cr,
                     [(0, rgba(min(255, base[0] + 20), min(255, base[1] + 20), min(255, base[2] + 10))), (1, rgba(base[0] * 0.7, base[1] * 0.7, base[2] * 0.7))])
    case .cluster:
        let R = w * 0.42
        if cell == 0 {
            for _ in 0..<18 {
                let a = rng.range(0, .pi * 2), rr = R * rng.float().squareRoot()
                let x = cx + cos(a) * rr, y = cy + sin(a) * rr
                let r = rng.range(18, 26), rot = rng.range(0, 6), v = rng.range(0.84, 1)
                petals(c, x, y, r, 5, rot, v, 0.9, 0.18)
            }
        } else if cell == 1 {
            for _ in 0..<260 {
                let a = rng.range(0, .pi * 2), rr = R * rng.float().squareRoot() * (0.8 + 0.2 * sin(a * 4))
                let r = rng.range(4, 7), rot = rng.range(0, 6), v = rng.range(0.78, 1)
                petals(c, cx + cos(a) * rr, cy + sin(a) * rr, r, 5, rot, v, 0.7, 0)
            }
        } else if cell == 2 {
            for _ in 0..<22 {
                let a = rng.range(0, .pi * 2), rr = R * rng.float().squareRoot()
                let x = cx + cos(a) * rr, y = cy + sin(a) * rr
                c.save()
                c.translate(x, y)
                c.rotate(rng.range(-0.8, 0.8) + .pi)
                leafPath(c, .obovate, rng.range(22, 32), 9)
                c.fill(gray(rng.range(0.82, 1)))
                c.restore()
            }
        } else {
            for _ in 0..<7 {
                let a = rng.range(0, .pi * 2), rr = R * 0.7 * rng.float().squareRoot()
                let hx = cx + cos(a) * rr, hy = cy + sin(a) * rr, hr = rng.range(26, 36)
                for _ in 0..<40 {
                    let b = rng.range(0, .pi * 2), q = hr * rng.float().squareRoot()
                    let r = rng.range(3, 5.5)
                    dot(c, hx + cos(b) * q, hy + sin(b) * q, r, gray((0.75 + 0.25 * (1 - q / hr)) * rng.range(0.9, 1)))
                }
            }
        }
    case .spike:
        let top = y0 + 8, bot = y0 + h - 4
        stroke(c, [cx, bot, cx, top], 3, 0.4)
        let start = cell == 3 ? 0.45 : cell == 2 ? 0.35 : 0.5
        let sTop = top, sBot = top + (bot - top) * start
        if cell == 2 {
            for i in 0..<26 {
                let t = Double(i) / 26
                let y = sTop + (sBot - sTop) * t
                let L = w * 0.42 * (0.25 + 0.75 * t)
                for s in [-1.0, 1.0] {
                    stroke(c, [cx, y, cx + s * L, y - 6], 1, 0.6)
                    for j in 0..<6 {
                        dot(c, cx + s * L * (Double(j + 1) / 6), y - 6 * (Double(j + 1) / 6), 2.6, gray(rng.range(0.8, 1)))
                    }
                }
            }
        } else {
            let n = cell == 0 ? 70 : cell == 3 ? 160 : 60
            for i in 0..<n {
                let t = rng.float()
                let y = sTop + (sBot - sTop) * t
                let halfW = cell == 3 ? w * 0.34 : cell == 0 ? w * 0.18 * (0.5 + 0.5 * t) : w * 0.3 * (0.4 + 0.6 * t)
                let x = cx + rng.range(-1, 1) * halfW
                if cell == 3 {
                    let dy = rng.range(2, 8)
                    stroke(c, [cx, y, x, y + dy], 2.2, rng.range(0.8, 1))
                } else if cell == 0 && (i % 10) < 3 {
                    continue
                } else {
                    let r = cell == 0 ? rng.range(4, 6) : rng.range(6, 9)
                    let rot = rng.range(0, 6), v = rng.range(0.8, 1)
                    petals(c, x, y, r, 5, rot, v, 0.8, 0)
                }
            }
        }
    case .ball:
        let R = w * 0.44
        if cell == 0 || cell == 3 {
            if cell == 3 {
                for ring in stride(from: 5, through: 1, by: -1) {
                    let rr = R * Double(ring) / 5
                    let n = 3 + ring * 2
                    for i in 0..<n {
                        let a = Double(i) / Double(n) * .pi * 2 + Double(ring)
                        c.beginPath()
                        c.ellipse(cx + cos(a) * rr * 0.45, cy + sin(a) * rr * 0.45, rr * 0.6, rr * 0.45, a)
                        c.fill(gray(0.6 + Double(ring) * 0.08))
                    }
                }
            } else {
                for _ in 0..<110 {
                    let a = rng.range(0, .pi * 2), rr = R * rng.float().squareRoot()
                    let x = cx + cos(a) * rr, y = cy + sin(a) * rr
                    let shade = 0.75 + 0.25 * (1 - (x - cx + y - cy + 2 * R) / (4 * R))
                    let r = rng.range(9, 13), rot = rng.range(0, 6)
                    petals(c, x, y, r, 4, rot, shade, 0.95, 0.15)
                }
            }
        } else if cell == 1 {
            for _ in 0..<200 {
                let t = rng.float().squareRoot()
                let y = y0 + 10 + (h - 30) * t
                let half = w * 0.4 * t
                let x = cx + rng.range(-1, 1) * half
                let r = rng.range(6, 9), rot = rng.range(0, 6), v = rng.range(0.78, 1) * (0.85 + 0.15 * (1 - t))
                petals(c, x, y, r, 4, rot, v, 0.9, 0)
            }
        } else {
            for _ in 0..<46 {
                let a = rng.range(0, .pi * 2), rr = R * rng.range(0.55, 1)
                let x = cx + cos(a) * rr, y = cy + sin(a) * rr
                stroke(c, [cx, cy, x, y], 1.2, 0.55)
                let r = rng.range(8, 12), rot = rng.range(0, 6), v = rng.range(0.85, 1)
                petals(c, x, y, r, 6, rot, v, 0.5, 0)
            }
        }
    case .trumpet:
        let R = w * 0.45
        if cell == 3 {
            // Bird of paradise: beak and crest.
            c.beginPath()
            c.moveTo(x0 + w * 0.08, cy + 10)
            c.quadTo(cx, cy + 30, x0 + w * 0.9, cy + 4)
            c.lineTo(x0 + w * 0.9, cy + 14)
            c.quadTo(cx, cy + 46, x0 + w * 0.08, cy + 14)
            c.fill(gray(0.45))
            for i in 0..<4 {
                c.save()
                c.translate(cx + 10, cy + 8)
                c.rotate(-0.5 - Double(i) * 0.28)
                leafPath(c, .lance, R * 1.05, R * 0.16)
                c.fill(gray(0.95))
                c.restore()
            }
            c.save()
            c.translate(cx + 6, cy + 8)
            c.rotate(-0.25)
            leafPath(c, .lance, R * 0.8, R * 0.1)
            c.fill(rgba(60, 70, 170))
            c.restore()
            return
        }
        let n = cell == 0 ? 6 : cell == 1 ? 5 : 8
        petals(c, cx, cy, R, n, rng.range(0, 1), 1, cell == 0 ? 0.42 : cell == 1 ? 0.95 : 0.6, 0)
        c.beginPath()
        c.arc(cx, cy, R * 0.45, 0, .pi * 2)
        c.fillRadial(cx, cy, 0, cx, cy, R * 0.45, [(0, gray(cell == 1 ? 0.35 : 0.6)), (1, gray(1, 0))])
        if cell == 1 { stroke(c, [cx, cy, cx + R * 0.5, cy - R * 0.4], 4, 0.95) } else { dot(c, cx, cy, R * 0.08, YELLOW) }
    case .plume:
        let top = y0 + 8, bot = y0 + h - 4
        let pBot = top + (bot - top) * (cell == 2 ? 0.7 : 0.55)
        stroke(c, [cx, bot, cx, top], 2, 0.6)
        if cell == 0 {
            for _ in 0..<28 {
                let a = rng.range(-0.35, 0.35)
                let L = (pBot - top) * rng.range(0.6, 1)
                let sy = pBot - rng.range(0, 30)
                let jx = rng.range(-6, 6)
                stroke(c, [cx, sy, cx + sin(a) * L * 0.6 + jx, sy - L * 0.5, cx + sin(a) * L, sy - L], 2, rng.range(0.75, 1))
            }
        } else if cell == 1 {
            for _ in 0..<120 {
                let y = top + (pBot - top) * rng.float()
                let x = cx + rng.range(-1, 1) * w * 0.09
                let r = rng.range(2, 4)
                dot(c, x, y, r, gray(rng.range(0.75, 1)))
            }
        } else if cell == 2 {
            for _ in 0..<40 {
                let y = top + (pBot - top) * rng.float()
                let L = w * 0.45 * rng.range(0.4, 1)
                let s: Double = rng.chance(0.5) ? 1 : -1
                stroke(c, [cx, y + 10, cx + s * L, y], 0.9, 0.7, 0.9)
                for _ in 0..<5 {
                    let x = cx + s * L * rng.range(0.3, 1), yy = y + rng.range(-6, 8)
                    dot(c, x, yy, 1.8, gray(rng.range(0.8, 1)))
                }
            }
        } else {
            for _ in 0..<260 {
                let y = top + (pBot - top) * rng.float()
                let a = rng.range(0, .pi * 2)
                stroke(c, [cx, y, cx + cos(a) * w * 0.3, y + sin(a) * 6 - 6], 1.1, rng.range(0.75, 1))
            }
        }
    }
}

// MARK: - Pixel helpers

private let srgbToLinear: [Double] = (0..<256).map { i in
    let x = Double(i) / 255
    return x < 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4)
}
private func linearToSrgb(_ v: Double) -> UInt8 {
    let x = max(0, min(1, v))
    let s = x < 0.0031308 ? x * 12.92 : 1.055 * pow(x, 1 / 2.4) - 0.055
    return UInt8((s * 255).rounded())
}

struct MipLevel {
    var w: Int
    var h: Int
    var data: [UInt8]
}

/// Gives fully transparent texels the average opaque color so filtering never bleeds black.
private func fillTransparent(_ d: inout [UInt8]) {
    d.withUnsafeMutableBufferPointer { p in
        var r = 0, g = 0, b = 0, n = 0
        var i = 0
        while i < p.count {
            if p[i + 3] > 128 { r += Int(p[i]); g += Int(p[i + 1]); b += Int(p[i + 2]); n += 1 }
            i += 4
        }
        guard n > 0 else { return }
        let ar = UInt8(r / n), ag = UInt8(g / n), ab = UInt8(b / n)
        i = 0
        while i < p.count {
            if p[i + 3] < 8 { p[i] = ar; p[i + 1] = ag; p[i + 2] = ab }
            i += 4
        }
    }
}

/// Alpha-weighted 2x box downsample (colors stay in sRGB bytes, as the web version does).
private func downsample(_ src: [Float], _ cw: Int, _ ch: Int) -> ([Float], Int, Int) {
    let nw = max(1, cw >> 1), nh = max(1, ch >> 1)
    var dst = [Float](repeating: 0, count: nw * nh * 4)
    src.withUnsafeBufferPointer { s in
        dst.withUnsafeMutableBufferPointer { d in
            for y in 0..<nh {
                for x in 0..<nw {
                    var r: Float = 0, g: Float = 0, b: Float = 0, a: Float = 0, pr: Float = 0, pg: Float = 0, pb: Float = 0
                    for dy in 0..<2 {
                        let sy = min(ch - 1, y * 2 + dy)
                        for dx in 0..<2 {
                            let k = (sy * cw + min(cw - 1, x * 2 + dx)) * 4
                            let al = s[k + 3]
                            r += s[k] * al; g += s[k + 1] * al; b += s[k + 2] * al; a += al
                            pr += s[k]; pg += s[k + 1]; pb += s[k + 2]
                        }
                    }
                    let k = (y * nw + x) * 4
                    if a > 1e-4 { d[k] = r / a; d[k + 1] = g / a; d[k + 2] = b / a } else { d[k] = pr / 4; d[k + 1] = pg / 4; d[k + 2] = pb / 4 }
                    d[k + 3] = a / 4
                }
            }
        }
    }
    return (dst, nw, nh)
}

private func toBytes(_ f: [Float], alphaScale: Float = 1) -> [UInt8] {
    var out = [UInt8](repeating: 0, count: f.count)
    f.withUnsafeBufferPointer { s in
        out.withUnsafeMutableBufferPointer { o in
            var i = 0
            while i < s.count {
                o[i] = UInt8(max(0, min(255, s[i] * 255 + 0.5)))
                o[i + 1] = UInt8(max(0, min(255, s[i + 1] * 255 + 0.5)))
                o[i + 2] = UInt8(max(0, min(255, s[i + 2] * 255 + 0.5)))
                o[i + 3] = UInt8(max(0, min(255, min(1, s[i + 3] * alphaScale) * 255 + 0.5)))
                i += 4
            }
        }
    }
    return out
}

/// Alpha histogram (1024 bins) for fast coverage queries.
private func alphaHistogram(_ a: [Float]) -> [Int] {
    var h = [Int](repeating: 0, count: 1025)
    a.withUnsafeBufferPointer { s in
        var i = 3
        while i < s.count {
            h[Int(max(0, min(1, s[i])) * 1024)] += 1
            i += 4
        }
    }
    return h
}

/// Fraction of texels with alpha * scale >= 0.5, from a histogram.
private func coverage(_ h: [Int], _ scale: Float, _ total: Int) -> Float {
    let start = min(1025, max(0, Int((0.5 / scale * 1024).rounded(.up))))
    var n = 0
    for i in start..<1025 { n += h[i] }
    return Float(n) / Float(max(1, total))
}

/// Full mip chain. With `coverage`, each level's alpha is rescaled so the fraction of texels
/// passing the 0.5 alpha test matches level 0 (keeps foliage dense at a distance).
private func buildMips(_ base: [UInt8], _ w: Int, _ h: Int, coverage cov: Bool) -> [MipLevel] {
    var mips = [MipLevel(w: w, h: h, data: base)]
    var src = base.map { Float($0) * (1 / 255) }
    let target = cov ? coverage(alphaHistogram(src), 1, w * h) : 0
    var cw = w, ch = h
    while cw > 1 || ch > 1 {
        let (dst, nw, nh) = downsample(src, cw, ch)
        var scale: Float = 1
        if cov && target > 0 {
            let hist = alphaHistogram(dst)
            var lo: Float = 1, hi: Float = 4
            for _ in 0..<12 {
                let mid = (lo + hi) / 2
                if coverage(hist, mid, nw * nh) < target { lo = mid } else { hi = mid }
            }
            scale = (lo + hi) / 2
        }
        mips.append(MipLevel(w: nw, h: nh, data: toBytes(dst, alphaScale: scale)))
        src = dst
        cw = nw
        ch = nh
    }
    return mips
}

// MARK: - Texture upload

@MainActor
enum PlantTextureUpload {
    private static let device = MTLCreateSystemDefaultDevice()
    private static let queue = device?.makeCommandQueue()

    /// Uploads an sRGB RGBA8 mip chain as a RealityKit texture.
    static func texture(_ mips: [MipLevel]) -> TextureResource? {
        guard let device, let queue, let first = mips.first else { return nil }
        let desc = LowLevelTexture.Descriptor(pixelFormat: .rgba8Unorm_srgb, width: first.w, height: first.h, mipmapLevelCount: mips.count, textureUsage: [.shaderRead])
        guard let llt = try? LowLevelTexture(descriptor: desc) else { return nil }
        let sd = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm_srgb, width: first.w, height: first.h, mipmapped: mips.count > 1)
        sd.mipmapLevelCount = mips.count
        sd.storageMode = .shared
        sd.usage = [.shaderRead]
        guard let staging = device.makeTexture(descriptor: sd) else { return nil }
        for (i, m) in mips.enumerated() {
            m.data.withUnsafeBytes { raw in
                staging.replace(region: MTLRegionMake2D(0, 0, m.w, m.h), mipmapLevel: i, withBytes: raw.baseAddress!, bytesPerRow: m.w * 4)
            }
        }
        guard let cb = queue.makeCommandBuffer() else { return nil }
        let target = llt.replace(using: cb)
        guard let blit = cb.makeBlitCommandEncoder() else { return nil }
        for i in 0..<mips.count {
            blit.copy(from: staging, sourceSlice: 0, sourceLevel: i, sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0), sourceSize: MTLSize(width: mips[i].w, height: mips[i].h, depth: 1),
                      to: target, destinationSlice: 0, destinationLevel: i, destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0))
        }
        blit.endEncoding()
        cb.commit()
        return try? TextureResource(from: llt)
    }
}

// MARK: - Public textures

/// Brightness levels baked into atlas textures, as fractions of `ATLAS_BMAX`.
let ATLAS_LEVELS: [Double] = (0..<8).map { i in 0.36 * pow(1.25 / 0.36, Double(i) / 7) }
let ATLAS_BMAX = 1.25
/// Sub-atlas grid in the final texture.
let ATLAS_GRID = (cols: 4, rows: 2)

@MainActor
enum PlantTextures {
    private static var cache: [String: TextureResource] = [:]
    /// Sub-atlas size in pixels (the drawing is 512 px, as on the web).
    static var subSize = 256
    /// Debug: when set, each generated atlas is also written there as a PNG.
    static var debugDumpDirectory: URL?

    private static func dump(_ name: String, _ px: [UInt8], _ w: Int, _ h: Int) {
        guard let dir = debugDumpDirectory else { return }
        guard let provider = CGDataProvider(data: Data(px) as CFData),
              let img = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue), provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent),
              let dest = CGImageDestinationCreateWithURL(dir.appendingPathComponent(name + ".png") as CFURL, "public.png" as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(dest, img, nil)
        CGImageDestinationFinalize(dest)
    }

    private static func atlasPixels(_ layout: AtlasLayout, _ seed: String, _ draw: (Canvas, Int, Double, Double, Double, Double, Rng) -> Void) -> [UInt8] {
        let N = Int(ATLAS_SIZE)
        guard let c = Canvas(N, N) else { return [] }
        let cw = Double(N) / Double(layout.cols), ch = Double(N) / Double(layout.rows)
        for i in 0..<(layout.cols * layout.rows) {
            let x = Double(i % layout.cols) * cw, y = Double(i / layout.cols) * ch
            c.save()
            c.ctx.clip(to: CGRect(x: x, y: y, width: cw, height: ch))
            draw(c, i, x, y, cw, ch, Rng(seed + String(i)))
            c.restore()
        }
        var px = c.pixels()
        fillTransparent(&px)
        return px
    }

    /// Builds the 8-level brightness atlas from a 512 px gray atlas.
    private static func levelAtlas(_ gray: [UInt8], name: String) -> TextureResource? {
        let N = Int(ATLAS_SIZE)
        var f = gray.map { Float($0) * (1 / 255) }
        let target = coverage(alphaHistogram(f), 1, N * N)
        var w = N, h = N
        while w > subSize {
            (f, w, h) = downsample(f, w, h)
        }
        // Keep the drawing's alpha-test coverage at the reduced size (thin needles and grass).
        var alphaScale: Float = 1
        if w < N && target > 0 {
            let hist = alphaHistogram(f)
            var lo: Float = 1, hi: Float = 4
            for _ in 0..<12 {
                let mid = (lo + hi) / 2
                if coverage(hist, mid, w * h) < target { lo = mid } else { hi = mid }
            }
            alphaScale = (lo + hi) / 2
        }
        let sub = w
        let W = sub * ATLAS_GRID.cols, H = sub * ATLAS_GRID.rows
        var out = [UInt8](repeating: 0, count: W * H * 4)
        let src = toBytes(f, alphaScale: alphaScale)
        src.withUnsafeBufferPointer { sp in
            out.withUnsafeMutableBufferPointer { op in
                for (li, lv) in ATLAS_LEVELS.enumerated() {
                    let k = lv / ATLAS_BMAX
                    var lut = [UInt8](repeating: 0, count: 256)
                    for i in 0..<256 { lut[i] = linearToSrgb(srgbToLinear[i] * k) }
                    let ox = (li % ATLAS_GRID.cols) * sub, oy = (li / ATLAS_GRID.cols) * sub
                    lut.withUnsafeBufferPointer { l in
                        for y in 0..<sub {
                            for x in 0..<sub {
                                let s = (y * sub + x) * 4
                                let d = ((oy + y) * W + ox + x) * 4
                                op[d] = l[Int(sp[s])]
                                op[d + 1] = l[Int(sp[s + 1])]
                                op[d + 2] = l[Int(sp[s + 2])]
                                op[d + 3] = sp[s + 3]
                            }
                        }
                    }
                }
            }
        }
        dump(name, out, W, H)
        return PlantTextureUpload.texture(buildMips(out, W, H, coverage: true))
    }

    static func leaf(_ kind: LeafKind) -> TextureResource? {
        let key = "leaf:" + kind.rawValue
        if let t = cache[key] { return t }
        let px = atlasPixels(leafLayout(kind), "leaf-" + kind.rawValue) { c, cell, x, y, w, h, rng in drawLeaf(c, kind, cell, x, y, w, h, rng) }
        let t = levelAtlas(px, name: key.replacingOccurrences(of: ":", with: "-"))
        cache[key] = t
        return t
    }

    static func flower(_ kind: FlowerKind) -> TextureResource? {
        let key = "flower:" + kind.rawValue
        if let t = cache[key] { return t }
        let px = atlasPixels(flowerLayout(kind), "flower-" + kind.rawValue) { c, cell, x, y, w, h, rng in drawFlower(c, kind, cell, x, y, w, h, rng) }
        let t = levelAtlas(px, name: key.replacingOccurrences(of: ":", with: "-"))
        cache[key] = t
        return t
    }

    static func bark(_ kind: BarkKind) -> TextureResource? {
        let key = "bark:" + kind.rawValue
        if let t = cache[key] { return t }
        let N = 128
        var out = [UInt8](repeating: 255, count: N * N * 4)
        let vn = ValueNoise2D(77)
        let wn = Worley2D(6, 5)
        for y in 0..<N {
            for x in 0..<N {
                let u = Double(x) / Double(N), v = Double(y) / Double(N)
                var val = 0.85
                switch kind {
                case .rough:
                    let n = vn.fbm(u * 8, v * 2, 4, 8)
                    let ridge = 1 - abs(n - 0.5) * 2
                    val = 0.5 + 0.5 * pow(ridge, 0.6) - 0.12 * vn.noise(u * 16, v * 16, 16)
                case .smooth:
                    val = 0.82 + 0.15 * vn.fbm(u * 4, v * 4, 3, 4) - (vn.noise(u * 6, v * 40, 6) > 0.86 ? 0.25 : 0)
                case .birch:
                    let lent = vn.noise(u * 5, v * 36, 5)
                    val = 0.95 - (lent > 0.8 ? 0.75 : 0) - (vn.fbm(u * 3, v * 3, 3, 3) > 0.68 ? 0.55 : 0)
                case .mottled:
                    let (f1, _, id) = wn.sample(u, v)
                    let tone = [0.62, 0.8, 0.95, 0.72][id % 4]
                    val = tone - 0.12 * min(1, f1) + 0.06 * vn.noise(u * 12, v * 12, 12)
                case .palmRing:
                    let ring = abs((v * 8).truncatingRemainder(dividingBy: 1) - 0.5) * 2
                    val = 0.62 + 0.3 * pow(ring, 0.4) + 0.08 * vn.noise(u * 24, v * 3, 24)
                case .palmBoot:
                    let a = (u * 6 + v * 6).truncatingRemainder(dividingBy: 1), b = (u * 6 - v * 6 + 10).truncatingRemainder(dividingBy: 1)
                    let d = min(abs(a - 0.5), abs(b - 0.5)) * 2
                    val = 0.45 + 0.5 * min(1, d * 1.6) + 0.06 * vn.noise(u * 20, v * 20, 20)
                case .fibrous:
                    val = 0.5 + 0.45 * vn.fbm(u * 24, v * 4, 3, 24) * (0.8 + 0.2 * vn.noise(u * 50, v * 50, 50))
                }
                let c = UInt8(max(0, min(255, (val * 255).rounded())))
                let k = (y * N + x) * 4
                out[k] = c; out[k + 1] = c; out[k + 2] = c
            }
        }
        let t = PlantTextureUpload.texture(buildMips(out, N, N, coverage: false))
        cache[key] = t
        return t
    }

    static func shell(_ kind: ShellKind) -> TextureResource? {
        let key = "shell:" + kind.rawValue
        if let t = cache[key] { return t }
        let N = 256
        guard let c = Canvas(N, N) else { return nil }
        c.ctx.setFillColor(gray(0.28))
        c.ctx.fill(CGRect(x: 0, y: 0, width: N, height: N))
        let rng = Rng("shell-" + kind.rawValue)
        let n = kind == .leaf ? 900 : 2200
        for _ in 0..<n {
            let x = rng.range(0, Double(N)), y = rng.range(0, Double(N))
            let ang = rng.range(0, .pi * 2)
            let v = rng.range(0.55, 1)
            for ox in [-N, 0, N] {
                for oy in [-N, 0, N] {
                    let px = x + Double(ox), py = y + Double(oy)
                    if px < -20 || py < -20 || px > Double(N + 20) || py > Double(N + 20) { continue }
                    c.save()
                    c.translate(px, py)
                    c.rotate(ang)
                    if kind == .leaf { fillLeaf(c, .ovate, 13, 6, v, vein: false) } else { stroke(c, [0, 0, 0, -9], 1.6, v) }
                    c.restore()
                }
            }
        }
        var px = c.pixels()
        for i in stride(from: 3, to: px.count, by: 4) { px[i] = 255 }
        let t = PlantTextureUpload.texture(buildMips(px, N, N, coverage: false))
        cache[key] = t
        return t
    }

    /// Small color ramp texture for solid parts: row j holds hue j from black to its brightest.
    static func ramp(_ rows: [RGB]) -> TextureResource? {
        let W = 64, H = max(1, rows.count)
        var out = [UInt8](repeating: 255, count: W * H * 4)
        for (j, c) in rows.enumerated() {
            for x in 0..<W {
                let t = Double(x) / Double(W - 1)
                let k = (j * W + x) * 4
                out[k] = linearToSrgb(c.x * t)
                out[k + 1] = linearToSrgb(c.y * t)
                out[k + 2] = linearToSrgb(c.z * t)
            }
        }
        return PlantTextureUpload.texture([MipLevel(w: W, h: H, data: out)])
    }
}
