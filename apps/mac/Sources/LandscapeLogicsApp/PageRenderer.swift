// Draws construction pages with Core Graphics at 72 points per inch, so PDFs stay vector: the plan
// at an engineering scale, title block, north arrow, scale bar, legends, quantities, notes,
// images, 3D renders and cross sections. Also exports PDF and PNG and prints.

import AppKit
import LandscapeLogicsCore
import PDFKit

@MainActor
final class PageRenderer {
    let project: Project
    let site: SiteModel
    /// Pre-rendered images for render blocks (by block id) and decoded image blocks.
    var images: [String: CGImage] = [:]
    var date = Date()

    init(_ project: Project) {
        self.project = project
        site = SiteModel(project)
    }

    /// Renders 3D views for render blocks and decodes image blocks that aren't loaded yet.
    func prepare(_ pages: [Page]) async {
        for p in pages {
            for b in p.blocks where (b.kind == "render" || b.kind == "image") && images[b.id] == nil {
                if let img = await image(for: b) { images[b.id] = img }
            }
        }
    }

    /// Cache key for a block's picture (changes when its view or image changes).
    static func pictureKey(_ b: PageBlock) -> String {
        "\(b.id)|\(b.props["image"]?.stringValue?.count ?? 0)|\(String(describing: b.props["camera"]))|\(String(describing: b.props["view"]))"
    }

    /// The picture for an image block, or a fresh 3D render for a render block.
    func image(for b: PageBlock) async -> CGImage? {
        if let s = b.props["image"]?.stringValue, let img = Self.decode(dataURL: s) { return img }
        guard b.kind == "render" else { return nil }
        let px = CGSize(width: min(2400, b.w * 200).rounded(), height: min(2400, b.h * 200).rounded())
        guard let scene = try? await OffscreenScene(project, size: px) else { return nil }
        var cam = Renderers.Camera.overview(project)
        if let v = b.props["view"], case .array(let pos)? = v["position"], case .array(let tgt)? = v["target"], pos.count == 3, tgt.count == 3 {
            cam = Renderers.Camera(eye: SIMD3(pos.map { Float($0.doubleValue ?? 0) }), target: SIMD3(tgt.map { Float($0.doubleValue ?? 0) }), fov: Float(v["fov"]?.doubleValue ?? 50))
        } else if let cid = b.props["camera"]?.stringValue, let c = project.savedCameras.first(where: { $0.id == cid }), c.position.count == 3, c.target.count == 3 {
            cam = Renderers.Camera(eye: SIMD3(c.position.map(Float.init)), target: SIMD3(c.target.map(Float.init)), fov: Float(c.fov))
            if let t = c.time { await scene.setTime(t) }
        }
        scene.setCamera(cam)
        return try? await scene.render(settle: 4)
    }

    static func decode(dataURL: String) -> CGImage? {
        guard let comma = dataURL.firstIndex(of: ","), let data = Data(base64Encoded: String(dataURL[dataURL.index(after: comma)...])),
              let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }

    // MARK: - Output

