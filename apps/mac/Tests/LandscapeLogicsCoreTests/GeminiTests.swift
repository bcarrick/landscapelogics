import Foundation
import Testing
@testable import LandscapeLogicsCore

/// Answers designGenerate calls from a script: (status, body) per call, recording each request.
final class FakeGemini: CloudHTTP, @unchecked Sendable {
    var replies: [(Int, String)]
    private(set) var requests: [URLRequest] = []
    init(_ replies: [(Int, String)]) { self.replies = replies }
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        requests.append(request)
        let (status, body) = replies.isEmpty ? (500, "no more replies") : replies.removeFirst()
        return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }
    func body(_ i: Int) -> [String: Any] { (try? JSONSerialization.jsonObject(with: requests[i].httpBody!)) as? [String: Any] ?? [:] }
    func data(_ i: Int) -> [String: Any] { body(i)["data"] as? [String: Any] ?? [:] }
    var models: [String] { requests.indices.map { data($0)["model"] as? String ?? "" } }
}

private func answer(_ json: String) -> (Int, String) {
    let escaped = String(data: try! JSONSerialization.data(withJSONObject: [json], options: []), encoding: .utf8)!.dropFirst().dropLast()
    return (200, #"{"result":{"text":\#(escaped),"model":"m"}}"#)
}

private func freshModels() -> GeminiModels {
    let d = UserDefaults(suiteName: "gemini-tests-\(UUID().uuidString)")!
    return GeminiModels(defaults: d)
}

@Suite struct GeminiTests {
    @Test func requestsGoToTheDesignGenerateFunction() async throws {
        let fake = FakeGemini([answer(#"{"ok":true}"#)])
        let text = try await Gemini.generate(GeminiRequest(model: AIRules.buildModel, system: "rules", schema: ["type": "object"],
                                                           contents: [GeminiContent(role: "user", parts: [.text("hi"), .image(Data([1, 2]), mime: "image/png")])]),
                                             idToken: "tok", http: fake)
        #expect(text == #"{"ok":true}"#)
        let r = fake.requests[0]
        #expect(r.url!.absoluteString == "https://us-central1-\(CloudConfig.projectID).cloudfunctions.net/designGenerate")
        #expect(r.value(forHTTPHeaderField: "Authorization") == "Bearer tok")
        let d = fake.data(0)
        #expect(d["model"] as? String == AIRules.buildModel && d["systemInstruction"] as? String == "rules")
        #expect((d["responseSchema"] as? [String: Any])?["type"] as? String == "object")
        #expect(d["thinking"] as? Bool == true, "the build model thinks LOW")
        let parts = ((d["contents"] as? [[String: Any]])?.first?["parts"] as? [[String: Any]]) ?? []
        #expect(parts.count == 2 && (parts[1]["inlineData"] as? [String: Any])?["data"] as? String == "AQI=")
    }

    @Test func flashLiteAsksForNoThinking() async throws {
        let fake = FakeGemini([answer("{}")])
        _ = try await Gemini.generate(GeminiRequest(model: AIRules.defaultModel, system: "", schema: [:], contents: []), idToken: "t", http: fake)
        #expect(fake.data(0)["thinking"] as? Bool == false)
    }

    @Test func aDailyLimitMovesToTheNextModelAndIsRemembered() async throws {
        let models = freshModels()
        let fake = FakeGemini([
            (429, #"{"error":{"code":429,"message":"You exceeded your current quota. Quota exceeded for metric: generate_content_free_tier_requests, limit: 20, model: x. GenerateRequestsPerDayPerProjectPerModel. Please retry in 3h15m13.06s.","status":"RESOURCE_EXHAUSTED"}}"#),
            answer("{}"),
        ])
        var switched: [String] = []
        let (_, used) = try await models.withFallback(onSwitch: { from, to, why in switched.append("\(from)>\(to):\(why)") }) { model in
            try await Gemini.generate(GeminiRequest(model: model, system: "", schema: [:], contents: []), idToken: "t", http: fake)
        }
        let first = AIRules.defaultModel
        #expect(fake.models.first == first && used != first)
        #expect(switched == ["\(first)>\(used):daily"])
        #expect(!models.order().contains(first), "the used-up model is skipped until it resets")
        let reset = try #require(models.exhaustedUntil()[first]).timeIntervalSinceNow
        #expect(abs(reset - 11713) < 60, "remembered for the 3h15m Google gave")
    }

    @Test func aBriefRateLimitIsWaitedOutOnce() async throws {
        let models = freshModels()
        let fake = FakeGemini([(429, #"{"error":{"code":429,"message":"Resource exhausted. Please retry in 7s.","status":"RESOURCE_EXHAUSTED"}}"#), answer("{}")])
        var slept: [Double] = []
        let (_, used) = try await models.withFallback(sleep: { slept.append($0) }) { model in
            try await Gemini.generate(GeminiRequest(model: model, system: "", schema: [:], contents: []), idToken: "t", http: fake)
        }
        #expect(slept == [7] && used == AIRules.defaultModel && fake.models.count == 2)
    }

    @Test func billingStopsEverything() async throws {
        let models = freshModels()
        let fake = FakeGemini([(400, #"{"error":{"message":"Your prepayment credits are depleted.","status":"FAILED_PRECONDITION"}}"#)])
        await #expect(throws: GeminiError.self) {
            _ = try await models.withFallback { model in try await Gemini.generate(GeminiRequest(model: model, system: "", schema: [:], contents: []), idToken: "t", http: fake) }
        }
        #expect(fake.models.count == 1)
    }

    @Test func errorsAreExplainedWithTheSharedMessages() {
        let e = GeminiError(message: #"[429 too many requests] {"error":{"message":"Quota exceeded. GenerateRequestsPerDayPerProjectPerModel limit: 500. Please retry in 2h0m0s."}}"#, model: "m")
        #expect(e.localizedDescription.hasPrefix("Gemini's daily free limit (500 requests a day) is used up."))
    }

    @Test func promptsComeFromTheSharedRules() {
        #expect(AIRules.designRules.hasPrefix("You are the design assistant inside Landscape Logics"))
        #expect(AIRules.editTools.contains("add_object") && AIRules.reviewPasses == 2)
        let build = AIRules.buildPromptText(instructions: "Add a patio", designText: "D", catalog: "C", prices: "P", budgetNote: "")
        #expect(build.contains("TASK:\nAdd a patio") && build.contains("TOOL REFERENCE (args_json must match these):\nadd_object:"))
        #expect(AIRules.priceList([:]).hasPrefix("PRICE LIST (installed USD, used for the estimate):"))
        #expect(AIRules.catalogDigest(zone: 6).contains("PLANTS (hardy in zone 6)"))
        let plan = ProposalPlan(brief: "B", options: [ProposalOption(tier: .better, name: "Patio Retreat", summary: "S", scope: ["12x16 patio"], budget: 18000)])
        let text = AIRules.optionInstructions(plan: plan, option: plan.options[0], customerInput: "wants shade")
        #expect(text.contains("Option: Patio Retreat (better). S") && text.contains("Target installed cost: about $18,000."))
        #expect(AIRules.isOverBudget(newWork: 11001, budget: 10000) && !AIRules.isOverBudget(newWork: 11000, budget: 10000))
    }

    @Test func plansComeBackInTierOrderWithRisingBudgets() throws {
        let reply = #"{"brief":"B","options":[{"tier":"best","name":"Evening Garden","summary":"S","scope":["fire pit",""],"budget":52000},{"tier":"good","name":"Play Lawn","summary":"S","scope":["lawn"],"budget":"$22,000"},{"tier":"better","name":"Dining Terrace","summary":"S","scope":["patio"],"budget":34000}]}"#
        let r = try #require(AIRules.normalizePlan(reply, tiers: [.good, .better, .best], style: .sizes))
        #expect(r.missing == 0)
        #expect(r.plan.options.map(\.tier) == [.good, .better, .best])
        #expect(r.plan.options.map(\.budget) == [22000, 34000, 52000])
        #expect(r.plan.options[2].scope == ["fire pit"])
        #expect(r.plan.style == .sizes)
        #expect(AIRules.normalizePlan("not json", tiers: [.good], style: .ideas) == nil)
        #expect(AIRules.planRetryText(got: 1, tiers: [.good, .better, .best]).contains("exactly 3"))
        let prompt = AIRules.planPromptText(customerInput: "x", tiers: [.good, .better, .best], budget: nil, zone: nil, prices: "P", designText: "{}", style: .ideas)
        #expect(prompt.contains("3 DIFFERENT design ideas"))
        let saved = SavedAIPlan(plan: r.plan, input: "x", created: 1)
        let back = try JSONDecoder().decode(SavedAIPlan.self, from: JSONEncoder().encode(saved))
        #expect(back.style == .sizes && back.plan.style == .sizes)
    }
}
