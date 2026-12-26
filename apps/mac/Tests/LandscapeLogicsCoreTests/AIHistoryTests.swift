import Foundation
import Testing
@testable import LandscapeLogicsCore

// Saved AI option sets and edits, in the web app's fields (packages/studio src/crm/aiHistory.ts).
@Suite struct AIHistoryTests {
    static let plan = ProposalPlan(brief: "A low-maintenance family yard.", options: [
        ProposalOption(tier: .good, name: "Simple patio", summary: "Pavers and natives.", scope: ["Paver patio"], budget: 18000),
        ProposalOption(tier: .better, name: "Patio and pergola", summary: "Shade.", scope: ["Pergola"], budget: 32000),
        ProposalOption(tier: .best, name: "Outdoor room", summary: "Kitchen and fire pit.", scope: ["Kitchen"], budget: 64000),
    ])

    static func reopened(_ crm: ProjectCRM) throws -> ProjectCRM {
        try JSONDecoder().decode(ProjectCRM.self, from: JSONEncoder().encode(crm))
    }

    @Test func setsAreKeptNewestFirstAndTheNewestIsTheSavedPlan() throws {
        var crm = ProjectCRM()
        AIHistory.add(AIOptionSet(id: "a", plan: Self.plan, input: "Patio for 8", model: "m", style: .sizes, now: 100), to: &crm)
        AIHistory.add(AIOptionSet(id: "b", plan: ProposalPlan(brief: "Second", options: Self.plan.options), input: "Shade", now: 200), to: &crm)
        let back = try Self.reopened(crm)
        let sets = AIHistory.sets(in: back)
        #expect(sets.map(\.id) == ["b", "a"])
        #expect(sets[1].style == .sizes)
        #expect(sets[1].model == "m")
        #expect(ClientRequirements.savedPlan(in: back)?.brief == "Second")
        #expect(back.otherFields["aiPlan"]?["setId"]?.stringValue == "b")
        // The mirror isn't counted twice.
        #expect(AIHistory.sets(in: back).count == 2)
    }

    @Test func theWebAppsSetsDecodeAndAnOldPlanShowsAsASet() throws {
        let json = #"""
        {"stage":"designing","activities":[],"revisions":[],"aiOptionSets":[{"id":"s1","created":5,"modified":9,"title":"First visit","input":"Patio","brief":"B","style":"ideas",
          "options":[{"tier":"good","name":"G","summary":"","scope":["a",3],"budget":100,"designId":"prj-g","designName":"Yard – G","builtAt":7},
                     {"tier":"wow","name":"bad"}]}],
         "aiPlan":{"brief":"Older","input":"","created":2,"options":[{"tier":"best","name":"X","summary":"","scope":[],"budget":0}]}}
        """#
        let crm = try JSONDecoder().decode(ProjectCRM.self, from: Data(json.utf8))
        let sets = AIHistory.sets(in: crm)
        #expect(sets.map(\.id) == ["s1", "set-2"])
        #expect(sets[0].title == "First visit")
        #expect(sets[0].style == .ideas)
        #expect(sets[0].options.count == 1)
        #expect(sets[0].options[0].designId == "prj-g")
        #expect(sets[0].options[0].scope == ["a"])
        #expect(sets[0].displayTitle == "First visit")
    }

    @Test func editsKeepBuiltLinksAndBuildsAreRecorded() throws {
        var crm = ProjectCRM()
        AIHistory.add(AIOptionSet(id: "s", plan: Self.plan, input: "x", now: 1), to: &crm)
        AIHistory.markBuilt("s", option: 0, designId: "prj-1", designName: "Yard – Simple patio", in: &crm, now: 3)
        var edited = Self.plan
        edited.options[0].name = "Bigger patio"
        AIHistory.update("s", plan: edited, input: "x and y", in: &crm, now: 4)
        var s = try #require(AIHistory.sets(in: try Self.reopened(crm)).first)
        #expect(s.options[0].name == "Bigger patio")
        #expect(s.options[0].designId == "prj-1")
        #expect(s.options[1].isBuilt == false)
        #expect(s.input == "x and y")
        edited.options[0].tier = .custom
        AIHistory.update("s", plan: edited, in: &crm)
        s = try #require(AIHistory.sets(in: crm).first)
        #expect(s.options[0].designId == nil)
        AIHistory.rename("s", to: "  After the budget talk ", in: &crm)
        #expect(AIHistory.sets(in: crm).first?.title == "After the budget talk")
        AIHistory.remove("s", in: &crm)
        #expect(AIHistory.sets(in: crm).isEmpty)
        #expect(crm.otherFields["aiPlan"] == nil)
    }

    @Test func budgetLabelsAndClientOrder() {
        let set = AIOptionSet(id: "s", plan: ProposalPlan(brief: "", options: [Self.plan.options[2], Self.plan.options[0], Self.plan.options[1]]), input: "", now: 1)
        #expect(set.budgetRange == "$18,000 to $64,000")
        #expect(set.byBudget.map { $0.index } == [1, 2, 0])
    }

    @Test func editsAndCopies() throws {
        var crm = ProjectCRM()
        AIHistory.addEdit(AIEditRecord(id: "e1", created: 1, request: "Move the patio", summary: "Moved", ok: true, versionId: "v1"), to: &crm)
        AIHistory.addEdit(AIEditRecord(id: "e2", created: 2, request: "Add a fire pit", summary: "Quota", ok: false), to: &crm)
        let edits = AIHistory.edits(in: try Self.reopened(crm))
        #expect(edits.map(\.id) == ["e2", "e1"])
        #expect(edits[1].versionId == "v1")
        #expect(edits[0].ok == false)
        AIHistory.removeEdit("e2", in: &crm)
        #expect(AIHistory.edits(in: crm).map(\.id) == ["e1"])
        AIHistory.add(AIOptionSet(id: "s", plan: Self.plan, input: "", now: 1), to: &crm)
        AIHistory.dropFromCopy(&crm)
        #expect(crm.otherFields["aiOptionSets"] == nil && crm.otherFields["aiEdits"] == nil && crm.otherFields["aiPlan"] == nil)
    }

    @Test func aBuiltOptionsBriefLinksBack() throws {
        let brief = SavedAIBrief(brief: "B", option: Self.plan.options[1], created: 9, sourceId: "prj-before", setId: "s")
        var crm = ProjectCRM()
        crm.otherFields["aiBrief"] = try #require(ClientRequirements.jsonValue(brief))
        let back = try #require(ClientRequirements.savedBrief(in: try Self.reopened(crm)))
        #expect(back.sourceId == "prj-before")
        #expect(back.setId == "s")
    }

    @Test func theDraftingStyleTravelsWithTheSet() {
        var crm = ProjectCRM()
        AIHistory.add(AIOptionSet(id: "s", plan: ProposalPlan(brief: "B", options: Self.plan.options, style: .sizes), input: "", now: 1), to: &crm)
        #expect(AIHistory.sets(in: crm).first?.style == .sizes)
        #expect(AIHistory.sets(in: crm).first?.plan.style == .sizes)
        #expect(ClientRequirements.savedPlan(in: crm)?.style == .sizes)
    }
}
