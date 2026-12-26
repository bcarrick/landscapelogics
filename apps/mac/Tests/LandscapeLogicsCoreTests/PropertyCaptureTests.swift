import AppKit
import Foundation
import Testing
@testable import LandscapeLogicsCore

@Suite struct PropertyCaptureTests {
    @Test func folderNamesAreFinderSafe() {
        #expect(PropertyCapture.folderName("123 Main St, Springfield, IL") == "123 Main St, Springfield, IL")
        #expect(PropertyCapture.folderName("  4/5 Elm Rd:\nUnit 2  ") == "4-5 Elm Rd- Unit 2")
        #expect(PropertyCapture.folderName("...hidden.") == "hidden")
        #expect(PropertyCapture.folderName("   ") == "Property")
        #expect(PropertyCapture.folderName(String(repeating: "a", count: 300)).count == 120)
    }

    @Test func uniqueFolderAddsANumber() {
        let base = URL(fileURLWithPath: "/tmp/x", isDirectory: true)
        let taken: Set = ["/tmp/x/Home", "/tmp/x/Home 2"]
        let url = PropertyCapture.uniqueFolder(in: base, name: "Home") { taken.contains($0.path) }
        #expect(url.lastPathComponent == "Home 3")
    }

    @Test func captureFoldersEndInLandscapeLogics() {
        let base = URL(fileURLWithPath: "/tmp/x", isDirectory: true)
        let taken: Set = ["/tmp/x/Home.landscapelogics"]
        let url = PropertyCapture.uniqueFolder(in: base, name: "Home", suffix: PropertyCapture.folderSuffix) { taken.contains($0.path) }
        #expect(url.lastPathComponent == "Home 2.landscapelogics")
    }

    @Test func bearingsAndCompass() {
        let o = Vec2(0, 0)
        #expect(PropertyCapture.bearing(o, Vec2(0, 5)) == 0)
        #expect(abs(PropertyCapture.bearing(o, Vec2(5, 0)) - 90) < 1e-9)
        #expect(abs(PropertyCapture.bearing(o, Vec2(-5, 0)) - 270) < 1e-9)
        #expect(PropertyCapture.compass(10) == "north")
        #expect(PropertyCapture.compass(359) == "north")
        #expect(PropertyCapture.compass(135) == "southeast")
        #expect(PropertyCapture.compass(-90) == "west")
    }

    @Test func footprintOfARotatedRectangle() throws {
        // 20 m × 10 m, long side running northeast (45°).
        let c = cos(Double.pi / 4), s = sin(Double.pi / 4)
        let rect = [Vec2(-10, -5), Vec2(10, -5), Vec2(10, 5), Vec2(-10, 5)].map { Vec2($0.x * c - $0.y * s, $0.x * s + $0.y * c) }
        let st = try #require(FootprintStats.compute(rect))
        #expect(abs(st.areaM2 - 200) < 1e-6)
        #expect(abs(st.lengthM - 20) < 1e-6)
        #expect(abs(st.widthM - 10) < 1e-6)
        #expect(abs(st.perimeterM - 60) < 1e-6)
        #expect(abs(st.longAxisBearingDeg - 45) < 1e-6)
    }

    @Test func slopeOfATiltedPlane() throws {
        // Falls 1 m per 10 m toward the east: 10 % grade, downhill bearing 90°.
        let n = 5, size = 40.0
        var grid = [Float]()
        for _ in 0..<n { for i in 0..<n { grid.append(Float(4 - size * Double(i) / Double(n - 1) / 10)) } }
        let sl = try #require(SlopeInfo.fit(grid, nx: n, ny: n, sizeM: size))
        #expect(abs(sl.gradePercent - 10) < 1e-6)
        #expect(abs(sl.downhillBearingDeg! - 90) < 1e-6)
        #expect(abs(sl.rangeM - 4) < 1e-6)
        let flat = try #require(SlopeInfo.fit([Float](repeating: 3, count: 9), nx: 3, ny: 3, sizeM: 10))
        #expect(flat.downhillBearingDeg == nil)
    }

