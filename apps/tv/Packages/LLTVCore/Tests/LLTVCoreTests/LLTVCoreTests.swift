import Foundation
import Testing
@testable import LLTVCore

// MARK: - Test Doubles

final class MockKeychainBackend: KeychainBackend, @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String: Data] = [:]

    func read(service: String, account: String) -> Data? {
        lock.lock(); defer { lock.unlock() }
        return storage["\(service)|\(account)"]
    }

    func write(_ data: Data, service: String, account: String) throws {
        lock.lock(); defer { lock.unlock() }
        storage["\(service)|\(account)"] = data
    }

    func delete(service: String, account: String) {
        lock.lock(); defer { lock.unlock() }
        storage.removeValue(forKey: "\(service)|\(account)")
    }
}

final class MockCloudHTTP: CloudHTTP, @unchecked Sendable {
    private let handler: @Sendable (URLRequest) throws -> (Data, Int)

    init(_ handler: @escaping @Sendable (URLRequest) throws -> (Data, Int)) {
        self.handler = handler
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, code) = try handler(request)
        let response = HTTPURLResponse(
            url: request.url ?? URL(string: "https://example.com")!,
            statusCode: code,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/json"]
        )!
        return (data, response)
    }
}

// MARK: - 1. Firestore Decoding & Native Catalog Tests

@Suite("Firestore Decoding & Native Catalogs")
struct FirestoreDecodingTests {
    @Test func decodesTypedFirestoreProjectRecord() {
        let rawFields: JSONValue = .object([
            "modified": .object(["integerValue": .string("1796600000000")]),
            "version": .object(["integerValue": .string("1796600000001")]),
            "chunks": .object(["integerValue": .string("2")]),
            "deleted": .object(["booleanValue": .bool(false)]),
            "meta": .object([
                "mapValue": .object([
                    "fields": .object([
                        "id": .object(["stringValue": .string("prj_cloud_fixture")]),
                        "name": .object(["stringValue": .string("Sample Backyard")]),
                        "modified": .object(["integerValue": .string("1796600000000")]),
                        "objects": .object(["integerValue": .string("89")]),
                        "client": .object(["stringValue": .string("Sample Client")]),
                        "clientId": .object(["stringValue": .string("client-7")]),
                        "address": .object(["stringValue": .string("123 Garden Lane")]),
                        "status": .object(["stringValue": .string("proposal-sent")]),
                        "estimateTotal": .object(["doubleValue": .number(98911)]),
                        "optionTier": .object(["stringValue": .string("better")]),
                        "quoteNumber": .object(["stringValue": .string("GW-2026-7777")]),
                        "pendingRevisions": .object(["integerValue": .string("1")]),
                    ])
                ])
            ]),
        ])

        let decoded = FirestoreREST.decodeFields(rawFields)
        let record = CloudProjectRecord.parse(id: "prj_cloud_fixture", fields: decoded)

        #expect(record != nil)
        #expect(record?.id == "prj_cloud_fixture")
        #expect(record?.meta.name == "Sample Backyard")
        #expect(record?.meta.stage == .proposalSent)
        #expect(record?.meta.estimateTotal == 98911)
        #expect(record?.meta.tierLabel == "Better")
        #expect(record?.chunks == 2)
        #expect(record?.deleted == false)
    }

    @Test func decodesWebsiteLeadAndUnreadBadge() {
        let fields = FirestoreREST.decodeFields(.object([
            "schemaVersion": .object(["integerValue": .string("1")]),
            "status": .object(["stringValue": .string("new")]),
            "name": .object(["stringValue": .string("Jordan Rivera")]),
            "email": .object(["stringValue": .string("jordan@example.com")]),
            "address": .object(["stringValue": .string("")]),
            "message": .object(["stringValue": .string("Looking for patio and pool at 410 Oak Ridge Dr")]),
            "photosAttached": .object(["integerValue": .string("3")]),
            "receivedAt": .object(["timestampValue": .string("2026-12-22T18:30:00.000Z")]),
            "ai": .object([
                "mapValue": .object([
                    "fields": .object([
                        "status": .object(["stringValue": .string("done")]),
                        "summary": .object(["stringValue": .string("Backyard patio and plunge pool upgrade")]),
                        "addressFromMessage": .object(["stringValue": .string("410 Oak Ridge Dr")]),
                        "budget": .object(["stringValue": .string("$45k–$65k")]),
                    ])
                ])
            ]),
            "draft": .object([
                "mapValue": .object([
                    "fields": .object([
                        "status": .object(["stringValue": .string("done")]),
                        "options": .object([
                            "arrayValue": .object([
                                "values": .array([
                                    .object([
                                        "mapValue": .object([
                                            "fields": .object([
                                                "tier": .object(["stringValue": .string("good")]),
                                                "name": .object(["stringValue": .string("Classic Bluestone Patio")]),
                                                "low": .object(["integerValue": .string("18000")]),
                                                "high": .object(["integerValue": .string("24500")]),
                                            ])
                                        ])
                                    ])
                                ])
                            ])
                        ]),
                    ])
                ])
            ]),
        ]))

        var lead = WebsiteLead.parse(id: "lead_001", fields: fields)
        #expect(lead != nil)
        #expect(lead?.isUnread == true)
        #expect(lead?.bestAddress == "410 Oak Ridge Dr")
        #expect(lead?.draft?.options.first?.rangeText == "$18k to $24.5k")

        lead?.seenAt = Date()
        #expect(lead?.isUnread == false)
    }

