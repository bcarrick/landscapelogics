// What Design with AI made for a design, kept in the design itself so it syncs and outlasts the sheet, in exactly
// the web app's fields (packages/studio src/crm/aiHistory.ts there):
//   crm.aiOptionSets   on the "before" design: every set of proposal options Gemini drafted, newest first, each with
//                      the customer input, the brief, the options (as edited) and the design each built option became
//   crm.aiPlan         the newest set again, in the shape older apps read (SavedAIPlan)
//   crm.aiEdits        on any design: every "Edit this design" request and what Gemini said it did, newest first
// All three live in ProjectCRM.otherFields, so the web app's copies round-trip untouched.

import Foundation

/// An option in a saved set, with the design it was built into (if it was).
public struct AISetOption: Codable, Equatable, Sendable {
    public var tier: AITier
    public var name: String
    public var summary: String
    public var scope: [String]
    public var budget: Double
    public var designId: String?
    public var designName: String?
    /// epoch ms
    public var builtAt: Double?
    /// which idea or plan it belongs to when there are several per tier
    public var group: Int?
    /// picked to show the client
    public var shown: Bool?

    public init(_ o: ProposalOption) {
        tier = o.tier
        name = o.name
        summary = o.summary
        scope = o.scope
        budget = o.budget
        group = o.group
        shown = o.shown == true ? true : nil
    }

    public var option: ProposalOption { ProposalOption(tier: tier, name: name, summary: summary, scope: scope, budget: budget, group: group, shown: shown) }
    public var isBuilt: Bool { !(designId ?? "").isEmpty }

    private enum CodingKeys: String, CodingKey { case tier, name, summary, scope, budget, designId, designName, builtAt, group, shown }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        guard let t = AITier(rawValue: try c.decode(String.self, forKey: .tier)) else {
            throw DecodingError.dataCorruptedError(forKey: .tier, in: c, debugDescription: "Unknown tier")
        }
        tier = t
        name = try c.decode(String.self, forKey: .name)
        summary = (try? c.decodeIfPresent(String.self, forKey: .summary)) ?? ""
        scope = ((try? c.decodeIfPresent([JSONValue].self, forKey: .scope)) ?? []).compactMap(\.stringValue)
        let b: Double = (try? c.decodeIfPresent(Double.self, forKey: .budget)) ?? 0
        budget = b.isFinite ? max(0, b) : 0
        let d: String? = try? c.decodeIfPresent(String.self, forKey: .designId)
        designId = d?.isEmpty == false ? d : nil
        designName = try? c.decodeIfPresent(String.self, forKey: .designName)
        builtAt = try? c.decodeIfPresent(Double.self, forKey: .builtAt)
        let g: Int? = try? c.decodeIfPresent(Int.self, forKey: .group)
        group = (g ?? 0) >= 1 && (g ?? 0) <= 9 ? g : nil
        shown = (try? c.decodeIfPresent(Bool.self, forKey: .shown)) == true ? true : nil
    }
}