    @Test func orbitCameraSitsOppositeItsHeading() {
        // Looking north from 100 m, 45° off vertical: south of the target and as high as it is far.
        let cam = PropertyCapture.orbitCamera(heading: 0, pitch: 45, distance: 100)
        #expect(cam == [0, -70.7, 70.7])
        #expect(PropertyCapture.orbitCamera(heading: 90, pitch: 90, distance: 50) == [-50, 0, 0])
    }

    @Test func plansCoverEveryDirection() {
        for c in CaptureOptions.Coverage.allCases {
            let plan = PropertyCapture.orbitPlan(c)
            let headings = Set(plan.map(\.heading))
            #expect(headings.contains(0) && headings.contains(90) && headings.contains(180) && headings.contains(270))
            #expect(PropertyCapture.ringPoints(c).first! == (0, 0))
        }
        #expect(PropertyCapture.orbitPlan(.quick).count < PropertyCapture.orbitPlan(.standard).count)
        #expect(PropertyCapture.orbitPlan(.standard).count < PropertyCapture.orbitPlan(.detailed).count)
    }

    @Test func offsetMovesTheRightWay() {
        let p = PropertyCapture.offset(lat: 40, lon: -75, bearing: 90, meters: 100)
        let local = GIS.toLocal(40, -75, p.lat, p.lon)
        #expect(abs(local.x - 100) < 0.01 && abs(local.y) < 0.01)
    }

    @Test func contextMarkdownHasTheEssentials() {
        var r = PropertyReport(address: "1 Test Lane", resolvedAddress: "1 Test Lane, Testville", lat: 40.1, lon: -75.2, createdAt: Date(timeIntervalSince1970: 1_800_000_000))
        r.footprint = [[-5, -4], [5, -4], [5, 4], [-5, 4]]
        r.stats = FootprintStats.compute([Vec2(-5, -4), Vec2(5, -4), Vec2(5, 4), Vec2(-5, 4)])
        r.buildingTags = ["building": "house", "building:levels": "2", "roof:shape": "gabled"]
        r.street = SiteFeature(kind: "street", name: "Test Lane", distanceM: 12, bearingDeg: 180)
        r.images = [
            CapturedImage(file: "3d-orbit/a.jpg", source: "Apple Maps 3D Flyover", kind: "orbit", description: "Building seen from the south",
                          headingDeg: 0, lookDownDeg: 45, distanceM: 150, camera: [0, -106.1, 106.1], key: true),
            CapturedImage(file: "street-level/b.jpg", source: "Apple Look Around", kind: "street", description: "Street-level view"),
        ]
        r.sources = ["Test source"]
        let md = r.contextMarkdown()
        #expect(md.hasPrefix("# Property context: 1 Test Lane"))
        #expect(md.contains("Matched as: 1 Test Lane, Testville"))
        #expect(md.contains("x = east, y = north, z = up"))
        #expect(md.contains("Footprint: 80 m², 10.0 m × 8.0 m"))
        #expect(md.contains("roof gabled"))
        #expect(md.contains("With 2 stories on record, the design puts the eaves at 5.8 m"))
        #expect(md.contains("| E0 | (-5.0, -4.0) | (5.0, -4.0) |"))
        #expect(md.contains("most likely faces south"))
        #expect(md.contains("## Images to attach"))
        #expect(md.contains("- `3d-orbit/a.jpg`: Building seen from the south"))
        #expect(md.contains("render_3d"))
        #expect(md.contains("get_design") && !md.contains("Blender"))
        #expect(md.contains("Test source"))
    }

    @Test func reportRoundTripsThroughJSON() throws {
        var r = PropertyReport(address: "A", resolvedAddress: "B", lat: 1, lon: 2)
        r.images = [CapturedImage(file: "x.jpg", source: "S", kind: "aerial", description: "D", lookDownDeg: 90)]
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        let back = try dec.decode(PropertyReport.self, from: enc.encode(r))
        #expect(back.images == r.images)
        #expect(back.address == "A")
    }
}

