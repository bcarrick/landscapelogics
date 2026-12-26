import Foundation
import Testing
@testable import LandscapeLogicsCore

@Suite struct AppCheckTests {
    @Test func tradesTheDebugTokenForALimitedUseToken() async throws {
        let fake = FakeGemini([(200, #"{"token":"app-check","ttl":"3600s"}"#)])
        let token = await AppCheck.limitedUseToken(debugToken: "debug-123", http: fake)
        #expect(token == "app-check")
        let r = fake.requests[0]
        #expect(r.url!.absoluteString.hasPrefix("https://firebaseappcheck.googleapis.com/v1/projects/\(AppCheck.projectNumber)/apps/\(AppCheck.appID):exchangeDebugToken?key="))
        #expect(r.httpMethod == "POST")
        #expect(fake.body(0)["debugToken"] as? String == "debug-123")
        #expect(fake.body(0)["limitedUse"] as? Bool == true)
    }

    @Test func anUnregisteredTokenGivesNoAppCheckToken() async {
        let fake = FakeGemini([(403, #"{"error":{"status":"PERMISSION_DENIED","message":"App attestation failed."}}"#)])
        #expect(await AppCheck.limitedUseToken(debugToken: "debug-123", http: fake) == nil)
    }

    @Test func noDebugTokenSendsNothing() async {
        let fake = FakeGemini([])
        #expect(await AppCheck.limitedUseToken(debugToken: nil, http: fake) == nil)
        #expect(fake.requests.isEmpty)
    }

    @Test func mapsKeySendsTheAppCheckHeader() async throws {
        let fake = FakeGemini([(200, #"{"result":{"key":"maps-key"}}"#)])
        _ = try await MapsKey.fetch(idToken: "tok", appCheckToken: "app-check", http: fake)
        #expect(fake.requests[0].value(forHTTPHeaderField: AppCheck.header) == "app-check")
    }

    @Test func mapsKeyWithoutATokenSendsNoHeader() async throws {
        let fake = FakeGemini([(200, #"{"result":{"key":"maps-key"}}"#)])
        _ = try await MapsKey.fetch(idToken: "tok", http: fake)
        #expect(fake.requests[0].value(forHTTPHeaderField: AppCheck.header) == nil)
    }

    @Test func explainsAnAppCheckRefusal() {
        #expect(AppCheck.explain("This copy of the app could not be verified (App Check).").contains("Copy App Check Token"))
        #expect(AppCheck.explain("Maps limit reached (per hour).") == "Maps limit reached (per hour).")
    }
}
