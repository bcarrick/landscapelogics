// Copied from apps/mac/Sources/GroundworkApp/Items/ItemGeometry.swift by apps/tv/scripts/sync-scene.mjs. Don't edit it here.

// Geometry for the procedural item models. Ports of the three.js generators the web builders use
// (BoxGeometry, CylinderGeometry, SphereGeometry, LatheGeometry, TorusGeometry, TubeGeometry with
// a Catmull-Rom curve, IcosahedronGeometry, ExtrudeGeometry with bevels and holes) and of the
// helpers in the web app's src/items/build/prims.ts. Same vertex order, winding and normals, so
// the shapes match the web version.
//
// Units are meters, +Y up, origin at the bottom center of the footprint, front faces +Z.

import Foundation
import simd

typealias P2 = SIMD2<Double>

/// A triangle mesh in progress. `idx == nil` means non-indexed (three vertices per triangle).
struct Geo {
    var p: [V3] = []
    var n: [V3] = []
    var idx: [UInt32]?

    var isEmpty: Bool { p.isEmpty }

    // MARK: Transforms

    mutating func apply(_ m: simd_double4x4) {
        let u = simd_double3x3(SIMD3(m.columns.0.x, m.columns.0.y, m.columns.0.z),
                               SIMD3(m.columns.1.x, m.columns.1.y, m.columns.1.z),
                               SIMD3(m.columns.2.x, m.columns.2.y, m.columns.2.z))
        let nm = abs(u.determinant) > 1e-18 ? u.inverse.transpose : u
        for i in p.indices {
            let v = m * SIMD4(p[i], 1)
            p[i] = V3(v.x, v.y, v.z)
        }
        for i in n.indices { n[i] = nrmz(nm * n[i]) }
    }

    func applying(_ m: simd_double4x4) -> Geo { var g = self; g.apply(m); return g }

    func translated(_ x: Double, _ y: Double, _ z: Double) -> Geo {
        var g = self
        let d = V3(x, y, z)
        for i in g.p.indices { g.p[i] += d }
        return g
    }

    func rotatedX(_ a: Double) -> Geo { applying(Xf.rotX(a)) }
    func rotatedY(_ a: Double) -> Geo { applying(Xf.rotY(a)) }
    func rotatedZ(_ a: Double) -> Geo { applying(Xf.rotZ(a)) }
    func scaled(_ x: Double, _ y: Double, _ z: Double) -> Geo { applying(Xf.scale(V3(x, y, z))) }

    // MARK: Topology and normals

    func nonIndexed() -> Geo {
        guard let idx else { return self }
        var g = Geo()
        g.p.reserveCapacity(idx.count)
        g.n.reserveCapacity(idx.count)
        let hasN = n.count == p.count
        for i in idx {
            g.p.append(p[Int(i)])
            if hasN { g.n.append(n[Int(i)]) }
        }
        return g
    }

    /// three.js computeVertexNormals: area-weighted face normals summed per index (smooth for
    /// indexed meshes, flat for non-indexed ones).
    mutating func computeNormals() {
        var out = [V3](repeating: .zero, count: p.count)
        func face(_ a: Int, _ b: Int, _ c: Int) -> V3 { simd_cross(p[c] - p[b], p[a] - p[b]) }
        if let idx {
            var t = 0
            while t + 2 < idx.count {
                let a = Int(idx[t]), b = Int(idx[t + 1]), c = Int(idx[t + 2])
                let f = face(a, b, c)
                out[a] += f; out[b] += f; out[c] += f
                t += 3
            }
        } else {
            var t = 0
            while t + 2 < p.count {
                let f = face(t, t + 1, t + 2)
                out[t] = f; out[t + 1] = f; out[t + 2] = f
                t += 3
            }
        }
        n = out.map { nrmz($0) }
    }

    func flat() -> Geo { var g = nonIndexed(); g.computeNormals(); return g }

    func bbox() -> (V3, V3) {
        var lo = V3(repeating: .infinity), hi = V3(repeating: -.infinity)
        for v in p { lo = simd_min(lo, v); hi = simd_max(hi, v) }
        return (lo, hi)
    }

    /// Triangle indices (identity for non-indexed meshes).
    var triangles: [UInt32] { idx ?? (0..<UInt32(p.count)).map { $0 } }
}

/// Matrix helpers matching three.js Matrix4.compose and Euler order XYZ.
enum Xf {
    static func quat(_ r: V3, order: String = "XYZ") -> simd_quatd {
        let qx = simd_quatd(angle: r.x, axis: V3(1, 0, 0))
        let qy = simd_quatd(angle: r.y, axis: V3(0, 1, 0))
        let qz = simd_quatd(angle: r.z, axis: V3(0, 0, 1))
        return order == "YXZ" ? qy * qx * qz : qx * qy * qz
    }

    static func compose(_ pos: V3, _ q: simd_quatd, _ s: V3) -> simd_double4x4 {
        let r = simd_double3x3(q)
        return simd_double4x4(SIMD4(r.columns.0 * s.x, 0), SIMD4(r.columns.1 * s.y, 0), SIMD4(r.columns.2 * s.z, 0), SIMD4(pos, 1))
    }

    /// Scale, then rotate (Euler XYZ), then translate.
    static func trs(_ pos: V3?, _ rot: V3?, _ scale: V3?) -> simd_double4x4 {
        compose(pos ?? .zero, quat(rot ?? .zero), scale ?? V3(1, 1, 1))
    }

    static func rotX(_ a: Double) -> simd_double4x4 { compose(.zero, simd_quatd(angle: a, axis: V3(1, 0, 0)), V3(1, 1, 1)) }
    static func rotY(_ a: Double) -> simd_double4x4 { compose(.zero, simd_quatd(angle: a, axis: V3(0, 1, 0)), V3(1, 1, 1)) }
    static func rotZ(_ a: Double) -> simd_double4x4 { compose(.zero, simd_quatd(angle: a, axis: V3(0, 0, 1)), V3(1, 1, 1)) }
    static func scale(_ s: V3) -> simd_double4x4 { compose(.zero, simd_quatd(ix: 0, iy: 0, iz: 0, r: 1), s) }
    static func translate(_ t: V3) -> simd_double4x4 { compose(t, simd_quatd(ix: 0, iy: 0, iz: 0, r: 1), V3(1, 1, 1)) }