@Suite struct CaptureTargetTests {
    @Test func parsesAddresses() {
        let a = ParsedAddress("478 Aria Lane, Webster NY 14580")
        #expect(a.number == "478" && a.street == "ARIA")
        #expect(ParsedAddress("472 ARIA LN").same(ParsedAddress("472 Aria Lane")))
        #expect(!ParsedAddress("472 Aria Ln").same(a))
        #expect(ParsedAddress("12B N. Main St.").number == "12B")
        #expect(ParsedAddress("12B N. Main St.").street == "MAIN")
        #expect(ParsedAddress("Aria Lane").number == nil)
    }

    func rect(_ cx: Double, _ cy: Double, _ w: Double = 14, _ d: Double = 10) -> [Vec2] {
        [Vec2(cx - w / 2, cy - d / 2), Vec2(cx + w / 2, cy - d / 2), Vec2(cx + w / 2, cy + d / 2), Vec2(cx - w / 2, cy + d / 2)]
    }

    func record(_ addr: String) -> BuildingRecord {
        BuildingRecord(address: addr, lat: 0, lon: 0, outline: [], areaM2: 140, heightM: nil, occupancy: nil, county: "Monroe", state: "New York", source: "test")
    }

    @Test func addressRecordBeatsTheGeocodedPoint() {
        let recs = [(record("468 Aria Lane"), rect(0, 5)), (record("472 Aria Lane"), rect(30, 8)), (record("476 Aria Lane"), rect(60, 12))]
        let c = PropertyCapture.chooseTarget(address: "472 Aria Lane, Webster", pick: nil, osm: [], records: recs)
        #expect(c.record?.address == "472 Aria Lane")
        #expect(c.method.contains("address"))
        #expect(c.note == nil)
    }

    @Test func missingNumberFallsBackAndWarns() {
        let recs = [(record("468 Aria Lane"), rect(0, 5)), (record("472 Aria Lane"), rect(30, 8))]
        let c = PropertyCapture.chooseTarget(address: "478 Aria Lane", pick: nil, osm: [], records: recs)
        #expect(c.record?.address == "468 Aria Lane")
        #expect(c.note?.contains("468, 472") == true)
    }

    @Test func mapPickWins() {
        let recs = [(record("468 Aria Lane"), rect(0, 5)), (record("472 Aria Lane"), rect(30, 8))]
        let c = PropertyCapture.chooseTarget(address: "468 Aria Lane", pick: Vec2(31, 9), osm: [([Vec2](rect(30, 8)), ["building": "house", "roof:shape": "gabled"])], records: recs)
        #expect(c.record?.address == "472 Aria Lane")
        #expect(c.tags["roof:shape"] == "gabled")
        #expect(c.method == "picked on the map")
    }

    @Test func judgesTheEvidence() {
        var c = AddressCheck(typedNumber: "478", recordAddress: "468 Aria Lane")
        #expect(PropertyCapture.judge(c, typed: "478 Aria Lane").verdict == .mismatch)
        c.recordAddress = "472 Aria Lane"; c.parcelAddress = "472 Aria Ln"
        #expect(PropertyCapture.judge(c, typed: "472 Aria Lane").verdict == .confirmed)
        c.sightings = [.init(file: "a.jpg", numbers: ["468"], building: "target")]
        let j = PropertyCapture.judge(c, typed: "472 Aria Lane")
        #expect(j.verdict == .mismatch)
        #expect(j.summary.contains("468"))
        c.sightings = [.init(file: "a.jpg", numbers: ["412"], building: "target")]
        let k = PropertyCapture.judge(c, typed: "472 Aria Lane")
        #expect(k.verdict == .confirmed)
        #expect(k.summary.contains("probably 472 misread"))
        c.sightings = [.init(file: "a.jpg", numbers: ["472"], building: "target")]
        #expect(PropertyCapture.judge(c, typed: "472 Aria Lane").verdict == .confirmed)
        #expect(PropertyCapture.judge(AddressCheck(), typed: "472 Aria Lane").verdict == .unverified)
    }

