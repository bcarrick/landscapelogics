// A studio made from the Mac tests' sample files, for checking screens without an account. Debug builds only, and only
// when LL_DEMO_DIR points at apps/mac/Tests/GroundworkCoreTests/Fixtures. It is not in release builds.

#if DEBUG
import GroundworkCore
import ShowroomKit
import ShowroomScene
import SwiftUI

@MainActor
enum DemoStudio {
    static let folder = ProcessInfo.processInfo.environment["LL_DEMO_DIR"].map { URL(fileURLWithPath: $0) }
    private static var designs: [Project] = []
    private static let shareID = "DemoShare00000000000000A1"

    static func make() -> (accounts: AccountStore, store: StudioStore)? {
        guard let folder, let data = try? Data(contentsOf: folder.appendingPathComponent("Sample-Backyard.groundwork.json")), let sample = try? Project.decode(data) else { return nil }
        let vault = AccountVault(service: "com.brettcarrick.landscapelogics.tv.demo")
        try? vault.save(FirebaseSession(uid: "demo", email: "demo@example.com", emailVerified: true, idToken: "demo", refreshToken: "demo", expiresAt: .distantFuture))
        let accounts = AccountStore(vault: vault, http: DemoHTTP(folder: folder))
        let store = StudioStore(accounts: accounts)
        let now = Date().timeIntervalSince1970 * 1000

        func version(_ id: String, _ label: String, _ tier: String, keep: (Int, DesignObject) -> Bool) -> Project {
            var p = sample
            p.id = id; p.modified = now - 1
            var crm = p.crm ?? ProjectCRM()
            crm.optionLabel = label; crm.otherFields["optionTier"] = .string(tier)
            p.crm = crm
            p.objects = p.objects.enumerated().filter { keep($0, $1) }.map(\.element)
            return p
        }
        func isPlant(_ o: DesignObject) -> Bool { if case .plant = o { true } else { false } }
        func isItem(_ o: DesignObject) -> Bool { if case .item = o { true } else { false } }
        var root = version("root", "", "") { _, o in !isPlant(o) && !isItem(o) }
        root.fieldVisit = nil
        designs = [root, version("good", "Simple Terrace", "good") { i, o in !isItem(o) && (!isPlant(o) || i % 3 == 0) },
                   version("better", "Garden Room", "better") { i, o in !isPlant(o) || i % 2 == 0 }, version("best", "Full Retreat", "best") { _, _ in true }]

        var cards: [ProjectCard] = []
        let rows: [(String, String, String, ProjectStage, Double?)] = [
            ("root", "Hawthorne Backyard", "Elena Hawthorne", .proposalSent, 84_500), ("p2", "Lakeview Terrace", "Marcus Webb", .designing, 46_200),
            ("p3", "Birchwood Front Walk", "Priya Nair", .approved, 21_800), ("p4", "Cobbs Hill Pool Court", "The Donovans", .siteVisit, nil),
            ("p5", "Park Avenue Courtyard", "Sam Ortiz", .lead, nil), ("p6", "Highland Rain Garden", "June Fairbanks", .completed, 38_900),
        ]
        for (i, r) in rows.enumerated() {
            var c = ProjectCard(id: r.0, name: r.1, modified: now - Double(i) * 86_400_000)
            c.client = r.2; c.stage = r.3; c.estimate = r.4; c.objects = 40; c.version = 1; c.clientID = "client-\(i)"; c.address = "\(120 + i * 14) Maple Street"
            cards.append(c)
            designs.append(contentsOf: i == 0 ? [] : [{ var p = version(r.0, "", "") { n, _ in n % (i + 1) != 0 || n < 12 }; p.name = r.1; return p }()])
        }
        let leads = [("l1", "Dana Whitfield", "Patio and planting", "New patio off the kitchen with shade and low upkeep beds. They have a dog and want lawn to stay.", nil as Double?), ("l2", "Theo Lindqvist", "Drainage", "Water pools by the back steps after rain. Wants a dry creek bed.", now)].compactMap { l in
            WebsiteLeads.parse(id: l.0, fields: ["schemaVersion": .number(1), "status": .string("new"), "name": .string(l.1), "service": .string(l.2), "email": .string("homeowner@example.com"), "address": .string("48 Elm Street, Rochester"),
                                                 "message": .string("Hi, we just moved in and would love some help with the yard."), "photosAttached": .number(3), "seenAt": l.4.map { .number($0) } ?? .null,
                                                 "ai": .object(["status": .string("done"), "summary": .string(l.3), "budget": .string("$25k to $40k"), "timeline": .string("This spring"), "requestedWork": .array([.string("Paver patio"), .string("Shade tree"), .string("Planting beds")]), "openQuestions": .array([.string("Is there a survey?")])])])
        }
        let visits = [FieldVisitRecord(id: "visit-1", title: "Cobbs Hill walk and talk", revision: 2, projectId: "p4", updatedAt: Date().addingTimeInterval(-7200), bytes: 1000, packageId: "package-1", seenRevision: 1),
                      FieldVisitRecord(id: "visit-0", title: "Hawthorne first visit", revision: 1, projectId: "root", updatedAt: Date().addingTimeInterval(-90_000), bytes: 1000, packageId: "package-1", seenRevision: 1)]
        store.seed(projects: cards, clients: ["client-0": ClientRecord(id: "client-0", name: "Elena Hawthorne")], leads: leads, visits: visits)
        return (accounts, store)
    }