    /// three.js Quaternion.setFromUnitVectors.
    static func fromUnitVectors(_ from: V3, _ to: V3) -> simd_quatd {
        var r = simd_dot(from, to) + 1
        var x: Double, y: Double, z: Double
        if r < 1e-8 {
            r = 0
            if abs(from.x) > abs(from.z) { x = -from.y; y = from.x; z = 0 } else { x = 0; y = -from.z; z = from.y }
        } else {
            x = from.y * to.z - from.z * to.y
            y = from.z * to.x - from.x * to.z
            z = from.x * to.y - from.y * to.x
        }
        return simd_normalize(simd_quatd(ix: x, iy: y, iz: z, r: r))
    }
}

// MARK: - three.js generators

enum G {
    static let TAU = Double.pi * 2

    /// BoxGeometry(width, height, depth, widthSegments, heightSegments, depthSegments).
    static func box(_ w: Double, _ h: Double, _ d: Double, _ ws: Int = 1, _ hs: Int = 1, _ ds: Int = 1) -> Geo {
        var g = Geo()
        var idx: [UInt32] = []
        func plane(_ u: Int, _ v: Int, _ w: Int, _ udir: Double, _ vdir: Double, _ width: Double, _ height: Double, _ depth: Double, _ gx: Int, _ gy: Int) {
            let base = UInt32(g.p.count)
            let sw = width / Double(gx), sh = height / Double(gy)
            for iy in 0...gy {
                let y = Double(iy) * sh - height / 2
                for ix in 0...gx {
                    let x = Double(ix) * sw - width / 2
                    var vec = V3.zero, nor = V3.zero
                    vec[u] = x * udir; vec[v] = y * vdir; vec[w] = depth / 2
                    nor[w] = depth > 0 ? 1 : -1
                    g.p.append(vec); g.n.append(nor)
                }
            }
            let gx1 = UInt32(gx + 1)
            for iy in 0..<UInt32(gy) {
                for ix in 0..<UInt32(gx) {
                    let a = base + ix + gx1 * iy, b = base + ix + gx1 * (iy + 1)
                    let c = base + ix + 1 + gx1 * (iy + 1), d = base + ix + 1 + gx1 * iy
                    idx += [a, b, d, b, c, d]
                }
            }
        }
        plane(2, 1, 0, -1, -1, d, h, w, ds, hs)
        plane(2, 1, 0, 1, -1, d, h, -w, ds, hs)
        plane(0, 2, 1, 1, 1, w, d, h, ws, ds)
        plane(0, 2, 1, 1, -1, w, d, -h, ws, ds)
        plane(0, 1, 2, 1, -1, w, h, d, ws, hs)
        plane(0, 1, 2, -1, -1, w, h, -d, ws, hs)
        g.idx = idx
        return g
    }

    /// CylinderGeometry(radiusTop, radiusBottom, height, radialSegments, heightSegments, openEnded).
    static func cylinder(_ rt: Double, _ rb: Double, _ h: Double, _ radial: Int = 32, _ hseg: Int = 1, _ open: Bool = false,
                         _ thetaStart: Double = 0, _ thetaLength: Double = .pi * 2) -> Geo {
        var g = Geo()
        var idx: [UInt32] = []
        var rows: [[UInt32]] = []
        let half = h / 2
        let slope = h != 0 ? (rb - rt) / h : 0
        for y in 0...hseg {
            var row: [UInt32] = []
            let v = Double(y) / Double(hseg)
            let r = v * (rb - rt) + rt
            for x in 0...radial {
                let th = Double(x) / Double(radial) * thetaLength + thetaStart
                g.p.append(V3(r * sin(th), -v * h + half, r * cos(th)))
                g.n.append(nrmz(V3(sin(th), slope, cos(th))))
                row.append(UInt32(g.p.count - 1))
            }
            rows.append(row)
        }
        for x in 0..<radial {
            for y in 0..<hseg {
                let a = rows[y][x], b = rows[y + 1][x], c = rows[y + 1][x + 1], d = rows[y][x + 1]
                if rt > 0 || y != 0 { idx += [a, b, d] }
                if rb > 0 || y != hseg - 1 { idx += [b, c, d] }
            }
        }
        func cap(_ top: Bool) {
            let r = top ? rt : rb
            let sign: Double = top ? 1 : -1
            let cStart = UInt32(g.p.count)
            for _ in 1...radial { g.p.append(V3(0, half * sign, 0)); g.n.append(V3(0, sign, 0)) }
            let cEnd = UInt32(g.p.count)
            for x in 0...radial {
                let th = Double(x) / Double(radial) * thetaLength + thetaStart
                g.p.append(V3(r * sin(th), half * sign, r * cos(th)))
                g.n.append(V3(0, sign, 0))
            }
            for x in 0..<UInt32(radial) {
                let c = cStart + x, i = cEnd + x
                idx += top ? [i, i + 1, c] : [i + 1, i, c]
            }
        }
        if !open {
            if rt > 0 { cap(true) }
            if rb > 0 { cap(false) }
        }
        g.idx = idx
        return g
    }

    static func sphere(_ r: Double, _ ws0: Int = 32, _ hs0: Int = 16, _ phiStart: Double = 0, _ phiLength: Double = .pi * 2,
                       _ thetaStart: Double = 0, _ thetaLength: Double = .pi) -> Geo {
        let ws = max(3, ws0), hs = max(2, hs0)
        let thetaEnd = min(thetaStart + thetaLength, .pi)
        var g = Geo()
        var idx: [UInt32] = []
        var grid: [[UInt32]] = []
        for iy in 0...hs {
            var row: [UInt32] = []
            let v = Double(iy) / Double(hs)
            let th = thetaStart + v * thetaLength
            let y = r * cos(th)
            let rr = sqrt(max(0, r * r - y * y))
            for ix in 0...ws {
                let phi = phiStart + Double(ix) / Double(ws) * phiLength
                let p = V3(-rr * cos(phi), y, rr * sin(phi))
                g.p.append(p); g.n.append(nrmz(p))
                row.append(UInt32(g.p.count - 1))
            }
            grid.append(row)
        }
        for iy in 0..<hs {
            for ix in 0..<ws {
                let a = grid[iy][ix + 1], b = grid[iy][ix], c = grid[iy + 1][ix], d = grid[iy + 1][ix + 1]
                if iy != 0 || thetaStart > 0 { idx += [a, b, d] }
                if iy != hs - 1 || thetaEnd < .pi { idx += [b, c, d] }
            }
        }
        g.idx = idx
        return g
    }