    @Test func houseNumberTokens() {
        #expect(HouseNumberReader.houseNumber("472") == "472")
        #expect(HouseNumberReader.houseNumber("12B") == "12B")
        #expect(HouseNumberReader.houseNumber("7") == nil)
        #expect(HouseNumberReader.houseNumber("0472") == nil)
        #expect(HouseNumberReader.houseNumber("1234567") == nil)
        #expect(HouseNumberReader.houseNumber("ARIA") == nil)
    }

    @Test func readsANumberInARenderedImage() throws {
        let w = 640, h = 320
        let ctx = try #require(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                         bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        ctx.setFillColor(CGColor(gray: 0.95, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        ("472" as NSString).draw(at: CGPoint(x: 220, y: 110), withAttributes: [.font: NSFont.boldSystemFont(ofSize: 90), .foregroundColor: NSColor.black])
        NSGraphicsContext.restoreGraphicsState()
        let img = try #require(ctx.makeImage())
        #expect(HouseNumberReader.numbers(in: img).contains("472"))
    }

    @Test func mapsParcelFieldsWithoutOwners() throws {
        let f = ArcGISFeature(attributes: ["PARCELADDRESS": "472 Aria Ln", "ACRES": "0.63", "YEARBUILT": "2002", "NUMBEROFSTORIES": "2", "SQUAREFEETLIVINGAREA": "2706",
                                           "BUILDINGSTYLE": "Colonial", "OWNERNAME1": "Somebody", "PRINTKEY": "078.07-3-18", "FRONTAGEFEET": "0"],
                              rings: [[[-77.5, 43.2], [-77.49, 43.2], [-77.49, 43.21], [-77.5, 43.2]]])
        let r = try #require(Parcels.record(f, source: "test", url: "u"))
        #expect(r.address == "472 Aria Ln" && r.acres == 0.63 && r.yearBuilt == 2002 && r.stories == 2 && r.livingAreaSqFt == 2706)
        #expect(r.style == "Colonial" && r.parcelID == "078.07-3-18" && r.frontageFt == nil)
        #expect(r.outline.first == [43.2, -77.5])
        let json = String(decoding: try JSONEncoder().encode(r), as: UTF8.self)
        #expect(!json.contains("Somebody"))
    }

    @Test func contextShowsTheCheckAndTheLot() {
        var r = PropertyReport(address: "478 Aria Lane", resolvedAddress: "478 Aria Ln", lat: 43.2, lon: -77.5)
        r.addressCheck = PropertyCapture.judge(AddressCheck(typedNumber: "478", recordAddress: "468 Aria Lane"), typed: "478 Aria Lane")
        r.parcel = ParcelRecord(address: "468 Aria Ln", outline: [], acres: 0.5, yearBuilt: 2001, stories: 2, livingAreaSqFt: 2400, style: "Colonial",
                                exteriorWall: nil, bedrooms: 4, fullBaths: 2, halfBaths: 1, basement: nil, propertyClass: nil, lotDescription: nil,
                                frontageFt: nil, depthFt: nil, parcelID: "1", source: "Test County tax parcels", serviceURL: "u")
        r.parcelOutline = [[-10, -20], [10, -20], [10, 20], [-10, 20]]
        r.neighbors = [NearbyBuilding(address: "472 Aria Lane", center: [30, 3], outline: [], areaM2: 225)]
        let md = r.contextMarkdown()
        #expect(md.contains("**Warning: this may not be 478 Aria Lane.**"))
        #expect(md.contains("- Lot: 0.50 acres"))
        #expect(md.contains("Colonial, built 2001"))
        #expect(md.contains("(-10.0, -20.0), (10.0, -20.0)"))
        #expect(md.contains("With 2 stories on record"))
    }
}

