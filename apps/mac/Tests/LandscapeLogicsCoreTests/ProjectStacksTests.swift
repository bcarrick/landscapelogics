import Foundation
import Testing
@testable import LandscapeLogicsCore

// The Projects grid's stacks, as the web app groups them (packages/studio tests/unit/projectStacks.test.ts).
@Suite struct ProjectStacksTests {
    typealias M = ProjectStacks.Member

    @Test func aDesignAndItsOptionsAreOneStackGoodBetterBest() {
        let items = ProjectStacks.group([
            M(id: "good", name: "New Backyard – Floral", stackOf: "before", tier: "good"),
            M(id: "best", name: "New Backyard – Botanical", stackOf: "before", tier: "best"),
            M(id: "before", name: "New Backyard"),
            M(id: "better", name: "New Backyard – Lush", stackOf: "before", tier: "better"),
            M(id: "other", name: "Smith front yard"),
        ])
        #expect(items == [.stack(root: "before", options: ["good", "better", "best"]), .single("other")])
    }

    @Test func designsWithNoOptionsStaySingle() {
        #expect(ProjectStacks.group([M(id: "a", name: "A"), M(id: "b", name: "B")]) == [.single("a"), .single("b")])
    }

    @Test func anOptionWithoutItsBeforeStandsAlone() {
        #expect(ProjectStacks.group([M(id: "o", name: "O", stackOf: "gone", tier: "good")]) == [.single("o")])
    }

    @Test func optionsOfOptionsJoinTheTopStackAndLoopsStaySingle() {
        let items = ProjectStacks.group([M(id: "a", name: "A"), M(id: "b", name: "B", stackOf: "a", tier: "better"), M(id: "c", name: "C", stackOf: "b", tier: "good")])
        #expect(items == [.stack(root: "a", options: ["c", "b"])])
        #expect(ProjectStacks.group([M(id: "x", name: "X", stackOf: "y"), M(id: "y", name: "Y", stackOf: "x")]) == [.single("x"), .single("y")])
    }

    @Test func theLinkComesFromTheBriefOrTheBeforesOptionSets() {
        let plan = ProposalPlan(brief: "Yard", options: [ProposalOption(tier: .good, name: "Floral", summary: "", scope: [], budget: 15000)])
        var before = Project.new(name: "Before")
        before.id = "before"
        var crm = ProjectCRM()
        AIHistory.add(AIOptionSet(id: "s", plan: plan, input: "", now: 1), to: &crm)
        AIHistory.markBuilt("s", option: 0, designId: "old", designName: "Old", in: &crm)
        before.crm = crm
        var old = Project.new(name: "Old")
        old.id = "old"
        var new = Project.new(name: "New")
        new.id = "new"
        var newCRM = ProjectCRM()
        newCRM.otherFields["aiBrief"] = ClientRequirements.jsonValue(SavedAIBrief(brief: "Yard", option: plan.options[0], sourceId: "before"))
        new.crm = newCRM
        #expect(ProjectStacks.source(of: new) == "before")
        #expect(ProjectStacks.source(of: old) == nil)
        #expect(ProjectStacks.links([before, old, new]) == ["old": "before", "new": "before"])
        #expect(ProjectStacks.countLabel(1) == "1 AI option")
    }
}
