// AI-built design options shown as instances of the property they came from: the web app's
// packages/studio src/crm/projectStacks.ts. A design that Design with AI built is a copy of a "before" design
// (crm.aiBrief.sourceId on the copy, crm.aiOptionSets[].options[].designId on the before). The Projects grid shows
// the before and its options as one stacked card that fans out.

import Foundation

public enum ProjectStacks {
    public struct Member: Equatable, Sendable {
        public var id: String
        public var name: String
        /// the design this one was built from
        public var stackOf: String?
        /// good, better, best or custom
        public var tier: String?

        public init(id: String, name: String, stackOf: String? = nil, tier: String? = nil) {
            self.id = id
            self.name = name
            self.stackOf = stackOf
            self.tier = tier
        }
    }

    public enum Item: Equatable, Sendable {
        case single(String)
        /// a design and the AI options built from it, Good, Better, Best
        case stack(root: String, options: [String])
    }

    /// The design a project was built from by Design with AI.
    public static func source(of project: Project) -> String? {
        guard let src = ClientRequirements.savedBrief(in: project.crm)?.sourceId, !src.isEmpty, src != project.id else { return nil }
        return src
    }

    /// For many projects at once: each AI-built design's "before", also for options built before the copy named it
    /// (found through the before's saved option sets).
    public static func links(_ projects: [Project]) -> [String: String] {
        var out: [String: String] = [:]
        for p in projects {
            for set in AIHistory.sets(in: p.crm) {
                for o in set.options { if let d = o.designId, !d.isEmpty, d != p.id { out[d] = p.id } }
            }
        }
        for p in projects { if let s = source(of: p) { out[p.id] = s } }
        return out
    }

    static func tierRank(_ t: String?) -> Int {
        switch t { case "good": 0; case "better": 1; case "best": 2; default: 3 }
    }

    /// Groups a sorted, filtered list into cards: a design with AI options built from it becomes one stack, placed
    /// where its first member falls; everything else stays single. An option built from another option joins the stack
    /// at the top, and an option whose before isn't in the list stands alone.
    public static func group(_ sorted: [Member]) -> [Item] {
        var byID: [String: Member] = [:]
        for m in sorted where byID[m.id] == nil { byID[m.id] = m }
        func root(_ m: Member) -> String {
            var seen: Set<String> = [m.id]
            var at = m
            while let up = at.stackOf, let parent = byID[up] {
                if !seen.insert(up).inserted { return m.id } // a loop: leave them single
                at = parent
            }
            return at.id
        }
        var roots: [String: String] = [:]
        var options: [String: [Member]] = [:]
        for m in sorted {
            let r = root(m)
            roots[m.id] = r
            if r != m.id { options[r, default: []].append(m) }
        }
        var out: [Item] = []
        var placed = Set<String>()
        for m in sorted {
            let r = roots[m.id] ?? m.id
            guard let opts = options[r] else {
                out.append(.single(m.id))
                continue
            }
            guard placed.insert(r).inserted else { continue }
            let ordered = opts.sorted {
                let a = tierRank($0.tier), b = tierRank($1.tier)
                return a != b ? a < b : $0.name.localizedStandardCompare($1.name) == .orderedAscending
            }
            out.append(.stack(root: r, options: ordered.map(\.id)))
        }
        return out
    }

    /// "3 AI options"
    public static func countLabel(_ n: Int) -> String { "\(n) AI option\(n == 1 ? "" : "s")" }
}