@Suite struct LidarTests {
    @Test func readsTheTiledFloatTIFFFrom3DEP() throws {
        let url = try #require(Bundle.module.url(forResource: "Fixtures/3dep_81", withExtension: "tif"))
        let (w, h, px) = try #require(GIS.floatTIFF(try Data(contentsOf: url)))
        #expect(w == 81 && h == 81 && px.count == 81 * 81)
        // Webster, NY sits around 115–120 m above sea level.
        #expect(px.allSatisfy { $0 > 100 && $0 < 140 })
    }

    @Test func contextReportsLidar() {
        var r = PropertyReport(address: "472 Aria Lane", resolvedAddress: "472 Aria Ln", lat: 43.2, lon: -77.5)
        r.lidar = LidarSummary(survey: "NY_TEST_2018", tiles: [], radiusM: 60, pointCount: 1000, classes: ["2": 500], groundZ: 116, terrainRangeM: 4.3,
                               building: LidarBuilding(groundZ: 116, ridgeM: 9.5, eaveM: 4.9, meanRoofM: 6.7, roofPoints: 1500,
                                                       roofPlanes: [LidarRoofPlane(pitchDeg: 43, pitch12: 11.1, facesDeg: 90, areaM2: 24)]),
                               trees: [LidarTree(x: 6.5, y: -5.5, heightM: 6.6, crownRadiusM: 1.6)], files: [])
        let md = r.contextMarkdown()
        #expect(md.contains("roof ridge 9.5 m, eaves about 4.9 m"))
        #expect(md.contains("| 90° east | 43° (11.1/12) | 24 m² |"))
        // No tree photos in this capture, so no Photos column (the shared text adds it only when there are some).
        #expect(md.contains("| (6.5, -5.5) | 6.6 m | 3.2 m |\n"))
        #expect(md.contains("## Landscape"))
    }

    @Test func contextExplainsAPassedOverSurvey() {
        var r = PropertyReport(address: "1 Lake Rd", resolvedAddress: "1 Lake Rd", lat: 43.2, lon: -77.4)
        r.lidar = LidarSummary(survey: "NY_FEMAR2_Central_3_2018", tiles: [], radiusM: 60, pointCount: 10, classes: [:], groundZ: 80, terrainRangeM: 1,
                               building: nil, trees: [], files: [], notes: ["A newer survey, NY_LakeOntarioShoreline_A23 (2023), covers this spot."])
        #expect(r.contextMarkdown().contains("A newer survey, NY_LakeOntarioShoreline_A23 (2023), covers this spot."))
        // Captures from before the notes field still decode.
        let old = #"{"survey":"S","tiles":[],"radiusM":60,"pointCount":1,"classes":{},"groundZ":1,"terrainRangeM":1,"trees":[],"files":[]}"#
        #expect((try? JSONDecoder().decode(LidarSummary.self, from: Data(old.utf8)))?.notes == nil)
    }

    @Test func fogThinsOnLargeSites() {
        var env = Project.new().env
        env.fog = 0.25
        let backyard = env.fogDensity(siteSpanM: 120 * 0.3048)
        #expect(abs(backyard - 0.003) < 1e-9)               // the default site: unchanged
        #expect(env.fogDensity(siteSpanM: 10) == backyard)    // small sites aren't foggier
        // A 115 m capture is framed from about 250 m; at that distance it should look like a
        // backyard at its framing distance (about 80 m): exp-squared fog of under 10 %.
        let lot = env.fogDensity(siteSpanM: 115)
        #expect(1 - exp(-pow(lot * 250, 2)) < 0.1)
        env.fog = 0
        #expect(env.fogDensity(siteSpanM: 115) == 0)
    }

    @Test func cancellingStopsTheHelperProcess() async throws {
        let started = Date()
        let task = Task { try await LidarHelper.run(URL(fileURLWithPath: "/bin/sleep"), ["120"]) }
        try await Task.sleep(for: .milliseconds(300))
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        // Well under the helper's 120 s: the process was stopped, not waited out. The margin is wide because the
        // whole suite runs in parallel, and on a 3-core CI runner this took 8 s with a 5 s limit.
        #expect(Date().timeIntervalSince(started) < 30)
    }