    /// LatheGeometry(points, segments, phiStart, phiLength); profile x is clamped to >= 0 by the caller.
    static func lathe(_ pts: [P2], _ segs: Int = 12, _ phiStart: Double = 0, _ phiLength0: Double = .pi * 2) -> Geo {
        let phiLength = clamp(phiLength0, 0, .pi * 2)
        var g = Geo()
        guard pts.count >= 2 else { return g }
        var initN: [V3] = []
        var prev = V3.zero
        for j in 0..<pts.count {
            if j == 0 {
                let dx = pts[1].x - pts[0].x, dy = pts[1].y - pts[0].y
                prev = V3(dy, -dx, 0)
                initN.append(nrmz(prev))
            } else if j == pts.count - 1 {
                initN.append(nrmz(prev))
            } else {
                let dx = pts[j + 1].x - pts[j].x, dy = pts[j + 1].y - pts[j].y
                let cur = V3(dy, -dx, 0)
                initN.append(nrmz(cur + prev))
                prev = cur
            }
        }
        for i in 0...segs {
            let phi = phiStart + Double(i) / Double(segs) * phiLength
            let s = sin(phi), c = cos(phi)
            for j in 0..<pts.count {
                g.p.append(V3(pts[j].x * s, pts[j].y, pts[j].x * c))
                g.n.append(V3(initN[j].x * s, initN[j].y, initN[j].x * c))
            }
        }
        var idx: [UInt32] = []
        let L = UInt32(pts.count)
        for i in 0..<UInt32(segs) {
            for j in 0..<(L - 1) {
                let base = j + i * L
                let a = base, b = base + L, c = base + L + 1, d = base + 1
                idx += [a, b, d, c, d, b]
            }
        }
        g.idx = idx
        return g
    }

    static func torus(_ R: Double, _ r: Double, _ radial: Int = 12, _ tubular: Int = 48, _ arc: Double = .pi * 2) -> Geo {
        var g = Geo()
        for j in 0...radial {
            let v = Double(j) / Double(radial) * .pi * 2
            for i in 0...tubular {
                let u = Double(i) / Double(tubular) * arc
                let p = V3((R + r * cos(v)) * cos(u), (R + r * cos(v)) * sin(u), r * sin(v))
                g.p.append(p)
                g.n.append(nrmz(p - V3(R * cos(u), R * sin(u), 0)))
            }
        }
        var idx: [UInt32] = []
        let T = UInt32(tubular)
        for j in 1...UInt32(radial) {
            for i in 1...T {
                let a = (T + 1) * j + i - 1, b = (T + 1) * (j - 1) + i - 1
                let c = (T + 1) * (j - 1) + i, d = (T + 1) * j + i
                idx += [a, b, d, b, c, d]
            }
        }
        g.idx = idx
        return g
    }

    /// TubeGeometry along a CatmullRomCurve3 (type 'catmullrom', tension 0.5).
    static func tube(_ pts: [V3], _ r: Double, _ tubular: Int = 64, _ radial: Int = 8, _ closed: Bool = false) -> Geo {
        var g = Geo()
        guard pts.count >= 2 else { return g }
        let curve = CatmullRom(pts, closed: closed)
        let (_, normals, binormals) = curve.frenetFrames(tubular, closed: closed)
        func segment(_ i: Int) {
            let P = curve.pointAt(Double(i) / Double(tubular))
            let N = normals[i], B = binormals[i]
            for j in 0...radial {
                let v = Double(j) / Double(radial) * .pi * 2
                let s = sin(v), c = -cos(v)
                let nor = nrmz(N * c + B * s)
                g.n.append(nor)
                g.p.append(P + nor * r)
            }
        }
        for i in 0..<tubular { segment(i) }
        segment(closed ? 0 : tubular)
        var idx: [UInt32] = []
        let R = UInt32(radial)
        for j in 1...UInt32(tubular) {
            for i in 1...R {
                let a = (R + 1) * (j - 1) + (i - 1), b = (R + 1) * j + (i - 1)
                let c = (R + 1) * j + i, d = (R + 1) * (j - 1) + i
                idx += [a, b, d, b, c, d]
            }
        }
        g.idx = idx
        return g
    }

    /// IcosahedronGeometry(radius, detail): non-indexed, like three's PolyhedronGeometry.
    static func icosahedron(_ radius: Double, _ detail: Int) -> Geo {
        let t = (1 + sqrt(5.0)) / 2
        let v: [V3] = [V3(-1, t, 0), V3(1, t, 0), V3(-1, -t, 0), V3(1, -t, 0), V3(0, -1, t), V3(0, 1, t),
                       V3(0, -1, -t), V3(0, 1, -t), V3(t, 0, -1), V3(t, 0, 1), V3(-t, 0, -1), V3(-t, 0, 1)]
        let ind = [0, 11, 5, 0, 5, 1, 0, 1, 7, 0, 7, 10, 0, 10, 11, 1, 5, 9, 5, 11, 4, 11, 10, 2, 10, 7, 6, 7, 1, 8,
                   3, 9, 4, 3, 4, 2, 3, 2, 6, 3, 6, 8, 3, 8, 9, 4, 9, 5, 2, 4, 11, 6, 2, 10, 8, 6, 7, 9, 8, 1]
        var out: [V3] = []
        let cols = detail + 1
        for f in stride(from: 0, to: ind.count, by: 3) {
            let a = v[ind[f]], b = v[ind[f + 1]], c = v[ind[f + 2]]
            var grid: [[V3]] = []
            for i in 0...cols {
                let aj = lerp3(a, c, Double(i) / Double(cols)), bj = lerp3(b, c, Double(i) / Double(cols))
                let rows = cols - i
                var row: [V3] = []
                for j in 0...rows {
                    if j == 0 && i == cols { row.append(aj) } else { row.append(lerp3(aj, bj, Double(j) / Double(rows))) }
                }
                grid.append(row)
            }
            for i in 0..<cols {
                for j in 0..<(2 * (cols - i) - 1) {
                    let k = j / 2
                    if j % 2 == 0 { out += [grid[i][k + 1], grid[i + 1][k], grid[i][k]] }
                    else { out += [grid[i][k + 1], grid[i + 1][k + 1], grid[i + 1][k]] }
                }
            }
        }
        var g = Geo()
        g.p = out.map { nrmz($0) * radius }
        if detail == 0 { g.computeNormals() } else { g.n = g.p.map { nrmz($0) } }
        return g
    }

