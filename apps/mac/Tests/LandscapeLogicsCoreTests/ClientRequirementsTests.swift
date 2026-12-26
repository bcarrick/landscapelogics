import Foundation
import Testing
@testable import LandscapeLogicsCore

// The client's requirements and the AI brief, in the web app's fields (packages/studio src/crm/requirements.ts).
@Suite struct ClientRequirementsTests {
    static let plan = ProposalPlan(brief: "A low-maintenance family yard.", options: [
        ProposalOption(tier: .good, name: "Simple patio", summary: "Pavers and natives.", scope: ["Paver patio", "Native beds"], budget: 18000),
        ProposalOption(tier: .best, name: "Outdoor room", summary: "Kitchen and fire pit.", scope: ["Kitchen"], budget: 64000),
    ])

    @Test func clientRequirementsRoundTripAndOldClientsStillDecode() throws {
        let client = ClientRecord(id: "c1", name: "Ada", requirements: "Dog-friendly turf")
        let back = try JSONDecoder().decode(ClientRecord.self, from: JSONEncoder().encode(client))
        #expect(back.requirements == "Dog-friendly turf")

        let old = #"{"id":"c2","name":"Old","phone":"","email":"","address":"","leadSource":"","budgetRange":"","notes":"","created":1,"modified":2}"#
        let decoded = try JSONDecoder().decode(ClientRecord.self, from: Data(old.utf8))
        #expect(decoded.requirements == nil)
        // A client with none doesn't write the key, so the cloud copy's (from another app) is kept on upload.
        let out = try JSONSerialization.jsonObject(with: JSONEncoder().encode(decoded)) as! [String: Any]
        #expect(out["requirements"] == nil)
    }

    @Test func aDesignUsesItsClientsRequirementsElseItsOwn() {
        var crm = ProjectCRM(clientID: "c1")
        crm.otherFields["requirements"] = .string("Own copy")
        #expect(ClientRequirements.requirements(crm: crm, client: ClientRecord(id: "c1", requirements: "  From the client ")) == "From the client")
        #expect(ClientRequirements.requirements(crm: crm, client: ClientRecord(id: "c1", requirements: "")) == "Own copy")
        #expect(ClientRequirements.requirements(crm: crm, client: ClientRecord(id: "c2", requirements: "Someone else")) == "Own copy")
        #expect(ClientRequirements.requirements(crm: crm, client: nil) == "Own copy")
    }

    @Test func prefillStartsFromRequirementsElseTheNotes() {
        var crm = ProjectCRM(clientID: "c1", revisions: [RevisionItem(title: "Add path lights"), RevisionItem(title: "Done", done: true)])
        let withReq = ClientRecord(id: "c1", notes: "Client notes", requirements: "Patio for 8")
        #expect(ClientRequirements.prefill(notes: "Project notes", crm: crm, client: withReq) == "Patio for 8\n\n- Add path lights")
        let already = ClientRecord(id: "c1", requirements: "Patio for 8\n\n- Add path lights")
        #expect(ClientRequirements.prefill(notes: "", crm: crm, client: already) == "Patio for 8\n\n- Add path lights")
        crm.revisions = []
        #expect(ClientRequirements.prefill(notes: " Project notes ", crm: crm, client: ClientRecord(id: "c1", notes: "Client notes")) == "Project notes\n\nClient notes")
        // The site visit brief reviewed on the phone comes after the rest, once.
        let brief = "Client wishes\n- Patio off the back door (Photo 2)"
        let heading = ClientRequirements.visitBriefHeading
        #expect(ClientRequirements.prefill(notes: "", crm: crm, client: withReq, visitBrief: " \(brief) ") == "Patio for 8\n\n\(heading)\n\(brief)")
        #expect(ClientRequirements.prefill(notes: "", crm: nil, client: nil, visitBrief: brief) == "\(heading)\n\(brief)")
        #expect(ClientRequirements.prefill(notes: "Notes", crm: crm, client: nil, visitBrief: "  ") == "Notes")
        let withBrief = ClientRecord(id: "c1", requirements: "Patio for 8\n\n\(heading)\n\(brief)")
        #expect(ClientRequirements.prefill(notes: "", crm: crm, client: withBrief, visitBrief: brief) == "Patio for 8\n\n\(heading)\n\(brief)")
        #expect(ClientRequirements.clean("  patio  ") == "patio")
        #expect(ClientRequirements.clean(String(repeating: "x", count: 20050)).count == ClientRequirements.maxLength)
    }

    @Test func savedPlanAndBriefRoundTripThroughTheProject() throws {
        var crm = ProjectCRM()
        crm.otherFields["aiPlan"] = try #require(ClientRequirements.jsonValue(SavedAIPlan(plan: Self.plan, input: "Patio for 8", created: 1234)))
        crm.otherFields["aiBrief"] = try #require(ClientRequirements.jsonValue(SavedAIBrief(brief: Self.plan.brief, option: Self.plan.options[1], created: 99)))
        // Through a save and reopen, as the file and the cloud carry it.
        let reopened = try JSONDecoder().decode(ProjectCRM.self, from: JSONEncoder().encode(crm))
        let plan = try #require(ClientRequirements.savedPlan(in: reopened))
        #expect(plan.plan == Self.plan)
        #expect(plan.input == "Patio for 8")
        #expect(plan.created == 1234)
        let brief = try #require(ClientRequirements.savedBrief(in: reopened))
        #expect(brief.option == Self.plan.options[1])
        #expect(ClientRequirements.savedPlan(in: ProjectCRM()) == nil)
    }

    @Test func aPlanSavedByTheWebAppIsReadAndBadOptionsAreLeftOut() throws {
        let web = #"""
        {"stage":"designing","activities":[],"revisions":[],
         "aiPlan":{"brief":"Brief","input":"Patio","created":5,
           "options":[{"tier":"better","name":"Mid","summary":"S","scope":["a",3,"b"],"budget":9000},
                      {"tier":"platinum","name":"Nope","summary":"","scope":[],"budget":1}]}}
        """#
        let crm = try JSONDecoder().decode(ProjectCRM.self, from: Data(web.utf8))
        let plan = try #require(ClientRequirements.savedPlan(in: crm))
        #expect(plan.options == [ProposalOption(tier: .better, name: "Mid", summary: "S", scope: ["a", "b"], budget: 9000)])
        #expect(plan.input == "Patio")
    }
}
