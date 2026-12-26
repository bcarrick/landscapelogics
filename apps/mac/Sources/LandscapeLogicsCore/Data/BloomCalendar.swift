// 4-Season Bloom & Visual Interest Calendar + Monthly Financing Calculator.
// Evaluates every species in a project across all 12 months (bloom periods, fall foliage,
// evergreen winter structure) and computes monthly financing payments for client proposals.

import Foundation

public enum MonthInterestKind: String, Sendable, Equatable {
    case bloom
    case fallColor
    case evergreen
    case foliage
    case dormant
}

public struct BloomCalendarRow: Identifiable, Equatable, Sendable {
    public var id: String { speciesID }
    public var speciesID: String
    public var common: String
    public var botanical: String
    public var qty: Int
    public var foliageHex: String
    public var flowerHex: String?
    public var fallHex: String?
    public var evergreen: Bool
    /// 12 entries (index 0 = Jan ... index 11 = Dec).
    public var months: [MonthInterestKind]

    public func colorHex(forMonthIndex idx: Int) -> String? {
        guard idx >= 0, idx < months.count else { return nil }
        switch months[idx] {
        case .bloom: return flowerHex ?? "#E06D94"
        case .fallColor: return fallHex ?? "#D97724"
        case .evergreen: return foliageHex
        case .foliage: return foliageHex
        case .dormant: return nil
        }
    }
}

public struct BloomCalendarReport: Equatable, Sendable {
    public var rows: [BloomCalendarRow]
    /// Number of distinct species showing bloom/fall/evergreen highlight in each month (12 values).
    public var monthlyHighlightCounts: [Int]
    public var springSpecies: Int
    public var summerSpecies: Int
    public var fallSpecies: Int
    public var winterSpecies: Int
    public var gapMonths: [Int] // 1-based month numbers with 0 highlights
    public var fourSeasonScore: Int // 0...100

    public static let monthShortNames = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
}

public enum BloomCalendar {
    public static func compute(_ project: Project) -> BloomCalendarReport {
        var counts: [String: Int] = [:]
        for case .plant(let p) in project.objects where p.hidden != true {
            counts[p.species, default: 0] += 1
        }
        let cat = Catalog.shared
        var rows: [BloomCalendarRow] = []

        for (speciesID, qty) in counts {
            guard let def = cat.plant(speciesID) else { continue }
            let bloomSet = Set(def.bloom ?? [])
            var months: [MonthInterestKind] = []
            for m in 1...12 {
                if bloomSet.contains(m) {
                    months.append(.bloom)
                } else if (m == 10 || m == 11), def.fall != nil {
                    months.append(.fallColor)
                } else if def.evergreen {
                    months.append((m == 12 || m == 1 || m == 2) ? .evergreen : .foliage)
                } else if m >= 4 && m <= 9 {
                    months.append(.foliage)
                } else {
                    months.append(.dormant)
                }
            }
            rows.append(BloomCalendarRow(
                speciesID: speciesID,
                common: def.common,
                botanical: def.botanical,
                qty: qty,
                foliageHex: def.foliage,
                flowerHex: def.flower,
                fallHex: def.fall,
                evergreen: def.evergreen,
                months: months
            ))
        }

        // Sort by earliest bloom month, then evergreen, then alphabetical
        rows.sort { lhs, rhs in
            let lb = lhs.months.firstIndex(of: .bloom) ?? (lhs.evergreen ? 13 : 14)
            let rb = rhs.months.firstIndex(of: .bloom) ?? (rhs.evergreen ? 13 : 14)
            if lb != rb { return lb < rb }
            return lhs.common.localizedCaseInsensitiveCompare(rhs.common) == .orderedAscending
        }

        var monthly = Array(repeating: 0, count: 12)
        var spring = 0, summer = 0, fall = 0, winter = 0
        for row in rows {
            for m in 0..<12 {
                let k = row.months[m]
                if k == .bloom || k == .fallColor || k == .evergreen {
                    monthly[m] += 1
                }
            }
            if row.months[2...4].contains(where: { $0 == .bloom }) { spring += 1 }
            if row.months[5...7].contains(where: { $0 == .bloom }) { summer += 1 }
            if row.months[8...10].contains(where: { $0 == .bloom || $0 == .fallColor }) { fall += 1 }
            if row.evergreen || row.months[11] == .bloom || row.months[0] == .bloom || row.months[1] == .bloom { winter += 1 }
        }

        let gaps = (0..<12).compactMap { monthly[$0] == 0 ? $0 + 1 : nil }
        let coveredMonths = 12 - gaps.count
        let seasonsCovered = [spring, summer, fall, winter].filter { $0 > 0 }.count
        let score = rows.isEmpty ? 0 : min(100, Int((Double(coveredMonths) / 12.0 * 60.0 + Double(seasonsCovered) / 4.0 * 40.0).rounded()))

        return BloomCalendarReport(
            rows: rows,
            monthlyHighlightCounts: monthly,
            springSpecies: spring,
            summerSpecies: summer,
            fallSpecies: fall,
            winterSpecies: winter,
            gapMonths: gaps,
            fourSeasonScore: score
        )
    }
}

// MARK: - Monthly Financing Calculator

public enum FinancingCalculator {
    /// Standard amortized monthly payment (USD). Handles 0% APR cleanly.
    public static func monthlyPayment(principal: Double, aprPercent: Double, termMonths: Int) -> Double {
        let p = max(0, principal)
        let n = max(1, termMonths)
        guard p > 0 else { return 0 }
        let r = max(0, aprPercent) / 100.0 / 12.0
        if r < 1e-7 { return p / Double(n) }
        let factor = pow(1.0 + r, Double(n))
        return p * (r * factor) / max(1e-9, factor - 1.0)
    }

    public static func formattedMonthly(principal: Double, aprPercent: Double, termMonths: Int) -> String {
        let pmt = monthlyPayment(principal: principal, aprPercent: aprPercent, termMonths: termMonths)
        let f = NumberFormatter()
        f.numberStyle = .currency
        f.currencyCode = "USD"
        f.maximumFractionDigits = 0
        let amt = f.string(from: NSNumber(value: ceil(pmt))) ?? "$\(Int(ceil(pmt)))"
        return "\(amt)/mo"
    }
}
