// Core buffers and helpers shared by every procedural material generator.
// Port of the web app's src/lib/random.ts and src/materials/gen/core.ts.
//
// The arithmetic follows the JavaScript source closely so a material looks the same in both apps:
// computations run in Double (like JS numbers), buffers store Float (like Float32Array), integer
// hashing uses wrapping 32-bit math (like Math.imul and >>>), and Math.round is floor(x + 0.5).

import Foundation

/// Namespace for the material generator internals.
enum MaterialGen {}

extension MaterialGen {
    // MARK: math

    @inline(__always) static func clamp01(_ x: Double) -> Double { x < 0 ? 0 : (x > 1 ? 1 : x) }
    @inline(__always) static func fract(_ x: Double) -> Double { x - x.rounded(.down) }

    @inline(__always) static func smoothstep(_ e0: Double, _ e1: Double, _ x: Double) -> Double {
        let t = clamp01((x - e0) / (e1 - e0))
        return t * t * (3 - 2 * t)
    }

    /// JavaScript Math.round: halves round toward positive infinity.
    @inline(__always) static func jsRound(_ x: Double) -> Double { (x + 0.5).rounded(.down) }
    @inline(__always) static func jsRoundI(_ x: Double) -> Int { Int((x + 0.5).rounded(.down)) }
    @inline(__always) static func floorI(_ x: Double) -> Int { Int(x.rounded(.down)) }
    @inline(__always) static func ceilI(_ x: Double) -> Int { Int(x.rounded(.up)) }

    /// JavaScript `%` on numbers (truncating remainder).
    @inline(__always) static func jsMod(_ a: Double, _ b: Double) -> Double { a.truncatingRemainder(dividingBy: b) }

    /// Shortest periodic difference for a period S.
    @inline(__always) static func wrapDelta(_ d: Double, _ S: Double) -> Double { d - S * jsRound(d / S) }

    @inline(__always) static func wrapI(_ i: Int, _ n: Int) -> Int {
        let r = i % n
        return r < 0 ? r + n : r
    }

    /// Integer hash of four values (wrapping 32-bit math), as in the web app.
    @inline(__always) static func hashInt(_ a: Int, _ b: Int, _ c: Int, _ d: Int) -> UInt32 {
        let ua = UInt32(truncatingIfNeeded: a), ub = UInt32(truncatingIfNeeded: b)
        let uc = UInt32(truncatingIfNeeded: c), ud = UInt32(truncatingIfNeeded: d)
        var h = (ua &* 0x9e37_79b1) ^ (ub &* 0x85eb_ca77) ^ (uc &* 0xc2b2_ae3d) ^ (ud &* 0x27d4_eb2f)
        h = (h ^ (h >> 15)) &* 0x2c1b_3c6d
        h = (h ^ (h >> 12)) &* 0x297a_2d39
        h ^= h >> 15
        return h
    }

    /// FNV-1a over UTF-16 code units (same as the web hashString).
    static func hashString(_ s: String) -> UInt32 {
        var h: UInt32 = 0x811c_9dc5
        for c in s.utf16 {
            h ^= UInt32(c)
            h = h &* 0x0100_0193
        }
        return h
    }

    /// Formats a number the way JavaScript template strings do (for cache keys that feed seeds).
    static func jsNum(_ x: Double) -> String {
        if x == x.rounded(), abs(x) < 1e15 { return String(Int(x)) }
        return "\(x)"
    }

    // MARK: random

    /// Mulberry32 PRNG with the web app's Rng helpers.
    final class Rng {
        private var a: UInt32
        init(_ seed: UInt32) { a = seed }
        convenience init(_ s: String) { self.init(MaterialGen.hashString(s)) }

        @inline(__always) func float() -> Double {
            a = a &+ 0x6d2b_79f5
            var t = a
            t = (t ^ (t >> 15)) &* (t | 1)
            t ^= t &+ ((t ^ (t >> 7)) &* (t | 61))
            return Double(t ^ (t >> 14)) / 4_294_967_296
        }
        @inline(__always) func range(_ lo: Double, _ hi: Double) -> Double { lo + (hi - lo) * float() }
        @inline(__always) func int(_ lo: Int, _ hi: Int) -> Int {
            MaterialGen.floorI(Double(lo) + Double(hi - lo + 1) * float())
        }
        func pick<T>(_ arr: [T]) -> T { arr[MaterialGen.floorI(float() * Double(arr.count))] }
        @inline(__always) func normal() -> Double {
            let a1 = float(), a2 = float(), a3 = float(), a4 = float()
            return (a1 + a2 + a3 + a4 - 2) * 1.7320508
        }
        @inline(__always) func chance(_ p: Double) -> Bool { float() < p }
    }

    // MARK: buffers