    func pdf(_ pages: [Page]) -> Data {
        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data as CFMutableData) else { return Data() }
        var box = CGRect(x: 0, y: 0, width: 792, height: 612)
        let info: [CFString: Any] = [kCGPDFContextTitle: project.name, kCGPDFContextCreator: "Landscape Logics"]
        guard let ctx = CGContext(consumer: consumer, mediaBox: &box, info as CFDictionary) else { return Data() }
        for p in pages {
            let (w, h) = p.inches
            var media = CGRect(x: 0, y: 0, width: w * 72, height: h * 72)
            let pageInfo = [kCGPDFContextMediaBox: Data(bytes: &media, count: MemoryLayout<CGRect>.size)] as CFDictionary
            ctx.beginPDFPage(pageInfo)
            draw(p, in: ctx)
            ctx.endPDFPage()
        }
        ctx.closePDF()
        return data as Data
    }

    func image(_ page: Page, dpi: Double = 150) -> CGImage? {
        let (w, h) = page.inches
        let pw = Int(w * dpi), ph = Int(h * dpi)
        guard let ctx = CGContext(data: nil, width: pw, height: ph, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.scaleBy(x: dpi / 72, y: dpi / 72)
        draw(page, in: ctx)
        return ctx.makeImage()
    }

    func print(_ pages: [Page], window: NSWindow?) {
        guard let doc = PDFDocument(data: pdf(pages)) else { return }
        let info = NSPrintInfo.shared.copy() as! NSPrintInfo
        if let first = pages.first {
            let (w, h) = first.inches
            info.paperSize = NSSize(width: w * 72, height: h * 72)
            info.orientation = w >= h ? .landscape : .portrait
        }
        info.topMargin = 0; info.bottomMargin = 0; info.leftMargin = 0; info.rightMargin = 0
        guard let op = doc.printOperation(for: info, scalingMode: .pageScaleToFit, autoRotate: true) else { return }
        op.jobTitle = project.name
        if let window { op.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil) } else { op.run() }
    }

    // MARK: - Page

    /// Draws a page into a y-up context whose origin is the page's lower-left corner, in points.
    func draw(_ page: Page, in ctx: CGContext) {
        let (w, h) = page.inches
        let W = w * 72, H = h * 72
        let ns = NSGraphicsContext(cgContext: ctx, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ns
        defer { NSGraphicsContext.restoreGraphicsState() }
        ctx.setFillColor(.white)
        ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))
        ctx.setStrokeColor(NSColor(white: 0.07, alpha: 1).cgColor)
        ctx.setLineWidth(1.4)
        ctx.stroke(CGRect(x: 18, y: 18, width: W - 36, height: H - 36))
        let planBlock = page.blocks.first { $0.kind == "plan" }
        let pageIndex = project.pageList.firstIndex { $0.id == page.id } ?? 0
        for b in page.blocks {
            let r = CGRect(x: b.x * 72, y: H - (b.y + b.h) * 72, width: b.w * 72, height: b.h * 72)
            ctx.saveGState()
            ctx.clip(to: r)
            ctx.translateBy(x: r.minX, y: r.minY)
            let box = Box(ctx: ctx, w: r.width, h: r.height)
            switch b.kind {
            case "plan": drawPlan(b, box)
            case "title": drawTitle(box, pageIndex: pageIndex)
            case "north": drawNorth(box)
            case "scale": if let pb = planBlock { drawScaleBar(feetPerInch: feetPerInch(pb), box) }
            case "plant-legend": drawPlantLegend(b, box)
            case "object-legend": drawObjectLegend(box)
            case "data": drawData(box)
            case "text": drawNotes(b, box)
            case "image", "render": drawImage(b, box)
            case "section": drawSection(b, box)
            default: box.text("Unknown block: \(b.kind)", 6, 6, 8, color: .systemRed)
            }
            ctx.restoreGState()
            if b.kind != "north" && b.kind != "scale" {
                ctx.setStrokeColor(NSColor(white: 0.07, alpha: 1).cgColor)
                ctx.setLineWidth(0.85)
                ctx.stroke(r)
            }
        }
    }

    /// Block-local drawing helpers with top-left coordinates in points.
    struct Box {
        let ctx: CGContext
        let w: CGFloat, h: CGFloat
        let pad: CGFloat = 6
        let fs: CGFloat = 8

        @discardableResult
        func text(_ s: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat, bold: Bool = false, color: NSColor = NSColor(white: 0.07, alpha: 1),
                  align: NSTextAlignment = .left, maxW: CGFloat? = nil) -> CGSize {
            let font = NSFont.systemFont(ofSize: size, weight: bold ? .bold : .medium)
            var a = NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: color])
            if let maxW, a.size().width > maxW {
                // Shrink long text to fit, down to 70%, then truncate.
                let k = max(0.7, maxW / a.size().width)
                a = NSAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: size * k, weight: bold ? .bold : .medium), .foregroundColor: color])
                var t = s
                while a.size().width > maxW && t.count > 1 {
                    t.removeLast()
                    a = NSAttributedString(string: t + "…", attributes: [.font: NSFont.systemFont(ofSize: size * k, weight: bold ? .bold : .medium), .foregroundColor: color])
                }
            }
            let sz = a.size()
            let ox: CGFloat = align == .right ? x - sz.width : align == .center ? x - sz.width / 2 : x
            a.draw(at: CGPoint(x: ox, y: h - y - sz.height))
            return sz
        }

        /// Top-left coordinates to the y-up context.
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: h - y) }
        func rect(_ x: CGFloat, _ y: CGFloat, _ rw: CGFloat, _ rh: CGFloat) -> CGRect { CGRect(x: x, y: h - y - rh, width: rw, height: rh) }
    }

    // MARK: - Plan

    func planExtent() -> Rect2 {
        let s = project.site
        var r = Rect2(minX: s.x, minY: s.y, maxX: s.x + s.width, maxY: s.y + s.depth)
        for o in project.objects where !o.isHidden && o.type != "markup" && o.type != "section" {
            if let b = o.bounds { r = r.union(b) }
        }
        return r
    }

    /// Feet per inch of a plan block (computed for "fit").
    func feetPerInch(_ b: PageBlock) -> Double {
        let s = b.props["scale"]?.doubleValue ?? 0
        if s > 0 { return s }
        let e = planExtent()
        let ptsPerM = min(b.w * 72 * 0.94 / e.width, b.h * 72 * 0.94 / e.height)
        return 72 / (ptsPerM * FT)
    }

    private func drawPlan(_ b: PageBlock, _ box: Box) {
        let e = planExtent()
        let canvas = PlanCanvas(frame: CGRect(x: 0, y: 0, width: box.w, height: box.h))
        canvas.update(project: project, selection: nil, tool: .select, fitRequest: 0)
        canvas.printMode = true
        canvas.showDims = b.props["showDims"] == .bool(true)
        canvas.showLabels = b.props["showLabels"] != .bool(false)
        canvas.plantTags = b.props["plantTags"] == .bool(true)
        canvas.showBackground = b.props["background"] == .bool(true)
        let fpi = feetPerInch(b)
        let center = Vec2(b.props["cx"]?.doubleValue ?? e.center.x, b.props["cy"]?.doubleValue ?? e.center.y)
        canvas.setView(center: center, scale: 72 / (fpi * FT))
        canvas.draw(canvas.bounds)
        if b.props["style"]?.stringValue == "bw" {
            // Desaturate everything drawn so far in this block.
            box.ctx.saveGState()
            box.ctx.setBlendMode(.saturation)
            box.ctx.setFillColor(NSColor(white: 0.5, alpha: 1).cgColor)
            box.ctx.fill(CGRect(x: 0, y: 0, width: box.w, height: box.h))
            box.ctx.restoreGState()
        }
        let title = (b.props["title"]?.stringValue ?? "SITE PLAN").uppercased()
        let lbl = "\(title)   SCALE: \(Paper.scaleLabel(feetPerInch: fpi))"
        let a = NSAttributedString(string: lbl, attributes: [.font: NSFont.systemFont(ofSize: 9, weight: .bold)])
        box.ctx.setFillColor(NSColor.white.withAlphaComponent(0.85).cgColor)
        box.ctx.fill(box.rect(box.pad - 2, box.h - 18, a.size().width + 4, a.size().height + 2))
        box.text(lbl, box.pad, box.h - 17, 9, bold: true)
    }

    // MARK: - Title block

    private func drawTitle(_ box: Box, pageIndex: Int) {
        let info = project.info
        let defaults = UserDefaults.standard
        var y = box.pad
        let mw = box.w - box.pad * 2
        box.text(info.company.isEmpty ? (defaults.string(forKey: "company") ?? "Landscape Design") : info.company, box.pad, y, box.fs * 1.6, bold: true, maxW: mw)
        y += box.fs * 2.4
        box.ctx.setFillColor(NSColor(white: 0.07, alpha: 1).cgColor)
        box.ctx.fill(box.rect(box.pad, y, mw, 0.75))
        y += box.fs
        let fmt = DateFormatter()
        fmt.dateStyle = .medium
        let rows: [(String, String)] = [
            ("PROJECT", project.name), ("CLIENT", info.client), ("ADDRESS", info.address.isEmpty ? project.site.address : info.address),
            ("DESIGNER", info.designer.isEmpty ? (defaults.string(forKey: "designer") ?? "") : info.designer),
            ("DATE", fmt.string(from: date)), ("SHEET", "\(pageIndex + 1) of \(project.pageList.count)"),
        ]
        // Two columns when the block is too short for one.
        let rowH = box.fs * 2.7
        let twoCols = y + rowH * CGFloat(rows.count) > box.h && box.w > 160
        let colW = twoCols ? mw / 2 : mw
        let top = y
        for (i, (k, v)) in rows.enumerated() {
            let col = twoCols ? i % 2 : 0
            let ry = twoCols ? top + CGFloat(i / 2) * rowH : y
            guard ry + box.fs * 2.2 < box.h else { break }
            box.text(k, box.pad + CGFloat(col) * colW, ry, box.fs * 0.8, bold: true, color: .darkGray)
            box.text(v.isEmpty ? "—" : v, box.pad + CGFloat(col) * colW, ry + box.fs, box.fs * 1.15, maxW: colW - 4)
            y = ry + rowH
        }
        if !info.notes.isEmpty, y + box.fs * 2.4 < box.h {
            box.text("NOTES", box.pad, y, box.fs * 0.8, bold: true, color: .darkGray)
            y += box.fs
            for line in info.notes.split(separator: "\n", omittingEmptySubsequences: false).prefix(6) where y + box.fs < box.h {
                box.text(String(line), box.pad, y, box.fs, maxW: mw)
                y += box.fs * 1.3
            }
        }
    }

    // MARK: - North arrow and scale bar

    private func drawNorth(_ box: Box) {
        let ctx = box.ctx
        let r = min(box.w, box.h) * 0.38
        ctx.saveGState()
        ctx.translateBy(x: box.w / 2, y: box.h / 2)
        // Site north is degrees clockwise from plan up.
        ctx.rotate(by: -CGFloat(project.site.north) * .pi / 180)
        ctx.setStrokeColor(NSColor(white: 0.07, alpha: 1).cgColor)
        ctx.setFillColor(NSColor(white: 0.07, alpha: 1).cgColor)
        ctx.setLineWidth(0.9)
        ctx.strokeEllipse(in: CGRect(x: -r, y: -r, width: 2 * r, height: 2 * r))
        ctx.move(to: CGPoint(x: 0, y: r * 0.9)); ctx.addLine(to: CGPoint(x: r * 0.3, y: -r * 0.4)); ctx.addLine(to: CGPoint(x: 0, y: -r * 0.15)); ctx.closePath(); ctx.fillPath()
        ctx.move(to: CGPoint(x: 0, y: r * 0.9)); ctx.addLine(to: CGPoint(x: -r * 0.3, y: -r * 0.4)); ctx.addLine(to: CGPoint(x: 0, y: -r * 0.15)); ctx.closePath(); ctx.strokePath()
        let a = NSAttributedString(string: "N", attributes: [.font: NSFont.systemFont(ofSize: r * 0.42, weight: .bold), .foregroundColor: NSColor(white: 0.07, alpha: 1)])
        a.draw(at: CGPoint(x: -a.size().width / 2, y: r * 0.95))
        ctx.restoreGState()
    }

    private func drawScaleBar(feetPerInch fpi: Double, _ box: Box) {
        let ctx = box.ctx
        let metric = project.units == .metric
        // Bar length in real units that fits the block.
        let unitPerInch = metric ? fpi * FT : fpi
        let choices: [Double] = metric ? [1, 2, 5, 10, 20, 25, 50, 100] : [5, 10, 20, 25, 40, 50, 100, 200]
        let nice = choices.last { $0 / unitPerInch * 72 <= Double(box.w) * 0.85 } ?? choices[0]
        let total = CGFloat(nice / unitPerInch * 72)
        let y0 = box.h * 0.4
        for i in 0..<4 {
            ctx.setFillColor(i % 2 == 1 ? NSColor.white.cgColor : NSColor(white: 0.07, alpha: 1).cgColor)
            ctx.fill(box.rect(box.pad + total * CGFloat(i) / 4, y0, total / 4, 4.3))
        }
        ctx.setStrokeColor(NSColor(white: 0.07, alpha: 1).cgColor)
        ctx.setLineWidth(0.6)
        ctx.stroke(box.rect(box.pad, y0, total, 4.3))
        box.text("0", box.pad, y0 + 6.5, box.fs * 0.9, align: .center)
        box.text(metric ? "\(Int(nice)) m" : "\(Int(nice))'", box.pad + total, y0 + 6.5, box.fs * 0.9, align: .center)
        box.text(Paper.scaleLabel(feetPerInch: fpi), box.pad, y0 - box.fs * 1.4, box.fs * 0.9, bold: true)
    }

    // MARK: - Legends

    private func drawPlantLegend(_ b: PageBlock, _ box: Box) {
        let ctx = box.ctx, fs = box.fs, pad = box.pad
        box.text("PLANT LEGEND", pad, pad, fs * 1.2, bold: true)
        var groups: [String: (species: String, container: String, n: Int)] = [:]
        for case .plant(let p) in project.objects where p.hidden != true {
            let k = p.species + "|" + p.container
            groups[k, default: (p.species, p.container, 0)].n += 1
        }
        let numbers = Dictionary(uniqueKeysWithValues: project.plantKeys.map { ($0.species, $0.number) })
        let rowH = fs * 2.3
        var y = pad + fs * 2
        box.text("QTY", box.w - pad, y - fs * 0.1, fs * 0.75, bold: true, color: .darkGray, align: .right)
        y += fs * 0.9
        let cat = Catalog.shared
        let sorted = groups.values.sorted { (cat.plant($0.species)?.common ?? "") < (cat.plant($1.species)?.common ?? "") }
        for g in sorted {
            guard y + rowH <= box.h, let d = cat.plant(g.species) else { continue }
            let c = box.p(pad + rowH * 0.45, y + rowH * 0.45)
            let r = rowH * 0.4
            let color = b.props["style"]?.stringValue == "bw" ? NSColor(white: 0.85, alpha: 1) : NSColor(hex: d.foliage)
            ctx.setFillColor(color.cgColor)
            ctx.fillEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
            ctx.setStrokeColor(NSColor(white: 0.2, alpha: 1).cgColor)
            ctx.setLineWidth(0.6)
            ctx.strokeEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
            if let n = numbers[g.species] {
                box.text("\(n)", pad + rowH * 0.45, y + rowH * 0.45 - fs * 0.45, fs * 0.8, bold: true, align: .center)
            }
            box.text(d.common, pad + rowH, y + fs * 0.1, fs, bold: true, maxW: box.w - rowH - pad * 4)
            box.text("\(d.botanical) · \(cat.container(g.container)?.label ?? g.container)", pad + rowH, y + fs * 1.15, fs * 0.82, color: .darkGray, maxW: box.w - rowH - pad * 4)
            box.text("\(g.n)", box.w - pad, y + fs * 0.5, fs * 1.1, bold: true, align: .right)
            y += rowH
        }
        if groups.isEmpty { box.text("No plants placed", pad, y, fs, color: .gray) }
    }

    private func drawObjectLegend(_ box: Box) {
        let fs = box.fs, pad = box.pad
        box.text("OBJECT LEGEND", pad, pad, fs * 1.2, bold: true)
        var counts: [String: Int] = [:]
        for case .item(let i) in project.objects where i.hidden != true { counts[i.item, default: 0] += 1 }
        let cat = Catalog.shared
        let rows = counts.map { (cat.item($0.key)?.name ?? $0.key, $0.value, cat.item($0.key)?.category ?? "") }.sorted { $0.0 < $1.0 }
        let rowH = fs * 2
        let cols = max(1, Int(box.w / 180))
        let colW = (box.w - pad * 2) / CGFloat(cols)
        for (i, r) in rows.enumerated() {
            let x0 = pad + CGFloat(i % cols) * colW, y0 = pad + fs * 2 + CGFloat(i / cols) * rowH
            guard y0 + rowH <= box.h else { break }
            box.text("\(r.1) ×", x0, y0 + fs * 0.3, fs, bold: true)
            box.text(r.0, x0 + fs * 3, y0 + fs * 0.3, fs, maxW: colW - fs * 3.4)
            if !r.2.isEmpty { box.text(r.2.capitalized, x0 + fs * 3, y0 + fs * 1.3, fs * 0.75, color: .gray, maxW: colW - fs * 3.4) }
        }
        if rows.isEmpty { box.text("No objects placed", pad, pad + fs * 2, fs, color: .gray) }
    }

    // MARK: - Quantities

    private func drawData(_ box: Box) {
        let fs = box.fs, pad = box.pad
        box.text("QUANTITIES", pad, pad, fs * 1.2, bold: true)
        var y = pad + fs * 2.2
        let green = NSColor(srgbRed: 0.18, green: 0.36, blue: 0.23, alpha: 1)
        for c in SmartData.compute(project, site: site) where c.id != "plants" && c.id != "objects" {
            guard y + fs * 3 <= box.h else { break }
            box.text(c.label.uppercased(), pad, y, fs * 0.9, bold: true, color: green)
            y += fs * 1.4
            let cols = Array(c.columns.prefix(4))
            let cw = (box.w - pad * 2) * 0.55
            let vw = (box.w - pad * 2) * 0.45 / CGFloat(max(1, cols.count))
            for (k, col) in cols.enumerated() { box.text(col.label, pad + cw + vw * CGFloat(k + 1), y, fs * 0.75, bold: true, color: .darkGray, align: .right) }
            y += fs * 1.1
            for r in c.rows {
                guard y + fs * 1.3 <= box.h else { break }
                box.text(r.label, pad, y, fs * 0.9, maxW: cw - pad)
                for (k, col) in cols.enumerated() {
                    box.text(r.values[col.key]?.formatted(project.units) ?? "", pad + cw + vw * CGFloat(k + 1), y, fs * 0.9, align: .right, maxW: vw - 4)
                }
                y += fs * 1.25
            }
            y += fs * 0.6
        }
    }

    // MARK: - Notes and images

    private func drawNotes(_ b: PageBlock, _ box: Box) {
        box.text(b.props["title"]?.stringValue ?? "NOTES", box.pad, box.pad, box.fs * 1.2, bold: true)
        var y = box.pad + box.fs * 2
        for line in (b.props["text"]?.stringValue ?? "").split(separator: "\n", omittingEmptySubsequences: false) where y + box.fs < box.h {
            box.text(String(line), box.pad, y, box.fs, maxW: box.w - box.pad * 2)
            y += box.fs * 1.35
        }
    }

    private func drawImage(_ b: PageBlock, _ box: Box) {
        if let img = images[b.id] {
            let iw = CGFloat(img.width), ih = CGFloat(img.height)
            let s = max(box.w / iw, box.h / ih)
            box.ctx.interpolationQuality = .high
            box.ctx.draw(img, in: CGRect(x: (box.w - iw * s) / 2, y: (box.h - ih * s) / 2, width: iw * s, height: ih * s))
        } else {
            box.ctx.setFillColor(NSColor(srgbRed: 0.945, green: 0.953, blue: 0.937, alpha: 1).cgColor)
            box.ctx.fill(CGRect(x: 0, y: 0, width: box.w, height: box.h))
            box.text(b.kind == "render" ? "3D view (renders on export)" : "Choose an image for this block", box.w / 2, box.h / 2 - box.fs, box.fs, color: .gray, align: .center)
        }
    }

    // MARK: - Cross section

    private func drawSection(_ b: PageBlock, _ box: Box) {
        let lines = project.sectionLines
        let sec = lines.first { $0.id == b.props["sectionId"]?.stringValue } ?? (lines.indices.contains(Int(b.props["index"]?.doubleValue ?? 0)) ? lines[Int(b.props["index"]?.doubleValue ?? 0)] : nil)
        guard let sec, let prof = SectionProfile.compute(sec, project: project, site: site) else {
            box.text(lines.isEmpty ? "Draw a section line on the plan first (Markup > Section)." : "No section \(Int(b.props["index"]?.doubleValue ?? 0) + 1) on the plan.", box.pad, box.pad, box.fs, color: .gray)
            return
        }
        SectionDrawing.draw(prof, label: sec.label, exaggeration: b.props["exaggeration"]?.doubleValue ?? 1, units: project.units, in: box.ctx, size: CGSize(width: box.w, height: box.h))
    }
}

