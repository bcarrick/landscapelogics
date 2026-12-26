import Foundation
import Testing
@testable import LandscapeLogicsCore

@Suite struct PlanLayersTests {
    @Test func startsWithEveryLayerVisible() {
        let hidden: Set<String> = []
        #expect(PlanLayers.hiddenGroupCount(hidden) == 0)
        #expect(PlanLayers.groups.count == 9)
        for group in PlanLayers.groups {
            #expect(!PlanLayers.isGroupHidden(group, hidden: hidden))
            #expect(!PlanLayers.isSolo(group, hidden: hidden))
        }
    }

    @Test func toggleHidesAndShowsTheWholeGroup() throws {
        let plants = try #require(PlanLayers.group("plants"))
        let hidden = PlanLayers.toggle(plants, hidden: [])
        #expect(hidden == ["plant"])
        #expect(PlanLayers.isGroupHidden(plants, hidden: hidden))
        #expect(PlanLayers.hiddenGroupCount(hidden) == 1)
        #expect(PlanLayers.toggle(plants, hidden: hidden).isEmpty)
    }

    @Test func aPartialGroupStaysVisibleUntilEveryTypeIsHidden() throws {
        let items = try #require(PlanLayers.group("items"))
        #expect(!PlanLayers.isGroupHidden(items, hidden: ["stringLights"]))
        #expect(PlanLayers.toggle(items, hidden: ["stringLights"]) == Set(items.types))
    }

    @Test func soloHidesTheOthersAndSoloAgainShowsAll() throws {
        let plants = try #require(PlanLayers.group("plants"))
        let solo = PlanLayers.solo(plants, hidden: [])
        #expect(!solo.contains("plant"))
        #expect(PlanLayers.isSolo(plants, hidden: solo))
        for group in PlanLayers.groups where group.id != "plants" {
            #expect(PlanLayers.isGroupHidden(group, hidden: solo))
        }
        #expect(PlanLayers.solo(plants, hidden: solo).isEmpty)
    }

    @Test func countSkipsObjectsHiddenOnTheirOwn() throws {
        var project = Project.new()
        var hiddenPlant = Factory.plant("acer-rubrum", x: 0, y: 0)
        hiddenPlant.hidden = true
        project.objects = [
            .plant(Factory.plant("acer-rubrum", x: 1, y: 1)),
            .plant(hiddenPlant),
            .other(type: "house", raw: .object(["id": .string("h"), "type": .string("house")])),
            .other(type: "markup", raw: .object(["id": .string("m"), "type": .string("markup")])),
        ]
        let plants = try #require(PlanLayers.group("plants"))
        let site = try #require(PlanLayers.group("site"))
        let house = try #require(PlanLayers.group("house"))
        #expect(PlanLayers.visibleCount(plants, in: project) == 1)
        #expect(PlanLayers.visibleCount(site, in: project) == 1)
        #expect(PlanLayers.visibleCount(house, in: project) == 1)
    }
}
