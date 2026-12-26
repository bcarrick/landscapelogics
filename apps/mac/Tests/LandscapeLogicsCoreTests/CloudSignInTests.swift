import Foundation
import Testing
@testable import LandscapeLogicsCore

/// Answers requests from a closure, so the cloud code can be tested without a network. Records what was sent.
final class StubHTTP: CloudHTTP, @unchecked Sendable {
    private let lock = NSLock()
    private var _requests: [URLRequest] = []
    let answer: @Sendable (URLRequest) -> (Int, Any)
    init(_ answer: @escaping @Sendable (URLRequest) -> (Int, Any)) { self.answer = answer }
    var requests: [URLRequest] { lock.withLock { _requests } }
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        lock.withLock { _requests.append(request) }
        let (status, body) = answer(request)
        let data = try JSONSerialization.data(withJSONObject: body)
        return (data, HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }
}

func formFields(_ request: URLRequest) -> [String: String] {
    var out: [String: String] = [:]
    for pair in String(decoding: request.httpBody ?? Data(), as: UTF8.self).split(separator: "&") {
        let kv = pair.split(separator: "=", maxSplits: 1).map { String($0).removingPercentEncoding ?? String($0) }
        out[kv[0]] = kv.count > 1 ? kv[1] : ""
    }
    return out
}

@Suite struct CloudSignInTests {
    let session = FirebaseSession(uid: "u1", email: "Crew@Example.com", emailVerified: true, idToken: "id-1",
                                  refreshToken: "rt-1", expiresAt: Date(timeIntervalSince1970: 2_000_000_000))

