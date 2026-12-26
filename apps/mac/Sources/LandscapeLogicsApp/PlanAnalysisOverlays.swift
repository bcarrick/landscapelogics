// 2D Plan Engineering & Compliance Overlays for PlanCanvas:
// 1) Sun-Hours Shade Map (translucent smooth raster heatmap over the site)
// 2) Drainage Flow Arrows (slope-colored downhill vectors, ponding depressions, foundation warnings)
// 3) Property-Line Setback Envelope (hatched buffer zone, dashed buildable line, encroachment callouts)

import AppKit
import LandscapeLogicsCore

extension PlanCanvas {

    // MARK: - Sun-Hours Shade Map Overlay

    func drawSunHoursOverlay(_ ctx: CGContext) {
        guard showSunHoursOverlay, !printMode else { return }
        let map = ensureSunHoursMap()
        guard let cgImage = ensureSunHoursImage(for: map) else { return }
        let b = map.bounds
        let p0 = toView(Vec2(b.minX, b.minY))
        let p1 = toView(Vec2(b.maxX, b.maxY))
        let rect = CGRect(x: p0.x, y: p0.y, width: p1.x - p0.x, height: p1.y - p0.y)
        ctx.saveGState()
        ctx.interpolationQuality = .high
        ctx.setAlpha(0.46)
        ctx.draw(cgImage, in: rect)
        ctx.restoreGState()
    }

    private func ensureSunHoursMap() -> SunHoursMap {
        let key = SunCacheKey(site: project.site, objects: project.objects, season: sunOverlaySeason)
        if let cached = cachedSunMap, cachedSunKey == key { return cached }
        let computed = SiteAnalysis.computeSunHours(project, site: SiteModel(project), season: sunOverlaySeason, resolution: 44)
        cachedSunKey = key
        cachedSunMap = computed
        cachedSunImage = nil
        return computed
    }

    private func ensureSunHoursImage(for map: SunHoursMap) -> CGImage? {
        if let img = cachedSunImage { return img }
        let w = map.nx, h = map.ny
        guard w > 0, h > 0, map.hours.count == w * h else { return nil }
        var rgba = [UInt8](repeating: 0, count: w * h * 4)
        for iy in 0..<h {
            // CGImage top row = maxY (y-down raster vs y-up plan coordinates)
            let srcRow = h - 1 - iy
            for ix in 0..<w {
                let hrs = map.hours[srcRow * w + ix]
                let (r, g, b, a) = Self.sunColor(hours: hrs)
                let idx = (iy * w + ix) * 4
                rgba[idx] = r
                rgba[idx + 1] = g
                rgba[idx + 2] = b
                rgba[idx + 3] = a
            }
        }
        guard let provider = CGDataProvider(data: Data(rgba) as CFData) else { return nil }
        let img = CGImage(
            width: w,
            height: h,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: w * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: true,
            intent: .defaultIntent
        )
        cachedSunImage = img
        return img
    }

    private static func sunColor(hours: Double) -> (UInt8, UInt8, UInt8, UInt8) {
        // 0h Deep Shade (#26378A) -> 3h Part Shade (#298FA3) -> 5h Part Sun (#F0A62E) -> 7h+ Full Sun (#FAE03D)
        let t = max(0, min(1, hours / 8.0))
        let stops: [(Double, Double, Double, Double)] = [
            (0.00, 38, 55, 138),
            (0.32, 41, 143, 163),
            (0.62, 240, 166, 46),
            (1.00, 250, 224, 61),
        ]
        var i = 0
        while i < stops.count - 2 && t > stops[i + 1].0 { i += 1 }
        let a = stops[i], b = stops[i + 1]
        let f = max(0, min(1, (t - a.0) / max(1e-6, b.0 - a.0)))
        let r = UInt8((a.1 + (b.1 - a.1) * f).rounded())
        let g = UInt8((a.2 + (b.2 - a.2) * f).rounded())
        let bl = UInt8((a.3 + (b.3 - a.3) * f).rounded())
        return (r, g, bl, 220)
    }