/// Draws a section profile into a y-up context of the given size.
enum SectionDrawing {
    static func draw(_ prof: SectionProfile, label: String, exaggeration: Double, units: Units, in ctx: CGContext, size: CGSize) {
        let w = size.width, h = size.height
        let L = prof.length
        let ex = max(0.5, exaggeration)
        let padL: CGFloat = 36, padB: CGFloat = 25, padT: CGFloat = 22, padR: CGFloat = 14
        let sx = (w - padL - padR) / CGFloat(L)
        let sz = min(sx * CGFloat(ex), (h - padB - padT) / CGFloat(prof.zMax - prof.zMin))
        func X(_ s: Double) -> CGFloat { padL + CGFloat(s) * sx }
        func Y(_ z: Double) -> CGFloat { padB + CGFloat(z - prof.zMin) * sz }
        let fs: CGFloat = 7.2
        func text(_ s: String, _ p: CGPoint, size: CGFloat = fs, bold: Bool = false, align: NSTextAlignment = .left, color: NSColor = NSColor(white: 0.2, alpha: 1)) {
            let a = NSAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: size, weight: bold ? .bold : .medium), .foregroundColor: color])
            let sz = a.size()
            a.draw(at: CGPoint(x: align == .right ? p.x - sz.width : align == .center ? p.x - sz.width / 2 : p.x, y: p.y - sz.height / 2))
        }
        ctx.saveGState()
        ctx.setFillColor(.white)
        ctx.fill(CGRect(origin: .zero, size: size))

        // Elevation grid.
        let span = prof.zMax - prof.zMin
        let step = units == .metric ? (span > 6 ? 1.0 : 0.5) : (span > 6 ? 5 * FT : FT)
        ctx.setStrokeColor(NSColor(white: 0.89, alpha: 1).cgColor)
        ctx.setLineWidth(0.5)
        var z = (prof.zMin / step).rounded(.up) * step
        while z <= prof.zMax {
            ctx.move(to: CGPoint(x: padL, y: Y(z))); ctx.addLine(to: CGPoint(x: w - padR, y: Y(z))); ctx.strokePath()
            text(LengthFormat.format(abs(z) < 1e-6 ? 0 : z, units: units), CGPoint(x: padL - 3, y: Y(z)), align: .right, color: .darkGray)
            z += step
        }

        // Plants and items beyond the cut, clipped to the plot area.
        ctx.saveGState()
        ctx.clip(to: CGRect(x: padL, y: 0, width: w - padL - padR, height: h))
        for n in prof.beyond {
            let x = X(n.s)
            switch n.kind {
            case .plant(let ht, let sp, let foliage):
                ctx.setAlpha(0.55 + 0.4 * CGFloat(1 - n.distance / max(0.01, prof.depth)))
                let tree = ht > 2.5
                if tree {
                    ctx.setStrokeColor(NSColor(hex: "#5b4636").cgColor)
                    ctx.setLineWidth(max(1.2, sx * 0.15))
                    ctx.move(to: CGPoint(x: x, y: Y(n.base))); ctx.addLine(to: CGPoint(x: x, y: Y(n.base + ht * 0.45))); ctx.strokePath()
                }
                let cy = Y(n.base + (tree ? ht * 0.62 : ht * 0.5)), rx = CGFloat(sp / 2) * sx, ry = CGFloat(tree ? ht * 0.4 : ht * 0.5) * sz
                let r = CGRect(x: x - rx, y: cy - ry, width: 2 * rx, height: 2 * ry)
                ctx.setFillColor(NSColor(hex: foliage).cgColor); ctx.fillEllipse(in: r)
                ctx.setStrokeColor(NSColor(hex: "#2d4a22").cgColor); ctx.setLineWidth(0.6); ctx.strokeEllipse(in: r)
                ctx.setAlpha(1)
            case .item(let wd, let ht):
                let r = CGRect(x: x - CGFloat(wd / 2) * sx, y: Y(n.base), width: CGFloat(wd) * sx, height: CGFloat(ht) * sz)
                ctx.setFillColor(NSColor(white: 0.63, alpha: 0.25).cgColor); ctx.fill(r)
                ctx.setStrokeColor(NSColor(white: 0.4, alpha: 1).cgColor); ctx.setLineWidth(0.6); ctx.stroke(r)
            }
        }

        ctx.restoreGState()

        // Terrain with earth hatching.
        let N = prof.terrain.count - 1
        let ground = CGMutablePath()
        ground.move(to: CGPoint(x: X(0), y: Y(prof.zMin)))
        for i in 0...N { ground.addLine(to: CGPoint(x: X(L * Double(i) / Double(N)), y: Y(prof.terrain[i]))) }
        ground.addLine(to: CGPoint(x: X(L), y: Y(prof.zMin)))
        ground.closeSubpath()
        ctx.addPath(ground); ctx.setFillColor(NSColor(hex: "#e9dcc6").cgColor); ctx.fillPath()
        ctx.saveGState()
        ctx.addPath(ground); ctx.clip()
        ctx.setStrokeColor(NSColor(srgbRed: 0.47, green: 0.35, blue: 0.24, alpha: 0.35).cgColor)
        ctx.setLineWidth(0.5)
        var k = -h
        while k < w { ctx.move(to: CGPoint(x: k, y: 0)); ctx.addLine(to: CGPoint(x: k + h, y: h)); k += 5.8 }
        ctx.strokePath()
        ctx.restoreGState()
        ctx.move(to: CGPoint(x: X(0), y: Y(prof.terrain[0])))
        for i in 1...N { ctx.addLine(to: CGPoint(x: X(L * Double(i) / Double(N)), y: Y(prof.terrain[i]))) }
        ctx.setStrokeColor(NSColor(hex: "#3d2b1a").cgColor); ctx.setLineWidth(1.2); ctx.strokePath()

        // Cut objects.
        for sp in prof.spans {
            let n = sp.top.count - 1
            let path = CGMutablePath()
            for i in 0...n {
                let s = sp.s0 + (sp.s1 - sp.s0) * Double(i) / Double(max(1, n))
                let pt = CGPoint(x: X(s), y: Y(sp.top[i]))
                if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
            }
            for i in stride(from: n, through: 0, by: -1) {
                let s = sp.s0 + (sp.s1 - sp.s0) * Double(i) / Double(max(1, n))
                path.addLine(to: CGPoint(x: X(s), y: Y(sp.bottom[i])))
            }
            path.closeSubpath()
            ctx.addPath(path); ctx.setFillColor(NSColor(hex: sp.color).cgColor); ctx.fillPath()
            ctx.addPath(path); ctx.setStrokeColor(NSColor(white: 0.07, alpha: 1).cgColor); ctx.setLineWidth(0.7); ctx.strokePath()
            if let roof = sp.roof {
                let t0 = sp.top.first ?? 0
                ctx.move(to: CGPoint(x: X(roof.s0), y: Y(t0 - 0.2)))
                ctx.addLine(to: CGPoint(x: X((sp.s0 + sp.s1) / 2), y: Y(roof.peak)))
                ctx.addLine(to: CGPoint(x: X(roof.s1), y: Y(t0 - 0.2)))
                ctx.closePath()
                ctx.setFillColor(NSColor(hex: "#6b6f75").cgColor)
                ctx.drawPath(using: .fillStroke)
            }
            if let lbl = sp.label, CGFloat(sp.s1 - sp.s0) * sx > fs * 4 {
                let mid = (sp.s0 + sp.s1) / 2
                text("\(lbl) \(LengthFormat.format(sp.topAt(mid), units: units))", CGPoint(x: X(mid), y: Y(sp.topAt(mid)) + 6), align: .center, color: NSColor(white: 0.07, alpha: 1))
            }
        }
        text("SECTION \(label)–\(label)′" + (ex != 1 ? "   (vertical ×\(ex.formatted()))" : ""), CGPoint(x: padL, y: 9), size: fs * 1.3, bold: true, color: NSColor(white: 0.07, alpha: 1))
        ctx.restoreGState()
    }
}
