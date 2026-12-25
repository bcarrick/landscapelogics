// Copied from apps/mac/Sources/GroundworkApp/Plants/PlantGeo.swift by apps/tv/scripts/sync-scene.mjs. Don't edit it here.

// Geometry builder and primitives shared by the plant generators (port of src/plants/gen/geo.ts).
// Units are meters, +Y up, origin at the plant's base center. Colors are linear RGB.

import Foundation
import simd

typealias V3 = SIMD3<Double>
typealias RGB = SIMD3<Double>
typealias UVRect = (Double, Double, Double, Double)

let UP = V3(0, 1, 0)

@inline(__always) func v3(_ x: Double = 0, _ y: Double = 0, _ z: Double = 0) -> V3 { V3(x, y, z) }

/// Normalizes, leaving a zero vector unchanged (like three.js).
@inline(__always) func nrmz(_ v: V3) -> V3 {
    let l = simd_length(v)
    return l > 0 ? v / l : v
}
@inline(__always) func lenSq(_ v: V3) -> Double { simd_length_squared(v) }
@inline(__always) func lerp3(_ a: V3, _ b: V3, _ t: Double) -> V3 { a + (b - a) * t }
@inline(__always) func clamp(_ x: Double, _ a: Double, _ b: Double) -> Double { max(a, min(b, x)) }
@inline(__always) func withY(_ v: V3, _ y: Double) -> V3 { V3(v.x, y, v.z) }
func rotate(_ v: V3, axis: V3, angle: Double) -> V3 { simd_quatd(angle: angle, axis: nrmz(axis)).act(v) }
func degToRad(_ d: Double) -> Double { d * .pi / 180 }

/// sRGB hex to linear RGB (matches three.js Color with color management).
func rgb(_ hex: String) -> RGB {
    var s = hex.trimmingCharacters(in: .whitespaces)
    if s.hasPrefix("#") { s.removeFirst() }
    var v: UInt64 = 0x9a9a9a
    if s.count == 3 { s = s.map { "\($0)\($0)" }.joined() }
    if s.count == 6 { Scanner(string: s).scanHexInt64(&v) }
    func lin(_ c: UInt64) -> Double {
        let x = Double(c) / 255
        return x < 0.04045 ? x * 0.0773993808 : pow(x * 0.9478672986 + 0.0521327014, 2.4)
    }
    return RGB(lin((v >> 16) & 255), lin((v >> 8) & 255), lin(v & 255))
}
func mix(_ a: RGB, _ b: RGB, _ t: Double) -> RGB { a + (b - a) * t }
func mul(_ a: RGB, _ k: Double) -> RGB { a * k }

final class MeshBuilder {
    var p: [SIMD3<Float>] = []
    var n: [SIMD3<Float>] = []
    var uv: [SIMD2<Float>] = []
    var c: [SIMD3<Float>] = []
    var idx: [UInt32] = []
    /// Group id per triangle. A group (one card, one strip segment) gets a single color decision
    /// when vertex colors are converted to materials.
    var groups: [Int32] = []
    var group: Int32 = 0

    var vcount: Int { p.count }
    var tris: Int { idx.count / 3 }

    @discardableResult
    func vert(_ pos: V3, _ nrm: V3, _ u: Double, _ v: Double, _ col: RGB) -> UInt32 {
        p.append(SIMD3<Float>(Float(pos.x), Float(pos.y), Float(pos.z)))
        n.append(SIMD3<Float>(Float(nrm.x), Float(nrm.y), Float(nrm.z)))
        uv.append(SIMD2<Float>(Float(u), Float(v)))
        c.append(SIMD3<Float>(Float(col.x), Float(col.y), Float(col.z)))
        return UInt32(p.count - 1)
    }
    func tri(_ a: UInt32, _ b: UInt32, _ c: UInt32) {
        idx += [a, b, c]
        groups.append(group)
    }
    func quad(_ a: UInt32, _ b: UInt32, _ c: UInt32, _ d: UInt32) {
        idx += [a, b, c, a, c, d]
        groups += [group, group]
    }
    func newGroup() { group += 1 }
}

