import Foundation
import Testing
@testable import LandscapeLogicsCore

struct CloudAIRoutingPreferencesTests {
    @Test func nothingSavedMeansEveryFeatureOnGemini() {
        let p = AIRoutingPreferences.parse(nil)
        #expect(p == AIRoutingPreferences.defaults)
        #expect(AIFeature.allCases.map(\.rawValue) == ["designGenerate", "summarizeNotes", "leadRead", "leadDraft", "leadReplyDraft"])
        for f in AIFeature.allCases {
            #expect(p.route(f).route == .gemini)
            #expect(p.route(f).geminiModel == "auto")
        }
        #expect(p.fallbackToGemini && p.localReasoningEffort == .low && p.localTimeoutMs == 45_000)
        #expect(p.route(.designGenerate).localModel == "big" && p.route(.summarizeNotes).localModel == "fast")
    }

    @Test func badStoredValuesFallBackOneFieldAtATime() {
        let p = AIRoutingPreferences.parse([
            "fallbackToGemini": .bool(false),
            "localTimeoutMs": .number(1),
            "localReasoningEffort": .string("xhigh"),
            "modified": .number(42),
            "features": .object([
                "designGenerate": .object(["route": .string("local"), "geminiModel": .string("gpt-5"), "localModel": .string("muse-glimmer-1.5")]),
                "leadRead": .object(["route": .string("nowhere"), "localModel": .string("has space")]),
            ]),
        ])
        #expect(!p.fallbackToGemini)
        #expect(p.localTimeoutMs == 5_000)
        #expect(p.localReasoningEffort == .low)
        #expect(p.modified == 42)
        #expect(p.route(.designGenerate) == AIFeatureRoute(route: .local, geminiModel: "auto", localModel: "muse-glimmer-1.5"))
        #expect(p.route(.leadRead) == AIFeatureRoute(route: .gemini, geminiModel: "auto", localModel: "fast"))
        #expect(AIRoutingPreferences.parse(["localTimeoutMs": .number(1e9)]).localTimeoutMs == 120_000)
    }

    @Test func writeSendsExactlyTheRuleFieldsWithANewerModified() {
        let p = AIRoutingPreferences.defaults.with(.summarizeNotes, route: .local, localModel: "qwen3.8-27b")
        let f = p.firestoreFields(previousModified: 5_000_000_000_000, now: Date(timeIntervalSince1970: 1))
        #expect(Set(f.keys) == ["schemaVersion", "fallbackToGemini", "localTimeoutMs", "localReasoningEffort", "features", "modified"])
        #expect(f["schemaVersion"] as? Int == 1)
        #expect(f["localTimeoutMs"] as? Int == 45_000)
        #expect(f["localReasoningEffort"] as? String == "low")
        #expect(f["modified"] as? Double == 5_000_000_000_001)
        let rows = f["features"] as? [String: Any] ?? [:]
        #expect(Set(rows.keys) == Set(AIFeature.allCases.map(\.rawValue)))
        let summary = rows["summarizeNotes"] as? [String: Any] ?? [:]
        #expect(Set(summary.keys) == ["route", "geminiModel", "localModel"])
        #expect(summary["route"] as? String == "local" && summary["localModel"] as? String == "qwen3.8-27b")
    }

    @Test func localModelNamesAndTimeoutsMatchTheServer() {
        #expect(CloudAIRoutingPreferences.isValidLocalModel("big"))
        #expect(CloudAIRoutingPreferences.isValidLocalModel("org/qwen3.8-27b:q4@main"))
        #expect(!CloudAIRoutingPreferences.isValidLocalModel(""))
        #expect(!CloudAIRoutingPreferences.isValidLocalModel("has space"))
        #expect(!CloudAIRoutingPreferences.isValidLocalModel("-leading"))
        #expect(!CloudAIRoutingPreferences.isValidLocalModel(String(repeating: "x", count: 201)))
        #expect(CloudAIRoutingPreferences.localTimeout(for: .designGenerate, timeoutMs: 45_000) == 45_000)
        #expect(CloudAIRoutingPreferences.localTimeout(for: .summarizeNotes, timeoutMs: 45_000) == 25_000)
        #expect(CloudAIRoutingPreferences.localTimeout(for: .leadDraft, timeoutMs: 120_000) == 90_000)
        #expect(CloudAIRoutingPreferences.localTimeout(for: .leadRead, timeoutMs: 120_000) == 60_000)
        #expect(CloudAIRoutingPreferences.localModelChoices(discovered: [], current: "big") == ["big", "muse-glimmer-1.5", "qwen3.8-27b", "fast"])
        #expect(CloudAIRoutingPreferences.localModelChoices(discovered: ["a"], current: "custom") == ["custom", "a"])
    }

