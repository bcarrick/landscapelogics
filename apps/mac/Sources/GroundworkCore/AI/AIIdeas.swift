// Idea cards for AI proposal options: the web app's src/ai/ideas.ts, run from Resources/web-interop.js, so the Mac's
// options form offers the same ideas the web app and Landscape Logics for Windows do:
//   starters      instant ideas with no AI call, from what the design has and lacks and the client's words
//   promptText    the quick Gemini request for fresh ideas made for this property (schema → normalize)
//   option(from:) an idea added to a set as one more option (Custom tier), with no AI call
// The newest batch of AI ideas is kept on the design as crm.aiIdeas, so reopening shows them with no new call.

import Foundation

public struct DesignIdea: Equatable, Sendable, Codable, Identifiable {
    public var id: String
    public var emoji: String
    public var name: String
    /// one sentence for the client
    public var pitch: String
    /// why it suits this yard
    public var why: String?
    public var scope: [String]
    /// rough installed cost in USD
    public var budget: Double
    /// "starter" (instant, from the app) or "ai" (Gemini made it for this property)
    public var source: String

    public var isFresh: Bool { source == "ai" }

    public init(id: String, emoji: String, name: String, pitch: String, why: String? = nil, scope: [String], budget: Double, source: String) {
        self.id = id
        self.emoji = emoji
        self.name = name
        self.pitch = pitch
        self.why = why
        self.scope = scope
        self.budget = budget
        self.source = source
    }
}

public enum AIIdeas {
    static var js: WebInterop { .shared }

    private static func string(_ name: String, _ args: [Any] = []) -> String {
        (try? js.invoke(name, args)) as? String ?? ""
    }

    private static func ideas(_ json: String) -> [DesignIdea] {
        guard !json.isEmpty, let list = try? JSONDecoder().decode([DesignIdea].self, from: Data(json.utf8)) else { return [] }
        return list
    }

    /// Ideas kept longer than this (ms) are asked for again when the form opens.
    public static let freshForMs: Double = 3 * 24 * 3600 * 1000
    public static let maxSaved = 18

    public static var schema: Any { (try? js.constant("IDEAS_SCHEMA")) ?? [String: Any]() }

    /// Up to `max` ideas for this yard with no AI call, strongest first (designText is a get_design summary).
    public static func starters(designText: String, customerInput: String, max: Int = 6) -> [DesignIdea] {
        ideas(string("starterIdeasJson", [designText, customerInput, max]))
    }

    /// A Gemini ideas reply made safe to show; empty when it isn't JSON or holds nothing usable.
    public static func normalize(_ text: String, avoid: [String]) -> [DesignIdea] {
        ideas(string("normalizeIdeasJson", [text, avoid]))
    }

    public static func promptText(customerInput: String, budget: String?, zone: Double?, avoid: [String], prices: String, designText: String) -> String {
        var input: [String: Any] = ["customerInput": customerInput, "avoid": avoid]
        if let budget, !budget.isEmpty { input["budget"] = budget }
        if let zone { input["zone"] = zone }
        let layout = string("siteLayoutText", [designText])
        return string("ideasPromptText", [input, prices, designText, layout])
    }

    /// An idea as one more option of a set, as it is (no AI call), on the Custom tier.
    public static func option(from idea: DesignIdea) -> ProposalOption {
        ProposalOption(tier: .custom, name: idea.name, summary: idea.pitch, scope: idea.scope, budget: idea.budget)
    }

    // MARK: Quick wishes (one tap adds a line to the customer input)

    public struct Vibe: Hashable, Sendable, Identifiable {
        public let label: String
        public let text: String
        public var id: String { label }
    }

    public static var vibes: [Vibe] {
        guard let list = (try? js.constant("VIBES")) as? [[String: Any]] else { return [] }
        return list.compactMap { v in
            guard let label = v["label"] as? String, let text = v["text"] as? String else { return nil }
            return Vibe(label: label, text: text)
        }
    }

    public static func hasVibe(_ input: String, _ text: String) -> Bool {
        (try? js.invoke("hasVibe", [input, text])) as? Bool ?? false
    }

    /// The input with the wish added on its own line, or taken out again.
    public static func toggleVibe(_ input: String, _ text: String) -> String {
        (try? js.invoke("toggleVibe", [input, text])) as? String ?? input
    }

    // MARK: Kept on the design (crm.aiIdeas, as the web app's readSavedIdeas / writeSavedIdeas)

    private struct Saved: Codable {
        var created: Double
        var ideas: [DesignIdea]
    }

    /// The AI ideas kept on a design and when they were made (epoch ms), or nil.
    public static func saved(in crm: ProjectCRM?) -> (created: Double, ideas: [DesignIdea])? {
        guard let raw = crm?.otherFields["aiIdeas"], let s = ClientRequirements.decode(Saved.self, from: raw), !s.ideas.isEmpty else { return nil }
        return (s.created, s.ideas)
    }

    /// Keeps the newest AI ideas on the design (newest first, no repeats, capped); starters aren't kept.
    public static func save(_ list: [DesignIdea], in crm: inout ProjectCRM, now: Double = Date().timeIntervalSince1970 * 1000) {
        var seen = Set<String>()
        let kept = Array(list.filter { $0.isFresh && seen.insert($0.id).inserted }.prefix(maxSaved))
        crm.otherFields["aiIdeas"] = kept.isEmpty ? nil : ClientRequirements.jsonValue(Saved(created: now, ideas: kept))
    }
}
