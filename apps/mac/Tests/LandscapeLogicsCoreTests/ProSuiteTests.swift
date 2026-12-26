import Foundation
import Testing
@testable import LandscapeLogicsCore

@Suite struct ProSuiteTests {
    func sample() throws -> Project {
        try Project.decode(try Data(contentsOf: Bundle.module.url(forResource: "Fixtures/Sample-Backyard.landscapelogics.json", withExtension: nil)!))
    }

    // MARK: - Live Budget Gauge, Impervious Coverage & Setbacks

    @Test func siteComplianceComputesBudgetImperviousAndSetbacks() throws {
        var p = try sample()
        p.planning = SitePlanningSettings(
            targetBudget: 80_000,
            maxImperviousPercent: 35,
            countDecksAsImpervious: false,
            frontSetback: 25 * FT,
            rearSetback: 20 * FT,
            sideSetback: 10 * FT,
            frontEdge: .north
        )
        let rep = SiteCompliance.analyze(p, site: SiteModel(p))
        #expect(rep.budget.grandTotal > 50_000)
        #expect(rep.budget.targetBudget == 80_000)
        #expect(rep.budget.status == .over || rep.budget.status == .nearLimit || rep.budget.status == .under)
        #expect(rep.budget.categories.count >= 4)

        // Impervious should include house + paved hardscapes, and stay strictly between 10% and 90%
        #expect(rep.impervious.houseAreaM2 > 50)
        #expect(rep.impervious.pavedAreaM2 > 20)
        #expect(rep.impervious.imperviousPercent > 10 && rep.impervious.imperviousPercent < 90)

        // Counting wood decks increases total impervious area
        var p2 = p
        p2.planning?.countDecksAsImpervious = true
        let rep2 = SiteCompliance.analyze(p2, site: SiteModel(p2))
        #expect(rep2.impervious.totalImperviousM2 > rep.impervious.totalImperviousM2)

        // Push a pergola right onto the side property boundary to guarantee a setback violation
        let s = p.site
        let encroaching = Factory.pergola([
            PathPoint(x: s.x + 0.5, y: s.y + 5),
            PathPoint(x: s.x + 3.5, y: s.y + 5),
            PathPoint(x: s.x + 3.5, y: s.y + 8),
            PathPoint(x: s.x + 0.5, y: s.y + 8),
        ])
        p.objects.append(.pergola(encroaching))
        let rep3 = SiteCompliance.analyze(p, site: SiteModel(p))
        #expect(rep3.setbacks.violations.contains { $0.objectID == encroaching.id })
    }

    // MARK: - Drainage Flow Arrows & Sun-Hours Shade Map

    @Test func drainageComputesSlopeDirectionAndDetectsFoundationWarning() {
        var p = Project.new()
        p.site.width = 24; p.site.depth = 24; p.site.x = -12; p.site.y = -12
        // Uniform 5% slope rising toward +Y (so downhill flows toward -Y, into the North face of a centered house!)
        p.terrain.slope = TerrainSlope(enabled: true, angle: 90, points: [
            SlopePoint(d: -12, h: -0.6),
            SlopePoint(d: 12, h: 0.6),
        ])
        let house = Factory.house([
            PathPoint(x: -4, y: -3), PathPoint(x: 4, y: -3), PathPoint(x: 4, y: 3), PathPoint(x: -4, y: 3),
        ])
        p.objects.append(.house(house))

        let drain = SiteAnalysis.computeDrainage(p, site: SiteModel(p), gridResolution: 12)
        #expect(!drain.arrows.isEmpty)
        #expect(abs(drain.averageSlopePercent - 5.0) < 1.2)
        // Average downhill Y component should be strongly negative
        let avgDirY = drain.arrows.map(\.direction.y).reduce(0, +) / Double(drain.arrows.count)
        #expect(avgDirY < -0.7)
        // North wall of house receives downhill runoff -> foundation drainage warning flagged!
        #expect(!drain.foundationWarnings.isEmpty)
    }

    @Test func sunHoursShadeMapCastsRealHouseShadowAndVariesBySeason() throws {
        var p = Project.new()
        p.site.width = 24; p.site.depth = 24; p.site.x = -12; p.site.y = -12
        p.site.lat = 40.0
        p.site.north = 0.0
        var house = Factory.house([
            PathPoint(x: -4, y: -3), PathPoint(x: 4, y: -3), PathPoint(x: 4, y: 3), PathPoint(x: -4, y: 3),
        ])
        house.wallHeight = 6.0
        p.objects.append(.house(house))

        let site = SiteModel(p)
        let summer = SiteAnalysis.computeSunHours(p, site: site, season: .summer, resolution: 24)
        let winter = SiteAnalysis.computeSunHours(p, site: site, season: .winter, resolution: 24)

        // Point immediately North of tall house is heavily shaded vs open South lawn
        let northShadow = summer.hoursAt(Vec2(0, 4.5))
        let southOpen = summer.hoursAt(Vec2(0, -8.0))
        #expect(southOpen > northShadow + 1.5)
        // Summer solstice has more total possible sun hours than Winter solstice at 40°N
        #expect(summer.maxPossibleHours > winter.maxPossibleHours + 3.0)
    }

