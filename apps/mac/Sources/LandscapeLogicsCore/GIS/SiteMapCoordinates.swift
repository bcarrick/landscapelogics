// Pure conversions between a project's meter-based plan and WGS84 coordinates for Apple Maps.

import Foundation

public struct SiteMapCoordinate: Equatable, Sendable {
    public var latitude: Double
    public var longitude: Double

    public init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }
}

public struct SiteMapBounds: Equatable, Sendable {
    public var center: SiteMapCoordinate
    public var latitudeSpan: Double
    public var longitudeSpan: Double
}

public enum SiteMapCoordinates {
    /// Maps a plan point to the Earth. The project's site location is the center of its site rectangle.
    /// `site.north` is the clockwise angle from plan +y to true north.
    public static func coordinate(for point: Vec2, in site: Site) -> SiteMapCoordinate? {
        guard let latitude = site.lat, let longitude = site.lon,
              latitude.isFinite, longitude.isFinite, (-90...90).contains(latitude), (-180...180).contains(longitude) else {
            return nil
        }
        let dx = point.x - (site.x + site.width / 2)
        let dy = point.y - (site.y + site.depth / 2)
        let angle = site.north * .pi / 180
        let east = dx * cos(angle) - dy * sin(angle)
        let north = dx * sin(angle) + dy * cos(angle)
        let metersPerDegree = Double.pi * GIS.earthR / 180
        let cosine = max(0.000001, cos(latitude * .pi / 180))
        let result = SiteMapCoordinate(
            latitude: min(90, max(-90, latitude + north / metersPerDegree)),
            longitude: normalizedLongitude(longitude + east / (metersPerDegree * cosine))
        )
        return result.latitude.isFinite && result.longitude.isFinite ? result : nil
    }

    /// Visible, closed property lines, converted to geographic polygons. Curved segments are tessellated.
    public static func propertyOutlines(in project: Project) -> [[SiteMapCoordinate]] {
        project.objects.compactMap { object in
            guard case .propertyLine(let line) = object, line.hidden != true, line.closed, line.points.count >= 3 else { return nil }
            let points = PathMath.tessellate(line.points, closed: true)
            let coordinates = points.compactMap { coordinate(for: $0, in: project.site) }
            guard coordinates.count >= 3 else { return nil }
            if coordinates.first == coordinates.last { return Array(coordinates.dropLast()) }
            return coordinates
        }
    }

    /// A padded region containing every coordinate. The coordinate nearest the dateline is chosen as the origin
    /// so ordinary regions near ±180 longitude remain small.
    public static func bounds(
        for coordinates: [SiteMapCoordinate],
        padding: Double = 0.2,
        minimumSpan: Double = 0.0002
    ) -> SiteMapBounds? {
        guard let first = coordinates.first else { return nil }
        let latitudes = coordinates.map(\.latitude)
        let unwrappedLongitudes = coordinates.map { first.longitude + normalizedDelta($0.longitude - first.longitude) }
        guard let minLat = latitudes.min(), let maxLat = latitudes.max(),
              let minLon = unwrappedLongitudes.min(), let maxLon = unwrappedLongitudes.max() else { return nil }
        let latitudeSpan = max(minimumSpan, (maxLat - minLat) * (1 + 2 * padding))
        let longitudeSpan = max(minimumSpan, (maxLon - minLon) * (1 + 2 * padding))
        return SiteMapBounds(
            center: SiteMapCoordinate(
                latitude: min(90, max(-90, (minLat + maxLat) / 2)),
                longitude: normalizedLongitude((minLon + maxLon) / 2)
            ),
            latitudeSpan: min(180, latitudeSpan),
            longitudeSpan: min(360, longitudeSpan)
        )
    }

    private static func normalizedDelta(_ angle: Double) -> Double {
        ((angle + 180).truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360) - 180
    }

    private static func normalizedLongitude(_ angle: Double) -> Double {
        let value = ((angle + 180).truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360) - 180
        return value == -180 && angle > 0 ? 180 : value
    }
}
