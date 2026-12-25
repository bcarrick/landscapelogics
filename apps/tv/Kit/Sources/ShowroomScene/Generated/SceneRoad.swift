// Copied from apps/mac/Sources/GroundworkApp/SceneRoad.swift by apps/tv/scripts/sync-scene.mjs. Don't edit it here.

import GroundworkCore

extension SceneBuilder {
    func roadSurface(_ pavement: HardscapeObj, _ road: RoadSpec) -> Entity {
        let root = Entity()
        let terrain = site.terrain
        let others = site.project.objects.compactMap { object -> RoadSpec? in
            guard !object.isHidden, object.id != pavement.id, case .hardscape(let other) = object else { return nil }
            return other.road
        }.flatMap { $0.outline().map(\.outer) }
        let water = WaterCutouts(site.project)
        let footprints = road.outline().flatMap(water.subtract)
        let surface: Mesh.HeightFn = { terrain.heightAt($0, $1) + pavement.height }
        if let mesh = Mesh.slab(footprints, top: surface, bottom: nil, maxEdge: 0.60) {
            root.addChild(model(mesh, material(pavement.surface)))
        }
        if road.sidewalk > 0 || road.curb {
            let all = road.outline(extra: max(road.curb ? 0.14 : 0, road.sidewalk))
            let street = footprints.flatMap { [$0.outer] + $0.holes } + others
            let walk = Polygon.group(PolygonBoolean.difference(all.flatMap { [$0.outer] + $0.holes }, street)).flatMap(water.subtract)
            if let mesh = Mesh.slab(walk, top: { surface($0, $1) + (road.curb ? 0.14 : 0.03) },
                                    bottom: surface, maxEdge: 0.60) {
                root.addChild(model(mesh, material(MatRef("concrete-broom"))))
            }
        }
        let strips = road.markings().flatMap { marking -> [Shape2D] in
            let unclipped = others.isEmpty ? [Mesh.shape(marking)] : Polygon.group(PolygonBoolean.difference([marking], others))
            return unclipped.flatMap(water.subtract)
        }
        if let mesh = Mesh.slab(strips, top: { surface($0, $1) + 0.006 }, bottom: nil, maxEdge: 0.45) {
            root.addChild(model(mesh, material("#f1de85", roughness: 0.63), shadows: false))
        }
        return root
    }
}