    @Test func describesYards() {
        var r = PropertyReport(address: "1 Test", resolvedAddress: "1 Test", lat: 0, lon: 0)
        r.footprint = [[-10, -6], [10, -6], [10, 6], [-10, 6]]
        r.street = SiteFeature(kind: "street", name: "Test", distanceM: 20, bearingDeg: 180)
        #expect(r.yardDescription(0, -15).hasPrefix("front yard"))
        #expect(r.yardDescription(0, 15).hasPrefix("back yard"))
        // Facing the house from the street (looking north), west is on the left.
        #expect(r.yardDescription(-15, 0).hasPrefix("left side yard"))
        #expect(r.yardDescription(15, 0).hasPrefix("right side yard"))
    }
}

@Suite struct CaptureImportTests {
    func report() -> PropertyReport {
        var r = PropertyReport(address: "1 Test Lane", resolvedAddress: "1 Test Ln, Testville", lat: 43.2, lon: -77.5)
        r.footprint = [[-10, -6], [10, -6], [10, 6], [-10, 6]]
        r.parcelOutline = [[-20, -30], [20, -30], [20, 40], [-20, 40]]
        r.parcel = ParcelRecord(address: "1 Test Ln", outline: [], acres: 0.6, yearBuilt: 2002, stories: 2, livingAreaSqFt: 2700, style: nil, exteriorWall: nil,
                                bedrooms: nil, fullBaths: nil, halfBaths: nil, basement: nil, propertyClass: nil, lotDescription: nil, frontageFt: nil,
                                depthFt: nil, parcelID: nil, source: "test", serviceURL: "u")
        r.neighbors = [NearbyBuilding(address: "3 Test Lane", center: [30, 0], outline: [[25, -5], [35, -5], [35, 5], [25, 5]], areaM2: 100)]
        r.lidar = LidarSummary(survey: "T", tiles: [], radiusM: 60, pointCount: 1, classes: [:], groundZ: 100, terrainRangeM: 2,
                               building: LidarBuilding(groundZ: 100, ridgeM: 9.5, eaveM: 5.0, meanRoofM: 7, roofPoints: 900, roofPlanes: [
                                   LidarRoofPlane(pitchDeg: 40, pitch12: 10, facesDeg: 0, areaM2: 30), LidarRoofPlane(pitchDeg: 40, pitch12: 10, facesDeg: 180, areaM2: 30),
                               ]),
                               trees: [LidarTree(x: 5, y: 20, heightM: 22, crownRadiusM: 7), LidarTree(x: -8, y: -15, heightM: 6, crownRadiusM: 2)],
                               shrubs: [LidarShrub(x: -6, y: -12, areaM2: 7, heightM: 2.4, lengthM: 3)], canopyOnLotPercent: 50, files: [])
        var im = CapturedImage(file: "street-level/closeups/pano1_front.jpg", source: "Google Street View", kind: "street", description: "front",
                               headingDeg: 0, lookDownDeg: -4, distanceM: 25, camera: [0, -25, 2.5], fovDeg: 60)
        im.panoID = "abc"
        r.images = [im]
        return r
    }

    @Test func buildsADesignFromACapture() throws {
        let p = try CaptureImport.project(from: report())
        let houses = p.objects.compactMap { if case .house(let h) = $0 { return h } else { return nil } }
        #expect(houses.count == 2)
        let plants = p.objects.filter { if case .plant = $0 { return true } else { return false } }
        #expect(plants.count == 3)
        #expect(p.objects.contains { if case .propertyLine = $0 { return true } else { return false } })
        #expect(p.site.width >= 50 && p.site.x == -p.site.width / 2)
        guard case .array(let cams) = p.cameras, case .object(let c)? = cams.first else { Issue.record("no saved views"); return }
        #expect(c["name"] == .string("Photo: pano1_front"))
        #expect(c["fov"] == .number(60))
        // Looking north (heading 0) from y = -25: the target is further north, which is -z in 3D.
        if case .array(let pos)? = c["position"], case .array(let tgt)? = c["target"] {
            #expect(pos[2].doubleValue! == 25 && tgt[2].doubleValue! < pos[2].doubleValue!)
        }
        // Round-trips as a Landscape Logics document.
        _ = try Project.decode(try p.encoded())
    }

