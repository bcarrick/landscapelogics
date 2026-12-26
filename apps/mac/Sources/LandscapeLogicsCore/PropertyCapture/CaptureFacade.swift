import Foundation

extension CaptureImport {
    /// Adds an editable architectural approximation using the footprint, known materials and
    /// floor count. Street bearing is used to choose the likely entrance.
    static func detailFacade(_ house: inout HouseObj, report: PropertyReport) {
        let tags = report.buildingTags
        let walls = [
            "brick": "brick-wall-red", "stone": "stacked-stone-gray", "wood": "siding-lap-cedar",
            "concrete": "concrete-smooth", "plaster": "stucco-white", "vinyl": "siding-lap-white"
        ]
        let roofs = [
            "tiles": "roof-tile-terracotta", "metal": "roof-metal-gray", "slate": "roof-shingle-slate",
            "asphalt": "roof-shingle-charcoal", "shingles": "roof-shingle-charcoal"
        ]
        let recordedWall = tags["building:material"]?.lowercased() ?? report.parcel?.exteriorWall?.lowercased()
        if let recordedWall, let key = walls.keys.sorted().first(where: { recordedWall.contains($0) }),
           let id = walls[key], Catalog.shared.material(id) != nil { house.wall = MatRef(id) }
        if let id = tags["roof:material"].flatMap({ roofs[$0] }), Catalog.shared.material(id) != nil { house.roofMat = MatRef(id) }
        if let color = hexColor(tags["building:colour"]) { house.wall.tint = color }
        if let color = hexColor(tags["roof:colour"]) { house.roofMat.tint = color }
        house.facadeDetail = true
        let ring = house.points
        guard ring.count >= 3, house.wallHeight >= 2.2, tags["building"] != "garage", tags["building"] != "shed" else { return }
        let count = report.parcel?.stories ?? tags["building:levels"].flatMap(Double.init) ?? (house.wallHeight / 2.75)
        let stories = Int(max(1, min(6, count.rounded(.down), (house.wallHeight / 2.2).rounded(.down))))
        let levelHeight = house.wallHeight / Double(stories)

        let entrance: Int?
        if let bearing = report.street?.bearingDeg {
            let angle = bearing * .pi / 180
            let direction = Vec2(sin(angle), cos(angle))
            let mid = PreparedShape(points: ring).centroid
            let street = Vec2(direction.x * max(12, report.street?.distanceM ?? 12),
                              direction.y * max(12, report.street?.distanceM ?? 12))
            entrance = ring.indices.compactMap { edge -> (Int, Double)? in
                let a = ring[edge], b = ring[(edge + 1) % ring.count]
                let dx = b.x - a.x, dy = b.y - a.y, length = hypot(dx, dy)
                guard length > 2.0 else { return nil }
                let facing = (dy * direction.x - dx * direction.y) / length
                guard facing > 0.45 else { return nil }
                let p = Vec2((a.x + b.x) / 2 - mid.x, (a.y + b.y) / 2 - mid.y)
                let distance = hypot(p.x - street.x, p.y - street.y)
                return (edge, distance + (1 - facing) * 6 - min(12, length) * 0.22)
            }.min { $0.1 < $1.1 }?.0
        } else {
            entrance = nil
        }

        // Walls the capture photographed with a measuring overlay are left bare: the assistant adds
        // their real windows and doors from those photos, so estimates there would only be in the way.
        let surveyed = Set(report.images.flatMap { $0.walls ?? [] })
        for edge in ring.indices where !surveyed.contains(edge) {
            let a = ring[edge], b = ring[(edge + 1) % ring.count]
            let length = hypot(b.x - a.x, b.y - a.y)
            guard length >= 2.2 else { continue }
            let bays = max(1, min(12, Int((length / 3.0).rounded())))
            for story in 0..<stories {
                for bay in 0..<bays {
                    let offset = length * (Double(bay) + 0.5) / Double(bays)
                    let isEntrance = edge == entrance && story == 0 && bay == bays / 2
                    var opening = Factory.opening(kind: isEntrance ? "door" : "window", edge: edge, offset: offset)
                    opening.recess = 0.13
                    if !isEntrance {
                        opening.width = min(1.42, length / Double(bays) * 0.45)
                        opening.height = min(1.45, levelHeight - 1.03)
                        opening.sill = Double(story) * levelHeight + 0.86
                        opening.grid = [2, 2]
                    }
                    house.openings.append(opening)
                }
            }
        }
    }

    private static func hexColor(_ raw: String?) -> String? {
        guard let raw, raw.first == "#", raw.count == 7, UInt32(raw.dropFirst(), radix: 16) != nil else { return nil }
        return raw
    }
}