    // MARK: prims.ts helpers

    /// Rounded box centered at the origin (prims.ts roundedBoxGeo).
    static func roundedBox(_ w: Double, _ h: Double, _ d: Double, _ r0: Double, _ k: Int = 2, _ mid: (Int, Int, Int) = (2, 1, 2), _ bulge: Double = 0) -> Geo {
        let r = max(0, min(r0, w / 2, h / 2, d / 2))
        if r < 1e-4 { return box(w, h, d) }
        let nx = 2 * k + mid.0, ny = 2 * k + mid.1, nz = 2 * k + mid.2
        var g = box(1, 1, 1, nx, ny, nz)
        let fx = 0.5 - Double(k) / Double(nx), fy = 0.5 - Double(k) / Double(ny), fz = 0.5 - Double(k) / Double(nz)
        let ex = w / 2 - r, ey = h / 2 - r, ez = d / 2 - r
        let hw = w / 2, hd = d / 2
        func arc(_ p: Double, _ f: Double) -> Double { (p < 0 ? -1 : (p > 0 ? 1 : 0)) * max(0, abs(p) - f) / (0.5 - f) }
        func inner(_ p: Double, _ f: Double) -> Double { f > 1e-9 ? clamp(p / f, -1, 1) : 0 }
        for i in g.p.indices {
            let px = g.p[i].x, py = g.p[i].y, pz = g.p[i].z
            var tx = arc(px, fx), ty = arc(py, fy), tz = arc(pz, fz)
            var len = (tx * tx + ty * ty + tz * tz).squareRoot()
            if len == 0 { len = 1 }
            tx /= len; ty /= len; tz /= len
            let X = inner(px, fx) * ex + r * tx
            var Y = inner(py, fy) * ey + r * ty
            let Z = inner(pz, fz) * ez + r * tz
            var nX = tx, nY = ty, nZ = tz
            if bulge != 0 {
                let ux = X / hw, uz = Z / hd
                let gx = max(0, 1 - ux * ux), gz = max(0, 1 - uz * uz)
                Y += (Y < 0 ? -1 : (Y > 0 ? 1 : 0)) * bulge * gx * gz
                let ddx = gx > 0 ? bulge * (-2 * X / (hw * hw)) * gz : 0
                let ddz = gz > 0 ? bulge * (-2 * Z / (hd * hd)) * gx : 0
                let ay = abs(ty)
                nX = tx - ay * ddx
                nZ = tz - ay * ddz
                var nl = (nX * nX + nY * nY + nZ * nZ).squareRoot()
                if nl == 0 { nl = 1 }
                nX /= nl; nY /= nl; nZ /= nl
            }
            g.p[i] = V3(X, Y, Z)
            g.n[i] = V3(nX, nY, nZ)
        }
        return g
    }

    /// Cylinder (or cone) whose axis runs from a to b; r at a, rEnd at b.
    static func rod(_ a: V3, _ b: V3, _ r: Double, _ segs: Int = 8, _ rEnd: Double? = nil) -> Geo {
        var dir = b - a
        let len = max(simd_length(dir), 1e-5)
        let g = cylinder(rEnd ?? r, r, len, segs, 1, false)
        if simd_length_squared(dir) < 1e-12 { dir = V3(0, 1, 0) }
        let q = Xf.fromUnitVectors(V3(0, 1, 0), simd_normalize(dir))
        return g.applying(Xf.compose((a + b) * 0.5, q, V3(1, 1, 1)))
    }

    /// Box from a to b: w along widthDir (made perpendicular), t along the remaining axis.
    static func board(_ a: V3, _ b: V3, _ w: Double, _ t: Double, _ widthDir: V3 = V3(1, 0, 0)) -> Geo {
        var L = b - a
        let len = max(simd_length(L), 1e-5)
        L = nrmz(L)
        var W = widthDir - L * simd_dot(widthDir, L)
        if simd_length_squared(W) < 1e-8 {
            W = V3(1, 0, 0) - L * L.x
            if simd_length_squared(W) < 1e-8 { W = V3(0, 0, 1) - L * L.z }
        }
        W = nrmz(W)
        let T = simd_cross(W, L)
        let m = simd_double4x4(SIMD4(W, 0), SIMD4(L, 0), SIMD4(T, 0), SIMD4((a + b) * 0.5, 1))
        return box(w, len, t).applying(m)
    }

    /// Tapered rectangular block, bottom at y = 0. dzTop shifts the top face along z. Flat normals.
    static func frustumBox(_ w0: Double, _ d0: Double, _ w1: Double, _ d1: Double, _ h: Double, _ dzTop: Double = 0) -> Geo {
        let b0 = V3(-w0 / 2, 0, -d0 / 2), b1 = V3(w0 / 2, 0, -d0 / 2), b2 = V3(w0 / 2, 0, d0 / 2), b3 = V3(-w0 / 2, 0, d0 / 2)
        let t0 = V3(-w1 / 2, h, -d1 / 2 + dzTop), t1 = V3(w1 / 2, h, -d1 / 2 + dzTop)
        let t2 = V3(w1 / 2, h, d1 / 2 + dzTop), t3 = V3(-w1 / 2, h, d1 / 2 + dzTop)
        return quads([[b0, b1, b2, b3], [t0, t3, t2, t1], [b3, b2, t2, t3], [b1, b0, t0, t1], [b2, b1, t1, t2], [b0, b3, t3, t0]])
    }

    /// Non-indexed quads (each 4 points, counter-clockwise seen from outside), flat normals.
    static func quads(_ qs: [[V3]]) -> Geo {
        var g = Geo()
        for q in qs { for t in [0, 1, 2, 0, 2, 3] { g.p.append(q[t]) } }
        g.computeNormals()
        return g
    }

    /// Indexed parametric grid surface with smooth normals.
    static func surface(_ nu: Int, _ nv: Int, _ fn: (Double, Double) -> V3) -> Geo {
        var g = Geo()
        for j in 0...nv { for i in 0...nu { g.p.append(fn(Double(i) / Double(nu), Double(j) / Double(nv))) } }
        var idx: [UInt32] = []
        let W = UInt32(nu + 1)
        for j in 0..<UInt32(nv) {
            for i in 0..<UInt32(nu) {
                let a = j * W + i, b = a + 1, c = a + W, d = c + 1
                idx += [a, b, c, b, d, c]
            }
        }
        g.idx = idx
        g.computeNormals()
        return g
    }