func anyPerp(_ t: V3) -> V3 {
    let a = abs(t.y) < 0.9 ? UP : V3(1, 0, 0)
    return nrmz(simd_cross(t, a))
}

/// Tangents along a polyline (central differences).
func tangents(_ pts: [V3]) -> [V3] {
    pts.indices.map { i in
        let a = pts[max(0, i - 1)], b = pts[min(pts.count - 1, i + 1)]
        let t = b - a
        return lenSq(t) > 1e-12 ? simd_normalize(t) : UP
    }
}

struct TubeOpts {
    var ribs = 0
    var ribDepth = 0.0
    var flare = 0.0
    var capEnd = false
    var uRepeat = 1.0
}

/// Generalized cylinder along a path with parallel-transport frames.
func tube(_ b: MeshBuilder, _ pts: [V3], _ radii: [Double], _ radial: Int, _ color: (Double, Double) -> RGB, _ o: TubeOpts = TubeOpts()) {
    guard pts.count >= 2 else { return }
    let T = tangents(pts)
    var N = anyPerp(T[0])
    var lens = [0.0]
    for i in 1..<pts.count { lens.append(lens[i - 1] + simd_distance(pts[i], pts[i - 1])) }
    let total = lens.last! > 0 ? lens.last! : 1
    let circ = max(1e-3, 2 * .pi * radii[0])
    let start = UInt32(b.vcount)
    b.newGroup()
    for i in 0..<pts.count {
        if i > 0 { N = nrmz(simd_quatd(from: T[i - 1], to: T[i]).act(N)) }
        let B = nrmz(simd_cross(T[i], N))
        let t = lens[i] / total
        for j in 0...radial {
            let a = Double(j) / Double(radial) * .pi * 2
            let dir = N * cos(a) + B * sin(a)
            var r = radii[i]
            if o.ribs > 0 { r *= 1 - o.ribDepth * (0.5 - 0.5 * cos(a * Double(o.ribs))) }
            if o.flare != 0, i == 0 { r *= 1 + o.flare * (0.75 + 0.25 * sin(a * 5)) }
            b.vert(pts[i] + dir * r, dir, Double(j) / Double(radial) * o.uRepeat, lens[i] / circ, color(t, a))
        }
    }
    let row = UInt32(radial + 1)
    for i in 0..<(pts.count - 1) {
        for j in 0..<radial {
            let a = start + UInt32(i) * row + UInt32(j)
            b.quad(a, a + 1, a + row + 1, a + row)
        }
    }
    if o.capEnd, radii[radii.count - 1] > 1e-4 {
        let last = pts[pts.count - 1]
        let c = b.vert(last, T[T.count - 1], 0.5, 0.5, color(1, 0))
        let base = start + UInt32(pts.count - 1) * row
        for j in 0..<UInt32(radial) { b.tri(base + j, base + j + 1, c) }
    }
}

/// Textured quad. right/up are half-extent vectors. rect = (u0, vTop, u1, vBottom).
func card(_ b: MeshBuilder, _ c: V3, _ right: V3, _ up: V3, _ rect: UVRect, _ col: (V3, Int) -> RGB, _ nrm: (V3) -> V3) {
    let ps = [c - right - up, c + right - up, c + right + up, c - right + up]
    let uvs = [(rect.0, rect.3), (rect.2, rect.3), (rect.2, rect.1), (rect.0, rect.1)]
    b.newGroup()
    let i0 = UInt32(b.vcount)
    for k in 0..<4 { b.vert(ps[k], nrm(ps[k]), uvs[k].0, uvs[k].1, col(ps[k], k)) }
    b.quad(i0, i0 + 1, i0 + 2, i0 + 3)
}

