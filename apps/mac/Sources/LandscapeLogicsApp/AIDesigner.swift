// The in-app AI designer, step for step the web app's src/ai/gemini.ts (planProposals, runDesignAgent), with the
// same rules and prompts (AIRules, from the web app's designPrompts.ts) and the same design tools the connector
// uses (AgentHost), run on one project window:
//   1. planProposals: the customer's wishes plus the "before" design and plan image → a brief and options.
//   2. runDesignAgent: Gemini returns the whole ordered list of edits in one reply; the app runs them, then sends
//      one review (errors, quantities, a fresh plan image) for corrections, plus budget passes while over budget.

import Foundation
import LandscapeLogicsCore

@MainActor
enum AIDesigner {
    enum Event {
        case tool(String, JSONValue)
        case toolFailed(String, String)
        case text(String)
    }

    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    static var http: CloudHTTP = URLSessionHTTP()
    static var models: GeminiModels { .shared }
    /// The signed-in session's ID token: the designGenerate function only answers people on the access list.
    private static func idToken() async throws -> String {
        guard AccountStore.shared.isSignedIn else {
            throw Failure(message: "Sign in with Google to use the AI designer.")
        }
        return try await AccountStore.shared.validSession().idToken
    }

    /// The model that answered the most recent request.
    private(set) static var lastModel: String?

    // MARK: - Tools on the window

    private static func tool(_ name: String, _ args: [String: JSONValue] = [:], on editor: EditorHandle) async throws -> AgentResult {
        try await AgentHost.perform(name, args: .object(args), on: editor, actor: "AI")
    }

    private static func planImage(_ editor: EditorHandle) async -> [GeminiPart] {
        guard let r = try? await tool("render_plan", ["width": .number(1024), "height": .number(1024)], on: editor), let image = r.image else { return [] }
        return [.image(image, mime: r.imageMime)]
    }

    private static func estimate(_ editor: EditorHandle) -> (total: Double, lines: [EstimateLine]) {
        let p = editor.project()
        let lines = SmartData.estimate(p, site: SiteModel(p))
        return (lines.reduce(0) { $0 + $1.total }, lines)
    }

    private static func prices(_ editor: EditorHandle) -> String { AIRules.priceList(editor.project().prices) }

    // MARK: - 1. Proposal planning

    /// The answer is normalized as on the web (exactly the requested tiers, in order, budgets rising good to best), and
    /// a short answer is asked for once more.
    static func planProposals(on editor: EditorHandle, customerInput: String, tiers: [AITier], budget: String?, style: AIPlanStyle = .ideas, picks: [DesignIdea] = [], perTier: Int = 1) async throws -> ProposalPlan {
        let project = editor.project()
        let design = try await tool("get_design", on: editor)
        var parts: [GeminiPart] = [.text(AIRules.planPromptText(customerInput: customerInput, tiers: tiers, budget: budget, zone: project.site.zone,
                                                                prices: prices(editor), designText: design.text, style: style, picks: picks, perTier: perTier))]
        let image = await planImage(editor)
        if !image.isEmpty { parts += [.text("Site plan with the aerial photo:")] + image }
        let first = [GeminiContent(role: "user", parts: parts)]
        func ask(_ contents: [GeminiContent]) async throws -> (text: String, plan: ProposalPlan?, missing: Int) {
            let (text, model) = try await models.withFallback { model in
                try await Gemini.generate(GeminiRequest(model: model, system: AIRules.designRules, schema: AIRules.planSchema, contents: contents), idToken: try await idToken(), appCheckToken: await AppCheck.limitedUseToken(http: http), http: http)
            }
            lastModel = model
            let normalized = AIRules.normalizePlan(text, tiers: tiers, style: style, perTier: perTier)
            return (text, normalized?.plan, normalized?.missing ?? tiers.count)
        }
        var got = try await ask(first)
        if got.missing > 0 {
            let have = got.plan?.options.count ?? 0
            let retry = first + [GeminiContent(role: "model", parts: [.text(got.text)]), GeminiContent(role: "user", parts: [.text(AIRules.planRetryText(got: have, tiers: tiers, perTier: perTier))])]
            if let again = try? await ask(retry), (again.plan?.options.count ?? 0) > have { got = again }
        }
        guard let plan = got.plan, !plan.options.isEmpty else {
            throw Failure(message: "Gemini returned no options. Try adding more detail to the customer input.")
        }
        return plan
    }

    /// The design summary the starter ideas read (what the yard has and lacks). A local call, no AI.
    static func designSummary(on editor: EditorHandle) async -> String {
        (try? await tool("get_design", on: editor).text) ?? ""
    }

    /// Fresh idea cards for this property (the web app's suggestIdeas), from one quick request on the default
    /// model. Nothing in the design changes. Ideas named in `avoid` aren't repeated.
    static func suggestIdeas(on editor: EditorHandle, customerInput: String, budget: String?, avoid: [String]) async throws -> [DesignIdea] {
        let project = editor.project()
        let design = try await tool("get_design", on: editor)
        let prompt = AIIdeas.promptText(customerInput: customerInput, budget: budget, zone: project.site.zone, avoid: avoid, prices: prices(editor), designText: design.text)
        let contents = [GeminiContent(role: "user", parts: [.text(prompt)])]
        let (text, model) = try await models.withFallback { model in
            try await Gemini.generate(GeminiRequest(model: model, system: AIRules.designRules, schema: AIIdeas.schema, contents: contents), idToken: try await idToken(), appCheckToken: await AppCheck.limitedUseToken(http: http), http: http)
        }
        lastModel = model
        let ideas = AIIdeas.normalize(text, avoid: avoid)
        guard !ideas.isEmpty else { throw Failure(message: "Gemini sent no usable ideas. Try again.") }
        return ideas
    }

