import Foundation
import Testing
@testable import LandscapeLogicsCore

// The web and Windows apps store CRM fields this app doesn't use. Opening and saving a project here must keep them,
// except the web app's copies of fields this app has its own version of, which would undo a change made here.
@Suite struct CRMOtherAppFieldsTests {
    /// A CRM block as the web app's shared-file writer (src/app/interop.ts) saves it.
    static let webCRM = """
    {"stage":"proposalSent","status":"proposal-sent","clientID":"c1","clientId":"c1","optionLabel":"Option B","optionTier":"better",
     "nextFollowUpDate":"2026-12-20","followUpDate":"2026-12-20","nextFollowUpNote":"Call","followUpNote":"Call",
     "quoteNumber":"GW-2026-077","depositPercent":30,"financing":{"enabled":true,"apr":7.99,"termMonths":120},
     "optionalAddOns":[{"id":"a1","label":"Lighting","price":2400,"included":true}],
     "fieldChecklist":[{"visitId":"v1","id":"t1","zone":"Back lawn","text":"Drainage issue","done":false}],
     "activities":[{"id":"x1","date":1700000000000,"timestamp":1700000000000,"kind":"note","windowsKind":"revision","text":"Moved patio"}],
     "revisions":[{"id":"r1","text":"Wider steps","title":"Wider steps","done":false,"createdAt":1700000002000,"created":1700000002000,"costDelta":300}]}
    """

    func decode() throws -> ProjectCRM { try JSONDecoder().decode(ProjectCRM.self, from: Data(Self.webCRM.utf8)) }
    func saved(_ crm: ProjectCRM) throws -> [String: Any] {
        try JSONSerialization.jsonObject(with: JSONEncoder().encode(crm)) as! [String: Any]
    }

    @Test func webOnlyFieldsSurviveASave() throws {
        let out = try saved(try decode())
        for key in ["optionTier", "quoteNumber", "depositPercent", "financing", "optionalAddOns", "fieldChecklist"] {
            #expect(out[key] != nil, "\(key) was dropped")
        }
        #expect(out["quoteNumber"] as? String == "GW-2026-077")
        #expect((out["financing"] as? [String: Any])?["apr"] as? Double == 7.99)
        let activity = try #require((out["activities"] as? [[String: Any]])?.first)
        #expect(activity["windowsKind"] as? String == "revision")
        let revision = try #require((out["revisions"] as? [[String: Any]])?.first)
        #expect(revision["costDelta"] as? Double == 300)
    }

    @Test func theWebCopiesOfThisAppsFieldsAreNotKept() throws {
        var crm = try decode()
        crm.stage = .approved
        crm.revisions[0].title = "Wider steps, 6 ft"
        let out = try saved(crm)
        for key in ["status", "clientId", "followUpDate", "followUpNote"] { #expect(out[key] == nil, "\(key) was kept") }
        #expect(out["stage"] as? String == "approved")
        let revision = try #require((out["revisions"] as? [[String: Any]])?.first)
        #expect(revision["text"] == nil && revision["createdAt"] == nil)
        #expect(revision["title"] as? String == "Wider steps, 6 ft")
        let activity = try #require((out["activities"] as? [[String: Any]])?.first)
        #expect(activity["date"] == nil)
    }

    @Test func aSecondSaveChangesNothing() throws {
        let once = try JSONEncoder().encode(try decode())
        let twice = try JSONEncoder().encode(try JSONDecoder().decode(ProjectCRM.self, from: once))
        #expect(try JSONDecoder().decode(ProjectCRM.self, from: once) == JSONDecoder().decode(ProjectCRM.self, from: twice))
        #expect(try decode().otherFields.keys.sorted() == ["depositPercent", "fieldChecklist", "financing", "optionTier", "optionalAddOns", "quoteNumber"])
    }

    @Test func projectsWithoutOtherFieldsSaveAsBefore() throws {
        let crm = ProjectCRM(stage: .lead, clientID: "c2")
        let out = try saved(crm)
        #expect(Set(out.keys) == ["stage", "clientID", "activities", "revisions"])
    }
}