struct StripOpts {
    var normalHint: V3? = nil
    var fold = 0.0
    var twist = 0.0
    var sideHint: V3? = nil
    var nrm: ((V3, V3) -> V3)? = nil
}

/// Ribbon along a path, 3 vertices per row (left, mid, right).
func strip(_ b: MeshBuilder, _ pts: [V3], _ halfW: [Double], _ rect: UVRect, _ color: (Double, Double) -> RGB, _ o: StripOpts = StripOpts()) {
    let T = tangents(pts)
    let start = UInt32(b.vcount)
    let n = pts.count
    for i in 0..<n {
        let t = Double(i) / Double(n - 1)
        var side = o.sideHint.map { simd_cross(simd_cross(T[i], $0), T[i]) } ?? simd_cross(T[i], UP)
        if lenSq(side) < 1e-8 { side = anyPerp(T[i]) }
        side = nrmz(side)
        if o.twist != 0 { side = rotate(side, axis: T[i], angle: o.twist * t) }
        var nr = nrmz(simd_cross(side, T[i]))
        let hint = o.normalHint ?? UP
        if simd_dot(nr, hint) < 0 { nr = -nr }
        let lift = o.fold * halfW[i]
        let L = pts[i] - side * halfW[i] + nr * lift
        let R = pts[i] + side * halfW[i] + nr * lift
        let v = rect.3 + (rect.1 - rect.3) * t
        let um = (rect.0 + rect.2) / 2
        func fin(_ p: V3) -> V3 { o.nrm?(p, nr) ?? nr }
        b.vert(L, fin(L), rect.0, v, color(t, -1))
        b.vert(pts[i], fin(pts[i]), um, v, color(t, 0))
        b.vert(R, fin(R), rect.2, v, color(t, 1))
    }
    for i in 0..<(n - 1) {
        b.newGroup()
        let a = start + UInt32(i * 3)
        b.quad(a, a + 1, a + 4, a + 3)
        b.quad(a + 1, a + 2, a + 5, a + 4)
    }
}

/// Lat-long surface. pos(u, v): u around [0,1], v bottom to top [0,1]. Normals are computed from
/// faces and welded by position.
func gridSurface(_ b: MeshBuilder, _ segs: Int, _ rings: Int, _ pos: (Double, Double) -> V3, _ color: (V3, Double, Double) -> RGB, _ uvScale: (Double, Double) = (1, 1)) {
    let start = b.vcount, i0 = b.idx.count
    b.newGroup()
    for i in 0...rings {
        for j in 0...segs {
            let u = Double(j) / Double(segs), v = Double(i) / Double(rings)
            let p = pos(u, v)
            b.vert(p, UP, u * uvScale.0, v * uvScale.1, color(p, u, v))
        }
    }
    let row = UInt32(segs + 1)
    for i in 0..<rings {
        for j in 0..<segs {
            let a = UInt32(start) + UInt32(i) * row + UInt32(j)
            b.quad(a, a + row, a + row + 1, a + 1)
        }
    }
    computeNormals(b, start, i0, weld: true)
}

/// Smooth normals for vertices [v0...) from triangles [i0...).
func computeNormals(_ b: MeshBuilder, _ v0: Int, _ i0: Int, weld: Bool) {
    let nv = b.vcount - v0
    guard nv > 0 else { return }
    var acc = [SIMD3<Float>](repeating: .zero, count: nv)
    var k = i0
    while k < b.idx.count {
        let a = Int(b.idx[k]), c1 = Int(b.idx[k + 1]), c2 = Int(b.idx[k + 2])
        let nrm = simd_cross(b.p[c1] - b.p[a], b.p[c2] - b.p[a])
        for q in [a, c1, c2] where q >= v0 { acc[q - v0] += nrm }
        k += 3
    }
    if weld {
        var map: [SIMD3<Int32>: [Int]] = [:]
        for i in 0..<nv {
            let q = b.p[v0 + i] * 1e4
            let key = SIMD3<Int32>(Int32(q.x.rounded()), Int32(q.y.rounded()), Int32(q.z.rounded()))
            map[key, default: []].append(i)
        }
        for l in map.values where l.count > 1 {
            var s = SIMD3<Float>.zero
            for i in l { s += acc[i] }
            for i in l { acc[i] = s }
        }
    }
    for i in 0..<nv {
        let l = simd_length(acc[i])
        b.n[v0 + i] = l < 1e-12 ? SIMD3<Float>(0, 1, 0) : acc[i] / l
    }
}

