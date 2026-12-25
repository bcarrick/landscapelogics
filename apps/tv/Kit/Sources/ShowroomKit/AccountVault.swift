// The accounts signed in on this Apple TV. Each session (its refresh token included) is one keychain item; only the
// list of account ids and which one is active are in user defaults.

import Foundation
import GroundworkCore
import Observation

public struct AccountVault: Sendable {
    public let service: String
    private let suite: String?

    public init(service: String = "com.brettcarrick.landscapelogics.tv.account", suite: String? = nil) {
        self.service = service
        self.suite = suite
    }
    private var defaults: UserDefaults { suite.flatMap(UserDefaults.init(suiteName:)) ?? .standard }
    private func item(_ uid: String) -> SessionKeychain { SessionKeychain(service: service, account: uid) }

    public var ids: [String] { defaults.stringArray(forKey: "\(service).ids") ?? [] }
    public var sessions: [FirebaseSession] { ids.compactMap { item($0).load() } }
    public var activeID: String? { defaults.string(forKey: "\(service).active").flatMap { ids.contains($0) ? $0 : nil } ?? ids.first }
    public func session(_ uid: String) -> FirebaseSession? { item(uid).load() }

    public func save(_ s: FirebaseSession) throws {
        try item(s.uid).save(s)
        if !ids.contains(s.uid) { defaults.set(ids + [s.uid], forKey: "\(service).ids") }
    }
    public func activate(_ uid: String) { defaults.set(uid, forKey: "\(service).active") }
    public func remove(_ uid: String) {
        item(uid).delete()
        defaults.set(ids.filter { $0 != uid }, forKey: "\(service).ids")
        if defaults.string(forKey: "\(service).active") == uid { defaults.removeObject(forKey: "\(service).active") }
    }
}

public enum AccountError: LocalizedError, Equatable {
    case signedOut, notOnAccessList(String)
    public var errorDescription: String? {
        switch self {
        case .signedOut: "Sign in again to keep going."
        case .notOnAccessList(let email): "\(email) isn’t on the Landscape Logics access list. An admin can add it in Settings → Access on the web."
        }
    }
}

@MainActor
@Observable
public final class AccountStore {
    public private(set) var active: FirebaseSession?
    public private(set) var accounts: [FirebaseSession] = []
    public private(set) var role: AccountRole?
    public private(set) var needsSignIn: String?

    public let http: any CloudHTTP
    @ObservationIgnored private let vault: AccountVault
    /// One refresh at a time per account: Google may retire the old refresh token when it sends a new one.
    @ObservationIgnored private var refreshes: [String: Task<FirebaseSession, Error>] = [:]

    public init(vault: AccountVault = AccountVault(), http: any CloudHTTP = URLSessionHTTP()) {
        self.vault = vault
        self.http = http
        accounts = vault.sessions
        active = vault.activeID.flatMap { id in accounts.first { $0.uid == id } } ?? accounts.first
    }

    public var isSignedIn: Bool { active != nil }
    public var uid: String? { active?.uid }

    /// Adds an account after checking it may use Landscape Logics, as the web and Mac apps do.
    public func add(_ session: FirebaseSession) async throws {
        guard let role = try await AccountAccess.role(for: session, http: http) else { throw AccountError.notOnAccessList(session.email) }
        try vault.save(session)
        vault.activate(session.uid)
        accounts = vault.sessions
        active = session
        self.role = role
        needsSignIn = nil
    }

    public func switchTo(_ uid: String) {
        guard let s = accounts.first(where: { $0.uid == uid }) else { return }
        vault.activate(uid)
        active = s
        role = nil
        needsSignIn = nil
    }

    public func signOut(_ uid: String) {
        refreshes[uid]?.cancel()
        refreshes[uid] = nil
        vault.remove(uid)
        accounts = vault.sessions
        if active?.uid == uid {
            active = accounts.first
            role = nil
            if let next = active { vault.activate(next.uid) }
        }
    }

    /// The active account's session with an ID token that's good for a few more minutes.
    public func session() async throws -> FirebaseSession {
        guard let s = active else { throw AccountError.signedOut }
        guard s.expiresSoon() else { return s }
        if let running = refreshes[s.uid] { return try await running.value }
        let http = self.http
        let task = Task { try await FirebaseAuthREST.refresh(s, http: http) }
        refreshes[s.uid] = task
        defer { refreshes[s.uid] = nil }
        do {
            let fresh = try await task.value
            // Signed out while the refresh was on its way: don't bring the account back.
            guard vault.ids.contains(s.uid) else { throw AccountError.signedOut }
            try vault.save(fresh)
            accounts = vault.sessions
            if active?.uid == fresh.uid { active = fresh }
            return fresh
        } catch let CloudError.server(code, message) where (400..<500).contains(code) && code != 429 {
            // The refresh token was revoked, or the account was turned off.
            needsSignIn = message
            throw AccountError.signedOut
        }
    }

    public func refreshRole() async {
        guard let s = try? await session(), let r = try? await AccountAccess.role(for: s, http: http) else { return }
        if active?.uid == s.uid { role = r }
    }
}