    /// Float32 buffer with a Double-valued subscript (mirrors a Float32Array).
    final class FBuf {
        let count: Int
        let p: UnsafeMutablePointer<Float>
        init(_ count: Int, _ v: Float = 0) {
            self.count = count
            p = .allocate(capacity: max(1, count))
            p.initialize(repeating: v, count: count)
        }
        deinit { p.deallocate() }
        @inline(__always) subscript(i: Int) -> Double {
            get { assert(i >= 0 && i < count); return Double(p[i]) }
            set { assert(i >= 0 && i < count); p[i] = Float(newValue) }
        }
        func fill(_ v: Double) { p.update(repeating: Float(v), count: count) }
        func copy(from o: FBuf) { p.update(from: o.p, count: min(count, o.count)) }
    }

    /// Int32 buffer with an Int-valued subscript (mirrors an Int32Array).
    final class IBuf {
        let count: Int
        let p: UnsafeMutablePointer<Int32>
        init(_ count: Int, _ v: Int32 = 0) {
            self.count = count
            p = .allocate(capacity: max(1, count))
            p.initialize(repeating: v, count: count)
        }
        deinit { p.deallocate() }
        @inline(__always) subscript(i: Int) -> Int {
            get { assert(i >= 0 && i < count); return Int(p[i]) }
            set { assert(i >= 0 && i < count); p[i] = Int32(truncatingIfNeeded: newValue) }
        }
    }

    /// Byte mask (mirrors a Uint8Array used as booleans).
    final class BBuf {
        let count: Int
        let p: UnsafeMutablePointer<UInt8>
        init(_ count: Int, _ v: UInt8 = 0) {
            self.count = count
            p = .allocate(capacity: max(1, count))
            p.initialize(repeating: v, count: count)
        }
        deinit { p.deallocate() }
        @inline(__always) subscript(i: Int) -> Bool {
            get { assert(i >= 0 && i < count); return p[i] != 0 }
            set { assert(i >= 0 && i < count); p[i] = newValue ? 1 : 0 }
        }
    }

    // MARK: color

    struct RGB {
        var r: Double, g: Double, b: Double
        init(_ r: Double, _ g: Double, _ b: Double) { self.r = r; self.g = g; self.b = b }
    }

    static func hexToRgb(_ hex: String) -> RGB {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        if s.count == 3 { s = s.map { "\($0)\($0)" }.joined() }
        guard s.count == 6, let v = Int(s, radix: 16) else { return RGB(0.6, 0.6, 0.6) }
        return RGB(Double((v >> 16) & 255) / 255, Double((v >> 8) & 255) / 255, Double(v & 255) / 255)
    }

    static func mixRgb(_ a: RGB, _ b: RGB, _ t: Double) -> RGB {
        RGB(a.r + (b.r - a.r) * t, a.g + (b.g - a.g) * t, a.b + (b.b - a.b) * t)
    }

    /// Random tonal variation of a color (lightness sd `v`, hue/saturation sd `hs`).
    static func jitterRgb(_ c: RGB, _ rng: Rng, _ v: Double, _ hs: Double) -> RGB {
        let l = 1 + rng.normal() * v
        let w = rng.normal() * hs
        let s = rng.normal() * hs * 1.5
        let m = (c.r + c.g + c.b) / 3
        let r = (c.r + (c.r - m) * s) * (1 + w) * l
        let g = (c.g + (c.g - m) * s) * (1 + w * 0.3) * l
        let b = (c.b + (c.b - m) * s) * (1 - w) * l
        return RGB(clamp01(r), clamp01(g), clamp01(b))
    }

    /// Weighted color palette. Entries are "#hex" or ["#hex", weight].
    final class Palette {
        private(set) var colors: [RGB] = []
        private(set) var weights: [Double] = []
        private var total = 0.0

        init(_ entries: [JSONValue]) {
            for e in entries {
                if case .string(let hex) = e {
                    add(hex, 1)
                } else if case .array(let a) = e, a.count >= 1, let hex = a[0].stringValue {
                    add(hex, a.count > 1 ? (a[1].doubleValue ?? 1) : 1)
                }
            }
            if colors.isEmpty { colors = [RGB(0.6, 0.6, 0.6)]; weights = [1]; total = 1 }
        }

        private func add(_ hex: String, _ w: Double) {
            colors.append(MaterialGen.hexToRgb(hex))
            weights.append(w)
            total += w
        }

        func pickIndex(_ rng: Rng) -> Int {
            var x = rng.float() * total
            for i in 0..<weights.count {
                x -= weights[i]
                if x < 0 { return i }
            }
            return weights.count - 1
        }
        func pick(_ rng: Rng) -> RGB { colors[pickIndex(rng)] }
        func average() -> RGB {
            var a = RGB(0, 0, 0)
            for i in 0..<colors.count {
                let w = weights[i] / total
                a.r += colors[i].r * w
                a.g += colors[i].g * w
                a.b += colors[i].b * w
            }
            return a
        }
    }