/// Closed tapered leaf with a 4-point cross-section (agave, aloe, rosette succulents).
func thickLeaf(_ b: MeshBuilder, _ pts: [V3], _ halfW: [Double], _ thick: [Double], _ cup: Double, _ color: (Double) -> RGB) {
    let T = tangents(pts)
    let start = b.vcount, i0 = b.idx.count
    b.newGroup()
    for i in pts.indices {
        var side = simd_cross(T[i], UP)
        if lenSq(side) < 1e-8 { side = anyPerp(T[i]) }
        side = nrmz(side)
        var nr = nrmz(simd_cross(side, T[i]))
        if nr.y < 0 { nr = -nr }
        let w = halfW[i], th = thick[i]
        let c = color(Double(i) / Double(pts.count - 1))
        let p = pts[i]
        b.vert(p - side * w + nr * (cup * w), nr, 0, 0, c)
        b.vert(p + nr * (th * 0.5), nr, 0, 0, c)
        b.vert(p + side * w + nr * (cup * w), nr, 0, 0, c)
        b.vert(p - nr * (th * 0.5), nr, 0, 0, mul(c, 0.85))
    }
    for i in 0..<(pts.count - 1) {
        let a = UInt32(start + i * 4), n = a + 4
        for k in 0..<UInt32(4) {
            let k1 = (k + 1) % 4
            b.quad(a + k, a + k1, n + k1, n + k)
        }
    }
    computeNormals(b, start, i0, weld: false)
}

/// Small low-poly ellipsoid (fruit, berries).
func blob(_ b: MeshBuilder, _ c: V3, _ r: V3, _ color: RGB, _ segs: Int = 6, _ rings: Int = 4) {
    gridSurface(b, segs, rings, { u, v in
        let th = u * .pi * 2, ph = v * .pi - .pi / 2
        return V3(c.x + cos(ph) * cos(th) * r.x, c.y + sin(ph) * r.y, c.z + cos(ph) * sin(th) * r.z)
    }, { p, _, _ in mul(color, 0.75 + 0.25 * min(1, max(0, (p.y - c.y) / r.y + 0.6))) })
}

/// Quadratic Bezier points.
func bezier(_ a: V3, _ ctrl: V3, _ c: V3, _ n: Int) -> [V3] {
    (0...n).map { i in
        let t = Double(i) / Double(n), u = 1 - t
        return a * (u * u) + ctrl * (2 * u * t) + c * (t * t)
    }
}

func randDir(_ rng: Rng) -> V3 {
    let z = rng.float() * 2 - 1, a = rng.float() * .pi * 2, s = (1 - z * z).squareRoot()
    return V3(cos(a) * s, z, sin(a) * s)
}

func dirFromAngles(_ azimuth: Double, _ fromVertical: Double) -> V3 {
    let s = sin(fromVertical)
    return V3(cos(azimuth) * s, cos(fromVertical), sin(azimuth) * s)
}

func lerpPath(_ pts: [V3], _ t: Double) -> V3 {
    let f = clamp(t, 0, 1) * Double(pts.count - 1)
    let i = min(pts.count - 2, Int(f.rounded(.down)))
    return lerp3(pts[i], pts[i + 1], f - Double(i))
}
