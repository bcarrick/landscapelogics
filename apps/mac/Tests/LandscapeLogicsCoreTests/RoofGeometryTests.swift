import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import LandscapeLogicsCore

enum RoofShapes {
    static func rect(_ w: Double, _ h: Double) -> [Vec2] { [Vec2(0, 0), Vec2(w, 0), Vec2(w, h), Vec2(0, h)] }
    static let lShape = [Vec2(0, 0), Vec2(10, 0), Vec2(10, 4), Vec2(4, 4), Vec2(4, 10), Vec2(0, 10)]
    static let tShape = [Vec2(4, 0), Vec2(8, 0), Vec2(8, 6), Vec2(12, 6), Vec2(12, 10), Vec2(0, 10), Vec2(0, 6), Vec2(4, 6)]
    static let uShape = [Vec2(0, 0), Vec2(12, 0), Vec2(12, 10), Vec2(8, 10), Vec2(8, 4), Vec2(4, 4), Vec2(4, 10), Vec2(0, 10)]
    static let plus = [Vec2(4, 0), Vec2(8, 0), Vec2(8, 4), Vec2(12, 4), Vec2(12, 8), Vec2(8, 8), Vec2(8, 12), Vec2(4, 12),
                       Vec2(4, 8), Vec2(0, 8), Vec2(0, 4), Vec2(4, 4)]
    static let hShape = [Vec2(0, 0), Vec2(3, 0), Vec2(3, 4), Vec2(7, 4), Vec2(7, 0), Vec2(10, 0), Vec2(10, 11), Vec2(7, 11),
                         Vec2(7, 7), Vec2(3, 7), Vec2(3, 11), Vec2(0, 11)]
    /// 12 sides, irregular angles, 5 reflex vertices.
    static let irregular = [Vec2(0, 0), Vec2(9, -1), Vec2(11, 3), Vec2(8, 4), Vec2(9.5, 8), Vec2(6, 7), Vec2(5, 10),
                            Vec2(2, 8.5), Vec2(3, 6), Vec2(-1, 5), Vec2(1, 3), Vec2(-2, 1.5)]
    /// Rectangle with a bay: a half-circle bump tessellated into short edges, plus a collinear point.
    static var bay: [Vec2] {
        var p = [Vec2(0, 0), Vec2(5, 0), Vec2(12, 0), Vec2(12, 8)]
        for k in 0...12 {
            let a = Double(k) / 12 * .pi
            p.append(Vec2(8.5 + 2.5 * cos(a), 8 + 2.5 * sin(a)))
        }
        p += [Vec2(0, 8)]
        return p
    }
}

/// Checks the roof contract: planar faces at the pitch, CCW, exact tiling of the eave outline.
func checkRoof(_ r: RoofResult, pitch: Double, label: String, samples: Int = 60, sourceLocation: SourceLocation = #_sourceLocation) {
    #expect(!r.usedFallback, "\(label): fell back to flat", sourceLocation: sourceLocation)
    var total = 0.0
    for f in r.faces {
        let plan = f.points.map { Vec2($0.x, $0.y) }
        let a = Polygon.signedArea(plan)
        #expect(a > 1e-9, "\(label): face on edge \(f.edge) is not CCW (area \(a))", sourceLocation: sourceLocation)
        total += a
        let n = newell(f.points)
        let len = sqrt(n.0 * n.0 + n.1 * n.1 + n.2 * n.2)
        let nx = n.0 / len, ny = n.1 / len, nz = n.2 / len
        let p0 = f.points[0]
        for p in f.points {
            let d = (p.x - p0.x) * nx + (p.y - p0.y) * ny + (p.z - p0.z) * nz
            #expect(abs(d) < 1e-6, "\(label): face on edge \(f.edge) not planar (\(d))", sourceLocation: sourceLocation)
        }
        let slope = sqrt(nx * nx + ny * ny) / nz
        #expect(abs(slope - pitch) < 1e-6, "\(label): face on edge \(f.edge) slope \(slope) != \(pitch)", sourceLocation: sourceLocation)
    }
    let want = Polygon.area(r.eaveOutline)
    #expect(abs(total - want) < 1e-6 * max(1, want), "\(label): faces cover \(total), outline \(want)", sourceLocation: sourceLocation)
    // No overlaps or gaps: every sample point away from face edges is in exactly one face.
    guard let box = Rect2(r.eaveOutline) else { return }
    let plans = r.faces.map { $0.points.map { Vec2($0.x, $0.y) } }
    var bad = 0
    let steps = samples
    for i in 0...steps {
        for j in 0...steps {
            let p = Vec2(box.minX + box.width * (Double(i) + 0.37) / Double(steps + 1), box.minY + box.height * (Double(j) + 0.61) / Double(steps + 1))
            guard Polygon.contains(r.eaveOutline, p), Polygon.distanceToPolyline(p, r.eaveOutline, closed: true) > 1e-3 else { continue }
            if plans.contains(where: { Polygon.distanceToPolyline(p, $0, closed: true) < 1e-3 }) { continue }
            let hits = plans.filter { Polygon.contains($0, p) }.count
            if hits != 1 { bad += 1 }
        }
    }
    #expect(bad == 0, "\(label): \(bad) sample points covered by != 1 face", sourceLocation: sourceLocation)
}