    // MARK: - Smart Auto-Populate Planting Bed & Space-Along-Path

    @Test func smartAutoPopulateWorksAcrossAllStylesWithPinExcludeAndBudgetCap() throws {
        let p = try sample()
        let site = SiteModel(p)
        let bedPoints = [
            PathPoint(x: -6, y: -4), PathPoint(x: 6, y: -4), PathPoint(x: 6, y: 2), PathPoint(x: -6, y: 2),
        ]
        let bedShape = PreparedShape(points: bedPoints)

        // Every single curated style produces valid collision-free plants inside the bed!
        for style in PlantingStyle.allCases {
            var opt = AutoPopulateOptions()
            opt.style = style
            opt.pattern = style.defaultPattern
            opt.sunMode = .fullSun
            let res = SmartPlantingEngine.populateBed(bedID: nil, points: bedPoints, in: p, site: site, options: opt)
            #expect(!res.plants.isEmpty, "Style \(style.label) produced no plants")
            for pl in res.plants {
                #expect(bedShape.contains(Vec2(pl.x, pl.y)), "Plant outside bed for style \(style.label)")
            }
        }

        // Pinned species must appear; excluded species must NOT appear
        let boxwoodID = Catalog.shared.plants.first { $0.common.localizedCaseInsensitiveContains("Boxwood") }!.id
        let hostaID = Catalog.shared.plants.first { $0.common.localizedCaseInsensitiveContains("Hosta") }!.id
        var pinOpt = AutoPopulateOptions()
        pinOpt.sunMode = .any
        pinOpt.pinnedSpeciesIDs = [boxwoodID]
        pinOpt.excludedSpeciesIDs = [hostaID]
        let pinRes = SmartPlantingEngine.populateBed(bedID: nil, points: bedPoints, in: p, site: site, options: pinOpt)
        #expect(pinRes.plants.contains { $0.species == boxwoodID })
        #expect(!pinRes.plants.contains { $0.species == hostaID })

        // Budget cap keeps total estimated cost under ceiling
        var budgetOpt = AutoPopulateOptions()
        budgetOpt.sunMode = .fullSun
        budgetOpt.maxBudgetUSD = 600
        let budgetRes = SmartPlantingEngine.populateBed(bedID: nil, points: bedPoints, in: p, site: site, options: budgetOpt)
        #expect(budgetRes.estimatedCostUSD <= 650) // allows single-plant floor granularity
        #expect(!budgetRes.plants.isEmpty)
    }

    @Test func spaceAlongPathSupportsFixedSpacingCountSidesAndAlternatingPlants() {
        let line = [Vec2(0, 0), Vec2(10, 0)]
        let spA = Catalog.shared.plants[0].id
        let spB = Catalog.shared.plants[1].id

        // Exact count on both sides = 2 * count
        var opt = PathSpacingOptions(content: .alternatingPlants(speciesA: spA, speciesB: spB, container: "3gal"))
        opt.mode = .exactCount(5)
        opt.side = .bothSides
        opt.offsetM = 1.0
        opt.startInsetM = 0
        opt.endInsetM = 0
        let placed = PathSpacingEngine.generate(along: line, closed: false, options: opt)
        #expect(placed.count == 10)
        // Check Y offsets are +/- 1.0m
        let ys = placed.compactMap { if case .plant(let pl) = $0 { return pl.y }; return nil }
        #expect(ys.contains { abs($0 - 1.0) < 0.01 })
        #expect(ys.contains { abs($0 + 1.0) < 0.01 })

        // Fixed spacing for path lights
        var lightOpt = PathSpacingOptions(content: .item(itemID: "path-light"))
        lightOpt.mode = .fixedSpacing(meters: 2.0)
        lightOpt.side = .alternatingSides
        lightOpt.offsetM = 0.5
        lightOpt.startInsetM = 1.0
        lightOpt.endInsetM = 1.0
        let lights = PathSpacingEngine.generate(along: line, closed: false, options: lightOpt)
        #expect(lights.count == 5)
    }

    // MARK: - 4-Season Bloom Calendar & Financing Calculator

    @Test func bloomCalendarAndFinancingCalculatorProduceAccurateOutput() throws {
        let p = try sample()
        let report = BloomCalendar.compute(p)
        #expect(!report.rows.isEmpty)
        #expect(report.fourSeasonScore > 30)
        #expect(report.monthlyHighlightCounts.count == 12)
        #expect(report.winterSpecies > 0) // Sample Backyard has evergreens

        // Standard amortization check: $100,000 at 8.99% for 120 months ≈ $1,266/mo
        let pmt = FinancingCalculator.monthlyPayment(principal: 100_000, aprPercent: 8.99, termMonths: 120)
        #expect(abs(pmt - 1266.2) < 2.0)

        // 0% APR check: $12,000 over 12 months = $1,000/mo
        let zeroAPR = FinancingCalculator.monthlyPayment(principal: 12_000, aprPercent: 0, termMonths: 12)
        #expect(abs(zeroAPR - 1000.0) < 0.01)
    }
}
