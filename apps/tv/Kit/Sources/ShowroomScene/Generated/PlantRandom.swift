// Copied from apps/mac/Sources/GroundworkApp/Plants/PlantRandom.swift by apps/tv/scripts/sync-scene.mjs. Don't edit it here.

// Deterministic random numbers and noise for the plant generators. Ports of the web app's
// src/lib/random.ts (Mulberry32, FNV-1a) and src/lib/noise.ts, bit for bit, so a given seed
// produces the same plant as the web version.

import Foundation

/// FNV-1a hash of a string's UTF-16 code units (matches JavaScript's charCodeAt).
func plantHash(_ s: String) -> UInt32 {
    var h: UInt32 = 0x811c9dc5
    for c in s.utf16 {
        h ^= UInt32(c)
        h = h &* 0x01000193
    }
    return h
}

/// Mulberry32 generator returning doubles in [0, 1).
struct Mulberry32 {
    private var a: UInt32
    init(_ seed: UInt32) { a = seed }
    mutating func next() -> Double {
        a = a &+ 0x6d2b79f5
        var t = a
        t = (t ^ (t >> 15)) &* (t | 1)
        t ^= t &+ ((t ^ (t >> 7)) &* (t | 61))
        return Double(t ^ (t >> 14)) / 4294967296
    }
}

final class Rng {
    private var gen: Mulberry32
    init(_ seed: UInt32) { gen = Mulberry32(seed) }
    convenience init(_ seed: String) { self.init(plantHash(seed)) }

    func float() -> Double { gen.next() }
    func range(_ a: Double, _ b: Double) -> Double { a + (b - a) * gen.next() }
    /// Integer in [a, b] inclusive.
    func int(_ a: Int, _ b: Int) -> Int { Int((Double(a) + Double(b - a + 1) * gen.next()).rounded(.down)) }
    func pick<T>(_ arr: [T]) -> T { arr[min(arr.count - 1, Int((gen.next() * Double(arr.count)).rounded(.down)))] }
    /// Roughly normal (mean 0, sd about 1), sum of four uniforms.
    func normal() -> Double { (gen.next() + gen.next() + gen.next() + gen.next() - 2) * 1.7320508 }
    func chance(_ p: Double) -> Bool { gen.next() < p }
}

/// Seeded value noise with optional integer period (tiles).
final class ValueNoise2D {
    private var perm = [Int](repeating: 0, count: 512)
    private var vals = [Double](repeating: 0, count: 256)

    init(_ seed: UInt32 = 1) {
        var rnd = Mulberry32(seed)
        var p = [Int](0..<256)
        for i in 0..<256 { vals[i] = Double(Float(rnd.next())) }
        for i in stride(from: 255, to: 0, by: -1) {
            let j = Int((rnd.next() * Double(i + 1)).rounded(.down))
            p.swapAt(i, j)
        }
        for i in 0..<512 { perm[i] = p[i & 255] }
    }

    private func lattice(_ ix: Int, _ iy: Int) -> Double {
        vals[perm[(perm[ix & 255] + iy) & 511] & 255]
    }

    func noise(_ x: Double, _ y: Double, _ period: Int = 0) -> Double {
        let x0 = Int(x.rounded(.down)), y0 = Int(y.rounded(.down))
        let fx = x - Double(x0), fy = y - Double(y0)
        let sx = fx * fx * (3 - 2 * fx), sy = fy * fy * (3 - 2 * fy)
        var ix0 = x0, iy0 = y0, ix1 = x0 + 1, iy1 = y0 + 1
        if period > 0 {
            ix0 = ((ix0 % period) + period) % period
            iy0 = ((iy0 % period) + period) % period
            ix1 = ((ix1 % period) + period) % period
            iy1 = ((iy1 % period) + period) % period
        }
        let a = lattice(ix0, iy0), b = lattice(ix1, iy0), c = lattice(ix0, iy1), d = lattice(ix1, iy1)
        return a + (b - a) * sx + (c - a) * sy + (a - b - c + d) * sx * sy
    }

    func fbm(_ x: Double, _ y: Double, _ octaves: Int = 4, _ period: Int = 0, _ lacunarity: Double = 2, _ gain: Double = 0.5) -> Double {
        var amp = 0.5, freq = 1.0, sum = 0.0, norm = 0.0
        for _ in 0..<octaves {
            sum += amp * noise(x * freq, y * freq, period > 0 ? Int(Double(period) * freq) : 0)
            norm += amp
            amp *= gain
            freq *= lacunarity
        }
        return sum / norm
    }
}

/// Tileable Worley noise over the unit square.
final class Worley2D {
    let cells: Int
    private var pts: [Double]

    init(_ cells: Int, _ seed: UInt32 = 1, _ jitter: Double = 1) {
        self.cells = cells
        var rnd = Mulberry32(seed)
        pts = [Double](repeating: 0, count: cells * cells * 2)
        for j in 0..<cells {
            for i in 0..<cells {
                let k = (j * cells + i) * 2
                pts[k] = Double(Float((Double(i) + 0.5 + (rnd.next() - 0.5) * jitter) / Double(cells)))
                pts[k + 1] = Double(Float((Double(j) + 0.5 + (rnd.next() - 0.5) * jitter) / Double(cells)))
            }
        }
    }

    /// (F1, F2, cell id) at (u, v).
    func sample(_ u: Double, _ v: Double) -> (Double, Double, Int) {
        let n = cells
        let ci = Int((u * Double(n)).rounded(.down)), cj = Int((v * Double(n)).rounded(.down))
        var f1 = 1e9, f2 = 1e9, id = 0
        for dj in -2...2 {
            for di in -2...2 {
                let ii = ci + di, jj = cj + dj
                let wi = ((ii % n) + n) % n, wj = ((jj % n) + n) % n
                let k = (wj * n + wi) * 2
                let px = pts[k] + (Double(ii) / Double(n)).rounded(.down)
                let py = pts[k + 1] + (Double(jj) / Double(n)).rounded(.down)
                let d = hypot(px - u, py - v)
                if d < f1 { f2 = f1; f1 = d; id = wj * n + wi } else if d < f2 { f2 = d }
            }
        }
        return (f1 * Double(n), f2 * Double(n), id)
    }
}