/// One set of proposal options Gemini drafted (crm.aiOptionSets).
public struct AIOptionSet: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    /// epoch ms
    public var created: Double
    public var modified: Double
    /// what the designer called it; empty: the date
    public var title: String
    public var input: String
    public var brief: String
    public var options: [AISetOption]
    public var model: String?
    public var style: AIPlanStyle?

    public init(id: String, plan: ProposalPlan, input: String, model: String? = nil, style: AIPlanStyle? = nil, now: Double = Date().timeIntervalSince1970 * 1000) {
        self.id = id
        created = now
        modified = now
        title = ""
        self.input = String(input.prefix(ClientRequirements.maxLength))
        brief = plan.brief
        options = plan.options.prefix(AIHistory.maxOptions).map { AISetOption($0) }
        self.model = model
        self.style = style ?? plan.style
    }

    public var plan: ProposalPlan { ProposalPlan(brief: brief, options: options.map(\.option), style: style) }

    /// Its title, else when it was drafted.
    public var displayTitle: String {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.isEmpty { return t }
        guard created > 0 else { return "Saved options" }
        return Date(timeIntervalSince1970: created / 1000).formatted(.dateTime.month(.abbreviated).day().hour().minute())
    }

    /// "$18,000 to $64,000", one figure, or "" when no option has a budget.
    public var budgetRange: String {
        let b = options.map(\.budget).filter { $0 > 0 }
        guard let lo = b.min(), let hi = b.max() else { return "" }
        return lo == hi ? AIHistory.money(lo) : "\(AIHistory.money(lo)) to \(AIHistory.money(hi))"
    }

    /// Whether the designer picked any options to show the client.
    public var hasClientPicks: Bool { options.contains { $0.shown == true } }

    /// The options the client sees, lowest budget first: only the picked ones when any are picked.
    public var forClient: [(index: Int, option: AISetOption)] {
        let picks = hasClientPicks
        return byBudget.filter { !picks || $0.option.shown == true }
    }

    /// Options lowest budget first (no budget last), with their place in the set.
    public var byBudget: [(index: Int, option: AISetOption)] {
        let order: [AITier: Int] = [.good: 0, .better: 1, .best: 2, .custom: 3]
        return options.enumerated().map { (index: $0.offset, option: $0.element) }.sorted {
            let a = $0.option.budget > 0 ? $0.option.budget : .infinity
            let b = $1.option.budget > 0 ? $1.option.budget : .infinity
            return a != b ? a < b : (order[$0.option.tier] ?? 9) < (order[$1.option.tier] ?? 9)
        }
    }

    private enum CodingKeys: String, CodingKey { case id, created, modified, title, input, brief, options, model, style }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        brief = try c.decode(String.self, forKey: .brief)
        options = Array(((try? c.decode([Lenient<AISetOption>].self, forKey: .options)) ?? []).compactMap(\.value).prefix(AIHistory.maxOptions))
        let made: Double = (try? c.decodeIfPresent(Double.self, forKey: .created)) ?? 0
        created = made.isFinite ? max(0, made) : 0
        let changed: Double = (try? c.decodeIfPresent(Double.self, forKey: .modified)) ?? 0
        modified = changed > 0 && changed.isFinite ? changed : created
        title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? ""
        input = (try? c.decodeIfPresent(String.self, forKey: .input)) ?? ""
        model = try? c.decodeIfPresent(String.self, forKey: .model)
        style = try? c.decodeIfPresent(AIPlanStyle.self, forKey: .style)
        if options.isEmpty || id.isEmpty { throw DecodingError.dataCorruptedError(forKey: .options, in: c, debugDescription: "Empty set") }
    }
}

/// One "Edit this design" request and what came of it (crm.aiEdits).
public struct AIEditRecord: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var created: Double
    public var request: String
    public var summary: String
    public var ok: Bool
    public var model: String?
    /// a saved version of the design from just before the edit (Version history)
    public var versionId: String?

    public init(id: String, created: Double, request: String, summary: String, ok: Bool, model: String? = nil, versionId: String? = nil) {
        self.id = id
        self.created = created
        self.request = request
        self.summary = summary
        self.ok = ok
        self.model = model
        self.versionId = versionId
    }

    private enum CodingKeys: String, CodingKey { case id, created, request, summary, ok, model, versionId }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        request = try c.decode(String.self, forKey: .request)
        if id.isEmpty || request.isEmpty { throw DecodingError.dataCorruptedError(forKey: .request, in: c, debugDescription: "Empty edit") }
        created = (try? c.decodeIfPresent(Double.self, forKey: .created)) ?? 0
        summary = (try? c.decodeIfPresent(String.self, forKey: .summary)) ?? ""
        ok = (try? c.decodeIfPresent(Bool.self, forKey: .ok)) ?? true
        model = try? c.decodeIfPresent(String.self, forKey: .model)
        versionId = try? c.decodeIfPresent(String.self, forKey: .versionId)
    }
}

private struct Lenient<T: Decodable>: Decodable {
    let value: T?
    init(from decoder: Decoder) throws { value = try? T(from: decoder) }
}

public enum AIHistory {
    public static let maxSets = 30
    public static let maxEdits = 60
    static let maxOptions = 16
    /// Options kept in one set (nine drafted, three per tier, plus ideas added to it).
    public static var maxSetOptions: Int { maxOptions }

    public static func money(_ n: Double) -> String { "$" + Int(n.rounded()).formatted(.number.locale(Locale(identifier: "en_US"))) }

    /// The design's sets, newest first. A plan saved only as crm.aiPlan (by an older app) shows as a set of its own.
    public static func sets(in crm: ProjectCRM?) -> [AIOptionSet] {
        var list: [AIOptionSet] = []
        if case .array(let raw)? = crm?.otherFields["aiOptionSets"] {
            list = raw.compactMap { ClientRequirements.decode(AIOptionSet.self, from: $0) }
        }
        if let legacy = legacySet(crm), !list.contains(where: { $0.id == legacy.id || ($0.brief == legacy.brief && $0.created == legacy.created) }) {
            list.append(legacy)
        }
        var seen = Set<String>()
        return list.filter { seen.insert($0.id).inserted }.sorted { $0.created > $1.created }
    }

