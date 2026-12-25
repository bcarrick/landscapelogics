// What Settings shows about the services this TV depends on, each checked with a real request.

import Foundation
import GroundworkCore
import Observation

public struct HealthCheck: Identifiable, Equatable, Sendable {
    public enum State: Equatable, Sendable { case checking, good(ms: Int), bad(String) }
    public var id: String
    public var name: String
    public var detail: String
    public var state: State = .checking
}

@MainActor
@Observable
public final class StudioHealth {
    public private(set) var checks: [HealthCheck] = []
    public private(set) var routing: AIRoutingPreferences?
    public private(set) var endpoint: AILocalEndpointStatus?
    public private(set) var routingProblem: String?
    public private(set) var test: AIRoutingTestResult?
    public private(set) var isTesting = false
    public private(set) var checkedAt: Date?
    @ObservationIgnored private let accounts: AccountStore

    public init(accounts: AccountStore) { self.accounts = accounts }

    /// Only the owner's account can read or change AI routing; everyone else's requests follow the defaults.
    public var canSeeRouting: Bool { CloudAIRoutingPreferences.canConfigure(email: accounts.active?.email) }

    public func run() async {
        let list = [("auth", "Sign-in", "Firebase Auth, project \(CloudConfig.projectID)"), ("firestore", "Projects & leads", "Cloud Firestore"),
                    ("storage", "Photos & renders", "Cloud Storage, \(CloudConfig.storageBucket)"), ("functions", "Maps key", "mapsKey Cloud Function"),
                    ("ai", "AI routing", "aiLocalConfigStatus Cloud Function")]
        checks = list.filter { $0.0 != "ai" || canSeeRouting }.map { HealthCheck(id: $0.0, name: $0.1, detail: $0.2) }
        let http = accounts.http, accounts = self.accounts
        await withTaskGroup(of: Void.self) { group in
            group.addTask { await self.check("auth") { _ = try await accounts.session() } }
            group.addTask { await self.check("firestore") { let s = try await accounts.session(); _ = try await AccountAccess.role(for: s, http: http) } }
            group.addTask { await self.check("storage") { let s = try await accounts.session(); _ = try await CloudMedia.list(uid: s.uid, projectId: "tv-health", idToken: s.idToken, http: http) } }
            group.addTask { await self.check("functions") { let s = try await accounts.session(); _ = try await MapsKey.fetch(idToken: s.idToken, appCheckToken: await AppCheck.limitedUseToken(http: http), http: http) } }
            group.addTask { await self.readRouting() }
        }
        checkedAt = Date()
    }

    private func check(_ id: String, _ work: @Sendable () async throws -> Void) async {
        let start = ContinuousClock.now
        var state: HealthCheck.State
        do {
            try await work()
            let took = ContinuousClock.now - start
            state = .good(ms: Int(took.components.seconds * 1000 + took.components.attoseconds / 1_000_000_000_000_000))
        } catch { state = .bad(error.localizedDescription) }
        if let i = checks.firstIndex(where: { $0.id == id }) { checks[i].state = state }
    }

    private func readRouting() async {
        guard canSeeRouting else { return }
        let http = accounts.http
        await check("ai") {
            let s = try await self.accounts.session()
            let status = try await AILocalEndpoint.status(idToken: s.idToken, appCheckToken: await AppCheck.limitedUseToken(http: http), http: http)
            await MainActor.run { self.endpoint = status }
        }
        do {
            let s = try await accounts.session()
            routing = try await CloudAIRoutingPreferences.read(uid: s.uid, idToken: s.idToken, http: http)
            routingProblem = nil
        } catch { routingProblem = error.localizedDescription }
    }

    /// Sends one real question to Gemini and to the local endpoint.
    public func runTest() async {
        guard canSeeRouting, !isTesting else { return }
        isTesting = true
        defer { isTesting = false }
        do {
            let s = try await accounts.session()
            test = try await AILocalEndpoint.test(idToken: s.idToken, appCheckToken: await AppCheck.limitedUseToken(http: accounts.http), http: accounts.http)
            routingProblem = nil
        } catch { routingProblem = error.localizedDescription }
    }
}