    static func randUnit(_ rng: Rng) -> V3 {
        let z = rng.range(-1, 1)
        let a = rng.range(0, TAU)
        let r = max(0, 1 - z * z).squareRoot()
        return V3(r * cos(a), z, r * sin(a))
    }

    struct RockOpts {
        var detail = 2
        var lump = 1.0
        var cuts = 5
        var flatBase = -0.4
        var cutMin = 0.74
        var flatTop: Double?
        var smooth = false
    }

    /// Seeded irregular rock fit exactly to size [w, d, h] (prims.ts rockGeo).
    static func rock(_ seed: UInt32, _ size: V3, _ o: RockOpts = RockOpts()) -> Geo {
        let rng = Rng(seed)
        var g = icosahedron(1, o.detail)
        var bumps: [(d: V3, a: Double, w: Double)] = []
        for _ in 0..<8 {
            let d = randUnit(rng)
            let a = rng.range(-0.1, 0.16) * o.lump
            let w = rng.range(0.25, 0.8)
            bumps.append((d, a, w))
        }
        var cuts: [(n: V3, c: Double)] = []
        for _ in 0..<o.cuts {
            var n = randUnit(rng)
            n.y = n.y * 0.5 + 0.15
            n = nrmz(n)
            cuts.append((n, rng.range(o.cutMin, min(0.97, o.cutMin + 0.18))))
        }
        let fb = o.flatBase
        for i in g.p.indices {
            var v = nrmz(g.p[i])
            var r = 1.0
            for b in bumps { r += b.a * exp(-(1 - simd_dot(v, b.d)) / (b.w * 0.35)) }
            for cu in cuts {
                let dn = simd_dot(v, cu.n)
                if dn > 1e-3 { r = min(r, cu.c / dn) }
            }
            v *= r
            if v.y < fb { v.y = fb + (v.y - fb) * 0.06 }
            if let ft = o.flatTop, v.y > ft { v.y = ft + (v.y - ft) * 0.08 }
            g.p[i] = v
        }
        if o.smooth { g = weld(g); g.computeNormals() } else { g.computeNormals() }
        return fit(g, size)
    }
    static func rock(_ seed: String, _ size: V3, _ o: RockOpts = RockOpts()) -> Geo { rock(plantHash(seed), size, o) }

    /// Translates and scales so the bounding box is exactly [w, d, h] with its bottom center at the origin.
    static func fit(_ g0: Geo, _ size: V3) -> Geo {
        let (lo, hi) = g0.bbox()
        let g = g0.translated(-(lo.x + hi.x) / 2, -lo.y, -(lo.z + hi.z) / 2)
        return g.scaled(size.x / max(1e-6, hi.x - lo.x), size.z / max(1e-6, hi.y - lo.y), size.y / max(1e-6, hi.z - lo.z))
    }

    /// Merges duplicate positions into an indexed mesh.
    static func weld(_ g: Geo) -> Geo {
        var map: [SIMD3<Int>: UInt32] = [:]
        var out = Geo()
        var idx: [UInt32] = []
        for v in g.nonIndexed().p {
            let key = SIMD3<Int>(Int((v.x * 1e4).rounded()), Int((v.y * 1e4).rounded()), Int((v.z * 1e4).rounded()))
            if let id = map[key] { idx.append(id); continue }
            let id = UInt32(out.p.count)
            map[key] = id
            out.p.append(v)
            idx.append(id)
        }
        out.idx = idx
        return out
    }

    /// Offsets a simple polygon inward by d (either winding).
    static func offsetPoly(_ p: [P2], _ d: Double) -> [P2] {
        var area = 0.0
        for i in p.indices { let a = p[i], b = p[(i + 1) % p.count]; area += a.x * b.y - b.x * a.y }
        let sgn: Double = area > 0 ? 1 : -1
        let lines: [(x: Double, y: Double, dx: Double, dy: Double)] = p.indices.map { i in
            let a = p[i], b = p[(i + 1) % p.count]
            let dx = b.x - a.x, dy = b.y - a.y
            var l = (dx * dx + dy * dy).squareRoot()
            if l == 0 { l = 1 }
            return (a.x + (-dy / l * sgn) * d, a.y + (dx / l * sgn) * d, dx, dy)
        }
        return lines.indices.map { i in
            let L1 = lines[i], L0 = lines[(i - 1 + lines.count) % lines.count]
            let den = L0.dx * L1.dy - L0.dy * L1.dx
            if abs(den) < 1e-9 { return P2(L1.x, L1.y) }
            let t = ((L1.x - L0.x) * L1.dy - (L1.y - L0.y) * L1.dx) / den
            return P2(L0.x + L0.dx * t, L0.y + L0.dy * t)
        }
    }
}

// MARK: - Catmull-Rom curve (three.js CatmullRomCurve3 + Curve arc-length helpers)

final class CatmullRom {
    let pts: [V3]
    let closed: Bool
    private var lengths: [Double] = []

    init(_ pts: [V3], closed: Bool) { self.pts = pts; self.closed = closed }

    func point(_ t: Double) -> V3 {
        let l = pts.count
        let p = Double(l - (closed ? 0 : 1)) * t
        var ip = Int(p.rounded(.down))
        var w = p - Double(ip)
        if closed { ip += ip > 0 ? 0 : (Int((abs(Double(ip)) / Double(l)).rounded(.down)) + 1) * l }
        else if w == 0 && ip == l - 1 { ip = l - 2; w = 1 }
        let p0 = (closed || ip > 0) ? pts[(ip - 1) % l] : (pts[0] - pts[1]) + pts[0]
        let p1 = pts[ip % l], p2 = pts[(ip + 1) % l]
        let p3 = (closed || ip + 2 < l) ? pts[(ip + 2) % l] : (pts[l - 1] - pts[l - 2]) + pts[l - 1]
        func calc(_ x0: Double, _ x1: Double, _ x2: Double, _ x3: Double) -> Double {
            let t0 = 0.5 * (x2 - x0), t1 = 0.5 * (x3 - x1)
            let c0 = x1, c1 = t0, c2 = -3 * x1 + 3 * x2 - 2 * t0 - t1, c3 = 2 * x1 - 2 * x2 + t0 + t1
            return c0 + c1 * w + c2 * w * w + c3 * w * w * w
        }
        return V3(calc(p0.x, p1.x, p2.x, p3.x), calc(p0.y, p1.y, p2.y, p3.y), calc(p0.z, p1.z, p2.z, p3.z))
    }

