// Design with AI on the TV, step for step the Mac's AIDesigner (and the web's src/ai/gemini.ts): the live designGenerate
// function plans options, then returns batches of edits that the shared design tools apply to a copy of the design.
// The function itself sends each request to Gemini or to the account's own endpoint, as AI routing in the account says.

import Foundation
import GroundworkCore
import ShowroomScene

public enum DesignEvent: Equatable, Sendable {
    case edit(tool: String, count: Int)
    case note(String)
    case problem(String)
}

public struct DesignAgent: Sendable {
    public typealias Report = @Sendable (DesignEvent) async -> Void
    let http: any CloudHTTP
    let token: @Sendable () async throws -> String

    public init(http: any CloudHTTP, token: @escaping @Sendable () async throws -> String) {
        self.http = http
        self.token = token
    }

    private struct Batch: Decodable {
        struct Action: Decodable { let tool: String; let args_json: String? }
        let actions: [Action]?
        let done: Bool?
        let summary: String?
    }

    private func planImage(_ p: Project) -> [GeminiPart] {
        guard let image = PropertyImages.plan(p, size: CGSize(width: 1024, height: 1024), ruler: true), let jpeg = ImageCoding.jpeg(image, quality: 0.85) else { return [] }
        return [.image(jpeg, mime: "image/jpeg")]
    }

    private func ask(_ contents: [GeminiContent], schema: @escaping @Sendable () -> Any, prefer: String? = nil, report: Report? = nil) async throws -> (String, String) {
        let notes = NoteBox()
        let answer = try await GeminiModels.shared.withFallback(prefer: prefer, onSwitch: { from, to, why in
            notes.add("\(from) \(why == .daily ? "reached its daily limit" : why == .timeout ? "ran out of time" : "is busy"); continuing with \(to).")
        }, onWait: { model, seconds in notes.add("\(model) is busy; trying again in \(seconds) s.") }) { model in
            for n in notes.take() { await report?(.note(n)) }
            return try await Gemini.generate(GeminiRequest(model: model, system: AIRules.designRules, schema: schema(), contents: contents),
                                             idToken: try await token(), appCheckToken: await AppCheck.limitedUseToken(http: http), http: http)
        }
        return answer
    }

    /// The brief and the options, with the site photo the person picked beside the plan.
    public func plan(_ p: Project, input: String, photo: Data?, tiers: [AITier], budget: String?, style: AIPlanStyle) async throws -> (plan: ProposalPlan, model: String) {
        var copy = p
        let design = try AgentTools.run("get_design", args: .object([:]), project: &copy).text
        var parts: [GeminiPart] = [.text(AIRules.planPromptText(customerInput: input, tiers: tiers, budget: budget, zone: p.site.zone,
                                                                prices: AIRules.priceList(p.prices), designText: design, style: style))]
        let plan = planImage(p)
        if !plan.isEmpty { parts += [.text("Site plan with the aerial photo:")] + plan }
        if let photo { parts += [.text("Photo of the site today:"), .image(photo, mime: "image/jpeg")] }
        let first = [GeminiContent(role: "user", parts: parts)]
        func normalized(_ contents: [GeminiContent]) async throws -> (text: String, model: String, plan: ProposalPlan?, missing: Int) {
            let (text, model) = try await ask(contents, schema: { AIRules.planSchema })
            let n = AIRules.normalizePlan(text, tiers: tiers, style: style)
            return (text, model, n?.plan, n?.missing ?? tiers.count)
        }
        var got = try await normalized(first)
        if got.missing > 0 {
            let have = got.plan?.options.count ?? 0
            let retry = first + [GeminiContent(role: "model", parts: [.text(got.text)]), GeminiContent(role: "user", parts: [.text(AIRules.planRetryText(got: have, tiers: tiers))])]
            if let again = try? await normalized(retry), (again.plan?.options.count ?? 0) > have { got = again }
        }
        guard let made = got.plan, !made.options.isEmpty else { throw StudioError.message("The AI returned no options. Add more detail to the brief and try again.") }
        return (made, got.model)
    }

    static func estimate(_ p: Project) -> (total: Double, lines: [EstimateLine]) {
        let lines = SmartData.estimate(p, site: SiteModel(p))
        return (lines.reduce(0) { $0 + $1.total }, lines)
    }

