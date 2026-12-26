import Foundation
import Testing
@testable import LandscapeLogicsCore

@Suite struct MapsKeyTests {
    @Test func fetchesTheKeyFromTheMapsKeyFunction() async throws {
        let fake = FakeGemini([(200, #"{"result":{"key":"maps-key"}}"#)])
        let key = try await MapsKey.fetch(idToken: "tok", http: fake)
        #expect(key == "maps-key")
        let r = fake.requests[0]
        #expect(r.url!.absoluteString == "https://us-central1-\(CloudConfig.projectID).cloudfunctions.net/mapsKey")
        #expect(r.httpMethod == "POST")
        #expect(r.value(forHTTPHeaderField: "Authorization") == "Bearer tok")
        #expect(fake.body(0)["data"] is [String: Any])
    }

    @Test func passesTheFunctionsErrorMessageOn() async {
        let fake = FakeGemini([(429, #"{"error":{"status":"RESOURCE_EXHAUSTED","message":"Maps limit reached (per hour)."}}"#)])
        await #expect(throws: CloudError.server(429, "Maps limit reached (per hour).")) {
            _ = try await MapsKey.fetch(idToken: "tok", http: fake)
        }
    }

    @Test func aMissingPersonalKeySendsPeopleToSettings() async {
        let fake = FakeGemini([(400, #"{"error":{"status":"FAILED_PRECONDITION","message":"Set up your API key in Settings first.","details":{"code":"api-key-missing"}}}"#)])
        await #expect(throws: CloudError.server(400, MapsKey.missingKeyMessage)) {
            _ = try await MapsKey.fetch(idToken: "tok", http: fake)
        }
    }

    @Test func aReplayCheckOutageSaysTryAgain() async {
        let fake = FakeGemini([(503, #"{"error":{"status":"UNAVAILABLE","message":"Could not verify this request right now. Please try again.","details":{"code":"APP_CHECK_TRACKING_UNAVAILABLE"}}}"#)])
        await #expect(throws: CloudError.server(503, MapsKey.tryAgainMessage)) {
            _ = try await MapsKey.fetch(idToken: "tok", http: fake)
        }
    }

    @Test func anEmptyKeyIsAnError() async {
        let fake = FakeGemini([(200, #"{"result":{"key":""}}"#)])
        await #expect(throws: CloudError.self) { _ = try await MapsKey.fetch(idToken: "tok", http: fake) }
    }
}