    private static func legacySet(_ crm: ProjectCRM?) -> AIOptionSet? {
        guard let plan = ClientRequirements.savedPlan(in: crm) else { return nil }
        let setId = crm?.otherFields["aiPlan"]?["setId"]?.stringValue
        let created = plan.created
        var set = AIOptionSet(id: setId?.isEmpty == false ? setId! : "set-\(created > 0 ? String(Int(created)) : "saved")",
                              plan: plan.plan, input: plan.input, style: plan.style, now: created)
        set.modified = created
        return set
    }

    public static func edits(in crm: ProjectCRM?) -> [AIEditRecord] {
        guard case .array(let raw)? = crm?.otherFields["aiEdits"] else { return [] }
        return raw.compactMap { ClientRequirements.decode(AIEditRecord.self, from: $0) }.sorted { $0.created > $1.created }
    }

    /// Writes the sets (newest first, capped) and mirrors the newest as crm.aiPlan for older apps.
    static func write(_ sets: [AIOptionSet], to crm: inout ProjectCRM) {
        let kept = Array(sets.sorted { $0.created > $1.created }.prefix(maxSets))
        crm.otherFields["aiOptionSets"] = .array(kept.compactMap { ClientRequirements.jsonValue($0) })
        if let newest = kept.first, var mirror = ClientRequirements.jsonValue(SavedAIPlan(plan: newest.plan, input: newest.input, created: newest.created)),
           case .object(var o) = mirror {
            o["setId"] = .string(newest.id)
            mirror = .object(o)
            crm.otherFields["aiPlan"] = mirror
        } else {
            crm.otherFields["aiPlan"] = nil
        }
    }

    @discardableResult
    public static func add(_ set: AIOptionSet, to crm: inout ProjectCRM) -> AIOptionSet {
        write([set] + sets(in: crm), to: &crm)
        return set
    }

    /// Keeps the designer's edits; options already built keep their link while their tier and place are unchanged.
    public static func update(_ id: String, plan: ProposalPlan, input: String? = nil, in crm: inout ProjectCRM, now: Double = Date().timeIntervalSince1970 * 1000) {
        var list = sets(in: crm)
        guard let i = list.firstIndex(where: { $0.id == id }) else { return }
        let old = list[i]
        var next = old
        next.modified = now
        next.brief = plan.brief
        if let st = plan.style { next.style = st }
        if let input { next.input = String(input.prefix(ClientRequirements.maxLength)) }
        next.options = plan.options.prefix(maxOptions).enumerated().map { j, o in
            var opt = AISetOption(o)
            if old.options.indices.contains(j), old.options[j].isBuilt, old.options[j].tier == o.tier {
                opt.designId = old.options[j].designId
                opt.designName = old.options[j].designName
                opt.builtAt = old.options[j].builtAt
            }
            return opt
        }
        list[i] = next
        write(list, to: &crm)
    }

    public static func markBuilt(_ id: String, option index: Int, designId: String, designName: String, in crm: inout ProjectCRM,
                                 now: Double = Date().timeIntervalSince1970 * 1000) {
        var list = sets(in: crm)
        guard let i = list.firstIndex(where: { $0.id == id }), list[i].options.indices.contains(index) else { return }
        list[i].options[index].designId = designId
        list[i].options[index].designName = designName
        list[i].options[index].builtAt = now
        list[i].modified = now
        write(list, to: &crm)
    }

    public static func rename(_ id: String, to title: String, in crm: inout ProjectCRM) {
        var list = sets(in: crm)
        guard let i = list.firstIndex(where: { $0.id == id }) else { return }
        list[i].title = String(title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200))
        list[i].modified = Date().timeIntervalSince1970 * 1000
        write(list, to: &crm)
    }

    public static func remove(_ id: String, in crm: inout ProjectCRM) {
        write(sets(in: crm).filter { $0.id != id }, to: &crm)
    }

    public static func addEdit(_ e: AIEditRecord, to crm: inout ProjectCRM) {
        let list = Array(([e] + edits(in: crm).filter { $0.id != e.id }).prefix(maxEdits))
        crm.otherFields["aiEdits"] = .array(list.compactMap { ClientRequirements.jsonValue($0) })
    }

    public static func removeEdit(_ id: String, in crm: inout ProjectCRM) {
        let list = edits(in: crm).filter { $0.id != id }
        crm.otherFields["aiEdits"] = list.isEmpty ? nil : .array(list.compactMap { ClientRequirements.jsonValue($0) })
    }

    /// The history belongs to the design it was made on, not to its copies.
    public static func dropFromCopy(_ crm: inout ProjectCRM) {
        crm.otherFields["aiPlan"] = nil
        crm.otherFields["aiOptionSets"] = nil
        crm.otherFields["aiEdits"] = nil
        crm.otherFields["aiIdeas"] = nil
    }
}
