import Foundation
import GroundworkCore
@testable import ShowroomKit
import Testing

@Suite struct FirestoreTests {
    @Test func projectRecordsBecomeCards() async throws {
        let http = FakeHTTP { _ in (200, ["documents": [
            doc("p1", ["modified": 1000.0, "version": 1712000000123, "chunks": 2, "deleted": false,
                       "meta": ["name": "Maple Court", "client": "Ann Lee", "clientId": "c1", "address": "4 Maple Ct", "status": "proposal-sent", "estimateTotal": 42000, "optionTier": "better",
                                "optionLabel": "Garden Room", "pendingRevisions": 2, "objects": 31, "quoteNumber": "Q-7"]]),
            doc("gone", ["modified": 5.0, "version": 0, "chunks": 0, "deleted": true, "meta": ["name": ""]]),
            doc("odd", ["meta": ["name": "No date"]]),
        ]]) }
        let cards = try await CloudProjects.listProjects(uid: "u1", idToken: "t", http: http).compactMap(ProjectCard.init)
        #expect(cards.count == 1)
        let c = try #require(cards.first)
        #expect(c.name == "Maple Court" && c.clientID == "c1" && c.stage == .proposalSent && c.estimate == 42000)
        #expect(c.tier == "better" && c.optionLabel == "Garden Room" && c.openRevisions == 2 && c.objects == 31 && c.version == 1_712_000_000_123)
        #expect(c.subtitle == "Ann Lee · 4 Maple Ct")
        #expect(http.requests.first?.url?.path.hasSuffix("users/u1/projects") == true)
        #expect(http.requests.first?.value(forHTTPHeaderField: "Authorization") == "Bearer t")
    }

    @Test(arguments: [("lead", ProjectStage.lead), ("site-visit", .siteVisit), ("designing", .designing), ("proposal-sent", .proposalSent), ("approved", .approved), ("in-construction", .inConstruction), ("completed", .completed), ("", .lead), ("new-thing", .lead)])
    func webStatusNames(_ web: String, _ stage: ProjectStage) { #expect(ProjectCard.stage(web) == stage) }

    @Test func filterSortAndSearch() {
        func card(_ id: String, _ name: String, _ s: ProjectStage, _ value: Double?, _ modified: Double) -> ProjectCard { var c = ProjectCard(id: id, name: name, modified: modified); c.stage = s; c.estimate = value; c.client = id == "b" ? "José Peña" : "Ann"; return c }
        let all = [card("a", "Birch", .designing, 10, 1), card("b", "Aspen", .approved, 99, 2), card("c", "Cedar", .designing, nil, 3)]
        #expect(ProjectList.apply(all, filter: .designing, sort: .recent).map(\.id) == ["c", "a"])
        #expect(ProjectList.apply(all, filter: .all, sort: .name).map(\.id) == ["b", "a", "c"])
        #expect(ProjectList.apply(all, filter: .all, sort: .value).map(\.id) == ["b", "a", "c"])
        #expect(ProjectList.apply(all, filter: .all, sort: .recent, query: "jose approved").map(\.id) == ["b"])
        #expect(StageFilter.building.includes(.completed) && !StageFilter.building.includes(.approved))
    }

    @Test func leadsVisitsAndNumbers() throws {
        func lead(_ id: String, _ status: String, isLead: Bool, seen: Double?) throws -> WebsiteLead {
            try #require(WebsiteLeads.parse(id: id, fields: ["schemaVersion": .number(1), "status": .string(status), "name": .string("N"), "ai": .object(["isLead": .bool(isLead)]), "seenAt": seen.map { .number($0) } ?? .null]))
        }
        let leads = [try lead("a", "new", isLead: true, seen: nil), try lead("b", "new", isLead: false, seen: nil), try lead("c", "accepted", isLead: true, seen: 5)]
        #expect(leads[0].isUnread && !leads[2].isUnread)
        #expect(WebsiteLeads.parse(id: "x", fields: ["schemaVersion": .number(9), "name": .string("N")]) == nil)
        let now = Date()
        func visit(_ id: String, _ rev: Int, seen: Int, daysAgo: Double) -> FieldVisitRecord { FieldVisitRecord(id: id, title: id, revision: rev, projectId: "", updatedAt: now.addingTimeInterval(-daysAgo * 86_400), bytes: 1, packageId: "p", seenRevision: seen) }
        let visits = [visit("new", 3, seen: 2, daysAgo: 1), visit("old", 1, seen: 1, daysAgo: 40)]
        #expect(FieldVisits.isUnread(visits[0]) && !FieldVisits.isUnread(visits[1]))
        var sent = ProjectCard(id: "p", name: "P", modified: 1); sent.stage = .proposalSent; sent.estimate = 12_500
        let k = StudioKPIs(projects: [sent, ProjectCard(id: "l", name: "L", modified: 1)], leads: leads, visits: visits, approvals: [], now: now)
        #expect(k.activeLeads == 2 && k.pendingProposals == 1 && k.pendingValue == 12_500 && k.recentVisits == 1 && k.approvals == 0)
    }

    @Test func proposalLinkAndAnswers() async throws {
        let id = "AbcdefGhijklMnopqrstUvwx"
        let http = FakeHTTP { r in
            r.url!.path.hasSuffix("/feedback")
                ? (200, ["documents": [doc("1", ["kind": "approve", "optionId": "good", "name": "Ann", "text": "", "createdAt": 1000.0]), doc("2", ["kind": "approve", "optionId": "best", "name": "Ann", "text": "", "createdAt": 3000.0]),
                                       doc("3", ["kind": "comment", "optionId": "best", "name": "Ann", "text": "Lovely", "createdAt": 2000.0]), doc("4", ["kind": "hack"])]])
                : (200, doc(id, ["ownerUid": "u1", "clientId": "c1", "title": "T", "showPrices": false, "options": [["id": "good", "label": "Simple", "total": 10.0], ["id": "best", "label": "Full", "total": 20.0]],
                                 "pdf": ["fileName": "Proposal.pdf", "bytes": 5]]))
        }
        let share = try #require(try await HomeownerShares.get(id, idToken: "t", http: http))
        #expect(share.options.map(\.label) == ["Simple", "Full"] && share.pdf?.fileName == "Proposal.pdf" && !share.showPrices)
        let answers = try await HomeownerShares.feedback(shareID: id, idToken: "t", http: http)
        #expect(answers.map(\.id) == ["2", "3", "1"])
        #expect(HomeownerShares.currentApproval(answers)?.optionId == "best")
        #expect(!ClientView(isPresenting: true).showsTotals(share: share) && ClientView(isPresenting: false).showsTotals(share: share))
    }

    @Test @MainActor func refreshFillsTheHubAndKeepsGoingWhenOneListFails() async throws {
        let http = FakeHTTP { r in
            let path = r.url!.path
            if path.hasSuffix("/projects") { return (200, ["documents": [doc("p1", ["modified": 1.0, "version": 1, "chunks": 1, "deleted": false, "meta": ["name": "One", "status": "approved"]])]]) }
            if path.hasSuffix("/clients") { return (403, ["error": ["message": "Missing or insufficient permissions."]]) }
            return path.hasSuffix(":runQuery") ? (200, [[String: Any]]()) : (200, [:])
        }
        let vault = AccountVault(service: "tests.refresh.\(UUID().uuidString)", suite: "tests.showroom")
        try vault.save(session()); defer { vault.remove("u1") }
        let store = StudioStore(accounts: AccountStore(vault: vault, http: http))
        await store.refresh()
        #expect(store.projects.map(\.name) == ["One"] && store.hasLoaded && !store.problems.isEmpty)
    }
}