    @Test func roundTripsThroughFirestore() async throws {
        let fs = ShareFirestore()
        #expect(try await CloudAIRoutingPreferences.read(uid: "alice", idToken: "t", http: fs) == .defaults)
        let next = AIRoutingPreferences.defaults
            .with(.designGenerate, route: .local, localModel: "muse-glimmer-1.5")
            .with(.leadRead, geminiModel: "gemini-3.8-flash")
        let saved = try await CloudAIRoutingPreferences.write(next, uid: "alice", idToken: "t", http: fs, now: Date(timeIntervalSince1970: 1_700_000_000))
        #expect(saved.modified == 1_700_000_000_000)
        let stored = try #require(fs.plain("users/alice/preferences/aiRouting"))
        #expect(stored["localTimeoutMs"] as? Double == 45_000)
        let back = try await CloudAIRoutingPreferences.read(uid: "alice", idToken: "t", http: fs)
        #expect(back.route(.designGenerate) == AIFeatureRoute(route: .local, geminiModel: "auto", localModel: "muse-glimmer-1.5"))
        #expect(back.route(.leadRead).geminiModel == "gemini-3.8-flash")
        // A second save at an earlier clock still moves modified forward.
        let again = try await CloudAIRoutingPreferences.write(back.with(.leadRead, route: .local), uid: "alice", idToken: "t", http: fs, now: Date(timeIntervalSince1970: 1))
        #expect(again.modified == 1_700_000_000_001)
    }

