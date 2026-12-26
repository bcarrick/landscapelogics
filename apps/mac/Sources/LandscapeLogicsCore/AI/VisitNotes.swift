// The site visit brief reviewed in Landscape Logics Field, sorted for the client's requirements, as the web app reads it
// (packages/studio/src/crm/visitNotes.ts there).
//
// The phone's summarizeNotes brief sorts the walk and talk notes under fixed headings with short dash lines, and keeps
// "Photo 3" on a line about the third photo of the visit (numbered from 1 in the order taken). A design imported from
// the visit keeps those photos in the same order (fieldVisit.photoIds), so a number finds its picture again.
//
// The phone saves briefs on the Landscape Logics project picked there. A design imported from that visit is its own
// project (fieldVisit.linkedProjectId names the picked one), so it reads both: its own briefs, and the linked project's
// briefs for this visit.

import Foundation

public enum VisitNotes {
    /// The brief's headings, in the order the AI writes them.
    public static let headings = ["Client wishes", "Problems on site", "Keep as is", "Measurements", "Open questions"]

    public struct Line: Equatable, Sendable {
        public let text: String
        /// Photo numbers the line names, from 1, in the order named.
        public let photos: [Int]
        public init(text: String, photos: [Int]) {
            self.text = text
            self.photos = photos
        }
    }

    public struct Section: Equatable, Sendable {
        /// One of `headings`, another heading the brief used, or "" for lines before any heading.
        public let heading: String
        public var lines: [Line]
        public init(heading: String, lines: [Line]) {
            self.heading = heading
            self.lines = lines
        }
    }

    /// Where a design's briefs are saved: its own project, and the phone's linked project for its visit.
    public struct Source: Equatable, Sendable {
        public let projectID: String
        /// Only briefs for this visit count (set for the linked project, which may hold other visits' briefs).
        public let visitID: String?
        public init(projectID: String, visitID: String? = nil) {
            self.projectID = projectID
            self.visitID = visitID
        }
    }

    private static func regex(_ pattern: String) -> NSRegularExpression {
        // The patterns are fixed and tested, so a bad one is a programming error.
        try! NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    }