    @Test func usesRecordedMaterialsAndRespectsMeasuredTreeCrown() throws {
        var capture = report()
        capture.street = SiteFeature(kind: "street", name: "Test Lane", distanceM: 20, bearingDeg: 180)
        capture.buildingTags["building:material"] = "brick"
        let design = try CaptureImport.project(from: capture)
        guard case .house(let house)? = design.objects.first else { Issue.record("Missing house"); return }
        #expect(house.wall.id == "brick-wall-red")
        #expect(house.openings.contains { $0.edge == 0 && $0.kind == "door" })
        #expect(house.openings.allSatisfy { $0.sill + $0.height <= house.wallHeight })
        let trees = design.objects.compactMap { if case .plant(let plant) = $0 { return plant }; return nil }
        let tree = try #require(trees.first { $0.x == 5 && $0.y == 20 })
        let definition = try #require(Catalog.shared.plant(tree.species))
        #expect(abs(tree.scale * definition.height - 22) < 1e-6)
        #expect(abs((tree.crownScale ?? 1) * tree.scale * definition.spread - 14) < 1e-6)
    }

    @Test func designsWithTheOldEndingsStillCount() {
        for name in ["Patio.landscapelogics", "Patio.landscapelogics.json", "Patio.gwnative", "Patio.GWNATIVE", "Patio.groundwork.json"] {
            #expect(CaptureImport.isDesignFileName(name))
        }
        for name in ["metadata.json", "Patio.groundwork", "context.md"] { #expect(!CaptureImport.isDesignFileName(name)) }
        #expect(CaptureImport.hasDesignExtension("Patio.gwnative") && !CaptureImport.hasDesignExtension("Patio.groundwork.json"))
    }

    @Test func designFileIsALandscapeLogicsNativeDesign() {
        #expect(CaptureImport.fileName("335 Allenboro Drive, Webster 14580") == "335 Allenboro Drive, Webster 14580.landscapelogics")
    }

    @Test func settlesHousesAndViewsOnSlopingGround() throws {
        var p = try CaptureImport.project(from: report())
        // Ground rising 0.1 m per meter toward the south (lower y): 41 x 41 over the site.
        let n = 41
        var g = [Float]()
        for j in 0..<n { for _ in 0..<n { g.append(Float((Double(n - 1 - j) / Double(n - 1)) * p.site.depth * 0.1)) } }
        p.terrain.gis = GridData(nx: n, ny: n, data: TerrainEdit.encodeF32(g))
        CaptureImport.settle(&p)
        let field = TerrainBuilder.compute(p)
        guard case .house(let h)? = p.objects.first(where: { if case .house = $0 { return true } else { return false } }) else { Issue.record("no house"); return }
        // The floor clears the uphill (south) wall: 0.3 m above the ground at y = -6, not buried.
        let floor = field.baseAt(0, 0) + h.floorHeight
        #expect(abs(floor - (field.baseAt(0, -6) + 0.3)) < 0.15)
        // The photo view (camera at y = -25, 2.5 m up) now stands 2.5 m above the ground there.
        guard case .array(let cams) = p.cameras, case .object(let c)? = cams.first, case .array(let pos)? = c["position"] else { Issue.record("no view"); return }
        #expect(abs(pos[1].doubleValue! - (field.baseAt(0, -25) + 2.5)) < 0.05)
    }

    @Test func roofAndHeightFromLidar() {
        let r = report()
        #expect(CaptureImport.roofGuess(r).style == "gable")
        #expect(CaptureImport.roofGuess(r).pitch == "10/12")
        #expect(abs(CaptureImport.wallHeight(r) - 4.7) < 1e-9)
    }
}
