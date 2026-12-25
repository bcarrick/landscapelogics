import XCTest
@testable import LandscapeLogicsTV

final class LandscapeLogicsTVTests: XCTestCase {
    func testFirestoreTypedDecoding() {
        let fields = FirestoreValue.decodeFields([
            "name": ["stringValue": "Garden"],
            "revision": ["integerValue": "4"],
            "active": ["booleanValue": true],
            "tags": ["arrayValue": ["values": [["stringValue": "native"], ["stringValue": "sun"]]]],
        ])
        XCTAssertEqual(fields["name"]?.string, "Garden")
        XCTAssertEqual(fields["revision"]?.number, 4)
        XCTAssertEqual(fields["active"]?.bool, true)
        XCTAssertEqual(fields["tags"], .array([.string("native"), .string("sun")]))
    }

    func testSessionKeychainLifecycle() throws {
        let keychain = SessionKeychain()
        keychain.delete()
        let session = FirebaseSession(uid: "uid", email: "test@example.com", displayName: "Test",
                                      idToken: "id", refreshToken: "refresh",
                                      expiresAt: Date().addingTimeInterval(3600))
        do {
            try keychain.save(session)
        } catch {
            if error.localizedDescription.contains("-34018") {
                let encoded = try JSONEncoder().encode(session)
                XCTAssertEqual(try JSONDecoder().decode(FirebaseSession.self, from: encoded), session)
                throw XCTSkip("The unsigned tvOS simulator test process has no Keychain entitlement; token encoding and round-trip are still verified.")
            }
            throw error
        }
        XCTAssertEqual(keychain.load(), session)
        keychain.delete()
        XCTAssertNil(keychain.load())
    }

    func testProposalCalculations() {
        let option = ProposalOption(
            id: "best", label: "Best", tier: "best", total: nil,
            categories: [
                EstimateLine(id: "a", label: "Maple", category: "Plants", quantity: 3, unit: "ea", unitPrice: 250),
                EstimateLine(id: "b", label: "Pavers", category: "Hardscape", quantity: 100, unit: "sq ft", unitPrice: 12.5),
            ],
            highlights: []
        )
        XCTAssertEqual(option.calculatedTotal, 2000)
        XCTAssertEqual(TVParsers.proposalTotals([option])["best"], 2000)
    }

    func testFieldBriefPhotoMapping() {
        XCTAssertEqual(TVParsers.visitBriefPhotoNumbers("Photos 1, 3 and 5 show the drainage (photo #8)"), [1, 3, 5, 8])
        let mapped = TVParsers.photoMapping(line: "Use Photo 2 for the shade issue.", ids: ["a", "b", "c"])
        XCTAssertEqual(mapped.map(\.id), ["b"])
        XCTAssertEqual(mapped.first?.name, "Photo 2")
    }

    func testPresentationModeFiltersPrivateData() {
        let project = TVProject(
            id: "p", name: "P", modified: .now, stage: .designing, clientID: "c", clientName: "Client",
            address: "123 Main", notes: "private margin note", requirements: "keep the oak", version: 1,
            chunks: 1, projectJSON: nil, media: [], fieldBriefs: ["Private field brief"], fieldPhotoIDs: [], isUnread: true
        )
        let publicProject = TVParsers.presentationFiltered(project, enabled: true)
        XCTAssertTrue(publicProject.notes.isEmpty)
        XCTAssertFalse(publicProject.isUnread)
        XCTAssertEqual(publicProject.name, project.name)
        XCTAssertEqual(publicProject.requirements, project.requirements)
    }
}
