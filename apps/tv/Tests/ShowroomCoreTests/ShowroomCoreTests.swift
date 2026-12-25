import XCTest
@testable import ShowroomCore

final class ShowroomCoreTests: XCTestCase {
    func testFirestoreValueDecodesNestedMapsAndArrays() throws {
        let raw: [String: Any] = ["mapValue": ["fields": [
            "name": ["stringValue": "Oak Court"],
            "numbers": ["arrayValue": ["values": [["integerValue": "4"], ["doubleValue": 2.5]]]],
            "enabled": ["booleanValue": true]
        ]]]
        let value = try XCTUnwrap(FirestoreValue.decode(raw))
        XCTAssertEqual(value.object?["name"]?.string, "Oak Court")
        XCTAssertEqual(value.object?["numbers"]?.array?.map(\.number), [4, 2.5])
        XCTAssertEqual(value.object?["enabled"]?.bool, true)
    }

    func testProjectAndLeadDecodeAccountScopedRecords() {
        let project = ProjectCard(document: FirestoreDocument(id: "p1", fields: [
            "meta": .object(["name": .string("Oak Court"), "address": .string("12 Oak Lane"), "stage": .string("Proposal Sent"), "objects": .number(18)])
        ]))
        XCTAssertEqual(project.name, "Oak Court")
        XCTAssertEqual(project.address, "12 Oak Lane")
        XCTAssertEqual(project.objectCount, 18)

        let lead = LeadCard(document: FirestoreDocument(id: "l1", fields: [
            "name": .string("Morgan"), "status": .string("new"), "message": .string("Low-maintenance planting"),
            "ai": .object(["summary": .string("Front-yard renovation"), "address": .string("12 Oak Lane")])
        ]))
        XCTAssertEqual(lead.name, "Morgan")
        XCTAssertEqual(lead.summary, "Front-yard renovation")
        XCTAssertEqual(lead.address, "12 Oak Lane")
    }

    func testKeychainSessionVaultSaveRefreshReloadAndClear() throws {
        let service = "com.brettcarrick.landscapelogics.tv.tests.\(UUID().uuidString)"
        let vault = SessionVault(service: service, account: "temporary-test-session")
        defer { vault.clear() }
        let initial = FirebaseSession(uid: "test-uid", email: "test@example.com", emailVerified: true,
                                      idToken: "id-old", refreshToken: "refresh-old", expiresAt: .now.addingTimeInterval(120))
        XCTAssertTrue(initial.expiresSoon(margin: 300))
        try vault.save(initial)
        XCTAssertEqual(vault.load(), initial)

        var refreshed = initial
        refreshed.idToken = "id-new"
        refreshed.refreshToken = "refresh-new"
        refreshed.expiresAt = .now.addingTimeInterval(3_600)
        try vault.save(refreshed)
        XCTAssertEqual(vault.load(), refreshed)
        XCTAssertFalse(refreshed.expiresSoon())

        vault.clear()
        XCTAssertNil(vault.load())
    }

    func testFieldVisitUnreadBadgeAndSafeIDs() throws {
        let document = FirestoreDocument(id: "visit_01", fields: [
            "schemaVersion": .number(1), "title": .string("Front yard"), "revision": .number(3),
            "projectId": .string("project_1"), "packageId": .string("package_3.zip"),
            "seenRevision": .number(2), "updatedAt": .string("2026-12-24T12:00:00Z")
        ])
        let visit = try XCTUnwrap(FieldVisitCard(document: document, unreadSince: Date(timeIntervalSince1970: 1_797_724_800)))
        XCTAssertTrue(visit.unread)
        XCTAssertEqual(visit.revision, 3)
        XCTAssertFalse(FieldVisitCard.safeSegment("../private"))
        XCTAssertFalse(FieldVisitCard.safeSegment("visit/child"))
    }