    private func arcLengths() -> [Double] {
        if !lengths.isEmpty { return lengths }
        let div = 200
        var out = [0.0]
        var last = point(0), sum = 0.0
        for p in 1...div {
            let cur = point(Double(p) / Double(div))
            sum += simd_distance(cur, last)
            out.append(sum)
            last = cur
        }
        lengths = out
        return out
    }

    func uToT(_ u: Double) -> Double {
        let a = arcLengths()
        let il = a.count
        let target = u * a[il - 1]
        var low = 0, high = il - 1
        while low <= high {
            let i = low + (high - low) / 2
            let cmp = a[i] - target
            if cmp < 0 { low = i + 1 } else if cmp > 0 { high = i - 1 } else { high = i; break }
        }
        let i = max(0, high)
        if a[i] == target { return Double(i) / Double(il - 1) }
        guard i + 1 < il else { return 1 }
        let seg = a[i + 1] - a[i]
        return (Double(i) + (seg > 0 ? (target - a[i]) / seg : 0)) / Double(il - 1)
    }

    func pointAt(_ u: Double) -> V3 { point(uToT(u)) }

    func tangent(_ t: Double) -> V3 {
        let t1 = max(0, t - 0.0001), t2 = min(1, t + 0.0001)
        return nrmz(point(t2) - point(t1))
    }

    func frenetFrames(_ segments: Int, closed: Bool) -> ([V3], [V3], [V3]) {
        var T: [V3] = [], N: [V3] = [], B: [V3] = []
        for i in 0...segments { T.append(tangent(uToT(Double(i) / Double(segments)))) }
        var minV = Double.greatestFiniteMagnitude
        let tx = abs(T[0].x), ty = abs(T[0].y), tz = abs(T[0].z)
        var axis = V3(1, 0, 0)
        if tx <= minV { minV = tx; axis = V3(1, 0, 0) }
        if ty <= minV { minV = ty; axis = V3(0, 1, 0) }
        if tz <= minV { axis = V3(0, 0, 1) }
        let vec = nrmz(simd_cross(T[0], axis))
        N.append(simd_cross(T[0], vec))
        B.append(simd_cross(T[0], N[0]))
        for i in 1...segments {
            var n = N[i - 1]
            let v = simd_cross(T[i - 1], T[i])
            if simd_length(v) > Double.ulpOfOne {
                let th = acos(clamp(simd_dot(T[i - 1], T[i]), -1, 1))
                n = simd_quatd(angle: th, axis: nrmz(v)).act(n)
            }
            N.append(n)
            B.append(simd_cross(T[i], n))
        }
        if closed {
            var th = acos(clamp(simd_dot(N[0], N[segments]), -1, 1)) / Double(segments)
            if simd_dot(T[0], simd_cross(N[0], N[segments])) > 0 { th = -th }
            for i in 1...segments {
                N[i] = simd_quatd(angle: th * Double(i), axis: T[i]).act(N[i])
                B[i] = simd_cross(T[i], N[i])
            }
        }
        return (T, N, B)
    }
}

// MARK: - Shapes and extrusion (three.js Shape, Path, ShapeUtils, ExtrudeGeometry)

/// A 2D outline built from lines and circular arcs, with optional holes.
final class PShape {
    private enum Seg { case line(P2, P2); case arc(P2, Double, Double, Double, Bool) }
    private var segs: [Seg] = []
    private var cur = P2(0, 0)
    private var start = P2(0, 0)
    var holes: [PShape] = []

    init() {}
    init(_ pts: [P2]) {
        guard let f = pts.first else { return }
        moveTo(f.x, f.y)
        for p in pts.dropFirst() { lineTo(p.x, p.y) }
        closePath()
    }

    func moveTo(_ x: Double, _ y: Double) { cur = P2(x, y); start = cur }
    func lineTo(_ x: Double, _ y: Double) { let p = P2(x, y); segs.append(.line(cur, p)); cur = p }
    func closePath() { if cur != start { segs.append(.line(cur, start)); cur = start } }

    private static func arcPoint(_ c: P2, _ r: Double, _ a0: Double, _ a1: Double, _ cw: Bool, _ t: Double) -> P2 {
        let twoPi = Double.pi * 2
        var delta = a1 - a0
        let same = abs(delta) < Double.ulpOfOne
        while delta < 0 { delta += twoPi }
        while delta > twoPi { delta -= twoPi }
        if delta < Double.ulpOfOne { delta = same ? 0 : twoPi }
        if cw && !same { delta = delta == twoPi ? -twoPi : delta - twoPi }
        let a = a0 + t * delta
        return P2(c.x + r * cos(a), c.y + r * sin(a))
    }

    func absarc(_ x: Double, _ y: Double, _ r: Double, _ a0: Double, _ a1: Double, _ cw: Bool = false) {
        let first = PShape.arcPoint(P2(x, y), r, a0, a1, cw, 0)
        if !segs.isEmpty, first != cur { lineTo(first.x, first.y) }
        segs.append(.arc(P2(x, y), r, a0, a1, cw))
        cur = PShape.arcPoint(P2(x, y), r, a0, a1, cw, 1)
    }

    /// Path.getPoints(divisions): lines give their end points, arcs 2 x divisions segments.
    func points(_ divisions: Int) -> [P2] {
        var out: [P2] = []
        func push(_ p: P2) { if out.last != p { out.append(p) } }
        for s in segs {
            switch s {
            case .line(let a, let b): push(a); push(b)
            case .arc(let c, let r, let a0, let a1, let cw):
                let res = divisions * 2
                for i in 0...res { push(PShape.arcPoint(c, r, a0, a1, cw, Double(i) / Double(res))) }
            }
        }
        return out
    }
}

enum Extrude {
    struct Bevel { var t: Double; var s: Double?; var seg: Int? }

    static func area(_ c: [P2]) -> Double {
        var a = 0.0
        var p = c.count - 1
        for q in c.indices { a += c[p].x * c[q].y - c[q].x * c[p].y; p = q }
        return a * 0.5
    }