    // MARK: - Drainage Flow Arrows Overlay

    func drawDrainageOverlay(_ ctx: CGContext) {
        guard showDrainageOverlay, !printMode else { return }
        let drain = ensureDrainageAnalysis()
        ctx.saveGState()

        // 1. Ponding depressions (concentric blue rings)
        for pond in drain.pondingZones {
            let c = toView(pond.center)
            let r = max(14, CGFloat(pond.radiusM) * scale)
            ctx.setFillColor(NSColor.systemBlue.withAlphaComponent(0.16).cgColor)
            ctx.fillEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
            ctx.setStrokeColor(NSColor.systemBlue.withAlphaComponent(0.85).cgColor)
            ctx.setLineWidth(1.4)
            ctx.setLineDash(phase: 0, lengths: [4, 3])
            ctx.strokeEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
            ctx.setLineDash(phase: 0, lengths: [])
            drawOverlayPill(ctx, text: "LOW / PONDING", at: CGPoint(x: c.x, y: c.y), fill: NSColor.systemBlue.withAlphaComponent(0.88))
        }

        // 2. Downhill flow arrows
        let arrowLen = max(12.0, min(26.0, Double(scale) * 1.15))
        for arrow in drain.arrows {
            let c = toView(arrow.position)
            let col: NSColor = {
                switch arrow.severity {
                case .flat: NSColor(white: 0.42, alpha: 0.65)
                case .ideal: NSColor.systemBlue.withAlphaComponent(0.88)
                case .brisk: NSColor.systemOrange.withAlphaComponent(0.92)
                case .steep: NSColor.systemRed.withAlphaComponent(0.95)
                }
            }()

            if arrow.severity == .flat {
                ctx.setFillColor(col.cgColor)
                ctx.fillEllipse(in: CGRect(x: c.x - 2.5, y: c.y - 2.5, width: 5, height: 5))
                continue
            }

            let dx = CGFloat(arrow.direction.x)
            let dy = CGFloat(arrow.direction.y)
            let len = CGFloat(arrowLen * (arrow.severity == .steep ? 1.15 : 1.0))
            let tail = CGPoint(x: c.x - dx * len * 0.45, y: c.y - dy * len * 0.45)
            let head = CGPoint(x: c.x + dx * len * 0.55, y: c.y + dy * len * 0.55)

            ctx.setStrokeColor(col.cgColor)
            ctx.setLineWidth(arrow.severity == .steep ? 2.1 : 1.6)
            ctx.setLineCap(.round)
            ctx.move(to: tail)
            ctx.addLine(to: head)
            ctx.strokePath()

            // Crisp arrowhead
            let headLen: CGFloat = 5.5
            let px = -dy, py = dx
            let wing1 = CGPoint(x: head.x - dx * headLen + px * headLen * 0.58, y: head.y - dy * headLen + py * headLen * 0.58)
            let wing2 = CGPoint(x: head.x - dx * headLen - px * headLen * 0.58, y: head.y - dy * headLen - py * headLen * 0.58)
            ctx.setFillColor(col.cgColor)
            ctx.move(to: head)
            ctx.addLine(to: wing1)
            ctx.addLine(to: wing2)
            ctx.closePath()
            ctx.fillPath()
        }

        // 3. Foundation drainage warnings
        for warn in drain.foundationWarnings {
            let p = toView(warn.point)
            let lbl = String(format: "⚠ SLOPE TOWARD HOUSE (%.1f%%)", warn.slopePercent)
            drawOverlayPill(ctx, text: lbl, at: p, fill: NSColor.systemRed.withAlphaComponent(0.92))
        }

        ctx.restoreGState()
    }