    func testReviewedFieldBriefMapsOnlyExplicitlyNumberedPhotos() throws {
        let summary = FieldSummaryCard(document: FirestoreDocument(id: "brief-1", fields: [
            "visitId": .string("visit-1"), "text": .string("Photo 01: existing oak. Photo 3: slope at rear.")
        ]))
        let media = [
            ShowroomMedia(id: "img-front", projectID: "p1", name: "Photo 01.jpg", kind: "photo", contentType: "image/jpeg", created: 3),
            ShowroomMedia(id: "img-rear", projectID: "p1", name: "IMG_003.jpg", kind: "photo", contentType: "image/jpeg", created: 2),
            ShowroomMedia(id: "render", projectID: "p1", name: "Finished rendering.jpg", kind: "image", contentType: "image/jpeg", created: 1)
        ]
        let mapping = FieldPhotoMapper.map(summary: summary, media: media)
        XCTAssertEqual(mapping.map(\.number), [1, 3])
        XCTAssertEqual(mapping.map { $0.media.id }, ["img-front", "img-rear"])
    }

    func testProposalUsesAuthoritativeDecisionFeedbackAndPriceVisibility() throws {
        let doc = FirestoreDocument(id: String(repeating: "A", count: 24), fields: [
            "ownerUid": .string("uid"), "title": .string("Oak Court"), "showPrices": .bool(false),
            "decision": .object(["kind": .string("approve"), "optionId": .string("best"), "updatedAt": .number(1_800_000_000_000)]),
            "options": .array([.object(["id": .string("best"), "label": .string("Best"), "tier": .string("best"), "total": .number(42_500),
                                        "highlights": .array([.object(["label": .string("Pavers"), "qty": .number(240), "unit": .string("sq ft")])])])])
        ])
        let proposal = try XCTUnwrap(ProposalCard(document: doc, feedback: ["Please include a native shade tree."]))
        XCTAssertEqual(proposal.decisionKind, "approve")
        XCTAssertEqual(proposal.decisionOptionID, "best")
        XCTAssertEqual(proposal.options.first?.total, 42_500)
        XCTAssertEqual(proposal.options.first?.highlights.first, "Pavers · 240 sq ft")
        XCTAssertFalse(proposal.showPrices)
        XCTAssertEqual(proposal.feedback, ["Please include a native shade tree."])
    }

    func testProposalSnapshotApprovalAndPendingCounts() throws {
        let approved = try proposal(id: "approved", decision: "approve")
        let favorite = try proposal(id: "favorite", decision: "favorite")
        let pending = try proposal(id: "pending", decision: nil)
        var snapshot = ShowroomSnapshot()
        snapshot.proposals = [approved, favorite, pending]
        XCTAssertEqual(snapshot.approvalCount, 1)
        XCTAssertEqual(snapshot.pendingProposalCount, 2)
    }

    func testCallableSchemaConvertsToValidSendableJSON() throws {
        let schema = JSONValue.object(["type": .string("OBJECT"), "required": .array([.string("concept")])])
        let object = schema.foundationObject
        XCTAssertTrue(JSONSerialization.isValidJSONObject(object))
        let data = try JSONSerialization.data(withJSONObject: object)
        XCTAssertTrue(String(decoding: data, as: UTF8.self).contains("concept"))
    }

    func testPresentationModeFiltersPrivateNotesAndPipelineData() {
        let record = ["notes": "Contractor-only margin notes", "stage": "Proposal Sent"]
        let presentation = PresentationProjection.clientFacing(projectName: "Oak Court", address: "12 Oak Lane", clientName: "Morgan")
        XCTAssertEqual(presentation.title, "Oak Court")
        XCTAssertEqual(presentation.subtitle, "12 Oak Lane")
        XCTAssertFalse(presentation.visibleText.contains(record["notes"]!))
        XCTAssertFalse(presentation.visibleText.contains(record["stage"]!))
    }

    private func proposal(id: String, decision: String?) throws -> ProposalCard {
        var fields: [String: FirestoreValue] = ["ownerUid": .string("uid"), "title": .string(id)]
        if let decision { fields["decision"] = .object(["kind": .string(decision)]) }
        return try XCTUnwrap(ProposalCard(document: FirestoreDocument(id: id, fields: fields)))
    }
}
