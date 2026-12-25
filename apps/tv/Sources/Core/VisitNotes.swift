import Foundation

enum VisitNotes {
    static let headings = ["Client wishes", "Problems on site", "Keep as is", "Measurements", "Open questions"]

    struct Line: Equatable, Sendable {
        var text: String
        var photos: [Int]
    }

    struct Section: Equatable, Sendable {
        var heading: String
        var lines: [Line]
    }

    static func photoNumbers(_ line: String) -> [Int] {
        var out: [Int] = []
        func add(_ n: Int) {
            if n > 0, n <= 999, !out.contains(n) { out.append(n) }
        }
        let pattern = try! NSRegularExpression(pattern: #"\bphotos?\s*#?\s*(\d+(?:(?:\s*(?:,|&|\band\b|\bto\b)\s*|[-–—])#?\d+)*)"#, options: [.caseInsensitive])
        let ns = line as NSString
        for m in pattern.matches(in: line, range: NSRange(location: 0, length: ns.length)) {
            let list = ns.substring(with: m.range(at: 1))
            let parts = list.replacingOccurrences(of: #"\s*(?:,|&|\band\b)\s*"#, with: "\u{1F}", options: .regularExpression)
                .split(separator: "\u{1F}").map(String.init)
            for part in parts {
                let p = part.trimmingCharacters(in: .whitespaces)
                if let r = p.range(of: #"^#?(\d+)(?:\s*\bto\b\s*|[-–—])#?(\d+)$"#, options: .regularExpression) {
                    let nums = p[r].split { !$0.isNumber }.compactMap { Int($0) }
                    if nums.count == 2, nums[1] >= nums[0], nums[1] - nums[0] <= 50 {
                        for n in nums[0]...nums[1] { add(n) }
                    } else if let a = nums.first {
                        add(a)
                    }
                } else if let n = Int(p.replacingOccurrences(of: "#", with: "")) {
                    add(n)
                }
            }
        }
        return out
    }

    static func parse(_ text: String) -> [Section] {
        var sections: [Section] = []
        var current: Int?
        let bullet = try! NSRegularExpression(pattern: #"^\s*(?:[-–—•*]|\d+[.)])\s+"#)
        for raw in text.components(separatedBy: .newlines) {
            guard !raw.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
            let ns = raw as NSString
            let isBullet = bullet.firstMatch(in: raw, range: NSRange(location: 0, length: ns.length)) != nil
            if !isBullet, let h = heading(raw) {
                if let i = sections.firstIndex(where: { $0.heading == h }) {
                    current = i
                } else {
                    sections.append(Section(heading: h, lines: []))
                    current = sections.count - 1
                }
                continue
            }
            let lineText = bullet.stringByReplacingMatches(in: raw, range: NSRange(location: 0, length: ns.length), withTemplate: "")
                .trimmingCharacters(in: .whitespaces)
            guard !lineText.isEmpty else { continue }
            if current == nil {
                sections.append(Section(heading: "", lines: []))
                current = sections.count - 1
            }
            sections[current!].lines.append(Line(text: lineText, photos: photoNumbers(lineText)))
        }
        return sections.filter { !$0.lines.isEmpty }
    }

    static func photoID(forNumber n: Int, photoIds: [String]) -> String? {
        n >= 1 && n <= photoIds.count ? photoIds[n - 1] : nil
    }

    private static func heading(_ line: String) -> String? {
        var bare = line.replacingOccurrences(of: #"^\s*#{1,6}\s*"#, with: "", options: .regularExpression)
        bare = bare.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "__", with: "")
            .trimmingCharacters(in: .whitespaces)
        if bare.hasSuffix(":") { bare.removeLast() }
        bare = bare.replacingOccurrences(of: #"\s*\(\d+\)$"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        guard !bare.isEmpty else { return nil }
        if let known = headings.first(where: { $0.lowercased() == bare.lowercased() }) { return known }
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        let marked = line.range(of: #"^\s*#{1,6}\s"#, options: .regularExpression) != nil || trimmed.hasSuffix(":")
        let sentence = bare.hasSuffix(".") || bare.hasSuffix("!") || bare.hasSuffix("?")
        return marked && bare.count <= 40 && !sentence ? bare : nil
    }
}
