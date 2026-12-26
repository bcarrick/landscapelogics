// compare_view and ground_point: let an assistant check a design against the real photo behind a saved photo view
// ("Photo: pano1_front" from Property Capture). compare_view shows the photo and a render from the same camera, size and
// field of view, their overlay, and the design's outlines drawn onto the photo; ground_point turns photo pixels
// (a trunk base, a bed corner, the edge of the driveway) into plan coordinates on the design's terrain.

import AppKit
import LandscapeLogicsCore
import ImageIO

@MainActor
enum PhotoCheck {
    struct View {
        var name: String
        var camera: PhotoCamera
        var image: CGImage
        var file: URL
    }

    static func photoNames(_ p: Project) -> [String] {
        guard case .array(let cams) = p.cameras else { return [] }
        return cams.compactMap { camera in
            guard let name = camera["name"]?.stringValue else { return nil }
            let isFieldPhoto = p.fieldVisit.flatMap { origin in
                camera["id"]?.stringValue.flatMap { FieldVisits.photoID(fromCameraID: $0, origin: origin) }
            } != nil
            return name.hasPrefix("Photo") || isFieldPhoto ? name : nil
        }
    }

    /// The saved photo view named in `view`, with its photo loaded from the capture folder (or `photo`).
    static func view(_ editor: EditorHandle, _ a: [String: JSONValue]) throws -> View {
        let p = editor.project()
        guard let raw = a["view"]?.stringValue?.trimmingCharacters(in: .whitespaces), !raw.isEmpty else {
            throw ToolError("view is required: a saved photo view, like \"Photo: pano1_front\".")
        }
        let key = raw.lowercased().replacingOccurrences(of: "saved:", with: "")
        guard case .array(let cams) = p.cameras, let c = cams.first(where: { $0["name"]?.stringValue?.lowercased() == key }),
              case .array(let pos)? = c["position"], case .array(let tgt)? = c["target"], pos.count == 3, tgt.count == 3 else {
            let names = photoNames(p)
            throw ToolError("No saved view named \"\(raw)\".\(names.isEmpty ? " This design has no photo views (Property Capture adds them)." : " Photo views: \(names.joined(separator: ", ")).")")
        }
        let name = c["name"]?.stringValue ?? raw
        let docURL = (editor.window?.windowController?.document as? NSDocument)?.fileURL
        let folder = docURL?.deletingLastPathComponent()
        var file: URL?
        if let given = a["photo"]?.stringValue, !given.isEmpty {
            let path = (given as NSString).expandingTildeInPath
            file = path.hasPrefix("/") ? URL(fileURLWithPath: path) : folder?.appendingPathComponent(path)
        } else {
            if let folder {
                let base = name.hasPrefix("Photo: ") ? String(name.dropFirst(7)) : name
                let found = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])?
                    .compactMap { $0 as? URL }
                    .filter { ["jpg", "jpeg", "png"].contains($0.pathExtension.lowercased()) && $0.deletingPathExtension().lastPathComponent == base } ?? []
                file = found.min { $0.path.count < $1.path.count }
            }
            if file == nil, let origin = p.fieldVisit, let cameraID = c["id"]?.stringValue,
               let photoID = FieldVisits.photoID(fromCameraID: cameraID, origin: origin),
               let uid = AccountStore.shared.uid {
                do {
                    file = try FieldVisits.materializeCachedPhoto(id: photoID, uid: uid, project: p)
                } catch {
                    throw ToolError("Couldn't load the Field photo for \"\(name)\": \(error.localizedDescription)")
                }
            }
        }
        guard let file else {
            throw ToolError(folder == nil
                ? "This design hasn't been saved, so its capture folder isn't known. Pass photo: the photo's path."
                : "Couldn't find the photo for \"\(name)\" in \(folder!.path). Pass photo: its path.")
        }
        guard let src = CGImageSourceCreateWithURL(file as CFURL, nil), let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
            throw ToolError("Couldn't open the photo \(file.path).")
        }
        func v3(_ a: [JSONValue]) -> SIMD3<Double> { SIMD3(a[0].doubleValue ?? 0, a[1].doubleValue ?? 0, a[2].doubleValue ?? 0) }
        let cam = PhotoCamera(eye: v3(pos), target: v3(tgt), hfov: c["fov"]?.doubleValue ?? 60, width: Double(img.width), height: Double(img.height))
        return View(name: name, camera: cam, image: img, file: file)
    }

    private static func meters(_ m: Double) -> JSONValue { .string(String(format: "%.2fm", m)) }

    /// Objects around a plan point: what contains it, and plants within their crown.
    private static func near(_ p: Project, _ x: Double, _ y: Double) -> [JSONValue] {
        var out: [JSONValue] = []
        for o in p.objects where !o.isHidden {
            switch o {
            case .plant(let pl):
                let r = max(0.5, (Catalog.shared.plant(pl.species)?.spread ?? 1) * pl.scale * (pl.crownScale ?? 1) / 2)
                let d = hypot(pl.x - x, pl.y - y)
                if d <= r { out.append(.string("\(o.id) (plant \(pl.name ?? pl.species), \(String(format: "%.1f", d)) m from its trunk)")) }
            case .propertyLine, .label, .terrainLine, .terrainPoint, .other:
                continue
            default:
                guard let pts = o.points, o.isClosed else { continue }
                if Polygon.contains(PathMath.tessellate(pts, closed: true), Vec2(x, y)) {
                    out.append(.string("\(o.id) (\(o.type)\(o.name.map { " \($0)" } ?? ""))"))
                }
            }
        }
        return out
    }

    // MARK: ground_point

    static func groundPoint(_ editor: EditorHandle, _ a: [String: JSONValue]) throws -> AgentResult {
        let v = try view(editor, a)
        let p = editor.project()
        guard case .array(let list)? = a["points"], !list.isEmpty else {
            throw ToolError("points is required: [[px, py], ...] in the photo's pixels, origin top left (the photo is \(Int(v.camera.width))×\(Int(v.camera.height))).")
        }
        guard list.count <= 60 else { throw ToolError("At most 60 points at a time.") }
        let field = TerrainBuilder.compute(p)
        let camGround = field.heightAt(v.camera.eye.x, -v.camera.eye.z)
        var rows: [JSONValue] = []
        for item in list {
            guard case .array(let xy) = item, xy.count >= 2, let px = xy[0].doubleValue, let py = xy[1].doubleValue else {
                throw ToolError("Each point is [px, py] in photo pixels.")
            }
            var row: [String: JSONValue] = ["pixel": .array([.number(px), .number(py)])]
            if px < 0 || py < 0 || px > v.camera.width || py > v.camera.height {
                row["error"] = .string("outside the photo")
            } else if let hit = v.camera.ground(px, py, heightAt: field.heightAt) {
                row["x"] = .number(AgentTools.out(hit.x, units: p.units))
                row["y"] = .number(AgentTools.out(hit.y, units: p.units))
                row["x_m"] = meters(hit.x)
                row["y_m"] = meters(hit.y)
                row["ground_elevation_m"] = .number((hit.h * 100).rounded() / 100)
                row["distance_m"] = .number((hit.distance * 10).rounded() / 10)
                let n = near(p, hit.x, hit.y)
                if !n.isEmpty { row["on"] = .array(n) }
            } else {
                row["error"] = .string("the ray doesn't reach the ground (sky, or beyond the terrain)")
            }
            rows.append(.object(row))
        }
        let u = p.units == .metric ? "m" : "ft"
        return AgentResult(text: JSONValue.object([
            "view": .string(v.name),
            "photo": .string(v.file.lastPathComponent),
            "photo_size": .array([.number(v.camera.width), .number(v.camera.height)]),
            "camera_x_m": meters(v.camera.eye.x), "camera_y_m": meters(-v.camera.eye.z),
            "camera_above_ground_m": .number(((v.camera.eye.y - camGround) * 100).rounded() / 100),
            "points": .array(rows),
            "note": .string("x and y are plan coordinates in \(u) (x_m and y_m in meters, ready to pass to other tools). A point is where the photo's ray meets the design's terrain, so pick the bottom of what you want: a trunk where it meets the ground, a bed's edge on the lawn. Street View camera positions can be a few meters off; check against another photo of the same thing."),
        ]).prettyJSON)
    }

    // MARK: compare_view

    private struct Shape {
        var number: Int
        var color: NSColor
        var lines: [[SIMD3<Double>]]
        var label: SIMD3<Double>
        var legend: String
    }

    private static func shapes(_ p: Project, field: TerrainField) -> [Shape] {
        func ground(_ x: Double, _ y: Double, _ up: Double = 0.03) -> SIMD3<Double> { SIMD3(x, field.heightAt(x, y) + up, -y) }
        func sampled(_ pts: [Vec2], closed: Bool, up: Double = 0.03) -> [SIMD3<Double>] {
            var out: [SIMD3<Double>] = []
            let n = closed ? pts.count : pts.count - 1
            guard n > 0 else { return [] }
            for i in 0..<n {
                let a = pts[i], b = pts[(i + 1) % pts.count]
                let steps = max(1, Int(hypot(b.x - a.x, b.y - a.y) / 0.5))
                for k in 0..<steps {
                    let t = Double(k) / Double(steps)
                    out.append(ground(a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t, up))
                }
            }
            if let last = closed ? pts.first : pts.last { out.append(ground(last.x, last.y, up)) }
            return out
        }
        var list: [Shape] = []
        var n = 0
        for o in p.objects where !o.isHidden {
            let name = o.name.map { " \($0)" } ?? ""
            switch o {
            case .plant(let pl):
                n += 1
                let def = Catalog.shared.plant(pl.species)
                let height = max(0.3, (def?.height ?? 2) * pl.scale)
                let r = max(0.2, (def?.spread ?? 1) * pl.scale * (pl.crownScale ?? 1) / 2)
                let base = ground(pl.x, pl.y, 0)
                let ring = (0...24).map { k -> SIMD3<Double> in
                    let t = Double(k) / 24 * 2 * .pi
                    return ground(pl.x + r * cos(t), pl.y + r * sin(t))
                }
                let top = SIMD3(base.x, base.y + height, base.z)
                list.append(Shape(number: n, color: NSColor(red: 0.45, green: 1, blue: 0.2, alpha: 1), lines: [ring, [base, top]], label: top,
                                  legend: "\(o.id) plant \(pl.name ?? def?.common ?? pl.species), \(String(format: "%.1f", height)) m tall"))
            case .house(let h):
                n += 1
                let outline = PathMath.tessellate(h.points, closed: true)
                guard let c = Rect2(outline)?.center else { continue }
                let floor = field.baseAt(c.x, c.y) + h.floorHeight
                let eave = floor + h.wallHeight
                var lines = [sampled(outline, closed: true)]
                lines.append((outline + [outline[0]]).map { SIMD3($0.x, eave, -$0.y) })
                for q in outline { lines.append([ground(q.x, q.y, 0), SIMD3(q.x, eave, -q.y)]) }
                list.append(Shape(number: n, color: NSColor(red: 1, green: 0.25, blue: 0.25, alpha: 1), lines: lines, label: SIMD3(c.x, eave, -c.y),
                                  legend: "\(o.id) house\(name), eaves \(String(format: "%.1f", eave - field.baseAt(c.x, c.y))) m"))
            case .item(let it):
                n += 1
                let b = ground(it.x, it.y, 0)
                list.append(Shape(number: n, color: .magenta, lines: [[b, SIMD3(b.x, b.y + 1.5, b.z)]], label: SIMD3(b.x, b.y + 1.5, b.z),
                                  legend: "\(o.id) item \(it.item)"))
            case .label, .terrainLine, .terrainPoint, .other:
                continue
            default:
                guard let pts = o.points else { continue }
                let outline = PathMath.tessellate(pts, closed: o.isClosed)
                guard let c = Rect2(outline)?.center else { continue }
                n += 1
                let color: NSColor
                switch o {
                case .propertyLine: color = .yellow
                case .wall: color = .cyan
                case .hardscape(let hs) where hs.kind.rawValue == "lawn": color = NSColor(red: 0.6, green: 0.85, blue: 1, alpha: 1)
                default: color = .orange
                }
                var kind = o.type
                if case .hardscape(let hs) = o { kind = hs.kind.rawValue }
                list.append(Shape(number: n, color: color, lines: [sampled(outline, closed: o.isClosed)], label: ground(c.x, c.y, 0.3),
                                  legend: "\(o.id) \(kind)\(name)"))
            }
        }
        return list
    }

    static func compareView(_ editor: EditorHandle, _ a: [String: JSONValue]) async throws -> AgentResult {
        let v = try view(editor, a)
        let p = editor.project()
        let W = v.camera.width, H = v.camera.height
        let s = min(1.0, 900 / max(W, H))
        let pw = (W * s).rounded(), ph = (H * s).rounded()
        let opacity = max(0.1, min(0.9, a["opacity"]?.doubleValue ?? 0.5))
        let outlines = a["outlines"]?.boolValue ?? true

        let cam = Renderers.Camera(eye: SIMD3(Float(v.camera.eye.x), Float(v.camera.eye.y), Float(v.camera.eye.z)),
                                   target: SIMD3(Float(v.camera.target.x), Float(v.camera.target.y), Float(v.camera.target.z)),
                                   fov: Float(v.camera.vfov))
        let rendered = try await Renderers.scene(p, size: CGSize(width: pw, height: ph), camera: cam)
        guard let render = rendered.cgImage(forProposedRect: nil, context: nil, hints: nil) else { throw ToolError("The 3D view couldn't be rendered.") }
        let field = TerrainBuilder.compute(p)
        let list = outlines ? shapes(p, field: field) : []

        let gap = 8.0, strip = 24.0, margin = 30.0
        let cw = margin + pw * 2 + gap, chh = (ph + strip) * 2 + gap + margin
        guard let ctx = CGContext(data: nil, width: Int(cw), height: Int(chh), bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw ToolError("Couldn't draw the comparison.")
        }
        ctx.setFillColor(NSColor(white: 0.12, alpha: 1).cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: cw, height: chh))
        // Panel origins (bottom left, CG coordinates). Top row: photo | render. Bottom row: overlay | outlines on the photo.
        let topY = chh - margin - ph, botY = topY - strip - gap - ph
        let leftX = margin, rightX = margin + pw + gap
        let photoRect = CGRect(x: leftX, y: topY, width: pw, height: ph)
        let renderRect = CGRect(x: rightX, y: topY, width: pw, height: ph)
        let overlayRect = CGRect(x: leftX, y: botY, width: pw, height: ph)
        let outlineRect = CGRect(x: rightX, y: botY, width: pw, height: ph)
        ctx.interpolationQuality = .high
        ctx.draw(v.image, in: photoRect)
        ctx.draw(render, in: renderRect)
        ctx.draw(v.image, in: overlayRect)
        ctx.saveGState(); ctx.setAlpha(opacity); ctx.draw(render, in: overlayRect); ctx.restoreGState()
        ctx.draw(v.image, in: outlineRect)

        let ns = NSGraphicsContext(cgContext: ctx, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ns
        func label(_ t: String, _ x: Double, _ y: Double, size: CGFloat = 13, color: NSColor = .white, box: Bool = false) {
            let str = NSAttributedString(string: t, attributes: [.font: NSFont.systemFont(ofSize: size, weight: .semibold), .foregroundColor: color])
            if box {
                let sz = str.size()
                NSColor.black.withAlphaComponent(0.65).setFill()
                CGRect(x: x - 2, y: y - 1, width: sz.width + 4, height: sz.height + 2).fill()
            }
            str.draw(at: CGPoint(x: x, y: y))
        }
        label("Photo (\(v.file.lastPathComponent), \(Int(W))×\(Int(H)) px)", leftX, topY + ph + 5)
        label("Render, same camera", rightX, topY + ph + 5)
        label("Overlay: render at \(Int(opacity * 100))% over the photo", leftX, botY + ph + 5)
        label(outlines ? "Design outlines on the photo (numbers: see the list)" : "Photo", rightX, botY + ph + 5)
        // Photo pixel ruler on the top-left panel, in the photo's own pixels, for ground_point.
        let step = W >= 1200 ? 200.0 : 100.0
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.35).cgColor)
        ctx.setLineWidth(1)
        var gx = step
        while gx < W {
            let x = leftX + gx * s
            ctx.move(to: CGPoint(x: x, y: topY)); ctx.addLine(to: CGPoint(x: x, y: topY + ph)); ctx.strokePath()
            label("\(Int(gx))", x - 10, topY - 16, size: 11, color: .lightGray)
            gx += step
        }
        var gy = step
        while gy < H {
            let y = topY + ph - gy * s
            ctx.move(to: CGPoint(x: leftX, y: y)); ctx.addLine(to: CGPoint(x: leftX + pw, y: y)); ctx.strokePath()
            label("\(Int(gy))", 2, y - 7, size: 11, color: .lightGray)
            gy += step
        }

        // Outlines on the bottom-right panel.
        var legend: [JSONValue] = []
        func pt(_ w: SIMD3<Double>) -> CGPoint? {
            guard let q = v.camera.project(w) else { return nil }
            return CGPoint(x: outlineRect.minX + q.x * s, y: outlineRect.minY + ph - q.y * s)
        }
        ctx.saveGState()
        ctx.clip(to: outlineRect)
        for sh in list {
            ctx.setStrokeColor(sh.color.cgColor)
            ctx.setLineWidth(2)
            var visible = false
            for line in sh.lines {
                var started = false
                for w in line {
                    guard let c = pt(w) else { started = false; continue }
                    if outlineRect.insetBy(dx: -2, dy: -2).contains(c) { visible = true }
                    if started { ctx.addLine(to: c) } else { ctx.move(to: c); started = true }
                }
                ctx.strokePath()
            }
            guard visible else { continue }
            if let c = pt(sh.label), outlineRect.contains(c) {
                label("\(sh.number)", c.x - 6, c.y - 8, size: 12, color: sh.color, box: true)
            }
            let base = sh.lines.first?.first.flatMap { v.camera.project($0) }
            var e = "\(sh.number): \(sh.legend)"
            if let base { e += " at photo pixel (\(Int(base.x)), \(Int(base.y)))" }
            legend.append(.string(e))
        }
        ctx.restoreGState()
        NSGraphicsContext.restoreGraphicsState()

        guard let cg = ctx.makeImage(), let data = Renderers.jpeg(NSImage(cgImage: cg, size: CGSize(width: cw, height: chh)), quality: 0.86) else {
            throw ToolError("Couldn't draw the comparison.")
        }
        let camGround = field.heightAt(v.camera.eye.x, -v.camera.eye.z)
        var text = "Compared \"\(v.name)\" with \(v.file.lastPathComponent) (\(Int(W))×\(Int(H)) px, \(String(format: "%.1f", v.camera.hfov))° wide). "
        text += "Camera at x \(String(format: "%.1f", v.camera.eye.x)) m, y \(String(format: "%.1f", -v.camera.eye.z)) m, \(String(format: "%.1f", v.camera.eye.y - camGround)) m above the ground under it. "
        text += "Top: photo (with a grid in its own pixels, for ground_point) and the render. Bottom: the render over the photo, and the design's outlines drawn on the photo: houses red (ground and eaves), plants green (crown on the ground and trunk to the top), hardscape orange, lawn light blue, walls and fences cyan, lot lines yellow, items magenta. "
        text += "Where an outline misses what it stands for in the photo, the object is in the wrong place (or the photo's camera is a few meters off: check it in another view). Use ground_point on the photo's pixels to measure where things really are."
        if !legend.isEmpty { text += "\n\nIn view:\n" + legend.compactMap(\.stringValue).joined(separator: "\n") }
        var result = AgentResult(text: text)
        result.image = data
        return result
    }
}