    private func ensureDrainageAnalysis() -> DrainageAnalysis {
        let key = DrainageCacheKey(terrain: project.terrain, site: project.site, objects: project.objects)
        if let cached = cachedDrainage, cachedDrainageKey == key { return cached }
        let computed = SiteAnalysis.computeDrainage(project, site: SiteModel(project), gridResolution: 18)
        cachedDrainageKey = key
        cachedDrainage = computed
        return computed
    }

    // MARK: - Property-Line Setback Envelope Overlay

    func drawSetbacksOverlay(_ ctx: CGContext) {
        guard showSetbacksOverlay, !printMode else { return }
        let rep = SiteCompliance.analyze(project, site: SiteModel(project))
        let env = rep.setbacks

        ctx.saveGState()

        // Tint the setback buffer band (outer lot minus inner buildable polygon via even-odd fill)
        let outerPath = CGMutablePath()
        outerPath.addPath(cgPath(env.lotPolygon, closed: true))
        outerPath.addPath(cgPath(env.buildablePolygon, closed: true))
        ctx.addPath(outerPath)
        ctx.setFillColor(NSColor.systemRed.withAlphaComponent(0.08).cgColor)
        ctx.fillPath(using: .evenOdd)

        // Dashed buildable setback line
        ctx.addPath(cgPath(env.buildablePolygon, closed: true))
        ctx.setStrokeColor(NSColor.systemRed.withAlphaComponent(0.82).cgColor)
        ctx.setLineWidth(1.5)
        ctx.setLineDash(phase: 0, lengths: [7, 5])
        ctx.strokePath()
        ctx.setLineDash(phase: 0, lengths: [])

        // Label setback line along top edge
        let topMid = toView(Vec2(env.buildableRect.center.x, env.buildableRect.maxY))
        drawOverlayPill(ctx, text: "BUILDABLE SETBACK LINE", at: CGPoint(x: topMid.x, y: topMid.y + 10), fill: NSColor.systemRed.withAlphaComponent(0.82))

        // Flag violating points with crisp callout badges
        for v in env.violations {
            let vp = toView(v.worstPoint)
            ctx.setFillColor(NSColor.systemRed.cgColor)
            ctx.fillEllipse(in: CGRect(x: vp.x - 5, y: vp.y - 5, width: 10, height: 10))
            ctx.setStrokeColor(NSColor.white.cgColor)
            ctx.setLineWidth(1.4)
            ctx.strokeEllipse(in: CGRect(x: vp.x - 5, y: vp.y - 5, width: 10, height: 10))
            let over = LengthFormat.format(v.maxEncroachmentM, units: project.units)
            drawOverlayPill(ctx, text: "SETBACK: \(v.objectName) (+\(over))", at: CGPoint(x: vp.x, y: vp.y + 15), fill: NSColor.systemRed.withAlphaComponent(0.92))
        }

        ctx.restoreGState()
    }

    private func drawOverlayPill(_ ctx: CGContext, text: String, at center: CGPoint, fill: NSColor) {
        let attr = NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: 9.5, weight: .bold),
            .foregroundColor: NSColor.white,
        ])
        let sz = attr.size()
        let rect = CGRect(x: center.x - sz.width / 2 - 6, y: center.y - sz.height / 2 - 2.5, width: sz.width + 12, height: sz.height + 5)
        let path = CGPath(roundedRect: rect, cornerWidth: rect.height / 2, cornerHeight: rect.height / 2, transform: nil)
        ctx.saveGState()
        ctx.addPath(path)
        ctx.setFillColor(fill.cgColor)
        ctx.fillPath()
        attr.draw(at: CGPoint(x: rect.minX + 6, y: rect.minY + 2.5))
        ctx.restoreGState()
    }
}

struct SunCacheKey: Equatable {
    var site: Site
    var objects: [DesignObject]
    var season: SunSeason
}

struct DrainageCacheKey: Equatable {
    var terrain: TerrainData
    var site: Site
    var objects: [DesignObject]
}
