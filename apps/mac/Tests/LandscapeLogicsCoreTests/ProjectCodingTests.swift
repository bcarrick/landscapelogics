import Foundation
import Testing
@testable import LandscapeLogicsCore

@Suite struct ProjectCodingTests {
    func fixture(_ name: String) throws -> Data {
        let url = Bundle.module.url(forResource: "Fixtures/\(name)", withExtension: nil)!
        return try Data(contentsOf: url)
    }

    @Test func decodesWebSampleProject() throws {
        let p = try Project.decode(try fixture("Sample-Backyard.landscapelogics.json"))
        #expect(p.name == "Sample Backyard")
        #expect(p.objects.count == 89)
        let unmodeled = p.objects.filter { if case .other = $0 { return true }; return false }.map(\.type)
        print("unmodeled object types:", Set(unmodeled))
        #expect(p.objects.contains { $0.type == "house" })
    }

    /// Saving must not lose or change anything written by the web app.
    @Test func roundTripsWithoutLoss() throws {
        let data = try fixture("Sample-Backyard.landscapelogics.json")
        let original = try JSONDecoder().decode(JSONValue.self, from: data).droppingNulls
        let reencoded = try JSONDecoder().decode(JSONValue.self, from: try Project.decode(data).encoded()).droppingNulls
        if original != reencoded { reportDiff(original, reencoded, path: "") }
        #expect(original == reencoded)
    }

    @Test func newProjectRoundTrips() throws {
        var p = Project.new()
        p.objects.append(.house(Factory.house(Factory.rect(cx: 0, cy: 10, width: 15, depth: 10))))
        p.objects.append(.plant(Factory.plant("red-maple", x: 3, y: -4)))
        let back = try Project.decode(try p.encoded())
        #expect(back == p)
    }

    @Test func rejectsOtherJSON() {
        #expect(throws: (any Error).self) { try Project.decode(Data(#"{"hello":1}"#.utf8)) }
    }

    func reportDiff(_ a: JSONValue, _ b: JSONValue, path: String) {
        switch (a, b) {
        case (.object(let x), .object(let y)):
            for k in Set(x.keys).union(y.keys) where x[k] != y[k] {
                guard let xa = x[k], let yb = y[k] else { print("DIFF \(path).\(k): \(x[k] == nil ? "added" : "missing")"); continue }
                reportDiff(xa, yb, path: "\(path).\(k)")
            }
        case (.array(let x), .array(let y)) where x.count == y.count:
            for i in x.indices where x[i] != y[i] { reportDiff(x[i], y[i], path: "\(path)[\(i)]") }
        default: print("DIFF \(path): \(a) vs \(b)")
        }
    }
}
