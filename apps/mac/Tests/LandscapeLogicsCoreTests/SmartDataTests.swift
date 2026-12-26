import Foundation
import Testing
@testable import LandscapeLogicsCore

@Suite struct SmartDataTests {
    func sample() throws -> Project {
        try Project.decode(try Data(contentsOf: Bundle.module.url(forResource: "Fixtures/Sample-Backyard.landscapelogics.json", withExtension: nil)!))
    }

    @Test func sampleHasEveryMajorCategory() throws {
        let p = try sample()
        let cats = SmartData.compute(p, site: SiteModel(p))
        let ids = Set(cats.map(\.id))
        for id in ["hardscapes", "decks", "fences", "plants", "objects", "house", "terrain"] { #expect(ids.contains(id), "missing \(id)") }
        let plants = cats.first { $0.id == "plants" }!
        let plantCount = p.objects.filter { $0.type == "plant" }.count
        #expect(plants.totals["qty"]?.number == Double(plantCount))
    }

    @Test func estimateUsesOverrides() throws {
        var p = try sample()
        let site = SiteModel(p)
        let base = SmartData.estimate(p, site: site)
        #expect(base.reduce(0) { $0 + $1.total } > 1000)
        let deck = base.first { $0.key == "deck:surface" }!
        p.prices["deck:surface"] = deck.unitPrice * 2
        let after = SmartData.estimate(p, site: SiteModel(p)).first { $0.key == "deck:surface" }!
        #expect(abs(after.total - deck.total * 2) < 0.01)
    }

    @Test func stairCheckWarns() {
        var p = Project.new()
        var st = Factory.stairs(x: 0, y: 0, rotation: 0)
        st.riser = 9 * IN
        p.objects.append(.stairs(st))
        let cats = SmartData.compute(p, site: SiteModel(p))
        #expect(cats.first { $0.id == "staircases" }?.rows.first?.warning != nil)
    }

    @Test func csvHasEstimateTotal() throws {
        let p = try sample()
        let csv = SmartData.csv(p, site: SiteModel(p))
        #expect(csv.contains("Plant Schedule"))
        #expect(csv.contains("Estimate"))
        #expect(csv.contains("\nTotal,,,,"))
    }
}

@Suite struct StoryboardTests {
    @Test func timingAndTransitions() {
        var s = Storyboard()
        s.keys = [VideoKey(id: "a", position: [0, 10, 0], target: [0, 0, 0], fov: 50, duration: 4, hold: 1),
                  VideoKey(id: "b", position: [10, 10, 0], target: [0, 0, 0], fov: 50, duration: 2, hold: 1, transition: "fade"),
                  VideoKey(id: "c", position: [20, 10, 0], target: [0, 0, 0], fov: 50, hold: 2)]
        #expect(s.duration == 1 + 4 + 1 + 2 + 2)
        #expect(s.frame(at: 0.5)?.position[0] == 0)
        #expect(abs((s.frame(at: 3)?.position[0] ?? 0) - 5) < 1e-9) // halfway through the smooth move
        #expect(abs((s.frame(at: 7)?.fade ?? 0) - 1) < 1e-9)        // middle of the fade
        #expect(s.frame(at: 9.5)?.position[0] == 20)
    }

    @Test func roundTripsThroughProject() throws {
        var p = Project.new()
        var sb = p.storyboardModel
        sb.keys.append(VideoKey(id: "k", position: [1, 2, 3], target: [0, 0, 0], fov: 45))
        p.storyboardModel = sb
        p.savedCameras = [SavedCamera(id: "c", name: "Patio", position: [1, 2, 3], target: [0, 1, 0], fov: 50)]
        let back = try Project.decode(try p.encoded())
        #expect(back.storyboardModel.keys.count == 1)
        #expect(back.savedCameras.first?.name == "Patio")
    }
}
