// A proposal option as the TV shows it, from the same estimate the Mac and web apps price it with.

import Foundation
import GroundworkCore

public struct ProposalCategory: Identifiable, Equatable, Sendable {
    public var name: String
    public var lines: [Line]
    public var id: String { name }
    public var total: Double { lines.reduce(0) { $0 + $1.total } }

    public struct Line: Identifiable, Equatable, Sendable {
        public var id: String
        public var label: String
        public var quantity: Double
        public var unit: String
        public var unitPrice: Double
        public var total: Double
        public var quantityText: String { "\(quantity.formatted(.number.precision(.fractionLength(0...1)))) \(Self.units[unit] ?? unit)" }
        /// The estimate's short unit names, written out for a homeowner.
        static let units = ["sqft": "sq ft", "lf": "ft", "cuyd": "cu yd", "ea": "each"]
    }
}

public struct ProposalTotals: Equatable, Sendable {
    public var work: Double
    public var includedAddOns: Double
    public var depositPercent: Double
    public init(work: Double, addOns: [ProposalAddOn], depositPercent: Double) {
        self.work = work
        includedAddOns = addOns.filter(\.included).reduce(0) { $0 + $1.price }
        self.depositPercent = max(0, min(100, depositPercent))
    }
    public var grand: Double { work + includedAddOns }
    public var deposit: Double { grand * depositPercent / 100 }
    public var balance: Double { grand - deposit }

    /// The monthly payment on the whole amount, when the proposal offers financing.
    public func monthly(apr: Double, months: Int) -> Double? {
        guard months > 0, grand > 0 else { return nil }
        let r = apr / 1200
        return r <= 0 ? grand / Double(months) : grand * r / (1 - pow(1 + r, -Double(months)))
    }
}

public struct ProposalSheet: Identifiable, Equatable, Sendable {
    public var projectID: String
    public var name: String
    public var tier: String
    public var summary: String
    public var scope: [String]
    public var categories: [ProposalCategory]
    public var addOns: [ProposalAddOn]
    public var totals: ProposalTotals
    public var settings: ProposalSettings?
    public var plantCount: Int
    public var id: String { projectID }

    public init(_ p: Project) {
        projectID = p.id
        let brief = ClientRequirements.savedBrief(in: p.crm)
        let label = (p.crm?.optionLabel ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        name = label.isEmpty ? (brief?.option.name ?? p.name) : label
        tier = brief?.option.tier.rawValue ?? p.crm?.otherFields["optionTier"]?.stringValue ?? ""
        settings = p.crm?.proposal
        summary = settings.map(\.scopeSummary).flatMap { $0.isEmpty ? nil : $0 } ?? brief?.option.summary ?? ""
        scope = brief?.option.scope ?? []
        let lines = SmartData.estimate(p, site: SiteModel(p))
        categories = Self.group(lines)
        addOns = settings?.addOns ?? []
        totals = ProposalTotals(work: lines.reduce(0) { $0 + $1.total }, addOns: addOns, depositPercent: settings?.depositPercent ?? 30)
        plantCount = p.objects.filter { if case .plant = $0 { return !$0.isHidden }; return false }.count
    }

    /// Lines under their categories, in the order the estimate lists them.
    public static func group(_ lines: [EstimateLine]) -> [ProposalCategory] {
        var out: [ProposalCategory] = []
        for l in lines {
            let line = ProposalCategory.Line(id: l.key, label: l.label, quantity: l.qty, unit: l.unit, unitPrice: l.unitPrice, total: l.total)
            if let i = out.firstIndex(where: { $0.name == l.category }) { out[i].lines.append(line) } else { out.append(ProposalCategory(name: l.category, lines: [line])) }
        }
        return out
    }

    public var tierLabel: String { tier.isEmpty ? "Option" : tier.capitalized }

    /// Good, Better, Best, then the rest by price.
    public static func ordered(_ sheets: [ProposalSheet]) -> [ProposalSheet] {
        func rank(_ t: String) -> Int { ["good": 0, "better": 1, "best": 2][t] ?? 3 }
        return sheets.sorted { rank($0.tier) != rank($1.tier) ? rank($0.tier) < rank($1.tier) : $0.totals.grand < $1.totals.grand }
    }
}

/// How two options differ, for the side-by-side view.
public struct ProposalComparison: Equatable, Sendable {
    public struct Row: Identifiable, Equatable, Sendable { public var name: String; public var a: Double; public var b: Double; public var id: String { name } }
    public var rows: [Row]
    public var difference: Double
    public init(_ a: ProposalSheet, _ b: ProposalSheet) {
        var names = a.categories.map(\.name)
        names += b.categories.map(\.name).filter { !names.contains($0) }
        rows = names.map { n in Row(name: n, a: a.categories.first { $0.name == n }?.total ?? 0, b: b.categories.first { $0.name == n }?.total ?? 0) }
        difference = b.totals.grand - a.totals.grand
    }
}
