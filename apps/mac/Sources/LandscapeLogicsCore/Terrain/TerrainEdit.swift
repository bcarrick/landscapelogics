// Terrain editing: sculpt brushes (raise, lower, smooth, flatten) on the sculpt grid, ground-cover
// paint strokes, and paint regions for drawing. Ported from the web app's terrain tools.

import Foundation

public enum TerrainEdit {
    public static let sculptStep = 0.5

    static func encodeF32(_ a: [Float]) -> String {
        a.withUnsafeBufferPointer { Data(buffer: $0).base64EncodedString() }
    }

    /// Applies one brush stroke (a list of dab centers) to the sculpt grid. `field` is the terrain
    /// at the start of the stroke (smooth and flatten read it).
    public static func sculpt(_ p: inout Project, mode: String, points: [Vec2], radius r: Double, strength: Double,
                              field: TerrainField, flattenTarget: Double) {
        let site = p.site
        let nx = Int(ceil(site.width / sculptStep)) + 1, ny = Int(ceil(site.depth / sculptStep)) + 1
        var data = Array(repeating: Float(0), count: nx * ny)
        if let s = p.terrain.sculpt, s.nx == nx, s.ny == ny {
            let d = TerrainBuilder.decodeF32(s.data)
            if d.count == nx * ny { data = d }
        }
        let start = data
        let sx = site.width / Double(nx - 1), sy = site.depth / Double(ny - 1)
        let k = max(0.05, min(1, strength))
        for c in points {
            let i0 = max(0, Int(floor((c.x - r - site.x) / sx))), i1 = min(nx - 1, Int(ceil((c.x + r - site.x) / sx)))
            let j0 = max(0, Int(floor((c.y - r - site.y) / sy))), j1 = min(ny - 1, Int(ceil((c.y + r - site.y) / sy)))
            guard i0 <= i1, j0 <= j1 else { continue }
            for j in j0...j1 {
                for i in i0...i1 {
                    let x = site.x + Double(i) * sx, y = site.y + Double(j) * sy
                    let d = hypot(x - c.x, y - c.y)
                    guard d <= r else { continue }
                    let f = 0.5 + 0.5 * cos(Double.pi * d / r)
                    let idx = j * nx + i
                    let cur = field.baseAt(x, y) + Double(data[idx] - start[idx])
                    switch mode {
                    case "raise": data[idx] += Float(0.06 * k * f)
                    case "lower": data[idx] -= Float(0.06 * k * f)
                    case "flatten": data[idx] += Float((flattenTarget - cur) * 0.25 * k * f)
                    case "smooth":
                        let avg = (field.baseAt(x - r * 0.3, y) + field.baseAt(x + r * 0.3, y) + field.baseAt(x, y - r * 0.3) + field.baseAt(x, y + r * 0.3)) / 4
                        data[idx] += Float((avg - cur) * 0.5 * k * f)
                    default: break
                    }
                }
            }
        }
        p.terrain.sculpt = GridData(nx: nx, ny: ny, data: encodeF32(data))
    }

    /// Dab centers along a dragged path, spaced a quarter of the radius apart.
    public static func dabs(_ path: [Vec2], radius r: Double) -> [Vec2] {
        guard var last = path.first else { return [] }
        var out = [last]
        let step = max(0.05, r * 0.25)
        for p in path.dropFirst() {
            let d = hypot(p.x - last.x, p.y - last.y)
            if d < step { continue }
            let n = Int(d / step)
            let from = last
            for k in 1...n { out.append(Vec2(from.x + (p.x - from.x) * Double(k) / Double(n), from.y + (p.y - from.y) * Double(k) / Double(n))) }
            last = out[out.count - 1]
        }
        return out
    }

    public static func paint(_ p: inout Project, material: String, points: [Vec2], radius: Double, strength: Double) {
        guard !points.isEmpty else { return }
        p.terrain.paint.append(PaintStroke(material: material, radius: radius, points: points.map { [$0.x, $0.y] }, strength: strength))
    }

    /// The outline of one paint stroke: a round-ended band along its points, or a disc.
    public static func strokeRings(_ s: PaintStroke) -> [[Vec2]] {
        let pts = s.points.compactMap { $0.count >= 2 ? Vec2($0[0], $0[1]) : nil }
        guard let first = pts.first, s.radius > 0 else { return [] }
        var rings: [[Vec2]] = [disc(first, s.radius)]
        if pts.count > 1 {
            rings += Offset.stroke(pts, closed: false, width: 2 * s.radius, join: .round)
            rings.append(disc(pts[pts.count - 1], s.radius))
        }
        return PolygonBoolean.resolve(rings)
    }

    static func disc(_ c: Vec2, _ r: Double) -> [Vec2] {
        (0..<24).map { k in let a = Double(k) / 24 * 2 * .pi; return Vec2(c.x + cos(a) * r, c.y + sin(a) * r) }
    }

    /// Paint regions in stroke order: later strokes cover earlier ones, and "__erase__" strokes cut.
    public static func paintRegions(_ p: Project) -> [(material: String, rings: [[Vec2]])] {
        var regions: [(material: String, rings: [[Vec2]])] = []
        for s in p.terrain.paint {
            let r = strokeRings(s)
            guard !r.isEmpty else { continue }
            regions = regions.compactMap { reg in
                let left = PolygonBoolean.difference(reg.rings, r)
                return left.isEmpty ? nil : (reg.material, left)
            }
            guard s.material != "__erase__" else { continue }
            if let i = regions.lastIndex(where: { $0.material == s.material }) {
                regions[i].rings = PolygonBoolean.union(regions[i].rings, r)
            } else {
                regions.append((s.material, r))
            }
        }
        return regions
    }
}