    private static func mergeOverlapping(_ pts: inout [P2]) {
        guard pts.count > 1 else { return }
        var out: [P2] = []
        for p in pts {
            if let l = out.last {
                let s = max(abs(p.x), abs(p.y), abs(l.x), abs(l.y))
                if simd_distance_squared(p, l) <= 1e-20 * s * s { continue }
            }
            out.append(p)
        }
        if out.count > 1, let f = out.first, let l = out.last {
            let s = max(abs(f.x), abs(f.y), abs(l.x), abs(l.y))
            if simd_distance_squared(f, l) <= 1e-20 * s * s { out.removeLast() }
        }
        pts = out
    }

    /// ExtrudeGeometry(shape, {depth, bevel..., curveSegments, steps: 1}): z from -bevel to depth + bevel.
    static func raw(_ shape: PShape, depth: Double, bevel: Bevel?, curve: Int) -> Geo {
        let bevelOn = bevel != nil && bevel!.t > 0
        let bevelT = bevelOn ? bevel!.t : 0
        let bevelS = bevelOn ? (bevel!.s ?? bevel!.t) : 0
        let bevelSeg = bevelOn ? (bevel!.seg ?? 2) : 0
        var contour = shape.points(curve)
        var holes = shape.holes.map { $0.points(curve) }
        // three removes a duplicated closing point, then makes the outline clockwise and holes
        // counter-clockwise.
        if area(contour) >= 0 {
            contour.reverse()
            for h in holes.indices where area(holes[h]) < 0 { holes[h].reverse() }
        }
        mergeOverlapping(&contour)
        for h in holes.indices { mergeOverlapping(&holes[h]) }
        guard contour.count >= 3 else { return Geo() }
        let vertices = contour + holes.flatMap { $0 }
        let vlen = vertices.count

        func bevelVec(_ p: P2, _ prev: P2, _ next: P2) -> P2 {
            let vpx = p.x - prev.x, vpy = p.y - prev.y
            let vnx = next.x - p.x, vny = next.y - p.y
            let vpl2 = vpx * vpx + vpy * vpy
            let col = vpx * vny - vpy * vnx
            var tx: Double, ty: Double, shrink: Double
            if abs(col) > Double.ulpOfOne {
                let vpl = vpl2.squareRoot(), vnl = (vnx * vnx + vny * vny).squareRoot()
                let psx = prev.x - vpy / vpl, psy = prev.y + vpx / vpl
                let nsx = next.x - vny / vnl, nsy = next.y + vnx / vnl
                let sf = ((nsx - psx) * vny - (nsy - psy) * vnx) / (vpx * vny - vpy * vnx)
                tx = psx + vpx * sf - p.x
                ty = psy + vpy * sf - p.y
                let tl2 = tx * tx + ty * ty
                if tl2 <= 2 { return P2(tx, ty) }
                shrink = (tl2 / 2).squareRoot()
            } else {
                var same = false
                if vpx > Double.ulpOfOne { if vnx > Double.ulpOfOne { same = true } }
                else if vpx < -Double.ulpOfOne { if vnx < -Double.ulpOfOne { same = true } }
                else if (vpy > 0 ? 1 : (vpy < 0 ? -1 : 0)) == (vny > 0 ? 1 : (vny < 0 ? -1 : 0)) { same = true }
                if same { tx = -vpy; ty = vpx; shrink = vpl2.squareRoot() }
                else { tx = vpx; ty = vpy; shrink = (vpl2 / 2).squareRoot() }
            }
            return P2(tx / shrink, ty / shrink)
        }
        func moves(_ ring: [P2]) -> [P2] {
            ring.indices.map { i in bevelVec(ring[i], ring[(i - 1 + ring.count) % ring.count], ring[(i + 1) % ring.count]) }
        }
        let cMoves = moves(contour)
        let hMoves = holes.map(moves)
        let vMoves = cMoves + hMoves.flatMap { $0 }

        var place: [V3] = []
        var faces: [(Int, Int, Int)]
        if bevelSeg == 0 {
            faces = triangulate(contour, holes)
        } else {
            var cc: [P2] = [], eh: [[P2]] = []
            for b in 0..<bevelSeg {
                let t = Double(b) / Double(bevelSeg)
                let z = bevelT * cos(t * .pi / 2)
                let bs = bevelS * sin(t * .pi / 2)
                for i in contour.indices {
                    let v = contour[i] + cMoves[i] * bs
                    place.append(V3(v.x, v.y, -z))
                    if b == 0 { cc.append(v) }
                }
                for h in holes.indices {
                    var one: [P2] = []
                    for i in holes[h].indices {
                        let v = holes[h][i] + hMoves[h][i] * bs
                        place.append(V3(v.x, v.y, -z))
                        if b == 0 { one.append(v) }
                    }
                    if b == 0 { eh.append(one) }
                }
            }
            faces = triangulate(cc, eh)
        }
        for i in 0..<vlen {
            let v = bevelOn ? vertices[i] + vMoves[i] * bevelS : vertices[i]
            place.append(V3(v.x, v.y, 0))
        }
        for i in 0..<vlen {
            let v = bevelOn ? vertices[i] + vMoves[i] * bevelS : vertices[i]
            place.append(V3(v.x, v.y, depth))
        }
        if bevelSeg > 0 {
            for b in stride(from: bevelSeg - 1, through: 0, by: -1) {
                let t = Double(b) / Double(bevelSeg)
                let z = bevelT * cos(t * .pi / 2)
                let bs = bevelS * sin(t * .pi / 2)
                for i in contour.indices { let v = contour[i] + cMoves[i] * bs; place.append(V3(v.x, v.y, depth + z)) }
                for h in holes.indices {
                    for i in holes[h].indices { let v = holes[h][i] + hMoves[h][i] * bs; place.append(V3(v.x, v.y, depth + z)) }
                }
            }
        }
        var g = Geo()
        func f3(_ a: Int, _ b: Int, _ c: Int) { g.p += [place[a], place[b], place[c]] }
        let steps = 1
        if bevelOn {
            for f in faces { f3(f.2, f.1, f.0) }
            let off = vlen * (steps + bevelSeg * 2)
            for f in faces { f3(f.0 + off, f.1 + off, f.2 + off) }
        } else {
            for f in faces { f3(f.2, f.1, f.0) }
            for f in faces { f3(f.0 + vlen * steps, f.1 + vlen * steps, f.2 + vlen * steps) }
        }
        func sidewalls(_ ring: [P2], _ off: Int) {
            var i = ring.count
            while true {
                i -= 1
                if i < 0 { break }
                let j = i
                let k = i - 1 < 0 ? ring.count - 1 : i - 1
                for s in 0..<(steps + bevelSeg * 2) {
                    let s1 = vlen * s, s2 = vlen * (s + 1)
                    let a = off + j + s1, b = off + k + s1, c = off + k + s2, d = off + j + s2
                    g.p += [place[a], place[b], place[d], place[b], place[c], place[d]]
                }
            }
        }
        var lo = 0
        sidewalls(contour, lo)
        lo += contour.count
        for h in holes { sidewalls(h, lo); lo += h.count }
        g.computeNormals()
        return g
    }

