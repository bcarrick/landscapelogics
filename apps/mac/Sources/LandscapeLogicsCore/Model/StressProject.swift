// A large, deterministic project for performance work: an estate-sized lot with many plants,
// objects, hardscapes, walls and a sloped, sculpted site.

import Foundation

public enum StressProject {
    /// `scale` 1 is about 1,500 plants and 300 objects on a 300 by 400 ft lot.
    public static func make(scale: Double = 1) -> Project {
        var rng = LCG(seed: 20261130)
        var p = Project.new(name: "Stress Test Estate", widthFt: 300, depthFt: 400)
        p.terrain.slope.enabled = true
        p.terrain.slope.points = [SlopePoint(d: -p.site.depth / 2, h: 0), SlopePoint(d: p.site.depth / 2, h: 3)]
        let s = p.site
        func rx(_ margin: Double = 3) -> Double { s.x + margin + rng.next() * (s.width - 2 * margin) }
        func ry(_ margin: Double = 3) -> Double { s.y + margin + rng.next() * (s.depth - 2 * margin) }

        p.objects.append(.house(Factory.house(Factory.rect(cx: 0, cy: 20, width: 24, depth: 14))))
        p.objects.append(.house(Factory.house(Factory.rect(cx: 30, cy: 40, width: 8, depth: 8))))
        // Perimeter fence with a gate, and some garden walls.
        var fence = Factory.wall([PathPoint(x: s.x + 1, y: s.y + 1), PathPoint(x: s.x + s.width - 1, y: s.y + 1),
                                  PathPoint(x: s.x + s.width - 1, y: s.y + s.depth - 1), PathPoint(x: s.x + 1, y: s.y + s.depth - 1)],
                                 kind: .fence, closed: true)
        fence.gates = [Gate(id: "gate-1", position: 40, width: 1.2, style: "single")]
        p.objects.append(.wall(fence))
        let n = { (k: Double) in max(1, Int(k * scale)) }
        for _ in 0..<n(30) {
            let x = rx(8), y = ry(8), a = rng.next() * 2 * .pi, l = 4 + rng.next() * 10
            p.objects.append(.wall(Factory.wall([PathPoint(x: x, y: y), PathPoint(x: x + cos(a) * l, y: y + sin(a) * l)],
                                                kind: rng.next() < 0.5 ? .wall : .hedge)))
        }
        let kinds: [HardscapeKind] = [.patio, .walkway, .gravel, .bed, .lawn]
        for i in 0..<n(60) {
            p.objects.append(.hardscape(Factory.hardscape(Factory.rect(cx: rx(10), cy: ry(10), width: 3 + rng.next() * 9, depth: 2 + rng.next() * 7),
                                                          kind: kinds[i % kinds.count])))
        }
        for _ in 0..<n(8) { p.objects.append(.deck(Factory.deck(Factory.rect(cx: rx(10), cy: ry(10), width: 4 + rng.next() * 4, depth: 3 + rng.next() * 3)))) }
        for _ in 0..<n(15) { p.objects.append(.planter(Factory.planter(Factory.rect(cx: rx(), cy: ry(), width: 1 + rng.next() * 3, depth: 0.8)))) }
        for _ in 0..<n(4) { p.objects.append(.pergola(Factory.pergola(Factory.rect(cx: rx(10), cy: ry(10), width: 4, depth: 3)))) }
        // Plants from a wide mix of species and forms.
        let species = Catalog.shared.plants.enumerated().filter { $0.offset % 6 == 0 }.map(\.element.id)
        for _ in 0..<n(1500) where !species.isEmpty {
            p.objects.append(.plant(Factory.plant(species[Int(rng.next() * Double(species.count)) % species.count], x: rx(), y: ry())))
        }
        let items = Catalog.shared.items.enumerated().filter { $0.offset % 4 == 0 }.map(\.element.id)
        for _ in 0..<n(300) where !items.isEmpty {
            p.objects.append(.item(Factory.item(items[Int(rng.next() * Double(items.count)) % items.count], x: rx(), y: ry(), rotation: rng.next() * 360)))
        }
        for _ in 0..<n(25) { p.objects.append(.terrainPoint(Factory.terrainPoint(x: rx(), y: ry(), elevation: rng.next() * 1.5))) }
        return p
    }

    /// Small deterministic generator so the project is the same on every run.
    struct LCG {
        var state: UInt64
        init(seed: UInt64) { state = seed }
        mutating func next() -> Double {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Double(state >> 11) / Double(1 << 53)
        }
    }
}
