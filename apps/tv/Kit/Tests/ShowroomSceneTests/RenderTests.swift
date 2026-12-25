import GroundworkCore
import ShowroomScene
import UIKit
import XCTest

/// Draws the Mac tests' sample backyard both ways. Set LL_RENDER_DIR (TEST_RUNNER_LL_RENDER_DIR with xcodebuild) to keep the pictures.
final class RenderTests: XCTestCase {
    static let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("../../../../mac/Tests/GroundworkCoreTests/Fixtures").standardizedFileURL

    func sample() throws -> Project { try Project.decode(Data(contentsOf: Self.fixtures.appendingPathComponent("Sample-Backyard.groundwork.json"))) }

    func keep(_ image: CGImage, _ name: String) throws {
        guard let dir = ProcessInfo.processInfo.environment["LL_RENDER_DIR"] else { return }
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try UIImage(cgImage: image).pngData()?.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".png"))
    }

    /// How many clearly different colors a coarse copy of the picture has; a blank or failed render has one or two.
    func colors(_ image: CGImage) -> Int {
        var px = [UInt8](repeating: 0, count: 64 * 36 * 4)
        let c = CGContext(data: &px, width: 64, height: 36, bitsPerComponent: 8, bytesPerRow: 256, space: CGColorSpaceCreateDeviceRGB(),
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.draw(image, in: CGRect(x: 0, y: 0, width: 64, height: 36))
        return Set(stride(from: 0, to: px.count, by: 4).map { Int(px[$0] >> 4) << 8 | Int(px[$0 + 1] >> 4) << 4 | Int(px[$0 + 2] >> 4) }).count
    }

    func testPlan() throws {
        let p = try sample()
        var o = PlanOptions(); o.showLabels = true; o.showDimensions = true
        let image = try XCTUnwrap(PropertyImages.plan(p, size: CGSize(width: 1920, height: 1080), options: o))
        try keep(image, "plan")
        XCTAssertGreaterThan(colors(image), 12)
    }

    @MainActor
    func testScene() async throws {
        let p = try sample()
        let image = try await PropertyImages.scene(p, size: CGSize(width: 1920, height: 1080))
        try keep(image, "scene")
        XCTAssertGreaterThan(colors(image), 40)
        for (i, v) in StageCamera.standardViews(p).enumerated() {
            try keep(try await PropertyImages.scene(p, size: CGSize(width: 1280, height: 720), camera: v.camera), "view-\(i)")
        }
        let night = PropertyStage.evening(p)
        try keep(try await PropertyImages.scene(night, size: CGSize(width: 1280, height: 720)), "night")
    }

    @MainActor
    func testCatalogObject() async throws {
        let plant = Catalog.shared.plants[10].id, item = Catalog.shared.items[5].id
        try keep(try await PropertyImages.catalogObject(plant: plant, size: CGSize(width: 800, height: 600)), "plant")
        try keep(try await PropertyImages.catalogObject(item: item, size: CGSize(width: 800, height: 600)), "item")
        XCTAssertNotNil(PropertyImages.swatch(Catalog.shared.materials[3].id))
    }
}
