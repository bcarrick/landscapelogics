import Foundation
import Testing
@testable import LandscapeLogicsCore

// Website leads, against the web app's rules (src/cloud/leadModel.ts and tests/unit/leads.test.ts there).
// Everything here is fictional: "Juniper Lane" and "Maple Court" don't exist.
@Suite struct WebsiteLeadsTests {
    func fields(_ over: (inout [String: JSONValue]) -> Void = { _ in }) -> [String: JSONValue] {
        var f: [String: JSONValue] = [
            "schemaVersion": .number(1), "status": .string("new"), "site": .string("Armstrong Property Care"),
            "receivedAt": .string("2026-12-18T20:20:00Z"), "name": .string("TEST Juniper Lane"),
            "phone": .string("(585) 555-0101"), "email": .string("Juniper@Example.com"), "address": .string(""),
            "service": .string("Landscaping & design"), "message": .string("TEST: a stone patio at 12 Maple Ct."),
            "photosAttached": .number(1),
            "photos": .array([.object(["path": .string("users/u1/leads/lead-1/photo-1.jpg"), "contentType": .string("image/jpeg"), "bytes": .number(1200)])]),
            "ai": .object([
                "status": .string("done"), "isLead": .bool(true), "summary": .string("Wants a stone patio."),
                "requestedWork": .array([.string("Stone patio")]), "addressFromMessage": .string("12 Maple Ct"),
                "budget": .string(""), "timeline": .string("Spring"), "requirements": .string("A stone patio off the back door."),
                "photos": .array([.object(["index": .number(0), "kind": .string("inspiration"), "description": .string("Flagstone patio with low walls")])]),
                "openQuestions": .array([.string("Budget?")]),
            ]),
        ]
        over(&f)
        return f
    }

    @Test func parsesLeadsAndSkipsUnknownOnes() throws {
        let lead = try #require(WebsiteLeads.parse(id: "lead-1", fields: fields()))
        #expect(lead.status == .new)
        #expect(lead.aiStatus == "done")
        #expect(lead.photos.count == 1)
        #expect(lead.photoReadings.first?.kind == "inspiration")
        #expect(lead.bestAddress.address == "12 Maple Ct")
        #expect(lead.bestAddress.fromMessage)
        #expect(WebsiteLeads.parse(id: "lead-1", fields: fields { $0["schemaVersion"] = .number(2) }) == nil)
        #expect(WebsiteLeads.parse(id: "../x", fields: fields()) == nil)
        #expect(WebsiteLeads.parse(id: "x", fields: fields { $0["name"] = .string(""); $0["email"] = .string("") }) == nil)
    }

    @Test func aLeadIsUnreadUntilSomeoneLooksAtIt() throws {
        let fresh = try #require(WebsiteLeads.parse(id: "lead-1", fields: fields()))
        #expect(fresh.seenAt == nil && fresh.isUnread)
        let seen = try #require(WebsiteLeads.parse(id: "lead-1", fields: fields { $0["seenAt"] = .number(1_700_000_000_000) }))
        #expect(seen.seenAt == Date(timeIntervalSince1970: 1_700_000_000) && !seen.isUnread)
        let accepted = try #require(WebsiteLeads.parse(id: "lead-1", fields: fields { $0["status"] = .string("accepted") }))
        #expect(!accepted.isUnread)
    }

    @Test func matchesByEmailThenPhone() throws {
        let lead = try #require(WebsiteLeads.parse(id: "lead-1", fields: fields()))
        #expect(WebsiteLeads.phoneKey("+1 (585) 555-0101") == "5855550101")
        let byEmail = ClientRecord(id: "cli_1", name: "Juniper Lane", email: "juniper@example.com")
        let byPhone = ClientRecord(id: "cli_2", name: "Juniper Lane", phone: "585.555.0101")
        let other = ClientRecord(id: "cli_3", name: "TEST Juniper Lane", phone: "585-555-9999")
        #expect(WebsiteLeads.matchClient(lead, in: [byEmail])?.id == "cli_1")
        #expect(WebsiteLeads.matchClient(lead, in: [byPhone])?.id == "cli_2")
        #expect(WebsiteLeads.matchClient(lead, in: [other]) == nil)
    }

    @Test func acceptingMakesOrUpdatesAClient() throws {
        let lead = try #require(WebsiteLeads.parse(id: "lead-1", fields: fields()))
        let fresh = WebsiteLeads.client(from: lead, match: nil)
        #expect(fresh.name == "TEST Juniper Lane")
        #expect(fresh.leadSource == "Website")
        #expect(fresh.address == "12 Maple Ct")
        let req = try #require(fresh.requirements)
        #expect(req.hasPrefix("Website request, Dec 18, 2026 (Landscaping & design)"))
        #expect(req.contains("A stone patio off the back door."))
        #expect(req.contains("- Flagstone patio with low walls"))
        #expect(req.hasSuffix("In their words:\nTEST: a stone patio at 12 Maple Ct."))
        #expect(fresh.notes.contains("1 photo sent"))

        let existing = ClientRecord(id: "cli_1", name: "Juniper Lane", phone: "585.555.0101", notes: "Met at the fair.", requirements: "Front beds.")
        let merged = WebsiteLeads.client(from: lead, match: existing)
        #expect(merged.id == "cli_1")
        #expect(merged.name == "Juniper Lane")
        #expect(merged.email == "Juniper@Example.com")
        #expect(merged.requirements?.hasPrefix("Front beds.\n\nWebsite request") == true)
        #expect(merged.notes.hasPrefix("Met at the fair.\n\nFrom Armstrong Property Care"))
    }

    @Test func readsConceptDraftsAndReplies() throws {
        let lead = try #require(WebsiteLeads.parse(id: "lead-1", fields: fields {
            $0["draft"] = .object([
                "status": .string("done"), "style": .string("ideas"), "brief": .string("A patio and beds."), "ownPrices": .bool(true),
                "look": .object(["aerialPath": .string("users/u1/leads/lead-1/aerial.jpg")]),
                "options": .array([
                    .object(["tier": .string("good"), "name": .string("Patio Start"), "summary": .string("Basic."), "scope": .array([.string("300 sq ft paver patio")]),
                             "budget": .number(12000), "low": .number(10000), "high": .number(14500)]),
                    .object(["tier": .string("better"), "name": .string("Patio and Beds"), "summary": .string(""), "scope": .array([]),
                             "budget": .number(22000), "low": .number(18500), "high": .number(26500)]),
                ]),
            ])
            $0["replyDraft"] = .object(["text": .string("Hi Juniper")])
        }))
        let draft = try #require(lead.draft)
        #expect(draft.status == "done")
        #expect(draft.options.count == 2)
        #expect(draft.options[0].rangeText == "$10k to $14.5k")
        #expect(draft.options[1].rangeText == "$18.5k to $26.5k")
        #expect(lead.replyDraft == "Hi Juniper")
        #expect(WebsiteLeads.fileURL(uid: "u1", lead: lead, path: draft.aerialPath) != nil)
        #expect(WebsiteLeads.fileURL(uid: "u2", lead: lead, path: draft.aerialPath) == nil)
        let mail = try #require(WebsiteLeads.replyMailto(lead, text: "Hi there"))
        #expect(mail.absoluteString == "mailto:Juniper@Example.com?subject=Your%20estimate%20request%3A%20Landscaping%20%26%20design&body=Hi%20there")
    }
}
