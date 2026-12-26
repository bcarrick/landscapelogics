// Length formatting and parsing in project units (matches the web app's conventions).

import Foundation

public enum LengthFormat {
    /// "12' 6\"" for imperial, "3.81 m" for metric.
    public static func format(_ meters: Double, units: Units) -> String {
        switch units {
        case .metric:
            return String(format: abs(meters) < 10 ? "%.2f m" : "%.1f m", meters)
        case .imperial:
            let totalIn = (abs(meters) / IN).rounded()
            let ft = Int(totalIn / 12), inch = Int(totalIn.truncatingRemainder(dividingBy: 12))
            let sign = meters < 0 ? "-" : ""
            if ft == 0 { return "\(sign)\(inch)\"" }
            return inch == 0 ? "\(sign)\(ft)'" : "\(sign)\(ft)' \(inch)\""
        }
    }

    /// Parses "12'6\"", "12' 6", "150in", "3.5m", "45cm" or a bare number (project units: feet or meters).
    public static func parse(_ text: String, units: Units) -> Double? {
        var s = text.trimmingCharacters(in: .whitespaces).lowercased()
        guard !s.isEmpty else { return nil }
        s = s.replacingOccurrences(of: "″", with: "\"").replacingOccurrences(of: "′", with: "'").replacingOccurrences(of: "”", with: "\"").replacingOccurrences(of: "’", with: "'")
        func num(_ t: Substring) -> Double? { Double(t.trimmingCharacters(in: .whitespaces)) }
        if s.hasSuffix("mm"), let v = num(s.dropLast(2)) { return v / 1000 }
        if s.hasSuffix("cm"), let v = num(s.dropLast(2)) { return v / 100 }
        if s.hasSuffix("m"), let v = num(s.dropLast(1)) { return v }
        if s.hasSuffix("in"), let v = num(s.dropLast(2)) { return v * IN }
        if s.hasSuffix("ft"), let v = num(s.dropLast(2)) { return v * FT }
        if s.contains("'") || s.contains("\"") {
            let parts = s.split(separator: "'", maxSplits: 1, omittingEmptySubsequences: false)
            var total = 0.0
            if parts.count == 2 {
                guard let f = parts[0].isEmpty ? 0 : num(parts[0]) else { return nil }
                total += f * FT
                let rest = parts[1].replacingOccurrences(of: "\"", with: "").trimmingCharacters(in: .whitespaces)
                if !rest.isEmpty { guard let i = Double(rest) else { return nil }; total += i * IN }
            } else {
                guard let i = num(Substring(s.replacingOccurrences(of: "\"", with: ""))) else { return nil }
                total = i * IN
            }
            return total
        }
        guard let v = Double(s) else { return nil }
        return units == .imperial ? v * FT : v
    }
}
