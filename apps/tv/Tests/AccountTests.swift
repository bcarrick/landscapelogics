import Foundation
import GroundworkCore
@testable import ShowroomKit
import Testing

@Suite(.serialized) @MainActor struct AccountTests {
    let vault = AccountVault(service: "tests.account.\(UUID().uuidString)", suite: "tests.showroom")
    private func clean() { vault.ids.forEach(vault.remove) }

    @Test func tokensLiveInTheKeychainOnly() throws {
        defer { clean() }
        try vault.save(session("u1")); try vault.save(session("u2")); vault.activate("u2")
        #expect(vault.sessions.map(\.uid) == ["u1", "u2"] && vault.activeID == "u2")
        let stored = UserDefaults(suiteName: "tests.showroom")!.dictionaryRepresentation().filter { $0.key.hasPrefix(vault.service) }
        #expect(!stored.isEmpty && !"\(stored)".contains("refresh-u"))
        vault.remove("u2")
        #expect(vault.session("u2") == nil && vault.activeID == "u1")
    }

    @Test func survivesARestartAndSwitches() throws {
        defer { clean() }
        try vault.save(session("u1")); try vault.save(session("u2")); vault.activate("u1")
        let http = FakeHTTP { _ in (500, [:]) }
        let store = AccountStore(vault: vault, http: http)
        #expect(store.uid == "u1" && store.accounts.count == 2)
        store.switchTo("u2")
        #expect(AccountStore(vault: vault, http: http).uid == "u2")
        store.signOut("u2")
        #expect(store.uid == "u1" && vault.session("u2") == nil)
        store.signOut("u1")
        #expect(!store.isSignedIn && vault.ids.isEmpty)
    }

    @Test func refreshesOnceForManyCallers() async throws {
        defer { clean() }
        try vault.save(session("u1", expiresIn: 10))
        let http = FakeHTTP { _ in try await Task.sleep(for: .milliseconds(80)); return (200, ["id_token": "fresh", "refresh_token": "rotated", "user_id": "u1", "expires_in": "3600"]) }
        let store = AccountStore(vault: vault, http: http)
        async let a = store.session(), b = store.session(), c = store.session()
        let all = try await [a, b, c]
        #expect(all.allSatisfy { $0.idToken == "fresh" } && http.requests.count == 1)
        #expect(vault.session("u1")?.refreshToken == "rotated")
        _ = try await store.session()
        #expect(http.requests.count == 1)
    }

    @Test func aRevokedTokenAsksForSignInButAnOutageDoesNot() async throws {
        defer { clean() }
        try vault.save(session("u1", expiresIn: 10))
        let revoked = AccountStore(vault: vault, http: FakeHTTP { _ in (400, ["error": ["message": "TOKEN_EXPIRED"]]) })
        await #expect(throws: AccountError.signedOut) { try await revoked.session() }
        #expect(revoked.needsSignIn != nil)
        let down = AccountStore(vault: vault, http: FakeHTTP { _ in (503, ["error": ["message": "later"]]) })
        await #expect(throws: (any Error).self) { try await down.session() }
        #expect(down.needsSignIn == nil && down.isSignedIn)
    }

    @Test func onlyPeopleOnTheAccessListGetIn() async throws {
        defer { clean() }
        let stranger = AccountStore(vault: vault, http: FakeHTTP { _ in (404, ["error": ["message": "none"]]) })
        await #expect(throws: AccountError.notOnAccessList("crew@example.com")) { try await stranger.add(session()) }
        #expect(vault.ids.isEmpty && !stranger.isSignedIn)
        let member = AccountStore(vault: vault, http: FakeHTTP { _ in (200, doc("crew@example.com", ["role": "member"])) })
        try await member.add(session())
        #expect(member.isSignedIn && member.role == .member)
    }
}

@Suite struct DeviceSignInTests {
    let client = DeviceClient(id: "id&1", secret: "s")
    private func code(_ ttl: TimeInterval = 600) -> DeviceCode { DeviceCode(deviceCode: "dev", userCode: "ABCD-EFGH", verificationURL: URL(string: "https://www.google.com/device")!, expiresAt: Date().addingTimeInterval(ttl), interval: 5) }

    @Test func startsWithACodeAndAQRLink() async throws {
        let http = FakeHTTP { _ in (200, ["device_code": "dev", "user_code": "ABCD-EFGH", "verification_url": "https://www.google.com/device", "expires_in": 1800, "interval": 5]) }
        let c = try await DeviceSignIn.start(client: client, http: http)
        #expect(c.userCode == "ABCD-EFGH" && c.scanURL.absoluteString == "https://www.google.com/device?user_code=ABCD-EFGH")
        #expect(String(decoding: http.requests[0].httpBody ?? Data(), as: UTF8.self).contains("client_id=id%261&"))
    }

    @Test func waitsSlowsDownThenSignsIn() async throws {
        let script = Script([(428, ["error": "authorization_pending"]), (403, ["error": "slow_down"]), (200, ["id_token": "google"]),
                             (200, ["localId": "u1", "idToken": "fb", "refreshToken": "r", "email": "crew@example.com", "emailVerified": true, "expiresIn": "3600"])])
        let http = FakeHTTP { _ in script.next() }, waits = Box<[TimeInterval]>([])
        let s = try await DeviceSignIn.finish(code(), client: client, http: http, sleep: { waits.value.append($0) })
        #expect(s.uid == "u1" && s.idToken == "fb" && waits.value == [5, 5, 10])
        #expect(http.requests.last?.url?.host == "identitytoolkit.googleapis.com")
    }

    @Test func declinedAndExpired() async throws {
        await #expect(throws: DeviceSignInError.declined) { try await DeviceSignIn.finish(code(), client: client, http: FakeHTTP { _ in (403, ["error": "access_denied"]) }, sleep: { _ in }) }
        await #expect(throws: DeviceSignInError.expired) { try await DeviceSignIn.finish(code(-1), client: client, http: FakeHTTP { _ in (200, [:]) }, sleep: { _ in }) }
    }

    @Test func aBuildWithoutAClientSaysSo() {
        #expect(DeviceClient.bundled(["LLTVOAuthClientID": "", "LLTVOAuthClientSecret": ""]) == nil)
        #expect(DeviceClient.bundled(["LLTVOAuthClientID": "$(LLTV_OAUTH_CLIENT_ID)", "LLTVOAuthClientSecret": "x"]) == nil)
        #expect(DeviceClient.bundled(["LLTVOAuthClientID": "a", "LLTVOAuthClientSecret": "b"]) == DeviceClient(id: "a", secret: "b"))
    }
}