    @Test func endpointCallsUseTheCallableProtocolAndNeverReturnTheKey() async throws {
        let fake = FakeGemini([(200, #"{"result":{"configured":true,"baseUrl":"https://llm.example.com/v1","keySet":true,"last4":"9876"}}"#)])
        let status = try await AILocalEndpoint.save(baseUrl: " https://llm.example.com/v1 ", apiKey: "sk-local-9876", idToken: "tok", appCheckToken: nil, http: fake)
        #expect(status == AILocalEndpointStatus(configured: true, baseUrl: "https://llm.example.com/v1", keySet: true, last4: "9876"))
        let r = fake.requests[0]
        #expect(r.url!.absoluteString == "https://us-central1-\(CloudConfig.projectID).cloudfunctions.net/setAiLocalConfig")
        #expect(r.value(forHTTPHeaderField: "Authorization") == "Bearer tok")
        #expect(fake.data(0)["baseUrl"] as? String == "https://llm.example.com/v1")
        #expect(fake.data(0)["apiKey"] as? String == "sk-local-9876")

        let keep = FakeGemini([(200, #"{"result":{"configured":true,"baseUrl":"https://b.example.com","keySet":true,"last4":"9876"}}"#)])
        _ = try await AILocalEndpoint.save(baseUrl: "https://b.example.com", apiKey: nil, idToken: "tok", appCheckToken: nil, http: keep)
        #expect(keep.data(0)["apiKey"] == nil)

        let none = FakeGemini([(200, #"{"result":{"configured":false,"baseUrl":null,"keySet":false,"last4":null}}"#)])
        #expect(try await AILocalEndpoint.clear(idToken: "tok", appCheckToken: nil, http: none) == .none)
        #expect(none.requests[0].url!.lastPathComponent == "clearAiLocalConfig")
    }

    @Test func aMissingSlotSaysWhoToAsk() async {
        let fake = FakeGemini([(400, #"{"error":{"status":"FAILED_PRECONDITION","message":"no slot","details":{"code":"ai-local-slot-missing"}}}"#)])
        await #expect(throws: CloudError.server(400, AILocalEndpoint.slotMissingMessage)) {
            _ = try await AILocalEndpoint.save(baseUrl: "https://llm.example.com", apiKey: nil, idToken: "tok", appCheckToken: nil, http: fake)
        }
        let refused = FakeGemini([(400, #"{"error":{"status":"INVALID_ARGUMENT","message":"The address must start with https://."}}"#)])
        await #expect(throws: CloudError.server(400, "The address must start with https://.")) {
            _ = try await AILocalEndpoint.save(baseUrl: "http://x", apiKey: nil, idToken: "tok", appCheckToken: nil, http: refused)
        }
    }

    @Test func testResultsReadModelsAndLatency() async throws {
        let fake = FakeGemini([(200, #"{"result":{"local":{"configured":true,"reachable":true,"models":["big","fast"],"modelsLatencyMs":120,"chat":{"ok":true,"model":"big","latencyMs":1834,"jsonOk":true}},"gemini":{"ok":true,"model":"gemini-3.1-flash-lite","latencyMs":640,"jsonOk":true}}}"#)])
        let t = try await AILocalEndpoint.test(idToken: "tok", appCheckToken: nil, http: fake)
        #expect(fake.requests[0].url!.lastPathComponent == "testAiRouting")
        #expect(fake.data(0)["compare"] as? Bool == true)
        #expect(t.localConfigured && t.models == ["big", "fast"] && t.modelsLatencyMs == 120)
        #expect(t.local?.ok == true && t.local?.model == "big" && t.local?.latencyMs == 1834)
        #expect(t.gemini?.latencyMs == 640)
        #expect(AIRoutingTestResult.formatMs(640) == "640 ms")
        #expect(AIRoutingTestResult.formatMs(1834) == "1.8 s")
        #expect(AIRoutingTestResult.formatMs(45_000) == "45 s")
    }

    @Test func addressHints() {
        #expect(AILocalEndpoint.addressProblem("https://llm.example.com/v1") == nil)
        #expect(AILocalEndpoint.addressProblem("https://studio.tail1234.ts.net/v1") == nil)
        for bad in ["", "http://llm.example.com/v1", "https://localhost:4000/v1", "https://mac-studio.local/v1", "https://192.168.1.10/v1",
                    "https://172.20.0.1/v1", "https://169.254.169.254", "https://metadata.google.internal", "https://mac-studio/v1", "https://llm.example.com/v1?x=1"] {
            #expect(AILocalEndpoint.addressProblem(bad) != nil, "\(bad)")
        }
    }

    @Test func settingsAreLimitedToOneAccount() {
        #expect(CloudAIRoutingPreferences.settingsEmail == "brett.carrick@gmail.com")
        #expect(CloudAIRoutingPreferences.canConfigure(email: "brett.carrick@gmail.com"))
        #expect(CloudAIRoutingPreferences.canConfigure(email: "Brett.Carrick@Gmail.com"))
        #expect(!CloudAIRoutingPreferences.canConfigure(email: "armstrongpropertycareco@gmail.com"))
        #expect(!CloudAIRoutingPreferences.canConfigure(email: nil))
    }

    @Test func geminiModelsMatchTheServerAllowlist() throws {
        // apps/mac/Tests/LandscapeLogicsCoreTests → apps/web/functions/src/model.ts
        let here = URL(fileURLWithPath: #filePath)
        let model = here.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("web/functions/src/model.ts")
        let text = try String(contentsOf: model, encoding: .utf8)
        let line = try #require(text.components(separatedBy: "\n").first { $0.contains("export const DESIGN_MODELS") })
        let listed = line.components(separatedBy: "'").enumerated().filter { $0.offset % 2 == 1 }.map(\.element)
        #expect(listed == CloudAIRoutingPreferences.geminiModels)
    }
}