    // MARK: Triangulation with holes (ear clipping after bridging holes into the outline)

    /// Triangles as index triples into contour + holes (concatenated), counter-clockwise.
    static func triangulate(_ contour: [P2], _ holes: [[P2]]) -> [(Int, Int, Int)] {
        let all = contour + holes.flatMap { $0 }
        var ring = Array(0..<contour.count)
        if area(contour) < 0 { ring.reverse() }
        var offset = contour.count
        var holeRings: [[Int]] = []
        for h in holes {
            var r = Array(offset..<(offset + h.count))
            if area(h) > 0 { r.reverse() }
            if r.count >= 3 { holeRings.append(r) }
            offset += h.count
        }
        holeRings.sort { (a, b) in a.map { all[$0].x }.max()! > b.map { all[$0].x }.max()! }
        for hr in holeRings { ring = bridge(ring, hr, all) }
        return earClip(ring, all)
    }

    private static func bridge(_ ring: [Int], _ hole: [Int], _ pts: [P2]) -> [Int] {
        var mi = 0
        for i in hole.indices where pts[hole[i]].x > pts[hole[mi]].x { mi = i }
        let m = pts[hole[mi]]
        // Ray toward +x: nearest edge crossing.
        var best = -1
        var bestX = Double.infinity
        for i in ring.indices {
            let a = pts[ring[i]], b = pts[ring[(i + 1) % ring.count]]
            if (a.y > m.y) == (b.y > m.y) { continue }
            let x = a.x + (m.y - a.y) / (b.y - a.y) * (b.x - a.x)
            if x >= m.x && x < bestX { bestX = x; best = a.x > b.x ? i : (i + 1) % ring.count }
        }
        if best < 0 {
            // Fallback: nearest outline vertex.
            best = ring.indices.min { simd_distance_squared(pts[ring[$0]], m) < simd_distance_squared(pts[ring[$1]], m) } ?? 0
        } else {
            // Prefer a reflex vertex inside the triangle (m, crossing, candidate) with the smallest angle.
            let ip = P2(bestX, m.y), cand = pts[ring[best]]
            var bestAng = Double.infinity
            for i in ring.indices {
                let p = pts[ring[i]]
                if p.x < m.x { continue }
                if pointInTri(p, m, ip, cand) || p == cand {
                    let ang = abs(atan2(p.y - m.y, p.x - m.x))
                    let d = simd_distance_squared(p, m)
                    if ang < bestAng - 1e-12 || (abs(ang - bestAng) <= 1e-12 && d < simd_distance_squared(pts[ring[best]], m)) {
                        if segmentClear(m, p, ring, pts) { bestAng = ang; best = i }
                    }
                }
            }
        }
        var out = Array(ring[0...best])
        for k in 0...hole.count { out.append(hole[(mi + k) % hole.count]) }
        out.append(ring[best])
        if best + 1 < ring.count { out += ring[(best + 1)...] }
        return out
    }

    private static func segmentClear(_ a: P2, _ b: P2, _ ring: [Int], _ pts: [P2]) -> Bool {
        for i in ring.indices {
            let c = pts[ring[i]], d = pts[ring[(i + 1) % ring.count]]
            if c == b || d == b || c == a || d == a { continue }
            if cross(a, b, c) * cross(a, b, d) < 0 && cross(c, d, a) * cross(c, d, b) < 0 { return false }
        }
        return true
    }

    @inline(__always) static func cross(_ o: P2, _ a: P2, _ b: P2) -> Double { (a.x - o.x) * (b.y - o.y) - (a.y - o.y) * (b.x - o.x) }

    private static func pointInTri(_ p: P2, _ a: P2, _ b: P2, _ c: P2) -> Bool {
        let d1 = cross(a, b, p), d2 = cross(b, c, p), d3 = cross(c, a, p)
        let neg = d1 < 0 || d2 < 0 || d3 < 0, pos = d1 > 0 || d2 > 0 || d3 > 0
        return !(neg && pos)
    }

    private static func earClip(_ ring0: [Int], _ pts: [P2]) -> [(Int, Int, Int)] {
        var ring = ring0
        var out: [(Int, Int, Int)] = []
        var guardCount = 0
        while ring.count > 3 && guardCount < 100_000 {
            guardCount += 1
            let n = ring.count
            var clipped = false
            for i in 0..<n {
                let ia = ring[(i - 1 + n) % n], ib = ring[i], ic = ring[(i + 1) % n]
                let a = pts[ia], b = pts[ib], c = pts[ic]
                let cr = cross(a, b, c)
                if abs(cr) < 1e-14 {
                    // Degenerate (collinear or repeated) vertex: drop it.
                    ring.remove(at: i)
                    clipped = true
                    break
                }
                if cr < 0 { continue }
                var inside = false
                for j in 0..<n {
                    let ip = ring[j]
                    if ip == ia || ip == ib || ip == ic { continue }
                    let p = pts[ip]
                    if p == a || p == b || p == c { continue }
                    if cross(a, b, p) > 1e-14 && cross(b, c, p) > 1e-14 && cross(c, a, p) > 1e-14 { inside = true; break }
                }
                if inside { continue }
                out.append((ia, ib, ic))
                ring.remove(at: i)
                clipped = true
                break
            }
            if !clipped {
                // No ear found (self-touching outline): clip the most convex vertex to make progress.
                var bi = 0, bc = -Double.infinity
                for i in 0..<n {
                    let c = cross(pts[ring[(i - 1 + n) % n]], pts[ring[i]], pts[ring[(i + 1) % n]])
                    if c > bc { bc = c; bi = i }
                }
                if bc > 0 { out.append((ring[(bi - 1 + n) % n], ring[bi], ring[(bi + 1) % n])) }
                ring.remove(at: bi)
            }
        }
        if ring.count == 3, cross(pts[ring[0]], pts[ring[1]], pts[ring[2]]) > 0 { out.append((ring[0], ring[1], ring[2])) }
        return out
    }
}