    // MARK: - 2. Design agent (batched edits)

    private struct Batch: Decodable {
        struct Action: Decodable { let tool: String; let args_json: String? }
        let actions: [Action]?
        let done: Bool?
        let summary: String?
    }

    private static func usd(_ n: Double) -> String { "$" + Int(n.rounded()).formatted() }

    /// Builds or edits the design in `editor` with Gemini in a few batched requests. Returns its summary.
    static func runDesignAgent(on editor: EditorHandle, instructions: String, budget: Double? = nil, maxReviews: Int? = nil,
                               onEvent: @escaping (Event) -> Void) async throws -> String {
        var history: [GeminiContent] = []
        // Send on the first model with quota left; the conversation carries over to the next model if needed.
        func send(_ parts: [GeminiPart], prefer: String?) async throws -> String {
            let user = GeminiContent(role: "user", parts: parts)
            let (text, model) = try await models.withFallback(
                prefer: prefer,
                onSwitch: { from, to, why in
                    onEvent(.text("\(from) \(why == .daily ? "reached its daily limit" : why == .timeout ? "ran out of time on this request" : "is busy right now"); continuing with \(to)."))
                },
                onWait: { model, secs in onEvent(.text("\(model) is busy or rate-limited; retrying in \(secs) s…")) }
            ) { model in
                try await Gemini.generate(GeminiRequest(model: model, system: AIRules.designRules, schema: AIRules.batchSchema, contents: history + [user]), idToken: try await idToken(), appCheckToken: await AppCheck.limitedUseToken(http: http), http: http)
            }
            history += [user, GeminiContent(role: "model", parts: [.text(text)])]
            lastModel = model
            return text
        }

        let reviews = maxReviews ?? AIRules.reviewPasses
        let editTools = Set(AIRules.editTools)
        // The budget is for the new work only: whatever the "before" already estimates is the baseline.
        let baseline = estimate(editor).total
        let budget = max(0, budget ?? 0)
        onEvent(.tool("get_design", .object([:])))
        let design = try await tool("get_design", on: editor)
        onEvent(.tool("render_plan", .object([:])))
        var msg: [GeminiPart] = [.text(AIRules.buildPromptText(instructions: instructions, designText: design.text,
                                                               catalog: AIRules.catalogDigest(zone: editor.project().site.zone),
                                                               prices: prices(editor), budgetNote: AIRules.budgetNote(budget: budget, baseline: baseline)))]
        msg += await planImage(editor)

        var summary = ""
        let maxRounds = reviews + (budget > 0 ? 2 : 0)
        var newWork = 0.0
        for round in 0...maxRounds {
            try Task.checkCancellation()
            onEvent(.text(round == 0 ? "Planning the full build…" : "Reviewing the result (pass \(round))…"))
            // Round 0 lays out the whole design: give it the stronger model. Corrections stay on the default.
            let reply = try await send(msg, prefer: round == 0 ? AIRules.buildModel : nil)
            if round == 0 { onEvent(.text("Layout by \(lastModel ?? "?").")) }
            guard let out = try? JSONDecoder().decode(Batch.self, from: Data(reply.utf8)) else { throw Failure(message: "Gemini's answer wasn't the expected list of edits.") }
            if let s = out.summary, !s.isEmpty { summary = s }
            var errors: [String] = []
            let actions = out.actions ?? []
            for (i, a) in actions.enumerated() {
                try Task.checkCancellation()
                guard let args = try? JSONDecoder().decode(JSONValue.self, from: Data((a.args_json ?? "{}").utf8)) else {
                    errors.append("#\(i + 1) \(a.tool): args_json is not valid JSON")
                    continue
                }
                onEvent(.tool(a.tool, args))
                do {
                    guard editTools.contains(a.tool) else { throw Failure(message: "\(a.tool) is not allowed in a batch") }
                    _ = try await AgentHost.perform(a.tool, args: args, on: editor, actor: "AI")
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    errors.append("#\(i + 1) \(a.tool): \(error.localizedDescription)")
                    onEvent(.toolFailed(a.tool, error.localizedDescription))
                }
            }
            let est = estimate(editor)
            newWork = est.total - baseline
            let over = AIRules.isOverBudget(newWork: newWork, budget: budget)
            if !over && (((out.done ?? false) && errors.isEmpty) || round >= reviews || actions.isEmpty) { break }
            if round == maxRounds { break }
            if over { onEvent(.text("New work estimates \(usd(newWork)), over the \(usd(budget)) target; asking for cuts.")) }
            let check = AIRules.budgetCheck(newWork: newWork, budget: budget, lines: est.lines)
            onEvent(.tool("get_quantities", .object([:])))
            let now = try await tool("get_design", on: editor), qty = try await tool("get_quantities", on: editor)
            msg = [.text(AIRules.reviewPromptText(ran: actions.count, errors: errors, designText: now.text, quantitiesText: qty.text, budgetCheck: check))]
            msg += await planImage(editor)
        }
        // The model's own cost claims are guesses; report the real estimate.
        let cost = budget > 0 ? " Estimated new work: \(usd(newWork)) (target \(usd(budget)))." : ""
        return (summary.isEmpty ? "Done." : summary) + cost
    }
}