    @Test func decodesFieldVisitUnreadLogicAndDeterministicProjectID() {
        let recentVisit = FieldVisitRecord(
            id: "visit-oak-1",
            title: "Oak Street Backyard",
            revision: 3,
            projectId: "prj_123",
            updatedAt: Date(timeIntervalSince1970: 1_798_000_000),
            bytes: 4_500_000,
            packageId: "pkg_3.zip",
            seenRevision: 2
        )
        #expect(recentVisit.isUnread == true)

        var seenVisit = recentVisit
        seenVisit.seenRevision = 3
        #expect(seenVisit.isUnread == false)

        let preReleaseVisit = FieldVisitRecord(
            id: "visit-old",
            title: "Older Visit",
            revision: 1,
            updatedAt: Date(timeIntervalSince1970: 1_700_000_000),
            seenRevision: 0
        )
        #expect(preReleaseVisit.isUnread == false)

        let derivedID = FieldVisitRecord.fieldProjectID(visitID: "visit-oak-1")
        #expect(derivedID.hasPrefix("prj_fv_visit-oak-1_"))
        #expect(derivedID.hasSuffix("_r1"))
        let unreadSet = FieldVisitRecord.unreadProjectIDs([recentVisit], projectIDs: [derivedID, "prj_other"])
        #expect(unreadSet == [derivedID])
    }

    @Test func decodesHomeownerShareAndApprovalFeedback() {
        let shareFields = FirestoreREST.decodeFields(.object([
            "ownerUid": .object(["stringValue": .string("uid_owner")]),
            "clientId": .object(["stringValue": .string("cli_99")]),
            "title": .object(["stringValue": .string("Rivera Residence Proposal")]),
            "clientName": .object(["stringValue": .string("Jordan Rivera")]),
            "showPrices": .object(["booleanValue": .bool(true)]),
            "revoked": .object(["booleanValue": .bool(false)]),
            "optionIds": .object(["arrayValue": .object(["values": .array([.object(["stringValue": .string("opt_a")]), .object(["stringValue": .string("opt_b")])])])]),
            "options": .object([
                "arrayValue": .object([
                    "values": .array([
                        .object([
                            "mapValue": .object([
                                "fields": .object([
                                    "id": .object(["stringValue": .string("opt_a")]),
                                    "label": .object(["stringValue": .string("Option A — Essential Patio")]),
                                    "tier": .object(["stringValue": .string("good")]),
                                    "total": .object(["doubleValue": .number(32000)]),
                                ])
                            ])
                        ]),
                        .object([
                            "mapValue": .object([
                                "fields": .object([
                                    "id": .object(["stringValue": .string("opt_b")]),
                                    "label": .object(["stringValue": .string("Option B — Resort Outdoor Living")]),
                                    "tier": .object(["stringValue": .string("best")]),
                                    "total": .object(["doubleValue": .number(68500)]),
                                ])
                            ])
                        ]),
                    ])
                ])
            ]),
        ]))

        let share = HomeownerShare.parse(id: "AbCdEfGhIjKlMnOpQrStUvWx", fields: shareFields)
        #expect(share != nil)
        #expect(share?.url.absoluteString == "https://landscape-logics.web.app/p/AbCdEfGhIjKlMnOpQrStUvWx")
        #expect(share?.options.count == 2)

        let fb: [ShareFeedback] = [
            ShareFeedback(id: "1", kind: .comment, optionId: "opt_b", name: "Jordan", text: "Love the pergola!", createdAt: 1000),
            ShareFeedback(id: "2", kind: .approve, optionId: "opt_a", name: "Jordan Rivera", text: "", createdAt: 2000),
            ShareFeedback(id: "3", kind: .approve, optionId: "opt_b", name: "Jordan Rivera", text: "", createdAt: 3000),
        ]
        #expect(ShareFeedback.currentApproval(fb)?.optionId == "opt_b")
    }