    // MARK: texture buffers

    /// Float color channels (sRGB 0..1), a height field in millimeters and optional roughness.
    final class Tex {
        let n: Int
        /// real-world tile size (m)
        let S: Double
        /// pixels per meter
        let k: Double
        /// meters per pixel
        let px: Double
        let r: FBuf, g: FBuf, b: FBuf
        /// height field (mm)
        let h: FBuf
        /// optional roughness (0..1, multiplied with the material's base roughness)
        var rough: FBuf?

        init(_ n: Int, _ S: Double) {
            self.n = n
            self.S = S
            k = Double(n) / S
            px = S / Double(n)
            r = FBuf(n * n); g = FBuf(n * n); b = FBuf(n * n); h = FBuf(n * n)
        }

        @discardableResult func ensureRough(_ v: Double = 1) -> FBuf {
            if let r = rough { return r }
            let f = FBuf(n * n, Float(v))
            rough = f
            return f
        }
    }

    /// Generator context: resolution, tile size, deterministic seeds and the per-material field cache.
    final class Ctx {
        let id: String
        let n: Int
        let S: Double
        var cache: [String: FBuf] = [:]
        init(id: String, n: Int, S: Double) { self.id = id; self.n = n; self.S = S }
        func rng(_ tag: String) -> Rng { Rng(MaterialGen.hashString(id + "#" + tag)) }
        func seed(_ tag: String) -> UInt32 { MaterialGen.hashString(id + "#" + tag) }
    }

    // MARK: raster helpers

    /// Per-pixel offset sampling of a tileable field (integer offsets in [0, n)).
    @inline(__always) static func sampleOff(_ f: FBuf, _ n: Int, _ i: Int, _ j: Int, _ ox: Int, _ oy: Int) -> Double {
        var x = i + ox
        if x >= n { x -= n }
        var y = j + oy
        if y >= n { y -= n }
        return f[y * n + x]
    }

    /// Bilinear wrapped sampling of a tileable field at fractional pixel coordinates.
    @inline(__always) static func sampleBilinear(_ f: FBuf, _ n: Int, _ x0in: Double, _ y0in: Double) -> Double {
        let dn = Double(n)
        let x = x0in - (x0in / dn).rounded(.down) * dn
        let y = y0in - (y0in / dn).rounded(.down) * dn
        var x0 = Int(x), y0 = Int(y)
        if x0 >= n { x0 = n - 1 }
        if y0 >= n { y0 = n - 1 }
        let tx = x - Double(x0), ty = y - Double(y0)
        let x1 = x0 + 1 == n ? 0 : x0 + 1
        let y1 = y0 + 1 == n ? 0 : y0 + 1
        let a = f[y0 * n + x0], b = f[y0 * n + x1], c = f[y1 * n + x0], d = f[y1 * n + x1]
        let top = a + (b - a) * tx
        let bot = c + (d - c) * tx
        return top + (bot - top) * ty
    }

    /// Inverse of the upper tail of a standard normal (threshold so that P(X > z) = p).
    static func upperQuantile(_ p: Double) -> Double {
        if p > 0.5 { return -upperQuantile(1 - p) }
        let pp = max(1e-6, p)
        let t = sqrt(-2 * log(pp))
        return t - (2.515517 + 0.802853 * t + 0.010328 * t * t) / (1 + 1.432788 * t + 0.189269 * t * t + 0.001308 * t * t * t)
    }
}

// MARK: JSON parameter access (JavaScript `??` and truthiness semantics)

extension JSONValue {
    /// Number at key, or nil when missing.
    func mNum(_ k: String) -> Double? { self[k]?.doubleValue }
    /// Number at key, or the default when missing (JS `p.k ?? d`).
    func mNum(_ k: String, _ d: Double) -> Double { self[k]?.doubleValue ?? d }
    func mStr(_ k: String) -> String? { self[k]?.stringValue }
    func mArr(_ k: String) -> [JSONValue]? { if case .array(let a)? = self[k] { return a }; return nil }
    func mObj(_ k: String) -> JSONValue? { if case .object? = self[k] { return self[k] }; return nil }
    func mBool(_ k: String) -> Bool? { if case .bool(let b)? = self[k] { return b }; return nil }
    /// JavaScript truthiness of the value at key.
    func mTruthy(_ k: String) -> Bool {
        switch self[k] {
        case nil, .null?: return false
        case .bool(let b)?: return b
        case .number(let n)?: return n != 0 && !n.isNaN
        case .string(let s)?: return !s.isEmpty
        default: return true
        }
    }
    /// Array of numbers at key.
    func mNums(_ k: String) -> [Double]? { mArr(k)?.map { $0.doubleValue ?? 0 } }
    func mStrs(_ k: String) -> [String]? { mArr(k)?.map { $0.stringValue ?? "#808080" } }
}
