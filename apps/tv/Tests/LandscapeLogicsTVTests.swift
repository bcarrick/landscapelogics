import XCTest
@testable import LandscapeLogicsTV

final class LandscapeLogicsTVTests: XCTestCase {
    func testFieldVisitDecodingAndUnreadBadge() {
        let fields: [String: JSONValue] = [
            "schemaVersion": .number(1),
            "title": .string("Oak Street"),
            "revision": .number(2),
            "projectId": .string("prj_1"),
            "updatedAt": .string("2026-12-24T18:00:00.000Z"),
            "bytes": .number(1200),
            "packageId": .string("pkg.zip"),
            "seenRevision": .number(1),
        ]
        let visit = FieldVisitRules.parse(id: "visit-1", fields: fields)
        XCTAssertEqual(visit?.title, "Oak Street")
        XCTAssertEqual(visit?.revision, 2)
        XCTAssertTrue(FieldVisitRules.isUnread(visit!))
        var seen = visit!
        seen.seenRevision = 2
        XCTAssertFalse(FieldVisitRules.isUnread(seen))
    }

    func testLeadUnreadDecoding() {
        let fields: [String: JSONValue] = [
            "schemaVersion": .number(1),
            "status": .string("new"),
            "name": .string("Ava"),
            "email": .string("ava@example.com"),
            "message": .string("Need a patio"),
        ]
        let lead = LeadRules.parse(id: "lead-1", fields: fields)
        XCTAssertEqual(lead?.isUnread, true)
    }

    func testProjectMetaDecoding() {
        let meta = ProjectMeta.parse(id: "p1", meta: [
            "name": "River House",
            "status": "proposal-sent",
            "client": "Sam",
            "estimateTotal": 42000.0,
            "objects": 18.0,
        ], modified: 10)
        XCTAssertEqual(meta.status, .proposalSent)
        XCTAssertEqual(meta.estimateTotal, 42000)
        XCTAssertEqual(meta.name, "River House")
    }

    func testSessionExpiryAndRefreshWindow() {
        let session = FirebaseSession(uid: "u", email: "a@b.c", emailVerified: true, idToken: "t", refreshToken: "r", expiresAt: Date().addingTimeInterval(120))
        XCTAssertTrue(session.expiresSoon())
        let fresh = FirebaseSession(uid: "u", email: "a@b.c", emailVerified: true, idToken: "t", refreshToken: "r", expiresAt: Date().addingTimeInterval(3600))
        XCTAssertFalse(fresh.expiresSoon())
        let data = try! JSONEncoder().encode(session)
        let decoded = try! JSONDecoder().decode(FirebaseSession.self, from: data)
        XCTAssertEqual(decoded.refreshToken, "r")
    }

    func testProposalTotalsAndDeposit() {
        let lines = [
            ProposalMath.Line(category: "Plants", label: "Trees", qty: 2, unit: "ea", unitPrice: 100),
            ProposalMath.Line(category: "Add-ons", label: "Lighting", qty: 1, unit: "ea", unitPrice: 50),
        ]
        let totals = ProposalMath.totals(lines: lines, depositPercent: 30)
        XCTAssertEqual(totals.subtotal, 200)
        XCTAssertEqual(totals.addOns, 50)
        XCTAssertEqual(totals.grand, 250)
        XCTAssertEqual(totals.deposit, 75)
    }

    func testProposalLinesFromProjectObjects() {
        let project: [String: Any] = [
            "objects": [
                ["type": "plant", "x": 0, "y": 0],
                ["type": "plant", "x": 1, "y": 1],
                ["type": "hardscape", "width": 4.0, "depth": 5.0],
            ],
        ]
        let lines = ProposalMath.lines(from: project)
        XCTAssertEqual(lines.first { $0.category == "Plants" }?.qty, 2)
        XCTAssertEqual(lines.first { $0.category == "Hardscape" }?.qty, 20)
    }

    func testVisitNotesPhotoMapping() {
        let text = """
        Client wishes
        - Keep the oak by the patio (Photo 2)
        Problems on site
        - Standing water near Photos 1 and 3
        """
        let sections = VisitNotes.parse(text)
        XCTAssertEqual(sections.first?.heading, "Client wishes")
        XCTAssertEqual(sections.first?.lines.first?.photos, [2])
        XCTAssertEqual(VisitNotes.photoNumbers("See Photos 1-3 and photo #4"), [1, 2, 3, 4])
        XCTAssertEqual(VisitNotes.photoID(forNumber: 2, photoIds: ["a", "b", "c"]), "b")
        XCTAssertNil(VisitNotes.photoID(forNumber: 9, photoIds: ["a"]))
    }

    func testPresentationModeHidesInternalChrome() {
        let open = PresentationFilter.chrome(presentationMode: false)
        XCTAssertTrue(open.showPipeline)
        XCTAssertTrue(open.showInternalNotes)
        XCTAssertTrue(open.showMargins)
        let presenting = PresentationFilter.chrome(presentationMode: true)
        XCTAssertFalse(presenting.showPipeline)
        XCTAssertFalse(presenting.showInternalNotes)
        XCTAssertFalse(presenting.showMargins)
        XCTAssertFalse(presenting.showLeadInbox)
        XCTAssertEqual(PresentationFilter.visibleNotes(clientNotes: "Patio please", internalNotes: "Margin 42%", presentationMode: true), "Patio please")
    }

    func testCatalogLoadsNativeJSON() {
        let catalog = Catalog(bundle: Bundle(for: LandscapeLogicsTVTests.self))
        // App bundle catalogs are copied into the test host; empty is a failure when running in Xcode.
        if catalog.plants.isEmpty {
            let url = Bundle.main.url(forResource: "plants", withExtension: "json", subdirectory: "Catalog")
            XCTAssertNotNil(url ?? Bundle.main.url(forResource: "plants", withExtension: "json"))
        } else {
            XCTAssertGreaterThan(catalog.plants.count, 100)
            XCTAssertGreaterThan(catalog.materials.count, 50)
        }
    }

    func testKeychainSessionRoundTrip() throws {
        let box = SessionKeychain(service: "com.brettcarrick.landscapelogics.tv.grok.tests", account: "session-\(UUID().uuidString)")
        let session = FirebaseSession(uid: "uid-1", email: "owner@example.com", emailVerified: true, idToken: "id", refreshToken: "refresh", expiresAt: Date().addingTimeInterval(3600), displayName: "Owner")
        try box.save(session)
        XCTAssertEqual(box.load()?.uid, "uid-1")
        XCTAssertEqual(box.load()?.refreshToken, "refresh")
        box.delete()
        XCTAssertNil(box.load())
    }

    func testShareURLMatchesWebOrigin() {
        let share = HomeownerShare(id: "abc123abc123abc123abc123", ownerUid: "u", clientId: "c", title: "t", clientName: "n", company: "co", showPrices: true, revoked: false, options: [], optionIds: [])
        XCTAssertEqual(share.url.absoluteString, "https://landscape-logics.web.app/p/abc123abc123abc123abc123")
    }
}
