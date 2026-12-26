import Foundation

public enum IrrigationHydraulics {
    public struct Head: Sendable, Equatable {
        public var id: String
        public var flowGPM: Double
        public var pressurePSI: Double?
        public var minimumPSI: Double
        public var issue: String?
    }

    private struct Pipe {
        var a: Int
        var b: Int
        var length: Double
        var diameter: Double
        var coefficient: Double
    }

    private struct Point {
        var key: String
        var kind: String
        var value: JSONValue
        var points: [Vec2]
    }

    /// Steady demand on branched zones. Vertices and fixtures within 0.08 m connect.
    /// A valve supplies one tree. Loops, orphaned heads and multiple supply valves are reported.
    public static func compute(_ project: Project, elevation: (Vec2) -> Double) -> [Head] {
        let inputs = project.objects.compactMap { object -> Point? in
            guard project.isVisible(object), case .other("markup", let raw) = object,
                  let kind = raw["kind"]?.stringValue, ["irrigationPipe", "sprinkler", "irrigationValve"].contains(kind) else { return nil }
            let points = Markup.points(raw)
            guard !points.isEmpty else { return nil }
            return Point(key: object.id, kind: kind, value: raw, points: points)
        }
        var nodes: [Vec2] = []
        var bins: [Vec2: [Int]] = [:]
        let snap = 0.08
        func node(_ point: Vec2) -> Int {
            let x = floor(point.x / snap), y = floor(point.y / snap)
            var nearby: [(index: Int, distance: Double)] = []
            for u in -1...1 {
                for v in -1...1 {
                    for id in bins[Vec2(x + Double(u), y + Double(v))] ?? [] {
                        let d = hypot(point.x - nodes[id].x, point.y - nodes[id].y)
                        if d <= snap { nearby.append((id, d)) }
                    }
                }
            }
            if let match = nearby.min(by: { ($0.distance, $0.index) < ($1.distance, $1.index) }) { return match.index }
            let id = nodes.count
            nodes.append(point)
            bins[Vec2(x, y), default: []].append(id)
            return id
        }
        var pipes: [Pipe] = []
        var valves: [Int: [Double]] = [:]
        var heads: [Int: [Head]] = [:]
        for input in inputs {
            switch input.kind {
            case "sprinkler":
                heads[node(input.points[0]), default: []].append(Head(id: input.key,
                    flowGPM: max(0.01, input.value["flowGPM"]?.doubleValue ?? 2), pressurePSI: nil,
                    minimumPSI: max(0, input.value["minimumPSI"]?.doubleValue ?? 30), issue: nil))
            case "irrigationValve":
                if input.value["supply"] != .bool(false) {
                    valves[node(input.points[0]), default: []].append(max(0, input.value["pressurePSI"]?.doubleValue ?? 55))
                }
            default:
                let diameter = max(0.004, input.value["diameter"]?.doubleValue ?? 0.0254)
                let coefficient = max(50, input.value["coefficient"]?.doubleValue ?? 140)
                for (a, b) in zip(input.points, input.points.dropFirst()) {
                    let x = node(a), y = node(b)
                    if x != y { pipes.append(Pipe(a: x, b: y, length: hypot(a.x - b.x, a.y - b.y), diameter: diameter, coefficient: coefficient)) }
                }
            }
        }
        var adjacency = Array(repeating: [(node: Int, pipe: Int)](), count: nodes.count)
        for (i, p) in pipes.enumerated() {
            adjacency[p.a].append((p.b, i))
            adjacency[p.b].append((p.a, i))
        }
        var seen = Set<Int>()
        var result: [Head] = []
        for first in nodes.indices where !seen.contains(first) {
            var component = [first], index = 0, edgeCount = 0
            seen.insert(first)
            while index < component.count {
                let member = component[index]
                for neighbor in adjacency[member] where seen.insert(neighbor.node).inserted { component.append(neighbor.node) }
                edgeCount += adjacency[member].count
                index += 1
            }
            let supply = component.flatMap { node in (valves[node] ?? []).map { (node, $0) } }
            let issue: String?
            if supply.isEmpty { issue = "No supply valve connected" }
            else if supply.count != 1 { issue = "Multiple supply valves on this zone" }
            else if edgeCount / 2 != component.count - 1 { issue = "Looped zone requires a network solver" }
            else { issue = nil }
            if let issue {
                result += component.flatMap { (heads[$0] ?? []).map { h in var h = h; h.issue = issue; return h } }
                continue
            }
            let (root, inlet) = supply[0]
            var order = [root], parents: [Int: (node: Int, pipe: Int)] = [:], flows: [Int: Double] = [:]
            var next = 0
            while next < order.count {
                let member = order[next]
                for edge in adjacency[member] where edge.node != parents[member]?.node {
                    parents[edge.node] = (member, edge.pipe)
                    order.append(edge.node)
                }
                flows[member] = (heads[member] ?? []).reduce(0) { $0 + $1.flowGPM }
                next += 1
            }
            for member in order.reversed() {
                if let parent = parents[member] { flows[parent.node, default: 0] += flows[member, default: 0] }
            }
            var pressure = [root: inlet]
            for member in order {
                if let parent = parents[member] {
                    let pipe = pipes[parent.pipe]
                    let rise = elevation(nodes[member]) - elevation(nodes[parent.node])
                    let flow = flows[member, default: 0] * 0.0000630902
                    let friction = 10.67 * pipe.length * pow(flow, 1.852) / (pow(pipe.coefficient, 1.852) * pow(pipe.diameter, 4.871))
                    pressure[member] = pressure[parent.node, default: 0] - (rise + friction) * 1.42233
                }
                for var head in heads[member] ?? [] {
                    let available = pressure[member, default: 0]
                    head.pressurePSI = available
                    if available < head.minimumPSI { head.issue = "Below minimum head pressure" }
                    result.append(head)
                }
            }
        }
        return result.sorted { $0.id < $1.id }
    }
}
