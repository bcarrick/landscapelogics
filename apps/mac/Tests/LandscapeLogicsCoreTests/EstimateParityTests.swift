import Foundation
import Testing
@testable import LandscapeLogicsCore

/// The Mac prices projects with its own estimate (SmartData); the web app and Landscape Logics for Windows with theirs
/// (computeEstimate in src/data/smartData.ts there), run here from Resources/web-interop.js. Every line must match:
/// the same items, quantities, unit prices and totals, so a proposal costs the same whichever app made it.
@Suite struct EstimateParityTests {
    private func fixture(_ name: String) throws -> Data {
        let url = try #require(Bundle.module.url(forResource: "Fixtures/" + (name as NSString).deletingPathExtension,
                                                 withExtension: (name as NSString).pathExtension))
        return try Data(contentsOf: url)
    }

    /// Mac lines and web lines for a project, by key.
    private func compare(_ project: Project, _ label: String) throws {
        let file = try project.encoded()
        let mac = SmartData.estimate(project, site: SiteModel(project))
        let web = try WebInterop.shared.estimateLines(ofWebProject: try WebInterop.shared.webProject(fromSharedFile: file))
        #expect(!mac.isEmpty, "\(label): nothing priced")
        let webBy = Dictionary(web.map { ($0["key"] as? String ?? "", $0) }, uniquingKeysWith: { a, _ in a })
        #expect(Set(mac.map(\.key)) == Set(webBy.keys), "\(label): different line items")
        for m in mac {
            guard let w = webBy[m.key] else { continue }
            #expect(abs(m.qty - (w["qty"] as? Double ?? .nan)) < 1e-6, "\(label) \(m.key): qty \(m.qty) vs \(w["qty"] ?? "-")")
            #expect(m.unitPrice == w["unitPrice"] as? Double, "\(label) \(m.key): unit price \(m.unitPrice) vs \(w["unitPrice"] ?? "-")")
            #expect(m.unit == w["unit"] as? String, "\(label) \(m.key): unit")
            #expect(abs(m.total - (w["total"] as? Double ?? .nan)) < 0.005, "\(label) \(m.key): total \(m.total) vs \(w["total"] ?? "-")")
        }
        let mt = mac.reduce(0) { $0 + $1.total }, wt = web.reduce(0) { $0 + ($1["total"] as? Double ?? 0) }
        #expect(abs(mt - wt) < 0.01, "\(label): total \(mt) vs \(wt)")
    }

    /// The sample design: curved patio, walkway and bed edges.
    @Test func sampleBackyard() throws {
        try compare(try Project.decode(try fixture("Sample-Backyard.landscapelogics.json")), "sample")
    }

    /// A design from Landscape Logics Field: slim objects filled from defaults, an existing tree that isn't priced.
    @Test func fieldDesign() throws {
        try compare(try Project.decode(try fixture("Field-Visit.landscapelogics")), "field")
    }

    /// Every kind of object, at two sizes.
    @Test(arguments: [1.0, 2.5]) func everyObjectKind(scale: Double) throws {
        try compare(StressProject.make(scale: scale), "stress \(scale)")
    }

    @Test func curvedAreasAreExact() {
        // A half-disc: two points joined by a straight edge and a semicircle (bulge 1), radius 5.
        let pts = [PathPoint(x: -5, y: 0, b: 1), PathPoint(x: 5, y: 0)]
        #expect(abs(PathOps.area(pts) - Double.pi * 25 / 2) < 1e-9)
    }
}
