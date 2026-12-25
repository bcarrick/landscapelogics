import Foundation

enum ProposalMath {
    struct Line: Equatable, Sendable {
        var category: String
        var label: String
        var qty: Double
        var unit: String
        var unitPrice: Double
        var total: Double { (qty * unitPrice * 100).rounded() / 100 }
    }

    struct Totals: Equatable, Sendable {
        var subtotal: Double
        var addOns: Double
        var depositPercent: Double
        var deposit: Double
        var grand: Double
    }

    static func money(_ value: Double) -> String {
        let f = NumberFormatter()
        f.numberStyle = .currency
        f.currencyCode = "USD"
        f.maximumFractionDigits = value.rounded() == value ? 0 : 2
        return f.string(from: NSNumber(value: value)) ?? "$\(Int(value.rounded()))"
    }

    static func lines(from project: [String: Any], prices: [String: Double] = [:]) -> [Line] {
        let objects = project["objects"] as? [[String: Any]] ?? []
        var plants = 0.0
        var hardscape = 0.0
        var walls = 0.0
        var lights = 0.0
        for o in objects {
            let type = o["type"] as? String ?? ""
            switch type {
            case "plant": plants += 1
            case "hardscape", "deck", "path": hardscape += area(o)
            case "wall", "fence": walls += length(o)
            case "light": lights += 1
            default: break
            }
        }
        var out: [Line] = []
        if plants > 0 {
            let unit = prices["plant:medium"] ?? 85
            out.append(Line(category: "Plants", label: "Installed plants", qty: plants, unit: "ea", unitPrice: unit))
        }
        if hardscape > 0 {
            let unit = prices["hardscape:paver"] ?? 28
            out.append(Line(category: "Hardscape", label: "Paved and deck area", qty: (hardscape * 10).rounded() / 10, unit: "m²", unitPrice: unit))
        }
        if walls > 0 {
            let unit = prices["wall:fence"] ?? 95
            out.append(Line(category: "Walls & fences", label: "Linear enclosure", qty: (walls * 10).rounded() / 10, unit: "m", unitPrice: unit))
        }
        if lights > 0 {
            let unit = prices["light:fixture"] ?? 220
            out.append(Line(category: "Lighting", label: "Landscape fixtures", qty: lights, unit: "ea", unitPrice: unit))
        }
        if let extras = ((project["crm"] as? [String: Any])?["optionalAddOns"] as? [[String: Any]]) {
            for extra in extras where (extra["selected"] as? Bool) == true {
                out.append(Line(category: "Add-ons", label: extra["label"] as? String ?? "Add-on", qty: 1, unit: "ea", unitPrice: extra["price"] as? Double ?? 0))
            }
        }
        return out
    }

    static func totals(lines: [Line], depositPercent: Double) -> Totals {
        let addOns = lines.filter { $0.category == "Add-ons" }.reduce(0) { $0 + $1.total }
        let subtotal = lines.filter { $0.category != "Add-ons" }.reduce(0) { $0 + $1.total }
        let grand = ((subtotal + addOns) * 100).rounded() / 100
        let deposit = ((grand * depositPercent / 100) * 100).rounded() / 100
        return Totals(subtotal: subtotal, addOns: addOns, depositPercent: depositPercent, deposit: deposit, grand: grand)
    }

    static func optionTotal(share: HomeownerShare, option: ShareOption, fallback: Double) -> Double {
        if share.showPrices, let total = option.total { return total }
        return fallback
    }

    private static func area(_ o: [String: Any]) -> Double {
        if let w = o["width"] as? Double, let d = o["depth"] as? Double { return abs(w * d) }
        if let pts = o["points"] as? [[Double]], pts.count >= 3 { return polygonArea(pts) }
        return 0
    }

    private static func length(_ o: [String: Any]) -> Double {
        if let pts = o["points"] as? [[Double]], pts.count >= 2 {
            var n = 0.0
            for i in 1..<pts.count {
                let dx = pts[i][0] - pts[i - 1][0]
                let dy = pts[i][1] - pts[i - 1][1]
                n += (dx * dx + dy * dy).squareRoot()
            }
            return n
        }
        return (o["length"] as? Double) ?? 0
    }

    private static func polygonArea(_ pts: [[Double]]) -> Double {
        var a = 0.0
        for i in 0..<pts.count {
            let j = (i + 1) % pts.count
            guard pts[i].count >= 2, pts[j].count >= 2 else { continue }
            a += pts[i][0] * pts[j][1] - pts[j][0] * pts[i][1]
        }
        return abs(a) / 2
    }
}
