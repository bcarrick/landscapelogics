// The AI designer's rules, schemas and prompt text: the web app's src/ai/designPrompts.ts, run from
// Resources/web-interop.js, so the Mac sends Gemini word for word what the web app and Landscape Logics for Windows send.

import Foundation

public enum AITier: String, CaseIterable, Sendable, Codable {
    case good, better, best, custom
    public var label: String { rawValue.capitalized }
}

public struct ProposalOption: Equatable, Sendable, Codable, Identifiable {
    public var tier: AITier
    public var name: String
    public var summary: String
    public var scope: [String]
    public var budget: Double
    public var id: String { "\(tier.rawValue)|\(name)" }

    public init(tier: AITier, name: String, summary: String, scope: [String], budget: Double) {
        self.tier = tier
        self.name = name
        self.summary = summary
        self.scope = scope
        self.budget = budget
    }
}

/// How a plan's options relate (designPrompts.ts PlanStyle): a different idea per option at rising budgets, or one
/// design at three sizes, each tier keeping the one below and adding to it.
public enum AIPlanStyle: String, CaseIterable, Sendable, Codable {
    case ideas, sizes
    public var label: String { self == .ideas ? "Different ideas" : "One plan, three sizes" }
    public var help: String {
        self == .ideas ? "A different design idea for each option, at rising budgets" : "One design at three sizes: each tier keeps the one below and adds to it"
    }
}

public struct ProposalPlan: Equatable, Sendable, Codable {
    public var brief: String
    public var options: [ProposalOption]
    /// how the options were drafted; nil on plans from before Dec 2026
    public var style: AIPlanStyle?

    public init(brief: String, options: [ProposalOption], style: AIPlanStyle? = nil) {
        self.brief = brief
        self.options = options
        self.style = style
    }
}

public enum AIRules {
    static var js: WebInterop { .shared }

    private static func string(_ name: String, _ args: [Any] = []) -> String {
        (try? js.invoke(name, args)) as? String ?? ""
    }

    private static func bool(_ name: String, _ message: String) -> Bool {
        (try? js.invoke(name, [message])) as? Bool ?? false
    }

    // MARK: Models

    public static var defaultModel: String { ((try? js.constant("DEFAULT_MODEL")) as? String) ?? "gemini-3.1-flash-lite" }
    public static var fallbackModels: [String] { ((try? js.constant("FALLBACK_MODELS")) as? [String]) ?? [defaultModel] }
    public static var buildModel: String { ((try? js.constant("BUILD_MODEL")) as? String) ?? defaultModel }

    // MARK: Errors (on the error's text, which carries the HTTP status and Google's message)

    public static func isRateLimit(_ message: String) -> Bool { bool("isRateLimit", message) }
    public static func isBillingError(_ message: String) -> Bool { bool("isBillingError", message) }
    public static func isTimeout(_ message: String) -> Bool { bool("isTimeout", message) }
    public static func isUnavailable(_ message: String) -> Bool { bool("isUnavailable", message) }
    public static func isDailyQuota(_ message: String) -> Bool { bool("isDailyQuota", message) }
    public static func retrySeconds(_ message: String) -> Double? { (try? js.invoke("retrySeconds", [message])) as? Double }
    public static func explain(_ message: String, model: String) -> String {
        let text = string("explainAiError", [message, model])
        return text.isEmpty ? message : text
    }

    // MARK: Rules and schemas

    public static var designRules: String { ((try? js.constant("DESIGN_RULES")) as? String) ?? "" }
    public static var planSchema: Any { (try? js.constant("PLAN_SCHEMA")) ?? [String: Any]() }
    public static var batchSchema: Any { (try? js.constant("BATCH_SCHEMA")) ?? [String: Any]() }
    public static var editTools: [String] { ((try? js.constant("EDIT_TOOLS")) as? [String]) ?? [] }
    public static var reviewPasses: Int { ((try? js.constant("REVIEW_PASSES")) as? Int) ?? 2 }

    // MARK: Prompt text

    public static func priceList(_ prices: [String: Double]) -> String { string("priceList", [prices]) }
    public static func catalogDigest(zone: Double?) -> String { string("catalogDigest", [zone.map { $0 as Any } ?? NSNull()]) }

    /// `picks`: idea cards the designer picked (AIIdeas); each steers an option, or all of them the one plan.
    public static func planPromptText(customerInput: String, tiers: [AITier], budget: String?, zone: Double?, prices: String, designText: String, style: AIPlanStyle = .ideas, picks: [DesignIdea] = []) -> String {
        var input: [String: Any] = ["customerInput": customerInput, "tiers": tiers.map(\.rawValue), "style": style.rawValue]
        if !picks.isEmpty { input["picks"] = picks.map { ["name": $0.name, "pitch": $0.pitch, "scope": $0.scope] as [String: Any] } }
        if let budget, !budget.isEmpty { input["budget"] = budget }
        if let zone { input["zone"] = zone }
        return string("planPromptText", [input, prices, designText])
    }

    /// A drafted plan made dependable, as the web app does it (normalizePlan): exactly the requested tiers in order,
    /// budgets rising good to best. `missing` counts the tiers it could not fill; nil when the reply isn't JSON.
    public static func normalizePlan(_ text: String, tiers: [AITier], style: AIPlanStyle) -> (plan: ProposalPlan, missing: Int)? {
        struct Result: Decodable { let plan: ProposalPlan; let missing: [String] }
        let json = string("normalizePlanJson", [text, tiers.map(\.rawValue), style.rawValue])
        guard !json.isEmpty, let r = try? JSONDecoder().decode(Result.self, from: Data(json.utf8)) else { return nil }
        return (r.plan, r.missing.count)
    }

    /// The asking-again note when a plan came back short of options.
    public static func planRetryText(got: Int, tiers: [AITier]) -> String { string("planRetryText", [got, tiers.map(\.rawValue)]) }

    public static func budgetNote(budget: Double, baseline: Double) -> String { string("budgetNote", [budget, baseline]) }

    public static func buildPromptText(instructions: String, designText: String, catalog: String, prices: String, budgetNote: String) -> String {
        string("buildPromptText", [["instructions": instructions, "designText": designText, "catalog": catalog, "prices": prices, "budgetNote": budgetNote]])
    }

    public static func isOverBudget(newWork: Double, budget: Double) -> Bool {
        (try? js.invoke("isOverBudget", [newWork, budget])) as? Bool ?? false
    }

    public static func budgetCheck(newWork: Double, budget: Double, lines: [EstimateLine]) -> String {
        let plain = lines.map { ["label": $0.label, "qty": $0.qty, "unit": $0.unit, "unitPrice": $0.unitPrice, "total": $0.total] as [String: Any] }
        return string("budgetCheck", [newWork, budget, plain])
    }

    public static func reviewPromptText(ran: Int, errors: [String], designText: String, quantitiesText: String, budgetCheck: String) -> String {
        string("reviewPromptText", [["ran": ran, "errors": errors, "designText": designText, "quantitiesText": quantitiesText, "budgetCheck": budgetCheck]])
    }

    public static func editInstructions(_ request: String) -> String { string("editInstructions", [request]) }

    public static func optionInstructions(plan: ProposalPlan, option: ProposalOption, customerInput: String) -> String {
        guard let planJSON = try? JSONSerialization.jsonObject(with: JSONEncoder().encode(plan)),
              let optJSON = try? JSONSerialization.jsonObject(with: JSONEncoder().encode(option)) else { return "" }
        return string("optionInstructions", [planJSON, optJSON, customerInput])
    }
}
