// Which building a capture is about, and whether the evidence says it is the typed address.

import Foundation

public struct TargetChoice {
    public var outline: [Vec2]?
    public var tags: [String: String] = [:]
    public var record: BuildingRecord?
    /// Index of the OpenStreetMap building used, if any.
    public var osmIndex: Int?
    public var method: String
    public var note: String?
}

extension PropertyCapture {
    /// Picks the target building. Order: a point picked on the map; the building record with the typed
    /// address; the building containing (or nearest to) the geocoded point.
    public static func chooseTarget(address: String, pick: Vec2?, osm: [([Vec2], [String: String])], records: [(BuildingRecord, [Vec2])]) -> TargetChoice {
        let typed = ParsedAddress(address)
        func near(_ p: Vec2, _ list: [[Vec2]], within: Double) -> Int? {
            if let i = list.firstIndex(where: { Polygon.contains($0, p) }) { return i }
            let best = list.indices.min { Polygon.distanceToPolyline(p, list[$0], closed: true) < Polygon.distanceToPolyline(p, list[$1], closed: true) }
            return best.flatMap { Polygon.distanceToPolyline(p, list[$0], closed: true) <= within ? $0 : nil }
        }
        func osmFor(_ outline: [Vec2]) -> Int? {
            let c = Polygon.centroid(outline)
            return osm.firstIndex { Polygon.contains($0.0, c) }
        }
        var choice = TargetChoice(method: "")
        func take(record i: Int) {
            choice.record = records[i].0
            choice.outline = records[i].1
            if let o = osmFor(records[i].1) { choice.osmIndex = o; choice.tags = osm[o].1 }
        }
        func take(osm i: Int) {
            choice.osmIndex = i
            choice.outline = osm[i].0
            choice.tags = osm[i].1
            let c = Polygon.centroid(osm[i].0)
            if let r = records.firstIndex(where: { Polygon.contains($0.1, c) }) { choice.record = records[r].0 }
        }

        if let p = pick {
            choice.method = "picked on the map"
            if let i = near(p, records.map(\.1), within: 15) { take(record: i) } else if let i = near(p, osm.map(\.0), within: 15) { take(osm: i) }
            return choice
        }
        if typed.number != nil, let i = records.firstIndex(where: { $0.0.address.map { ParsedAddress($0).same(typed) } ?? false }) {
            take(record: i)
            choice.method = "building record with this address (USA Structures)"
            return choice
        }
        let origin = Vec2(0, 0)
        if let i = near(origin, osm.map(\.0), within: 35) {
            take(osm: i)
        } else if let i = near(origin, records.map(\.1), within: 35) {
            take(record: i)
        }
        choice.method = choice.outline == nil ? "geocoded point (no building found)" : "nearest building to the geocoded address"
        if let n = typed.number, !records.isEmpty {
            let sameStreet = records.compactMap(\.0.address).filter { ParsedAddress($0).sameStreet(typed) }
            let numbers = sameStreet.compactMap { ParsedAddress($0).number }.sorted { (Int($0) ?? 0) < (Int($1) ?? 0) }
            if !numbers.isEmpty {
                choice.note = "No building record near here has the number \(n) on \(typed.street?.capitalized ?? "this street"); nearby buildings on that street are numbered \(numbers.prefix(10).joined(separator: ", ")). Images aim at the building nearest to the geocoded address\(choice.record?.address.map { " (\($0))" } ?? ""). Check that it is the right house, or pick it on the map."
            }
        }
        return choice
    }

    /// Weighs the building record, the parcel and house numbers read in photos.
    public static func judge(_ c: AddressCheck, typed: String) -> AddressCheck {
        var c = c
        let t = ParsedAddress(typed)
        guard let n = t.number else {
            c.verdict = .unverified
            c.summary = "No house number was typed, so the address couldn't be checked."
            return c
        }
        var lines: [String] = []
        let recordSame = c.recordAddress.map { ParsedAddress($0).same(t) }
        let parcelSame = c.parcelAddress.map { ParsedAddress($0).same(t) }
        let onTarget = c.sightings.filter { $0.building == "target" }
        let photoSame = onTarget.contains { $0.numbers.contains(n) }
        let readOther = onTarget.flatMap(\.numbers).filter { $0 != n }
        // One digit off (412 for 472) is far more likely a misread than a different house.
        let misreads = readOther.filter { HouseNumberReader.probablyMisread($0, n) }
        let photoOther = readOther.filter { !HouseNumberReader.probablyMisread($0, n) }
        if let a = c.recordAddress { lines.append("Building record: \(a)" + (recordSame == true ? " (matches)" : " (does not match \(n))")) }
        if let a = c.parcelAddress { lines.append("Tax parcel: \(a)" + (parcelSame == true ? " (matches)" : " (does not match \(n))")) }
        if photoSame { lines.append("House number \(n) read in a close-up photo of this building") }
        if !photoSame, let o = photoOther.first { lines.append("A close-up photo of this building shows the number \(o)") }
        if !photoSame, photoOther.isEmpty, let m = misreads.first { lines.append("A close-up photo of this building reads \(m), probably \(n) misread") }
        if recordSame == true || parcelSame == true || photoSame, photoSame || photoOther.isEmpty {
            c.verdict = .confirmed
        } else if recordSame == false || parcelSame == false || !photoOther.isEmpty {
            c.verdict = .mismatch
        } else {
            c.verdict = .unverified
            lines.append("No building record, parcel or photo confirmed the number \(n)")
        }
        c.summary = lines.joined(separator: ". ") + "."
        return c
    }
}
