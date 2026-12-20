// The client's requirements and the AI brief, kept so they outlast the Design with AI sheet, in exactly the web
// app's fields (packages/studio src/crm/requirements.ts there):
//   ClientRecord.requirements   on the client, shared by all of that client's designs (synced)
//   crm.requirements            on the project, for a design with no saved client (and a copy of the client's)
//   crm.aiPlan                  on the "before" design: the customer input, Gemini's brief and the drafted options
//   crm.aiBrief                 on each built option: the brief and the option it was built from
// The project's three live in ProjectCRM.otherFields, so the web app's copies round-trip untouched.

import Foundation

/// The brief and options Gemini drafted, with the customer input they came from (crm.aiPlan).
public struct SavedAIPlan: Codable, Equatable, Sendable {
    public var brief: String
    public var options: [ProposalOption]
    public var input: String
    /// epoch ms
    public var created: Double
    /// how the options were drafted (aiPlan.style); nil on plans from before Dec 2026
    public var style: AIPlanStyle?

    public init(plan: ProposalPlan, input: String, created: Double = Date().timeIntervalSince1970 * 1000) {
        brief = plan.brief
        options = plan.options
        style = plan.style
        self.input = String(input.prefix(ClientRequirements.maxLength))
        self.created = created
    }

    public var plan: ProposalPlan { ProposalPlan(brief: brief, options: options, style: style) }

    private enum CodingKeys: String, CodingKey { case brief, options, input, created, style }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        brief = try c.decode(String.self, forKey: .brief)
        // An option this app can't read (another tier, a missing name) is left out rather than losing the plan.
        options = (try c.decode([LenientOption].self, forKey: .options)).compactMap(\.option)
        input = (try? c.decodeIfPresent(String.self, forKey: .input)) ?? ""
        created = (try? c.decodeIfPresent(Double.self, forKey: .created)) ?? 0
        style = (try? c.decodeIfPresent(AIPlanStyle.self, forKey: .style)) ?? nil
    }
}

/// The brief a built option came from (crm.aiBrief).
public struct SavedAIBrief: Codable, Equatable, Sendable {
    public var brief: String
    public var option: ProposalOption
    /// epoch ms
    public var created: Double
    /// the "before" design it was built from, and the option set there (AIHistory)
    public var sourceId: String?
    public var setId: String?

    public init(brief: String, option: ProposalOption, created: Double = Date().timeIntervalSince1970 * 1000, sourceId: String? = nil, setId: String? = nil) {
        self.brief = brief
        self.option = option
        self.created = created
        self.sourceId = sourceId
        self.setId = setId
    }
}

private struct LenientOption: Decodable {
    let option: ProposalOption?

    private enum CodingKeys: String, CodingKey { case tier, name, summary, scope, budget }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        guard let tierRaw = try? c.decode(String.self, forKey: .tier), let tier = AITier(rawValue: tierRaw),
              let name = try? c.decode(String.self, forKey: .name) else {
            option = nil
            return
        }
        let summary = (try? c.decode(String.self, forKey: .summary)) ?? ""
        let scope = (try? c.decode([JSONValue].self, forKey: .scope))?.compactMap(\.stringValue) ?? []
        let budget = max(0, (try? c.decode(Double.self, forKey: .budget)) ?? 0)
        option = ProposalOption(tier: tier, name: name, summary: summary, scope: scope, budget: budget.isFinite ? budget : 0)
    }
}

public enum ClientRequirements {
    /// Longest requirements text kept (the Firestore rules' limit on a client's requirements).
    public static let maxLength = 20000

    public static func clean(_ text: String) -> String {
        String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(maxLength))
    }

    /// The design's requirements: its client's when it has a saved client with some, else its own.
    public static func requirements(crm: ProjectCRM?, client: ClientRecord?) -> String {
        if let client, client.id == crm?.clientID {
            let fromClient = (client.requirements ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !fromClient.isEmpty { return fromClient }
        }
        return (crm?.otherFields["requirements"]?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The heading the site visit brief goes under (the web app's VISIT_BRIEF_HEADING).
    public static let visitBriefHeading = "From the site visit (reviewed in Landscape Logics Field):"

    /// What Design with AI starts from: the saved requirements, else the design's and the client's notes; with the
    /// open revisions either way, and the newest site visit brief reviewed on the phone (walk and talk notes, sorted)
    /// unless the text already holds it (the web app's aiDialogPrefill).
    public static func prefill(notes: String, crm: ProjectCRM?, client: ClientRecord?, visitBrief: String = "") -> String {
        let revisions = (crm?.revisions ?? []).filter { !$0.done }.map { "- \($0.title)" }.joined(separator: "\n")
        let req = requirements(crm: crm, client: client)
        let base: String
        if !req.isEmpty {
            base = [req, !revisions.isEmpty && !req.contains(revisions) ? revisions : ""].filter { !$0.isEmpty }.joined(separator: "\n\n")
        } else {
            let n = notes.trimmingCharacters(in: .whitespacesAndNewlines)
            let cn = client?.notes.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            base = [n, cn != n ? cn : "", revisions].filter { !$0.isEmpty }.joined(separator: "\n\n")
        }
        let brief = visitBrief.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !brief.isEmpty, !base.contains(brief) else { return base }
        return [base, "\(visitBriefHeading)\n\(brief)"].filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    public static func savedPlan(in crm: ProjectCRM?) -> SavedAIPlan? {
        guard let value = crm?.otherFields["aiPlan"], let plan = decode(SavedAIPlan.self, from: value), !plan.options.isEmpty else { return nil }
        return plan
    }

    public static func savedBrief(in crm: ProjectCRM?) -> SavedAIBrief? {
        guard let value = crm?.otherFields["aiBrief"] else { return nil }
        return decode(SavedAIBrief.self, from: value)
    }

    /// A Codable value as the JSON the web app stores in the project.
    public static func jsonValue<T: Encodable>(_ value: T) -> JSONValue? {
        guard let data = try? JSONEncoder().encode(value) else { return nil }
        return try? JSONDecoder().decode(JSONValue.self, from: data)
    }

    static func decode<T: Decodable>(_ type: T.Type, from value: JSONValue) -> T? {
        guard let data = try? JSONEncoder().encode(value) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
}