    /// Applies one reply's edits. Reading tools and anything outside the edit list are refused.
    static func apply(_ reply: String, to p: inout Project, allowed: Set<String>) throws -> (ran: Int, errors: [String], done: Bool, summary: String, tools: [String]) {
        guard let out = try? JSONDecoder().decode(Batch.self, from: Data(reply.utf8)) else { throw StudioError.message("The AI’s answer wasn’t the expected list of edits. Try again.") }
        var errors: [String] = [], tools: [String] = []
        let actions = out.actions ?? []
        for (i, a) in actions.enumerated() {
            guard allowed.contains(a.tool) else { errors.append("#\(i + 1) \(a.tool): \(a.tool) is not allowed in a batch"); continue }
            guard let args = try? JSONDecoder().decode(JSONValue.self, from: Data((a.args_json ?? "{}").utf8)) else {
                errors.append("#\(i + 1) \(a.tool): args_json is not valid JSON"); continue
            }
            do {
                _ = try AgentTools.run(a.tool, args: args, project: &p)
                tools.append(a.tool)
            } catch { errors.append("#\(i + 1) \(a.tool): \(error.localizedDescription)") }
        }
        return (actions.count, errors, out.done ?? false, out.summary ?? "", tools)
    }

    /// Builds one option on `p` and returns it with what the AI says it made.
    public func build(_ start: Project, instructions: String, photo: Data?, budget: Double, report: @escaping Report) async throws -> (project: Project, summary: String, model: String) {
        var p = start, history: [GeminiContent] = [], model = ""
        let baseline = Self.estimate(p).total, budget = max(0, budget), allowed = Set(AIRules.editTools), reviews = AIRules.reviewPasses
        let design = try AgentTools.run("get_design", args: .object([:]), project: &p).text
        var message: [GeminiPart] = [.text(AIRules.buildPromptText(instructions: instructions, designText: design, catalog: AIRules.catalogDigest(zone: p.site.zone),
                                                                   prices: AIRules.priceList(p.prices), budgetNote: AIRules.budgetNote(budget: budget, baseline: baseline)))]
        message += planImage(p)
        if let photo { message += [.text("Photo of the site today:"), .image(photo, mime: "image/jpeg")] }
        var summary = "", newWork = 0.0
        let last = reviews + (budget > 0 ? 2 : 0)
        for round in 0...last {
            try Task.checkCancellation()
            await report(.note(round == 0 ? "Laying out the design" : "Checking the design, pass \(round)"))
            let user = GeminiContent(role: "user", parts: message)
            let (reply, used) = try await ask(history + [user], schema: { AIRules.batchSchema }, prefer: round == 0 ? AIRules.buildModel : nil, report: report)
            history += [user, GeminiContent(role: "model", parts: [.text(reply)])]
            if round == 0 { model = used }
            let ran = try Self.apply(reply, to: &p, allowed: allowed)
            if !ran.summary.isEmpty { summary = ran.summary }
            for (tool, group) in Dictionary(grouping: ran.tools, by: { $0 }).sorted(by: { $0.key < $1.key }) { await report(.edit(tool: tool, count: group.count)) }
            if !ran.errors.isEmpty { await report(.problem("\(ran.errors.count) of \(ran.ran) edits need another try")) }
            let est = Self.estimate(p)
            newWork = est.total - baseline
            let over = AIRules.isOverBudget(newWork: newWork, budget: budget)
            if !over && ((ran.done && ran.errors.isEmpty) || round >= reviews || ran.ran == 0) { break }
            if round == last { break }
            if over { await report(.note("New work comes to \(Money.whole(newWork)), over the \(Money.whole(budget)) target; trimming")) }
            let now = try AgentTools.run("get_design", args: .object([:]), project: &p).text
            let quantities = try AgentTools.run("get_quantities", args: .object([:]), project: &p).text
            message = [.text(AIRules.reviewPromptText(ran: ran.ran, errors: ran.errors, designText: now, quantitiesText: quantities,
                                                      budgetCheck: AIRules.budgetCheck(newWork: newWork, budget: budget, lines: est.lines)))] + planImage(p)
        }
        // An answer with no usable edits would otherwise be saved as an option that looks just like the yard today.
        guard p.objects != start.objects || p.terrain != start.terrain else { throw StudioError.message("The AI made no changes to the design. Try again with more detail.") }
        let cost = budget > 0 ? " Estimated new work: \(Money.whole(newWork)) (target \(Money.whole(budget)))." : ""
        return (p, (summary.isEmpty ? "Done." : summary) + cost, model)
    }
}

private final class NoteBox: @unchecked Sendable {
    private let lock = NSLock()
    private var notes: [String] = []
    func add(_ s: String) { lock.withLock { notes.append(s) } }
    func take() -> [String] { lock.withLock { defer { notes = [] }; return notes } }
}