    @Test func loadsRealRepoNativeCatalogJSONs() {
        let packageFile = URL(fileURLWithPath: #filePath)
        let repoRoot = packageFile
            .deletingLastPathComponent() // LLTVCoreTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // LLTVCore
            .deletingLastPathComponent() // Packages
            .deletingLastPathComponent() // tv
            .deletingLastPathComponent() // apps
            .deletingLastPathComponent() // repo root
        let catalogDir = repoRoot.appendingPathComponent("apps/mac/Sources/GroundworkCore/Resources")
        let catalog = NativeCatalog.load(directory: catalogDir)

        #expect(catalog.plants.count >= 350)
        #expect(catalog.materials.count >= 200)
        #expect(catalog.items.count >= 200)
        #expect(catalog.plant("red-maple")?.common == "Red Maple")
        #expect(catalog.material("paver-herringbone-tan") != nil)
    }

    @Test func decodesRealRepoSampleBackyardProjectFixture() throws {
        let packageFile = URL(fileURLWithPath: #filePath)
        let repoRoot = packageFile
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        let fixture = repoRoot.appendingPathComponent("apps/mac/Tests/GroundworkCoreTests/Fixtures/Sample-Backyard.groundwork.json")
        let data = try Data(contentsOf: fixture)
        let doc = try ProjectDocument.decode(from: data)

        #expect(!doc.id.isEmpty)
        #expect(!doc.objects.isEmpty)
        let takeoff = SmartDataCalculator.zoneTakeoff(doc)
        #expect(takeoff.lotAreaSqFt > 0)
    }
}

// MARK: - 2. Auth & Keychain Token Lifecycle Tests

@Suite("Auth & Keychain Token Lifecycle")
struct AuthAndKeychainTests {
    @Test func multiAccountKeychainLifecycleAndSwitching() throws {
        let backend = MockKeychainBackend()
        let store = SessionKeychainStore(service: "test.service", account: "test.vault", backend: backend)

        let now = Date()
        let s1 = FirebaseSession(uid: "uid_1", email: "designer1@example.com", emailVerified: true, idToken: "tok1", refreshToken: "ref1", expiresAt: now.addingTimeInterval(3600))
        let s2 = FirebaseSession(uid: "uid_2", email: "designer2@example.com", emailVerified: true, idToken: "tok2", refreshToken: "ref2", expiresAt: now.addingTimeInterval(3600))

        try store.save(s1, makeActive: true)
        #expect(store.activeSession()?.uid == "uid_1")
        #expect(store.allSessions().count == 1)

        try store.save(s2, makeActive: true)
        #expect(store.activeSession()?.uid == "uid_2")
        #expect(store.allSessions().count == 2)

        let switched = try store.switchActive(uid: "uid_1")
        #expect(switched?.uid == "uid_1")
        #expect(store.activeSession()?.uid == "uid_1")

        try store.remove(uid: "uid_1")
        #expect(store.activeSession()?.uid == "uid_2")
        #expect(store.allSessions().count == 1)

        store.deleteAll()
        #expect(store.activeSession() == nil)
        #expect(store.allSessions().isEmpty)
    }

    @Test func sessionExpiryMarginDetection() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let fresh = FirebaseSession(uid: "u", email: "a@b.com", emailVerified: true, idToken: "t", refreshToken: "r", expiresAt: now.addingTimeInterval(600))
        let expiringSoon = FirebaseSession(uid: "u", email: "a@b.com", emailVerified: true, idToken: "t", refreshToken: "r", expiresAt: now.addingTimeInterval(120))

        #expect(fresh.expiresSoon(margin: 300, now: now) == false)
        #expect(expiringSoon.expiresSoon(margin: 300, now: now) == true)
    }

    @Test func googleDeviceFlowAndFirebaseTokenExchange() async throws {
        let http = MockCloudHTTP { req in
            let url = req.url?.absoluteString ?? ""
            if url.contains("/device/code") {
                return (Data(#"{"device_code":"dev_123","user_code":"ABCD-EFGH","verification_url":"https://www.google.com/device","expires_in":1800,"interval":5}"#.utf8), 200)
            }
            if url.contains("oauth2.googleapis.com/token") {
                return (Data(#"{"id_token":"google_jwt_token","access_token":"ya29_abc"}"#.utf8), 200)
            }
            if url.contains("accounts:signInWithIdp") {
                return (Data(#"{"localId":"fb_uid_42","email":"armstrongpropertycareco@gmail.com","emailVerified":true,"idToken":"fb_id_1","refreshToken":"fb_ref_1","expiresIn":"3600"}"#.utf8), 200)
            }
            if url.contains("securetoken.googleapis.com") {
                return (Data(#"{"id_token":"fb_id_2","refresh_token":"fb_ref_2","user_id":"fb_uid_42","expires_in":"3600"}"#.utf8), 200)
            }
            return (Data("{}".utf8), 404)
        }

        let dc = try await GoogleDeviceAuthService.requestDeviceCode(clientID: "client-id", http: http)
        #expect(dc.userCode == "ABCD-EFGH")
        #expect(dc.qrURLString.contains("user_code=ABCD-EFGH"))

        let poll = try await GoogleDeviceAuthService.pollOnce(deviceCode: dc.deviceCode, clientID: "client-id", clientSecret: "sec", http: http)
        guard case .authorized(let gTokens) = poll else {
            Issue.record("Expected authorized outcome")
            return
        }
        #expect(gTokens.idToken == "google_jwt_token")

        let session = try await FirebaseAuthREST.signIn(googleIDToken: gTokens.idToken, http: http)
        #expect(session.uid == "fb_uid_42")
        #expect(session.idToken == "fb_id_1")

        let role = try await AccountAccessService.role(for: session, http: http)
        #expect(role == .admin)

        let refreshed = try await FirebaseAuthREST.refresh(session, http: http)
        #expect(refreshed.idToken == "fb_id_2")
        #expect(refreshed.refreshToken == "fb_ref_2")
    }

    @Test func deviceFlowHandlesPendingSlowDownAndDenied() async throws {
        let pendingHTTP = MockCloudHTTP { _ in (Data(#"{"error":"authorization_pending"}"#.utf8), 428) }
        #expect(try await GoogleDeviceAuthService.pollOnce(deviceCode: "d", clientID: "c", clientSecret: "", http: pendingHTTP) == .pending)

        let slowHTTP = MockCloudHTTP { _ in (Data(#"{"error":"slow_down"}"#.utf8), 400) }
        #expect(try await GoogleDeviceAuthService.pollOnce(deviceCode: "d", clientID: "c", clientSecret: "", http: slowHTTP) == .slowDown)

        let deniedHTTP = MockCloudHTTP { _ in (Data(#"{"error":"access_denied"}"#.utf8), 403) }
        #expect(try await GoogleDeviceAuthService.pollOnce(deviceCode: "d", clientID: "c", clientSecret: "", http: deniedHTTP) == .denied)
    }
}

// MARK: - 3. Proposal & Option Calculations Tests

@Suite("Proposal & SmartData Calculations")
struct ProposalCalculationTests {
    @Test func computesAccurateQuantitiesAndEstimateTotals() {
        let ft = SmartDataCalculator.metersPerFoot
        // 20 ft × 15 ft paver patio = 300 sq ft @ $22/sq ft = $6,600
        let patioRaw: JSONValue = .object([
            "id": .string("hs1"),
            "type": .string("hardscape"),
            "kind": .string("patio"),
            "points": .array([
                .object(["x": .number(0), "y": .number(0)]),
                .object(["x": .number(20 * ft), "y": .number(0)]),
                .object(["x": .number(20 * ft), "y": .number(15 * ft)]),
                .object(["x": .number(0), "y": .number(15 * ft)]),
            ]),
            "surface": .object(["id": .string("paver-herringbone-tan")]),
        ])
        // 2 box trees @ $650 = $1,300
        let tree1: JSONValue = .object(["id": .string("pl1"), "type": .string("plant"), "species": .string("red-maple"), "container": .string("24box"), "x": .number(2), "y": .number(2)])
        let tree2: JSONValue = .object(["id": .string("pl2"), "type": .string("plant"), "species": .string("red-maple"), "container": .string("24box"), "x": .number(5), "y": .number(2)])
        // Existing tree must be excluded from estimate
        let existingTree: JSONValue = .object(["id": .string("pl3"), "type": .string("plant"), "species": .string("red-maple"), "container": .string("24box"), "estimatedExisting": .bool(true), "x": .number(-4), "y": .number(2)])

        let doc = ProjectDocument(
            id: "prj_calc",
            name: "Calc Test",
            objects: [PlanObject(from: patioRaw), PlanObject(from: tree1), PlanObject(from: tree2), PlanObject(from: existingTree)],
            customEstimateItems: [CustomEstimateItem(label: "Permit & Mobilization", quantity: 1, unit: "ea", price: 1200)]
        )

        let lines = SmartDataCalculator.estimate(doc)
        let paverLine = lines.first { $0.key == "hardscape:pavers" }
        let treeLine = lines.first { $0.key == "plant:tree" }
        let customLine = lines.first { $0.category == "custom" }

        #expect(paverLine != nil)
        #expect(abs((paverLine?.qty ?? 0) - 300.0) < 0.2)
        #expect(abs((paverLine?.total ?? 0) - 6600.0) < 5.0)
        #expect(treeLine?.qty == 2)
        #expect(treeLine?.total == 1300)
        #expect(customLine?.total == 1200)

        let grandTotal = lines.reduce(0.0) { $0 + $1.total }
        #expect(abs(grandTotal - 9100.0) < 5.0)

        // Monthly financing check ($50,000 at 8.99% for 120 mo ≈ $633/mo)
        let monthly = SmartDataCalculator.monthlyFinancingPayment(principal: 50_000, aprPercent: 8.99, months: 120)
        #expect(monthly > 630 && monthly < 636)
        #expect(SmartDataCalculator.monthlyFinancingPayment(principal: 12_000, aprPercent: 0, months: 12) == 1000)
    }

    @Test func stacksGoodBetterBestOptionsInCanonicalOrder() {
        let members = [
            ProjectStacks.Member(id: "before", name: "Existing Yard"),
            ProjectStacks.Member(id: "opt_best", name: "Resort Masterplan", stackOf: "before", tier: "best"),
            ProjectStacks.Member(id: "opt_good", name: "Essential Refresh", stackOf: "before", tier: "good"),
            ProjectStacks.Member(id: "opt_better", name: "Entertainer Patio", stackOf: "before", tier: "better"),
        ]
        let grouped = ProjectStacks.group(members)
        #expect(grouped == [.stack(root: "before", options: ["opt_good", "opt_better", "opt_best"])])
    }
}

// MARK: - 4. Field Brief + Numbered Site Photo Mapping Tests

@Suite("Field Brief & Numbered Photo Mapping")
struct FieldBriefMappingTests {
    @Test func parsesWalkAndTalkHeadingsAndPhotoReferences() {
        let brief = """
        Client wishes:
        - Expand stone patio off back slider for dining table (Photo 1)
        - Add privacy screening along north fence (Photos 2 and 4)

        Problems on site:
        - Standing water near downspout corner after heavy rain (Photos 3-5)
        - Photo 2 - 12 ft grade drop needs retaining edge

        Keep as is:
        - Mature Red Maple in center lawn (Photo #6)

        Measurements:
        - Patio depth 18 ft by 24 ft wide

        Open questions:
        - Confirm gas line routing for built-in grill
        """

        let sections = VisitNotes.parse(brief)
        #expect(sections.map(\.heading) == VisitNotes.headings)
        #expect(sections[0].lines[0].photos == [1])
        #expect(sections[0].lines[1].photos == [2, 4])
        #expect(sections[1].lines[0].photos == [3, 4, 5])
        // Dash with spaces must NOT create a range ("Photo 2 - 12 ft" → [2] only)
        #expect(sections[1].lines[1].photos == [2])
        #expect(sections[2].lines[0].photos == [6])

        let origin = FieldVisitOrigin(
            visitId: "v_99",
            revision: 2,
            packageId: "pkg.zip",
            photoIds: ["ph_a", "ph_b", "ph_c", "ph_d", "ph_e", "ph_f"],
            linkedProjectId: "prj_parent"
        )
        #expect(VisitNotes.photoID(forNumber: 1, origin: origin) == "ph_a")
        #expect(VisitNotes.photoID(forNumber: 4, origin: origin) == "ph_d")
        #expect(VisitNotes.photoID(forNumber: 6, origin: origin) == "ph_f")
        #expect(VisitNotes.photoID(forNumber: 7, origin: origin) == nil)
        #expect(VisitNotes.photoID(forNumber: 0, origin: origin) == nil)

        // Sources & merge across imported design + linked parent project
        let sources = VisitNotes.sources(projectID: "prj_visit", fieldVisit: origin)
        #expect(sources.count == 2)
        let merged = VisitNotes.merge([
            (sources[0], [FieldSummary(id: "s1", text: "Own summary", visitId: "v_99", reviewedAt: Date(timeIntervalSince1970: 200))]),
            (sources[1], [
                FieldSummary(id: "s2", text: "Matching visit", visitId: "v_99", reviewedAt: Date(timeIntervalSince1970: 300)),
                FieldSummary(id: "s3", text: "Different visit", visitId: "v_other", reviewedAt: Date(timeIntervalSince1970: 400)),
            ]),
        ])
        #expect(merged.map(\.id) == ["s2", "s1"])
    }
}

// MARK: - 5. Client Presentation Mode Filtering Tests

@Suite("Client Presentation Mode Filtering")
struct PresentationModeFilterTests {
    @Test func hidesInternalChromeMarginsAndPrivateNotesInPresentationMode() {
        let meta = ProjectMeta(
            id: "prj_1",
            name: "Oakridge Courtyard",
            modified: 1_798_000_000_000,
            objects: 64,
            client: "Alex Morgan",
            clientPhone: "555-0199",
            clientEmail: "alex@example.com",
            address: "88 Oakridge Way",
            status: "proposal-sent",
            estimateTotal: 48_500,
            followUpDate: "2026-12-30",
            followUpNote: "Call to close before holiday",
            optionTier: "best",
            pendingRevisions: 2
        )
        let line = EstimateLine(key: "hardscape:pavers", label: "Paver patio", qty: 400, unit: "sqft", unitPrice: 22, total: 8800, category: "hardscape")

        // Designer Studio Mode (OFF)
        let studioFilter = PresentationFilter(isClientPresentationMode: false, hidePrices: false)
        #expect(studioFilter.showsLeadPipelineChrome == true)
        #expect(studioFilter.showsUnreadBadges == true)
        #expect(studioFilter.showsInternalMarginsAndUnitRates == true)
        #expect(studioFilter.visibleNotes(projectNotes: "Margin target 42%", clientNotes: "VIP referral") != nil)
        let studioMeta = studioFilter.visibleProjectMeta(meta)
        #expect(studioMeta.followUpNote == "Call to close before holiday")
        #expect(studioMeta.clientPhone == "555-0199")
        let studioLine = studioFilter.visibleEstimateLine(line)
        #expect(studioLine.unitPrice == 22)
        #expect(studioLine.total == 8800)

        // Client Presentation Mode (ON, prices visible)
        let clientFilter = PresentationFilter(isClientPresentationMode: true, hidePrices: false)
        #expect(clientFilter.showsLeadPipelineChrome == false)
        #expect(clientFilter.showsUnreadBadges == false)
        #expect(clientFilter.showsInternalMarginsAndUnitRates == false)
        #expect(clientFilter.visibleNotes(projectNotes: "Margin target 42%", clientNotes: "VIP referral") == nil)
        let clientMeta = clientFilter.visibleProjectMeta(meta)
        #expect(clientMeta.followUpDate == nil)
        #expect(clientMeta.followUpNote == nil)
        #expect(clientMeta.pendingRevisions == nil)
        #expect(clientMeta.clientPhone == nil)
        #expect(clientMeta.clientEmail == nil)
        #expect(clientMeta.estimateTotal == 48_500)
        let clientLine = clientFilter.visibleEstimateLine(line)
        #expect(clientLine.unitPrice == nil)
        #expect(clientLine.total == 8800)

        // Client Presentation Mode (ON, prices hidden)
        let noPriceFilter = PresentationFilter(isClientPresentationMode: true, hidePrices: true)
        #expect(noPriceFilter.visibleProjectMeta(meta).estimateTotal == nil)
        #expect(noPriceFilter.visibleEstimateLine(line).total == nil)
    }

    @Test func studioFeaturesMatchCanonicalNineToggles() {
        #expect(StudioFeature.allCases.count == 9)
        let defaults = StudioFeatureFlags()
        #expect(defaults.isOn(.propertyCapture) == true)
        #expect(defaults.isOn(.presentation) == true)
        #expect(defaults.isOn(.estimates) == true)
        #expect(defaults.isOn(.assistants) == true)
        #expect(defaults.isOn(.precision) == true)
        #expect(defaults.isOn(.construction) == false)
        #expect(defaults.isOn(.analysis) == false)
        #expect(defaults.isOn(.camera) == false)
        #expect(defaults.isOn(.fieldVisits) == false)
    }
}