    static func cover(_ c: ProjectCard) async {
        guard let p = designs.first(where: { $0.id == (c.id == "root" ? "best" : c.id) }) else { return }
        if let d = try? await RenderQueue.shared.jpeg(p, camera: .overview(p), size: CGSize(width: 1920, height: 1080)) { ImageStore.shared.keep(d, for: CoverArt.key(c, uid: "demo")) }
    }

    static func fill(_ s: PropertySession) async {
        guard let own = designs.first(where: { $0.id == s.card.id }) else { return }
        s.install(root: own, others: s.card.id == "root" ? Array(designs[1...3]) : [])
        // The sample visit's photo is an empty file, so views of the bare yard stand in for site photos.
        let ids = ["site-1", "site-2", "site-3", "site-4"]
        let brief = VisitBrief(text: """
        Client wishes
        - A patio big enough for ten, close to the kitchen door (photo 1)
        - Evening lighting along the walk so guests can find the gate
        Problems on site
        - Water sits against the back steps after heavy rain (photo 1)
        - The old maple’s roots are lifting the walk (photos 2 and 3)
        Keep as is
        - The lilac hedge on the north side
        Open questions
        - Is there a survey on file?
        """, photoIDs: ids)
        let views = StageCamera.standardViews(designs[0])
        for (i, id) in ids.enumerated() where !ImageStore.shared.has("demo|field|visit-0|\(id)") {
            if let d = try? await RenderQueue.shared.jpeg(designs[0], camera: views[i % views.count].camera, size: CGSize(width: 1920, height: 1080)) { ImageStore.shared.keep(d, for: "demo|field|visit-0|\(id)") }
        }
        let isMain = s.card.id == "root", http = s.store.http
        let share = isMain ? try? await HomeownerShares.get(shareID, idToken: "demo", http: http) : nil
        let notes = isMain ? try? await HomeownerShares.feedback(shareID: shareID, idToken: "demo", http: http) : nil
        s.seed(brief: brief, requirements: "Patio for ten people\nLow upkeep planting\nRoom for the dog to run", share: share ?? nil, feedback: notes ?? [], photoIDs: ids)
    }
}

/// Answers from files in place of Firestore and Storage.
private struct DemoHTTP: CloudHTTP {
    let folder: URL
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let url = request.url!, path = url.absoluteString
        func reply(_ status: Int, _ data: Data) -> (Data, HTTPURLResponse) { (data, HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!) }
        func option(_ id: String, _ label: String, _ total: Double) -> [String: Any] { ["mapValue": ["fields": ["id": ["stringValue": id], "label": ["stringValue": label], "tier": ["stringValue": id], "total": ["doubleValue": total]]]] }
        if path.contains("fieldVisits"), path.contains("alt=media") { return reply(200, try Data(contentsOf: folder.appendingPathComponent("field-visit-ios.zip"))) }
        if path.contains("/feedback") {
            func entry(_ id: String, _ kind: String, _ option: String, _ text: String, _ ago: Double) -> [String: Any] {
                ["name": "x/\(id)", "fields": ["kind": ["stringValue": kind], "optionId": ["stringValue": option], "name": ["stringValue": "Elena Hawthorne"], "text": ["stringValue": text], "createdAt": ["doubleValue": (Date().timeIntervalSince1970 - ago) * 1000]]]
            }
            return reply(200, try JSONSerialization.data(withJSONObject: ["documents": [entry("a", "approve", "better", "", 300), entry("b", "favorite", "best", "", 900), entry("c", "comment", "better", "We love the pergola. Could the path be a little wider?", 1500)]]))
        }
        if path.contains("/shares/") {
            let fields: [String: Any] = ["ownerUid": ["stringValue": "demo"], "clientId": ["stringValue": "client-0"], "title": ["stringValue": "Landscape design for Elena Hawthorne"], "clientName": ["stringValue": "Elena Hawthorne"], "showPrices": ["booleanValue": true],
                                         "options": ["arrayValue": ["values": [option("good", "Simple Terrace", 41_000), option("better", "Garden Room", 62_000), option("best", "Full Retreat", 84_500)]]]]
            return reply(200, try JSONSerialization.data(withJSONObject: ["fields": fields]))
        }
        return reply(503, Data(#"{"error":{"message":"The sample studio has no server."}}"#.utf8))
    }
}
#endif
