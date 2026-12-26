import Foundation
import Testing
@testable import LandscapeLogicsCore

@Suite struct SiteMapCoordinatesTests {
    @Test func planOffsetsUseMetersAndTheSiteCenter() throws {
        var site = Project.new().site
        site.x = 100
        site.y = 200
        site.width = 80
        site.depth = 60
        site.north = 0
        site.lat = 40
        site.lon = -75

        let point = try #require(SiteMapCoordinates.coordinate(for: Vec2(150, 240), in: site))
        #expect(abs(point.latitude - 40.00008993) < 0.0000001)
        #expect(abs(point.longitude - -74.99988273) < 0.0000001)
    }

    @Test func northRotationTurnsPlanEastIntoGeographicNorth() throws {
        var site = Project.new().site
        site.x = -50
        site.y = -50
        site.width = 100
        site.depth = 100
        site.north = 90
        site.lat = 35
        site.lon = 10

        let point = try #require(SiteMapCoordinates.coordinate(for: Vec2(20, 0), in: site))
        #expect(point.latitude > 35)
        #expect(abs(point.longitude - 10) < 0.000000001)
    }

    @Test func closedVisiblePropertyLinesBecomeMapPolygons() throws {
        var project = Project.new()
        project.site.x = -20
        project.site.y = -20
        project.site.width = 40
        project.site.depth = 40
        project.site.lat = 42
        project.site.lon = -80
        project.site.north = 0
        project.objects = [
            .propertyLine(Factory.propertyLine([
                PathPoint(x: -10, y: -10),
                PathPoint(x: 10, y: -10),
                PathPoint(x: 10, y: 10),
                PathPoint(x: -10, y: 10),
            ])),
            .propertyLine(Factory.propertyLine([PathPoint(x: 0, y: 0), PathPoint(x: 1, y: 1)], closed: false)),
        ]
        var hidden = Factory.propertyLine([
            PathPoint(x: -5, y: -5),
            PathPoint(x: 5, y: -5),
            PathPoint(x: 0, y: 5),
        ])
        hidden.hidden = true
        project.objects.append(.propertyLine(hidden))

        let outlines = SiteMapCoordinates.propertyOutlines(in: project)
        #expect(outlines.count == 1)
        #expect(outlines[0].count == 4)
        #expect(outlines[0].map(\.longitude).min()! < -80)
        #expect(outlines[0].map(\.latitude).max()! > 42)
    }

    @Test func boundsAddPaddingAndStayFinite() throws {
        let bounds = try #require(SiteMapCoordinates.bounds(for: [
            SiteMapCoordinate(latitude: 10, longitude: 20),
            SiteMapCoordinate(latitude: 10.001, longitude: 20.001),
        ], padding: 0.25))
        #expect(abs(bounds.center.latitude - 10.0005) < 0.0000001)
        #expect(abs(bounds.center.longitude - 20.0005) < 0.0000001)
        #expect(abs(bounds.latitudeSpan - 0.0015) < 0.0000001)
        #expect(bounds.longitudeSpan.isFinite)
    }

    @Test func missingLocationReturnsNoCoordinatesOrOutlines() {
        var project = Project.new()
        project.site.lat = nil
        project.site.lon = nil
        project.objects = [
            .propertyLine(Factory.propertyLine([
                PathPoint(x: -1, y: -1),
                PathPoint(x: 1, y: -1),
                PathPoint(x: 0, y: 1),
            ])),
        ]
        #expect(SiteMapCoordinates.propertyOutlines(in: project).isEmpty)
        #expect(SiteMapCoordinates.bounds(for: []) == nil)
    }
}