func newell(_ p: [Vec3]) -> (Double, Double, Double) {
    var x = 0.0, y = 0.0, z = 0.0
    for i in p.indices {
        let a = p[i], b = p[(i + 1) % p.count]
        x += (a.y - b.y) * (a.z + b.z)
        y += (a.z - b.z) * (a.x + b.x)
        z += (a.x - b.x) * (a.y + b.y)
    }
    return (x, y, z)
}

func hip(_ o: [Vec2], pitch: Double = 0.5, overhang: Double = 0, style: RoofStyle = .hip, gable: [Int] = [], hipEdges: [Int] = [], shed: Int = 0) -> RoofResult {
    RoofGeometry.build(outline: o, style: style, pitch: pitch, overhang: overhang, gableEdges: gable, hipEdges: hipEdges, shedEdge: shed)
}

@Suite struct RoofGeometryTests {
    @Test func rectangleHip() {
        let L = 10.0, W = 6.0, pitch = 0.5
        let r = hip(RoofShapes.rect(L, W), pitch: pitch)
        checkRoof(r, pitch: pitch, label: "rect")
        #expect(r.faces.count == 4)
        #expect(r.faces.filter { $0.points.count == 4 }.count == 2)
        #expect(r.faces.filter { $0.points.count == 3 }.count == 2)
        let ridge = Set(r.faces.flatMap { $0.points }.filter { $0.z > 1e-9 }.map { "\(round($0.x * 1e6)),\(round($0.y * 1e6)),\(round($0.z * 1e6))" })
        #expect(ridge.count == 2)
        let tops = r.faces.flatMap { $0.points }.filter { $0.z > 1e-9 }
        let xs = tops.map(\.x)
        #expect(abs((xs.max()! - xs.min()!) - (L - W)) < 1e-9)
        for t in tops { #expect(abs(t.z - W / 2 * pitch) < 1e-9) }
    }

    @Test func rectangleHipWithOverhang() {
        let L = 10.0, W = 6.0, pitch = 0.5, ov = 0.5
        let r = hip(RoofShapes.rect(L, W), pitch: pitch, overhang: ov)
        checkRoof(r, pitch: pitch, label: "rect overhang")
        #expect(abs(Polygon.area(r.eaveOutline) - (L + 2 * ov) * (W + 2 * ov)) < 1e-9)
        #expect(abs(r.eaveZ + ov * pitch) < 1e-12)
        let tops = r.faces.flatMap { $0.points }.filter { $0.z > 1e-9 }
        let xs = tops.map(\.x)
        // Same ridge as without overhang: the overhang only extends the planes.
        #expect(abs((xs.max()! - xs.min()!) - (L - W)) < 1e-9)
        for t in tops { #expect(abs(t.z - W / 2 * pitch) < 1e-9) }
        let low = r.faces.flatMap { $0.points }.map(\.z).min()!
        #expect(abs(low + ov * pitch) < 1e-9)
    }

    @Test func squarePyramid() {
        let r = hip(RoofShapes.rect(8, 8), pitch: 0.75)
        checkRoof(r, pitch: 0.75, label: "square")
        #expect(r.faces.count == 4)
        #expect(r.faces.allSatisfy { $0.points.count == 3 })
        let apexes = r.faces.flatMap { $0.points }.filter { $0.z > 1e-9 }
        #expect(apexes.count == 4)
        for a in apexes {
            #expect(abs(a.x - 4) < 1e-9 && abs(a.y - 4) < 1e-9 && abs(a.z - 3) < 1e-9)
        }
    }

    @Test(arguments: [("L", RoofShapes.lShape), ("T", RoofShapes.tShape), ("U", RoofShapes.uShape), ("plus", RoofShapes.plus),
                      ("H", RoofShapes.hShape), ("irregular12", RoofShapes.irregular), ("bay", RoofShapes.bay)])
    func concaveHip(_ c: (String, [Vec2])) {
        for ov in [0.0, 0.6] {
            checkRoof(hip(c.1, pitch: 0.5, overhang: ov), pitch: 0.5, label: "\(c.0) ov \(ov)")
            // Clockwise input gives the same roof.
            checkRoof(hip(c.1.reversed(), pitch: 0.5, overhang: ov), pitch: 0.5, label: "\(c.0) cw ov \(ov)")
        }
    }

    @Test func irregularIsTwelveSidedAndConcave() {
        let p = RoofShapes.irregular
        #expect(p.count == 12)
        var reflex = 0
        for i in p.indices {
            let a = p[(i + 11) % 12], b = p[i], c = p[(i + 1) % 12]
            if (b.x - a.x) * (c.y - b.y) - (b.y - a.y) * (c.x - b.x) < 0 { reflex += 1 }
        }
        #expect(reflex >= 4)
        let r = hip(p, pitch: 0.4)
        #expect(r.faces.count == 12)
    }

    @Test func gableEdgesOnRectangle() {
        let L = 10.0, W = 6.0, pitch = 0.5
        let r = hip(RoofShapes.rect(L, W), pitch: pitch, gable: [1, 3])
        checkRoof(r, pitch: pitch, label: "gable rect")
        #expect(r.faces.count == 2)
        #expect(r.faces.allSatisfy { $0.points.count == 4 })
        #expect(r.gableEnds.count == 2)
        #expect(r.gableEnds.allSatisfy { $0.points.count == 3 && $0.isGableEnd })
        for g in r.gableEnds {
            // Vertical: zero plan area, normal pointing out of the house.
            #expect(abs(Polygon.signedArea(g.points.map { Vec2($0.x, $0.y) })) < 1e-9)
            let n = newell(g.points)
            #expect(abs(n.2) < 1e-9)
            let mid = Vec2(g.points.map(\.x).reduce(0, +) / 3, g.points.map(\.y).reduce(0, +) / 3)
            #expect(n.0 * (mid.x - L / 2) + n.1 * (mid.y - W / 2) > 0)
            let apex = g.points.max { $0.z < $1.z }!
            #expect(abs(apex.z - W / 2 * pitch) < 1e-9)
            #expect(abs(apex.y - W / 2) < 1e-9)
        }
        // Ridge runs the full length.
        let tops = r.faces.flatMap { $0.points }.filter { $0.z > 1e-9 }.map(\.x)
        #expect(abs(tops.max()! - tops.min()! - L) < 1e-9)
    }

    @Test func gableStyleDefaultsToShortEnds() {
        let r = hip(RoofShapes.rect(10, 6), pitch: 0.5, overhang: 0.4, style: .gable)
        checkRoof(r, pitch: 0.5, label: "gable default")
        #expect(r.faces.count == 2)
        #expect(Set(r.gableEnds.map(\.edge)) == [1, 3])
        // Gable walls sit on the wall line, bottom at the wall top, base as wide as the wall.
        #expect(r.gableWalls.count == 2)
        for g in r.gableWalls {
            let zs = g.points.map(\.z)
            #expect(abs(zs.min()!) < 1e-9)
            #expect(abs(zs.max()! - 3 * 0.5) < 1e-9)
            let xs = Set(g.points.map { round($0.x * 1e6) })
            #expect(xs.count == 1 && (xs.first == 0 || xs.first == 10e6))
            let ys = g.points.filter { abs($0.z) < 1e-9 }.map(\.y)
            #expect(abs(ys.max()! - ys.min()! - 6) < 1e-9)
        }
    }

    @Test func gutterEdgesSkipGableEnds() {
        // Gable: fascia and gutters only on the two long eaves; the rakes run corner, peak, corner.
        let ov = 0.4, pitch = 0.5
        let r = hip(RoofShapes.rect(10, 6), pitch: pitch, overhang: ov, style: .gable)
        #expect(r.gableOutlineEdges.count == r.gableEnds.count)
        #expect(r.gutterEdges.count == 2)
        let o = r.eaveOutline
        for k in r.gutterEdges {
            let a = o[k], b = o[(k + 1) % o.count]
            #expect(abs(hypot(b.x - a.x, b.y - a.y) - (10 + 2 * ov)) < 1e-9, "gutter on a long eave")
        }
        for k in r.gableOutlineEdges {
            let a = o[k], b = o[(k + 1) % o.count]
            #expect(abs(hypot(b.x - a.x, b.y - a.y) - (6 + 2 * ov)) < 1e-9, "gable on a short end")
        }
        #expect(r.rakes.count == 2)
        for rake in r.rakes {
            #expect(rake.count == 3)
            #expect(abs(rake[0].z - r.eaveZ) < 1e-9 && abs(rake[2].z - r.eaveZ) < 1e-9)
            #expect(abs(rake[1].z - 3 * pitch) < 1e-9)
        }
        // Hip: every eave gets a gutter and there are no rakes.
        let h = hip(RoofShapes.rect(10, 6), pitch: pitch, overhang: ov)
        #expect(h.gutterEdges == Array(h.eaveOutline.indices))
        #expect(h.rakes.isEmpty)
    }

    @Test func gableWithHipEdgeAndSquare() {
        // Hip forced on one end: a single gable at the other.
        let r = hip(RoofShapes.rect(10, 6), style: .gable, hipEdges: [3])
        checkRoof(r, pitch: 0.5, label: "gable+hip")
        #expect(r.gableEnds.map(\.edge) == [1])
        #expect(r.faces.count == 3)
        // A square gets one ridge between two opposite gables.
        let s = hip(RoofShapes.rect(8, 8), style: .gable)
        checkRoof(s, pitch: 0.5, label: "gable square")
        #expect(s.gableEnds.count == 2)
        #expect(s.faces.count == 2)
    }

    @Test func gableOnConcaveOutlines() {
        for (name, o) in [("L", RoofShapes.lShape), ("T", RoofShapes.tShape), ("U", RoofShapes.uShape), ("plus", RoofShapes.plus)] {
            let r = hip(o, overhang: 0.5, style: .gable)
            checkRoof(r, pitch: 0.5, label: "gable \(name)")
            #expect(!r.gableEnds.isEmpty, "\(name) has gables")
        }
    }

    @Test func shedAndFlat() {
        let o = RoofShapes.rect(8, 5)
        let s = hip(o, pitch: 0.25, overhang: 0.3, style: .shed, shed: 0)
        #expect(s.faces.count == 1)
        let f = s.faces[0]
        #expect(Polygon.signedArea(f.points.map { Vec2($0.x, $0.y) }) > 0)
        for p in f.points { #expect(abs(p.z - p.y * 0.25) < 1e-9) }
        let flat = hip(o, overhang: 0.3, style: .flat)
        #expect(flat.faces.count == 1 && flat.faces[0].points.allSatisfy { $0.z == 0 })
        #expect(abs(Polygon.area(flat.eaveOutline) - 8.6 * 5.6) < 1e-9)
        #expect(hip(o, style: .none).faces.isEmpty)
    }

    @Test func collinearAndDuplicatePoints() {
        let o = [Vec2(0, 0), Vec2(5, 0), Vec2(5, 0), Vec2(10, 0), Vec2(10, 6), Vec2(0, 6), Vec2(0, 3)]
        let r = hip(o)
        checkRoof(r, pitch: 0.5, label: "collinear")
        #expect(r.faces.count == 4)
        // Gable listed on the second half of the collinear left edge still applies.
        let g = RoofGeometry.build(outline: o, style: .hip, pitch: 0.5, overhang: 0, gableEdges: [6], hipEdges: [], shedEdge: 0)
        #expect(g.gableEnds.count == 1)
    }

    @Test func pathWithArcs() {
        // Rectangle with a bulged east side.
        let path = [PathPoint(x: 0, y: 0), PathPoint(x: 10, y: 0, b: 0.3), PathPoint(x: 10, y: 6), PathPoint(x: 0, y: 6)]
        let roof = Roof(style: .gable, pitch: 0.5, overhang: 0.3, gableEdges: [], hipEdges: [], shedEdge: 0, fascia: 0.2, parapet: 0)
        let r = RoofGeometry.build(path: path, roof: roof)
        checkRoof(r, pitch: 0.5, label: "arc path")
        #expect(r.faces.allSatisfy { $0.edge >= 0 && $0.edge < 4 })
    }

    @Test func skeletonNearDegenerate() {
        // Almost-square, almost-parallel and tiny-edge inputs must still tile.
        let cases: [[Vec2]] = [
            RoofShapes.rect(8, 8 + 1e-9),
            [Vec2(0, 0), Vec2(10, 0), Vec2(10, 6), Vec2(5, 6.000001), Vec2(0, 6)],
            [Vec2(0, 0), Vec2(10, 0), Vec2(10, 6), Vec2(9.999, 6.001), Vec2(0, 6)],
            [Vec2(0, 0), Vec2(6, 0), Vec2(6, 2), Vec2(4, 2), Vec2(4, 4), Vec2(6, 4), Vec2(6, 6), Vec2(0, 6)],
        ]
        for (i, c) in cases.enumerated() { checkRoof(hip(c), pitch: 0.5, label: "degenerate \(i)") }
    }

    @Test func triangulatedFacesKeepWinding() {
        for r in [hip(RoofShapes.irregular, overhang: 0.4), hip(RoofShapes.tShape, overhang: 0.5, style: .gable)] {
            for f in r.faces + r.gableEnds + r.gableWalls {
                let t = f.triangles()
                #expect(t.count == 3 * (f.points.count - 2))
                let n = f.normal
                if f.isGableEnd { #expect(abs(n.z) < 1e-9) } else { #expect(n.z > 0) }
                for k in stride(from: 0, to: t.count, by: 3) {
                    let a = f.points[t[k]], b = f.points[t[k + 1]], c = f.points[t[k + 2]]
                    let ux = b.x - a.x, uy = b.y - a.y, uz = b.z - a.z
                    let vx = c.x - a.x, vy = c.y - a.y, vz = c.z - a.z
                    let cx = uy * vz - uz * vy, cy = uz * vx - ux * vz, cz = ux * vy - uy * vx
                    #expect(cx * n.x + cy * n.y + cz * n.z > -1e-12)
                }
            }
        }
    }

    /// Deterministic pseudo-random numbers for the stress tests.
    struct LCG {
        var s: UInt64
        mutating func next() -> Double {
            s = s &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Double(s >> 11) / Double(1 << 53)
        }
    }

    @Test func stressStarPolygons() {
        // Star-shaped outlines with random radii: many reflex vertices at odd angles.
        var rng = LCG(s: 42)
        for i in 0..<60 {
            let n = 5 + Int(rng.next() * 20)
            let pts = (0..<n).map { k -> Vec2 in
                let a = (Double(k) + rng.next() * 0.6) / Double(n) * 2 * .pi
                let r = 3 + rng.next() * 7
                return Vec2(r * cos(a), r * sin(a))
            }
            checkRoof(hip(pts, overhang: i % 2 == 0 ? 0 : 0.4), pitch: 0.5, label: "star \(i)", samples: 30)
            checkRoof(hip(pts, overhang: 0.3, style: .gable), pitch: 0.5, label: "star gable \(i)", samples: 30)
        }
    }

    @Test func stressOrthogonalPolygons() {
        // Unions of grid-aligned rectangles: exact ties everywhere (equal arms, aligned ridges).
        var rng = LCG(s: 7)
        var tested = 0
        for i in 0..<150 {
            var rings: [[Vec2]] = []
            for _ in 0..<(2 + Int(rng.next() * 4)) {
                let x = Double(Int(rng.next() * 8)), y = Double(Int(rng.next() * 8))
                let w = Double(2 + Int(rng.next() * 6)), h = Double(2 + Int(rng.next() * 6))
                rings.append([Vec2(x, y), Vec2(x + w, y), Vec2(x + w, y + h), Vec2(x, y + h)])
            }
            let u = PolygonBoolean.resolve(rings)
            guard u.count == 1, let o = u.first else { continue } // skip holes and disjoint pieces
            tested += 1
            checkRoof(hip(o), pitch: 0.5, label: "ortho \(i)", samples: 30)
            checkRoof(hip(o, overhang: 0.5, style: .gable), pitch: 0.5, label: "ortho gable \(i)", samples: 30)
            // Jitter far below a millimeter: near-simultaneous events, notches that almost close.
            let jit = [1e-9, 1e-7, 1e-5][i % 3]
            let j = o.map { Vec2($0.x + (rng.next() - 0.5) * jit, $0.y + (rng.next() - 0.5) * jit) }
            checkRoof(hip(j, overhang: 0.5), pitch: 0.5, label: "ortho jitter \(i)", samples: 30)
            checkRoof(hip(j, overhang: 0.5, style: .gable), pitch: 0.5, label: "ortho jitter gable \(i)", samples: 30)
        }
        #expect(tested > 50)
    }

    @Test func renderRoofsToPNG() throws {
        let shapes: [(String, RoofResult)] = [
            ("rect hip", hip(RoofShapes.rect(10, 6), pitch: 0.75, overhang: 0.5)),
            ("rect gable", hip(RoofShapes.rect(10, 6), overhang: 0.5, style: .gable)),
            ("L hip", hip(RoofShapes.lShape, overhang: 0.5)),
            ("T gable", hip(RoofShapes.tShape, overhang: 0.5, style: .gable)),
            ("U hip", hip(RoofShapes.uShape, overhang: 0.5)),
            ("plus hip", hip(RoofShapes.plus)),
            ("irregular", hip(RoofShapes.irregular, overhang: 0.4)),
            ("bay", hip(RoofShapes.bay, overhang: 0.4)),
        ]
        let cellW = 300, cellH = 300
        let w = cellW * shapes.count / 2, h = cellH * 4
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        for (i, s) in shapes.enumerated() {
            let col = i % (shapes.count / 2), row = (i / (shapes.count / 2)) * 2
            let box = Rect2(s.1.eaveOutline)!
            let sc = 240 / max(box.width, box.height)
            for view in 0..<2 {
                let ox = Double(col * cellW) + 30, oy = Double(h - (row + view + 1) * cellH) + 30
                func pt(_ p: Vec3) -> CGPoint {
                    let x = p.x - box.minX, y = p.y - box.minY
                    if view == 0 { return CGPoint(x: ox + x * sc, y: oy + y * sc) }
                    // Oblique: look from the south-east, up the z axis.
                    return CGPoint(x: ox + (x * 0.75 + y * 0.3) * sc * 0.85, y: oy + (y * 0.4 + p.z * 1.6) * sc * 0.85)
                }
                let all = s.1.faces.map { ($0, false) } + s.1.gableEnds.map { ($0, true) }
                let order = view == 0 ? all : all.sorted { a, b in
                    a.0.points.map(\.y).reduce(0, +) / Double(a.0.points.count) > b.0.points.map(\.y).reduce(0, +) / Double(b.0.points.count)
                }
                for (k, (f, gable)) in order.enumerated() {
                    let path = CGMutablePath()
                    path.addLines(between: f.points.map(pt))
                    path.closeSubpath()
                    let shade = 0.55 + 0.4 * Double((k * 37) % 10) / 10
                    ctx.setFillColor(gable ? CGColor(red: 0.85, green: 0.6, blue: 0.5, alpha: 1) : CGColor(red: shade * 0.6, green: shade * 0.7, blue: shade, alpha: 1))
                    ctx.addPath(path)
                    ctx.fillPath()
                    ctx.setStrokeColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
                    ctx.setLineWidth(1)
                    ctx.addPath(path)
                    ctx.strokePath()
                }
            }
        }
        let dir = URL(fileURLWithPath: ProcessInfo.processInfo.environment["ROOF_PNG_DIR"] ?? NSTemporaryDirectory())
        let url = dir.appendingPathComponent("roofs.png")
        let dest = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
        #expect(CGImageDestinationFinalize(dest))
        print("roof render: \(url.path)")
    }
}
