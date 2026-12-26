import CoreGraphics
import CoreText
import Foundation
import ImageIO
import Testing
import LandscapeLogicsCore

/// Raw bytes of a generated map (RGBX for color and normal maps, one byte per pixel for roughness).
private func bytes(_ img: CGImage) -> [UInt8] {
    guard let d = img.dataProvider?.data as Data? else { return [] }
    return [UInt8](d)
}

@Suite(.serialized) struct MaterialTests {
    @Test func catalogHasEveryMaterial() {
        let ids = MaterialGenerator.materialIDs
        #expect(ids.count == 270)
        #expect(Set(ids) == Set(Catalog.shared.materials.map(\.id)))
        #expect(MaterialGenerator.maps(for: "no-such-material") == nil)
    }

    @Test func everyMaterialProducesMapsOfTheRequestedSize() {
        let size = 64
        for id in MaterialGenerator.materialIDs {
            guard let m = MaterialGenerator.maps(for: id, size: size) else {
                Issue.record("no maps for \(id)")
                continue
            }
            #expect(m.albedo.width == size && m.albedo.height == size, "\(id) albedo")
            if let nm = m.normal { #expect(nm.width == size && nm.height == size, "\(id) normal") }
            if let r = m.roughness { #expect(r.width == size && r.height == size, "\(id) roughness") }
            let def = Catalog.shared.material(id)
            #expect(m.tileSize == def?.size)
            #expect(m.baseRoughness == def?.roughness)
        }
    }

    @Test func generationIsDeterministic() {
        for id in ["paver-herringbone-tan", "flagstone-tan", "grass-fescue", "deck-ipe", "gravel-pea", "roof-metal-galvanized", "bark-generic"] {
            MaterialGenerator.clearCache()
            let a = MaterialGenerator.maps(for: id, size: 128)!
            MaterialGenerator.clearCache()
            let b = MaterialGenerator.maps(for: id, size: 128)!
            #expect(bytes(a.albedo) == bytes(b.albedo), "\(id) albedo")
            #expect(a.normal.map(bytes) == b.normal.map(bytes), "\(id) normal")
            #expect(a.roughness.map(bytes) == b.roughness.map(bytes), "\(id) roughness")
        }
        // the cache returns the same images
        let c = MaterialGenerator.maps(for: "paver-herringbone-tan", size: 128)!
        let d = MaterialGenerator.maps(for: "paver-herringbone-tan", size: 128)!
        #expect(c.albedo === d.albedo)
    }

    @Test func averageColorMatchesTheCatalogColor() {
        // def.color is the average of the web app's 512 px color map (rounded to a byte), so a faithful
        // port lands within rounding. A sample across generator families keeps the test quick.
        let sample = ["paver-herringbone-tan", "brick-wall-red", "concrete-exposed-aggregate", "asphalt", "flagstone-tan", "travertine-ivory",
                      "tile-encaustic", "deck-ipe", "wood-cedar", "stucco-lace-cream", "siding-dutch-lap-white", "roof-tile-terracotta",
                      "grass-lawn-striped", "mulch-brown", "gravel-pea", "soil-cracked", "marble-calacatta", "metal-galvanized",
                      "fabric-stripe-navy", "glass-frosted", "rock-granite", "bark-generic"]
        var worst = (id: "", d: 0.0)
        for id in sample {
            let m = MaterialGenerator.maps(for: id, size: 512)!
            let px = bytes(m.albedo)
            var sum = [0.0, 0.0, 0.0]
            for k in 0..<(px.count / 4) { for c in 0..<3 { sum[c] += Double(px[k * 4 + c]) } }
            let n = Double(px.count / 4)
            let hex = Catalog.shared.material(id)!.color.dropFirst()
            let v = Int(hex, radix: 16)!
            let ref = [Double((v >> 16) & 255), Double((v >> 8) & 255), Double(v & 255)]
            let d = (0..<3).map { abs(sum[$0] / n - ref[$0]) }.max()!
            if d > worst.d { worst = (id, d) }
            #expect(d < 1, "\(id) average color is off by \(d)")
        }
        MaterialGenerator.clearCache()
        print("Largest average color difference at 512 px: \(worst.id) \(String(format: "%.2f", worst.d))/255")
    }

    @Test func safeFromBackgroundThreads() async {
        MaterialGenerator.clearCache()
        let ids = Array(MaterialGenerator.materialIDs.prefix(16))
        await withTaskGroup(of: Int.self) { g in
            for id in ids + ids { g.addTask { MaterialGenerator.maps(for: id, size: 64)?.albedo.width ?? 0 } }
            for await w in g { #expect(w == 64) }
        }
    }

    /// Average generation time per material at 512 px (all 270, uncached). Run with
    /// `xcrun --sdk macosx swift test -c release --filter MaterialTests` for representative numbers.
    @Test func timing512() {
        MaterialGenerator.clearCache()
        var slow: [(String, Double)] = []
        #if DEBUG
        // debug builds are about 40x slower; time every 15th material to keep the suite quick
        let ids = MaterialGenerator.materialIDs.enumerated().filter { $0.offset % 15 == 0 }.map(\.element)
        #else
        let ids = MaterialGenerator.materialIDs
        #endif
        let t0 = Date()
        for id in ids {
            let s = Date()
            _ = MaterialGenerator.maps(for: id, size: 512)
            slow.append((id, Date().timeIntervalSince(s) * 1000))
        }
        let total = Date().timeIntervalSince(t0) * 1000
        MaterialGenerator.clearCache()
        slow.sort { $0.1 > $1.1 }
        let top = slow.prefix(5).map { "\($0.0) \(Int($0.1)) ms" }.joined(separator: ", ")
        print("Material generation at 512 px: average \(String(format: "%.1f", total / Double(slow.count))) ms over \(slow.count) materials; slowest: \(top)")
    }

    /// Writes a contact sheet of every albedo map (128 px tiles, 18 x 15) to the temp folder, or to
    /// LANDSCAPELOGICS_MATERIAL_SHEET when set.
    @Test func writeContactSheet() throws {
        let ids = MaterialGenerator.materialIDs
        let tile = 128, label = 14, cols = 18
        let rows = (ids.count + cols - 1) / cols
        let w = cols * tile, h = rows * (tile + label)
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        let font = CTFontCreateWithName("Helvetica" as CFString, 8.5, nil)
        for (i, id) in ids.enumerated() {
            let c = i % cols, r = i / cols
            let x = c * tile, yTop = r * (tile + label)
            let y = h - yTop - tile
            if let m = MaterialGenerator.maps(for: id, size: tile) {
                ctx.draw(m.albedo, in: CGRect(x: x, y: y, width: tile, height: tile))
            }
            let attr = [kCTFontAttributeName: font, kCTForegroundColorAttributeName: CGColor(red: 0, green: 0, blue: 0, alpha: 1)] as CFDictionary
            let line = CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, id as CFString, attr))
            ctx.textPosition = CGPoint(x: CGFloat(x + 2), y: CGFloat(y - label + 4))
            CTLineDraw(line, ctx)
        }
        let path = ProcessInfo.processInfo.environment["LANDSCAPELOGICS_MATERIAL_SHEET"] ?? NSTemporaryDirectory() + "landscapelogics-materials-sheet.png"
        let url = URL(fileURLWithPath: path)
        let dest = try #require(CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
        #expect(CGImageDestinationFinalize(dest))
        print("Material contact sheet: \(path)")
    }

    /// Compares against raw dumps of the web generators when LANDSCAPELOGICS_MATERIAL_REF is set to a folder of
    /// `<id>.albedo` / `.normal` / `.rough` files plus manifest.json (size from LANDSCAPELOGICS_MATERIAL_REF_SIZE).
    @Test func matchesWebReferenceWhenAvailable() throws {
        let env = ProcessInfo.processInfo.environment
        guard let dir = env["LANDSCAPELOGICS_MATERIAL_REF"] else { return }
        let size = Int(env["LANDSCAPELOGICS_MATERIAL_REF_SIZE"] ?? "128") ?? 128
        var report: [(String, Double, Double, Double, Int)] = []
        for id in MaterialGenerator.materialIDs {
            guard let m = MaterialGenerator.maps(for: id, size: size) else { continue }
            func cmp(_ img: CGImage?, _ ext: String, _ ch: Int) -> (Double, Int) {
                guard let ref = try? Data(contentsOf: URL(fileURLWithPath: "\(dir)/\(id).\(ext)")) else { return (img == nil ? 0 : -1, 0) }
                guard let img else { return (-2, 0) }
                let a = bytes(img)
                let stride = ch == 1 ? 1 : 4
                var sum = 0.0, maxd = 0
                for k in 0..<(size * size) {
                    for c in 0..<ch {
                        let d = abs(Int(a[k * stride + c]) - Int(ref[k * ch + c]))
                        sum += Double(d)
                        maxd = max(maxd, d)
                    }
                }
                return (sum / Double(size * size * ch), maxd)
            }
            let al = cmp(m.albedo, "albedo", 3), nm = cmp(m.normal, "normal", 3), rg = cmp(m.roughness, "rough", 1)
            report.append((id, al.0, nm.0, rg.0, al.1))
        }
        report.sort { $0.1 > $1.1 }
        var text = "id\talbedoMAE\tnormalMAE\troughMAE\talbedoMax\n"
        for r in report { text += "\(r.0)\t\(String(format: "%.3f", r.1))\t\(String(format: "%.3f", r.2))\t\(String(format: "%.3f", r.3))\t\(r.4)\n" }
        let out = env["LANDSCAPELOGICS_MATERIAL_REF_REPORT"] ?? NSTemporaryDirectory() + "landscapelogics-materials-ref.tsv"
        try text.write(toFile: out, atomically: true, encoding: .utf8)
        let exact = report.filter { $0.1 == 0 && $0.2 == 0 && $0.3 == 0 }.count
        print("Web reference comparison: \(exact)/\(report.count) identical; report at \(out)")
    }
}