    private static let bullet = regex(#"^\s*(?:[-–—•*]|\d+[.)])\s+"#)
    private static let hashes = regex(#"^\s*#{1,6}\s*"#)
    private static let hashesMarked = regex(#"^\s*#{1,6}\s"#)
    private static let boldMarked = regex(#"^\s*(\*\*|__).+(\*\*|__)\s*:?\s*$"#)
    private static let count = regex(#"\s*\(\d+\)$"#)
    // A dash makes a range only when it has no spaces ("Photos 1-3"), so "Photo 2 - 12 ft" stays photo 2.
    private static let photoList = regex(#"\bphotos?\s*#?\s*(\d+(?:(?:\s*(?:,|&|\band\b|\bto\b)\s*|[-–—])#?\d+)*)"#)
    private static let listSeparator = regex(#"\s*(?:,|&|\band\b)\s*"#)
    private static let range = regex(#"^#?(\d+)(?:\s*\bto\b\s*|[-–—])#?(\d+)$"#)

    private static func matches(_ re: NSRegularExpression, _ s: String) -> Bool {
        re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil
    }

    private static func replacing(_ re: NSRegularExpression, in s: String, with t: String = "") -> String {
        re.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: t)
    }

    private static func heading(_ line: String) -> String? {
        var bare = replacing(hashes, in: line)
        bare = bare.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "__", with: "")
            .trimmingCharacters(in: .whitespaces)
        if bare.hasSuffix(":") { bare.removeLast() }
        bare = replacing(count, in: bare).trimmingCharacters(in: .whitespaces)
        guard !bare.isEmpty else { return nil }
        if let known = headings.first(where: { $0.lowercased() == bare.lowercased() }) { return known }
        // Another short title line written as a heading ("Notes:", "## Access") counts too; plain sentences don't.
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        let marked = matches(hashesMarked, line) || trimmed.hasSuffix(":") || matches(boldMarked, line)
        let sentence = bare.hasSuffix(".") || bare.hasSuffix("!") || bare.hasSuffix("?")
        return marked && bare.count <= 40 && !sentence ? bare : nil
    }

    /// The photo numbers a line names: "Photo 3", "photo #3", "Photos 2 and 4", "Photos 2, 3 & 5", "(photos 1–3)".
    public static func photoNumbers(_ line: String) -> [Int] {
        var out: [Int] = []
        func add(_ n: Int) {
            if n > 0, n <= 999, !out.contains(n) { out.append(n) }
        }
        let ns = line as NSString
        for m in photoList.matches(in: line, range: NSRange(location: 0, length: ns.length)) {
            let list = ns.substring(with: m.range(at: 1))
            let parts = replacing(listSeparator, in: list, with: "\u{1F}").split(separator: "\u{1F}").map(String.init)
            for part in parts {
                let p = part.trimmingCharacters(in: .whitespaces)
                let pn = p as NSString
                if let r = range.firstMatch(in: p, range: NSRange(location: 0, length: pn.length)),
                   let a = Int(pn.substring(with: r.range(at: 1))), let b = Int(pn.substring(with: r.range(at: 2))) {
                    if b >= a, b - a <= 50 { for n in a...b { add(n) } } else { add(a); add(b) }
                } else if let n = Int(p.replacingOccurrences(of: "#", with: "")) {
                    add(n)
                }
            }
        }
        return out
    }

    /// The brief sorted into its headings, each line with the photos it names. Empty headings are dropped.
    public static func parse(_ text: String) -> [Section] {
        var sections: [Section] = []
        var current: Int?
        for raw in text.components(separatedBy: .newlines) {
            guard !raw.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
            let isBullet = matches(bullet, raw)
            if !isBullet, let h = heading(raw) {
                if let i = sections.firstIndex(where: { $0.heading == h }) {
                    current = i
                } else {
                    sections.append(Section(heading: h, lines: []))
                    current = sections.count - 1
                }
                continue
            }
            let lineText = replacing(bullet, in: raw).trimmingCharacters(in: .whitespaces)
            guard !lineText.isEmpty else { continue }
            if current == nil {
                sections.append(Section(heading: "", lines: []))
                current = sections.count - 1
            }
            sections[current!].lines.append(Line(text: lineText, photos: photoNumbers(lineText)))
        }
        return sections.filter { !$0.lines.isEmpty }
    }

    /// The imported photo id for a photo number in the brief (from 1), or nil if the design has no such photo.
    public static func photoID(forNumber n: Int, origin: FieldVisitOrigin?) -> String? {
        let ids = origin?.photoIds ?? []
        return n >= 1 && n <= ids.count ? ids[n - 1] : nil
    }

    public static func sources(projectID: String, fieldVisit: FieldVisitOrigin?) -> [Source] {
        var out = projectID.isEmpty ? [] : [Source(projectID: projectID)]
        if let fv = fieldVisit, !fv.linkedProjectId.isEmpty, fv.linkedProjectId != projectID, !fv.visitId.isEmpty {
            out.append(Source(projectID: fv.linkedProjectId, visitID: fv.visitId))
        }
        return out
    }

    /// The briefs from each source that count for the design, newest first, each once.
    public static func merge(_ lists: [(source: Source, items: [FieldSummary])]) -> [FieldSummary] {
        var byID: [String: FieldSummary] = [:]
        for (source, items) in lists {
            for it in items {
                if let visit = source.visitID, it.visitId != visit { continue }
                if let existing = byID[it.id] {
                    switch (existing.reviewedAt, it.reviewedAt) {
                    case (_, nil): continue
                    case (nil, _): byID[it.id] = it
                    case let (old?, new?) where new > old: byID[it.id] = it
                    default: continue
                    }
                } else {
                    byID[it.id] = it
                }
            }
        }
        return FieldSummaries.sorted(Array(byID.values))
    }
}