    @Test func pkceMatchesTheRFC7636Example() {
        let pkce = PKCE(verifier: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk")
        #expect(pkce.challenge == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
        #expect(PKCE.make().verifier.count == 43)
        #expect(PKCE.make() != PKCE.make())
    }

    @Test func authURLAsksGoogleForACodeWithPKCE() throws {
        let pkce = PKCE(verifier: "v")
        let url = DesktopOAuth.authURL(clientID: "client.apps", pkce: pkce, state: "s1", redirectURI: "http://127.0.0.1:5000")
        let items = Dictionary(uniqueKeysWithValues: try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems).map { ($0.name, $0.value ?? "") })
        #expect(url.host == "accounts.google.com")
        #expect(items == ["client_id": "client.apps", "redirect_uri": "http://127.0.0.1:5000", "response_type": "code",
                          "scope": "openid email profile", "code_challenge": pkce.challenge, "code_challenge_method": "S256",
                          "state": "s1", "prompt": "select_account"])
    }

    @Test func codeExchangeSendsTheVerifierAndReturnsTheIDToken() async throws {
        let http = StubHTTP { _ in (200, ["id_token": "google-id", "access_token": "google-access"]) }
        let tokens = try await DesktopOAuth.exchange(code: "c/1", pkce: PKCE(verifier: "ver"), redirectURI: "http://127.0.0.1:5000",
                                                     clientID: "cid", clientSecret: "secret", http: http)
        #expect(tokens == GoogleTokens(idToken: "google-id", accessToken: "google-access"))
        let sent = try #require(http.requests.first)
        #expect(sent.url?.absoluteString == "https://oauth2.googleapis.com/token")
        #expect(formFields(sent) == ["code": "c/1", "client_id": "cid", "client_secret": "secret", "code_verifier": "ver",
                                     "redirect_uri": "http://127.0.0.1:5000", "grant_type": "authorization_code"])
    }

    @Test func aGoogleErrorShowsItsMessage() async {
        let http = StubHTTP { _ in (400, ["error": "invalid_grant", "error_description": "Bad Request"]) }
        await #expect(throws: CloudError.server(400, "Bad Request")) {
            _ = try await DesktopOAuth.exchange(code: "c", pkce: PKCE(verifier: "v"), redirectURI: "r", clientID: "c", clientSecret: "s", http: http)
        }
    }

    @Test func firebaseSignInAndRefresh() async throws {
        let now = Date(timeIntervalSince1970: 1_000)
        let http = StubHTTP { request in
            if request.url!.host == "identitytoolkit.googleapis.com" {
                return (200, ["localId": "uid9", "email": "crew@example.com", "emailVerified": true, "idToken": "fb-id",
                              "refreshToken": "fb-rt", "expiresIn": "3600"])
            }
            return (200, ["id_token": "fb-id-2", "refresh_token": "fb-rt-2", "expires_in": "3600", "user_id": "uid9"])
        }
        let s = try await FirebaseAuthREST.signIn(googleIDToken: "google-id", http: http, now: now)
        #expect(s == FirebaseSession(uid: "uid9", email: "crew@example.com", emailVerified: true, idToken: "fb-id",
                                     refreshToken: "fb-rt", expiresAt: now.addingTimeInterval(3600)))
        let body = try #require(JSONSerialization.jsonObject(with: http.requests[0].httpBody!) as? [String: Any])
        #expect(body["postBody"] as? String == "id_token=google-id&providerId=google.com")
        #expect(body["returnSecureToken"] as? Bool == true)
        #expect(http.requests[0].url!.absoluteString.contains("key=\(CloudConfig.apiKey)"))

        let later = now.addingTimeInterval(3500)
        #expect(s.expiresSoon(now: later))
        let r = try await FirebaseAuthREST.refresh(s, http: http, now: later)
        #expect(r.idToken == "fb-id-2" && r.refreshToken == "fb-rt-2" && r.email == "crew@example.com")
        #expect(r.expiresAt == later.addingTimeInterval(3600))
        #expect(formFields(http.requests[1]) == ["grant_type": "refresh_token", "refresh_token": "fb-rt"])
    }

    @Test func firestoreValuesBecomeJSON() {
        let fields = FirestoreREST.fields([
            "role": ["stringValue": "admin"], "n": ["integerValue": "42"], "d": ["doubleValue": 1.5], "b": ["booleanValue": true],
            "t": ["timestampValue": "2026-12-06T15:30:00.250Z"], "z": ["nullValue": NSNull()],
            "m": ["mapValue": ["fields": ["a": ["stringValue": "x"]]]], "list": ["arrayValue": ["values": [["integerValue": "1"], ["stringValue": "y"]]]],
        ])
        #expect(fields["role"] == .string("admin") && fields["n"] == .number(42) && fields["d"] == .number(1.5) && fields["b"] == .bool(true))
        #expect(fields["z"] == .null && fields["m"] == .object(["a": .string("x")]) && fields["list"] == .array([.number(1), .string("y")]))
        #expect(FirestoreREST.date(fields["t"]) == Date(timeIntervalSince1970: 1_796_571_000.25))
        #expect(FirestoreREST.url("access/crew@example.com").absoluteString.hasSuffix("/documents/access/crew@example.com"))
    }

    @Test func accessFollowsTheOwnerAndTheList() async throws {
        let owner = FirebaseSession(uid: "o", email: CloudConfig.ownerEmail.uppercased(), emailVerified: true, idToken: "t", refreshToken: "r", expiresAt: .distantFuture)
        let noNetwork = StubHTTP { _ in (500, [:]) }
        #expect(try await AccountAccess.role(for: owner, http: noNetwork) == .admin)
        #expect(noNetwork.requests.isEmpty)

        let member = StubHTTP { _ in (200, ["fields": ["role": ["stringValue": "member"], "email": ["stringValue": "crew@example.com"]]]) }
        #expect(try await AccountAccess.role(for: session, http: member) == .member)
        #expect(member.requests.first?.url?.path.hasSuffix("/access/crew@example.com") == true)
        #expect(member.requests.first?.value(forHTTPHeaderField: "Authorization") == "Bearer id-1")

        let admin = StubHTTP { _ in (200, ["fields": ["role": ["stringValue": "admin"]]]) }
        #expect(try await AccountAccess.role(for: session, http: admin) == .admin)
        let missing = StubHTTP { _ in (404, ["error": ["message": "not found"]]) }
        #expect(try await AccountAccess.role(for: session, http: missing) == nil)
        var unverified = session
        unverified.emailVerified = false
        #expect(try await AccountAccess.role(for: unverified, http: member) == nil)
    }

    @Test func redirectQueryParsing() {
        #expect(LoopbackRedirect.redirectQuery(fromRequest: "GET /?code=4%2F0Ab&state=s1 HTTP/1.1\r\nHost: x\r\n\r\n") == ["code": "4/0Ab", "state": "s1"])
        #expect(LoopbackRedirect.redirectQuery(fromRequest: "GET /favicon.ico HTTP/1.1\r\n\r\n") == [:])
        #expect(LoopbackRedirect.redirectQuery(fromRequest: "POST /?code=1 HTTP/1.1\r\n\r\n") == nil)
    }

    @Test func loopbackRedirectReceivesTheCodeAndIgnoresOtherRequests() async throws {
        let listener = LoopbackRedirect()
        let redirect = try await listener.start()
        #expect(redirect.hasPrefix("http://127.0.0.1:"))
        let waiting = Task { try await listener.waitForRedirect(timeout: 10) }
        let (_, favicon) = try await URLSession.shared.data(from: URL(string: redirect + "/favicon.ico")!)
        #expect((favicon as? HTTPURLResponse)?.statusCode == 404)
        let (page, ok) = try await URLSession.shared.data(from: URL(string: redirect + "/?code=abc%2F1&state=s9")!)
        #expect((ok as? HTTPURLResponse)?.statusCode == 200)
        #expect(String(decoding: page, as: UTF8.self).contains("Back to Landscape Logics"))
        #expect(try await waiting.value == ["code": "abc/1", "state": "s9"])
    }

    @Test func loopbackRedirectTimesOutAndCancels() async throws {
        let slow = LoopbackRedirect()
        _ = try await slow.start()
        await #expect(throws: CloudError.timedOut) { _ = try await slow.waitForRedirect(timeout: 0.2) }

        let cancelled = LoopbackRedirect()
        _ = try await cancelled.start()
        let waiting = Task { try await cancelled.waitForRedirect(timeout: 10) }
        cancelled.cancel()
        await #expect(throws: CancellationError.self) { _ = try await waiting.value }
    }
}
