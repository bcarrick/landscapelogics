// Field-ready Crew & Nursery Tear-Sheet PDF renderer (no client pricing exposed).
// Generates a crisp multi-page Letter PDF containing:
// 1) Nursery Order & Pull List with plan tag #, botanical name, container size, qty, and ☐ Ord/Pull/Staged boxes.
// 2) Hardscape & Material Takeoff with exact net quantity and +10% waste order quantity.
// 3) Keyed 2D Field Installation Map (with plant tag numbers and dimensions) + Crew Notes,
//    open Revision checklist items, and live Site Engineering / Compliance alerts.

import AppKit
import LandscapeLogicsCore
import PDFKit

@MainActor
final class TearSheetPDFRenderer {
    let project: Project
    let site: SiteModel
    let brand: CompanyBrandProfile
    let client: ClientRecord?

    private let pageW: CGFloat = 612
    private let pageH: CGFloat = 792
    private let margin: CGFloat = 36
    private var contentW: CGFloat { pageW - margin * 2 }

    private let headerDark = NSColor(srgbRed: 0.125, green: 0.180, blue: 0.155, alpha: 1)
    private let accentSlate = NSColor(srgbRed: 0.18, green: 0.36, blue: 0.27, alpha: 1)
    private let softBg = NSColor(srgbRed: 0.955, green: 0.965, blue: 0.958, alpha: 1)
    private let borderCol = NSColor(srgbRed: 0.80, green: 0.84, blue: 0.81, alpha: 1)
    private let inkDark = NSColor(srgbRed: 0.10, green: 0.12, blue: 0.11, alpha: 1)
    private let inkMuted = NSColor(srgbRed: 0.36, green: 0.40, blue: 0.38, alpha: 1)

    init(project: Project, brand: CompanyBrandProfile, client: ClientRecord? = nil) {
        self.project = project
        self.site = SiteModel(project)
        self.brand = brand
        self.client = client
    }

    func renderPDF() -> Data {
        let nurseryRows = buildNurseryRows()
        let materialRows = buildMaterialRows()

        var pages: [(CGContext, Int, Int) -> Void] = []

        if !nurseryRows.isEmpty {
            let perPage = 22
            var start = 0
            while start < nurseryRows.count {
                let end = min(nurseryRows.count, start + perPage)
                let slice = Array(nurseryRows[start..<end])
                let totalPlants = nurseryRows.reduce(0) { $0 + $1.qty }
                let isLast = end == nurseryRows.count
                pages.append { ctx, num, total in
                    self.drawNurseryPage(rows: slice, showTotal: isLast, totalQty: totalPlants, in: ctx, pageNum: num, totalPages: total)
                }
                start = end
            }
        }

        pages.append { ctx, num, total in
            self.drawMaterialTakeoffPage(rows: materialRows, in: ctx, pageNum: num, totalPages: total)
        }

        pages.append { ctx, num, total in
            self.drawFieldMapAndCrewBriefPage(in: ctx, pageNum: num, totalPages: total)
        }

        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data as CFMutableData) else { return Data() }
        var mediaBox = CGRect(x: 0, y: 0, width: pageW, height: pageH)
        let info: [CFString: Any] = [
            kCGPDFContextTitle: "\(project.name) — Crew & Nursery Tear-Sheet",
            kCGPDFContextCreator: "Landscape Logics for Mac",
        ]
        guard let ctx = CGContext(consumer: consumer, mediaBox: &mediaBox, info as CFDictionary) else { return Data() }

        let total = pages.count
        for (i, drawPage) in pages.enumerated() {
            var box = mediaBox
            let pageInfo = [kCGPDFContextMediaBox: Data(bytes: &box, count: MemoryLayout<CGRect>.size)] as CFDictionary
            ctx.beginPDFPage(pageInfo)
            let ns = NSGraphicsContext(cgContext: ctx, flipped: false)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = ns
            ctx.setFillColor(NSColor.white.cgColor)
            ctx.fill(mediaBox)
            drawPage(ctx, i + 1, total)
            NSGraphicsContext.restoreGraphicsState()
            ctx.endPDFPage()
        }
        ctx.closePDF()
        return data as Data
    }

    // MARK: - Data Extraction

    private struct NurseryRow {
        var tag: Int?
        var common: String
        var botanical: String
        var container: String
        var foliageHex: String
        var qty: Int
    }

    private struct MaterialRow {
        var category: String
        var label: String
        var netQty: Double
        var orderQty: Double
        var unit: String
    }

    private func buildNurseryRows() -> [NurseryRow] {
        var groups: [String: (species: String, container: String, qty: Int)] = [:]
        for case .plant(let p) in project.objects where p.hidden != true {
            let k = p.species + "|" + p.container
            groups[k, default: (p.species, p.container, 0)].qty += 1
        }
        let tagMap = Dictionary(uniqueKeysWithValues: project.plantKeys.map { ($0.species, $0.number) })
        let cat = Catalog.shared
        return groups.values.compactMap { g in
            guard let d = cat.plant(g.species) else { return nil }
            return NurseryRow(
                tag: tagMap[g.species],
                common: d.common,
                botanical: d.botanical,
                container: cat.container(g.container)?.label ?? g.container,
                foliageHex: d.foliage,
                qty: g.qty
            )
        }.sorted { ($0.tag ?? 999) < ($1.tag ?? 999) }
    }

    private func buildMaterialRows() -> [MaterialRow] {
        // Pull non-plant material lines from SmartData.estimate (excluding prices!) with +10% waste factor for area/length/volume.
        let lines = SmartData.estimate(project, site: site).filter { $0.category != "plant" }
        return lines.map { l in
            let wasteMult = (l.unit == "ea") ? 1.0 : 1.10
            return MaterialRow(
                category: l.category.capitalized,
                label: l.label,
                netQty: l.qty,
                orderQty: l.qty * wasteMult,
                unit: l.unit
            )
        }
    }

    // MARK: - Drawing Primitives

    private func r(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
        CGRect(x: x, y: pageH - y - h, width: w, height: h)
    }

    private func fillRounded(_ ctx: CGContext, rect: CGRect, radius: CGFloat, fill: NSColor? = nil, stroke: NSColor? = nil, lw: CGFloat = 0.75) {
        let path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
        if let fill {
            ctx.saveGState(); ctx.setFillColor(fill.cgColor); ctx.addPath(path); ctx.fillPath(); ctx.restoreGState()
        }
        if let stroke {
            ctx.saveGState(); ctx.setStrokeColor(stroke.cgColor); ctx.setLineWidth(lw); ctx.addPath(path); ctx.strokePath(); ctx.restoreGState()
        }
    }

    @discardableResult
    private func text(_ s: String, x: CGFloat, y: CGFloat, size: CGFloat, weight: NSFont.Weight = .regular, color: NSColor? = nil, align: NSTextAlignment = .left, maxW: CGFloat? = nil) -> CGSize {
        let col = color ?? inkDark
        let font = NSFont.systemFont(ofSize: size, weight: weight)
        var attr = NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: col])
        if let maxW, attr.size().width > maxW {
            var t = s
            while attr.size().width > maxW && t.count > 1 {
                t.removeLast()
                attr = NSAttributedString(string: t + "…", attributes: [.font: font, .foregroundColor: col])
            }
        }
        let sz = attr.size()
        let ox: CGFloat = align == .right ? x - sz.width : align == .center ? x - sz.width / 2 : x
        attr.draw(at: CGPoint(x: ox, y: pageH - y - sz.height))
        return sz
    }

    private func drawCheckbox(_ ctx: CGContext, x: CGFloat, y: CGFloat, size: CGFloat = 10) {
        ctx.setStrokeColor(inkMuted.cgColor)
        ctx.setLineWidth(0.9)
        ctx.stroke(r(x, y, size, size))
    }

    private func drawJobBanner(section: String, in ctx: CGContext) {
        ctx.setFillColor(headerDark.cgColor)
        ctx.fill(r(0, 0, pageW, 74))

        text("CREW & NURSERY TEAR-SHEET  ·  \(section.uppercased())", x: margin, y: 12, size: 8.2, weight: .bold, color: NSColor(srgbRed: 0.65, green: 0.82, blue: 0.70, alpha: 1))
        text(project.name, x: margin, y: 27, size: 16, weight: .bold, color: .white, maxW: 320)
        let addr = !project.info.address.isEmpty ? project.info.address : project.site.address
        let clientLine = [client?.name ?? project.info.client, client?.phone ?? project.info.clientPhone, addr].filter { !$0.isEmpty }.joined(separator: "  ·  ")
        if !clientLine.isEmpty {
            text(clientLine, x: margin, y: 50, size: 8.5, color: NSColor.white.withAlphaComponent(0.84), maxW: 380)
        }

        let quote = project.crm?.proposal?.quoteNumber ?? "INTERNAL"
        text("JOB # \(quote)", x: pageW - margin, y: 15, size: 9.5, weight: .bold, color: .white, align: .right)
        text("811 Ticket #: ________________", x: pageW - margin, y: 34, size: 8.2, color: NSColor.white.withAlphaComponent(0.85), align: .right)
        text("Install Date: ________________", x: pageW - margin, y: 50, size: 8.2, color: NSColor.white.withAlphaComponent(0.85), align: .right)
    }

    private func drawFooter(in ctx: CGContext, pageNum: Int, totalPages: Int) {
        let fy = pageH - 30
        ctx.setFillColor(borderCol.cgColor)
        ctx.fill(r(margin, fy - 6, contentW, 0.75))
        let co = brand.companyName.isEmpty ? "Landscape Logics for Mac — Field Copy (No Pricing)" : "\(brand.companyName) — Internal Crew / Nursery Copy (No Pricing)"
        text(co, x: margin, y: fy, size: 7.8, color: inkMuted, maxW: contentW * 0.7)
        text("Page \(pageNum) of \(totalPages)", x: pageW - margin, y: fy, size: 7.8, weight: .semibold, color: inkMuted, align: .right)
    }

    // MARK: - Page 1: Nursery Pull List

    private func drawNurseryPage(rows: [NurseryRow], showTotal: Bool, totalQty: Int, in ctx: CGContext, pageNum: Int, totalPages: Int) {
        drawJobBanner(section: "Nursery Order & Pull List", in: ctx)

        var y: CGFloat = 90
        let hdrH: CGFloat = 22
        fillRounded(ctx, rect: r(margin, y, contentW, hdrH), radius: 4, fill: accentSlate)
        text("TAG", x: margin + 10, y: y + 6, size: 7.8, weight: .bold, color: .white)
        text("COMMON NAME", x: margin + 44, y: y + 6, size: 7.8, weight: .bold, color: .white)
        text("BOTANICAL NAME", x: margin + 195, y: y + 6, size: 7.8, weight: .bold, color: .white)
        text("SIZE", x: margin + 350, y: y + 6, size: 7.8, weight: .bold, color: .white)
        text("QTY", x: margin + 426, y: y + 6, size: 7.8, weight: .bold, color: .white, align: .right)
        text("ORD", x: margin + 455, y: y + 6, size: 7.5, weight: .bold, color: .white, align: .center)
        text("PULL", x: margin + 488, y: y + 6, size: 7.5, weight: .bold, color: .white, align: .center)
        text("LOAD", x: margin + 521, y: y + 6, size: 7.5, weight: .bold, color: .white, align: .center)
        y += hdrH + 4

        let rowH: CGFloat = 26
        for (idx, row) in rows.enumerated() {
            if idx % 2 == 1 {
                ctx.setFillColor(softBg.cgColor)
                ctx.fill(r(margin, y, contentW, rowH))
            }
            let sw = r(margin + 10, y + 4, 18, 18)
            ctx.setFillColor(NSColor(hex: row.foliageHex).cgColor)
            ctx.fillEllipse(in: sw)
            if let tag = row.tag {
                text("\(tag)", x: margin + 19, y: y + 7.5, size: 7.8, weight: .bold, color: .white, align: .center)
            }
            text(row.common, x: margin + 44, y: y + 7, size: 8.8, weight: .semibold, maxW: 145)
            text(row.botanical, x: margin + 195, y: y + 7.5, size: 8.2, color: inkMuted, maxW: 148)
            text(row.container, x: margin + 350, y: y + 7.5, size: 8.4, maxW: 54)
            text("\(row.qty)", x: margin + 426, y: y + 7, size: 9.2, weight: .bold, color: accentSlate, align: .right)

            drawCheckbox(ctx, x: margin + 450, y: y + 8)
            drawCheckbox(ctx, x: margin + 483, y: y + 8)
            drawCheckbox(ctx, x: margin + 516, y: y + 8)

            ctx.setFillColor(borderCol.withAlphaComponent(0.6).cgColor)
            ctx.fill(r(margin, y + rowH, contentW, 0.5))
            y += rowH
        }

        if showTotal {
            y += 10
            fillRounded(ctx, rect: r(margin, y, contentW, 28), radius: 5, fill: softBg, stroke: borderCol)
            text("Total Nursery Units to Pull & Stage", x: margin + 12, y: y + 8, size: 9.5, weight: .bold, color: accentSlate)
            text("\(totalQty) plants / trees", x: margin + 426, y: y + 8, size: 9.8, weight: .bold, color: accentSlate, align: .right)
        }

        drawFooter(in: ctx, pageNum: pageNum, totalPages: totalPages)
    }

    // MARK: - Page 2: Hardscape & Material Takeoff (+10% Waste)

    private func drawMaterialTakeoffPage(rows: [MaterialRow], in ctx: CGContext, pageNum: Int, totalPages: Int) {
        drawJobBanner(section: "Hardscape & Material Takeoff", in: ctx)

        var y: CGFloat = 90
        text("Quantities calculated from 2D/3D design geometry. Area, linear & volume orders include a 10% waste allowance.", x: margin, y: y, size: 8.5, color: inkMuted, maxW: contentW)
        y += 20

        let hdrH: CGFloat = 22
        fillRounded(ctx, rect: r(margin, y, contentW, hdrH), radius: 4, fill: accentSlate)
        text("CATEGORY", x: margin + 10, y: y + 6, size: 7.8, weight: .bold, color: .white)
        text("MATERIAL / SCOPE ITEM", x: margin + 96, y: y + 6, size: 7.8, weight: .bold, color: .white)
        text("NET QTY", x: margin + 345, y: y + 6, size: 7.8, weight: .bold, color: .white, align: .right)
        text("+10% ORDER", x: margin + 432, y: y + 6, size: 7.8, weight: .bold, color: .white, align: .right)
        text("UNIT", x: margin + 452, y: y + 6, size: 7.8, weight: .bold, color: .white)
        text("ORD", x: margin + 516, y: y + 6, size: 7.8, weight: .bold, color: .white, align: .center)
        y += hdrH + 4

        let rowH: CGFloat = 24
        if rows.isEmpty {
            text("No hardscape or structural material takeoff lines found in this project.", x: margin + 10, y: y + 10, size: 9, color: inkMuted)
        } else {
            for (idx, row) in rows.prefix(24).enumerated() {
                if idx % 2 == 1 {
                    ctx.setFillColor(softBg.cgColor)
                    ctx.fill(r(margin, y, contentW, rowH))
                }
                let fmt: (Double) -> String = { row.unit == "ea" ? String(format: "%.0f", $0.rounded(.up)) : String(format: "%.1f", $0) }
                text(row.category, x: margin + 10, y: y + 6.5, size: 8.2, weight: .semibold, color: inkMuted, maxW: 80)
                text(row.label, x: margin + 96, y: y + 6.5, size: 8.8, weight: .medium, maxW: 195)
                text(fmt(row.netQty), x: margin + 345, y: y + 6.5, size: 8.8, align: .right)
                text(fmt(row.orderQty), x: margin + 432, y: y + 6.5, size: 9, weight: .bold, color: accentSlate, align: .right)
                text(row.unit, x: margin + 452, y: y + 6.5, size: 8.4, color: inkMuted)
                drawCheckbox(ctx, x: margin + 511, y: y + 7)
                ctx.setFillColor(borderCol.withAlphaComponent(0.6).cgColor)
                ctx.fill(r(margin, y + rowH, contentW, 0.5))
                y += rowH
            }
        }

        drawFooter(in: ctx, pageNum: pageNum, totalPages: totalPages)
    }

    // MARK: - Page 3: Keyed Field Map & Crew Brief

    private func drawFieldMapAndCrewBriefPage(in ctx: CGContext, pageNum: Int, totalPages: Int) {
        drawJobBanner(section: "Field Layout Map & Crew Brief", in: ctx)

        let mapY: CGFloat = 88
        let mapH: CGFloat = 450
        let mapRect = r(margin, mapY, contentW, mapH)

        ctx.saveGState()
        ctx.addPath(CGPath(roundedRect: mapRect, cornerWidth: 6, cornerHeight: 6, transform: nil))
        ctx.clip()
        ctx.translateBy(x: mapRect.minX, y: mapRect.minY)
        let canvas = PlanCanvas(frame: CGRect(x: 0, y: 0, width: mapRect.width, height: mapRect.height))
        canvas.update(project: project, selection: nil, tool: .select, fitRequest: 0)
        canvas.printMode = true
        canvas.showDims = true
        canvas.showLabels = true
        canvas.plantTags = true
        let s = project.site
        var extent = Rect2(minX: s.x, minY: s.y, maxX: s.x + s.width, maxY: s.y + s.depth)
        for o in project.objects where !o.isHidden && o.type != "markup" && o.type != "section" {
            if let b = o.bounds { extent = extent.union(b) }
        }
        let ptsPerM = min(mapRect.width * 0.90 / max(1, extent.width), mapRect.height * 0.90 / max(1, extent.height))
        canvas.setView(center: extent.center, scale: ptsPerM)
        canvas.draw(canvas.bounds)
        ctx.restoreGState()
        fillRounded(ctx, rect: mapRect, radius: 6, stroke: borderCol, lw: 1)

        // Bottom 2-column Crew Brief
        let briefY = mapY + mapH + 16
        let briefH: CGFloat = 190
        let colW = (contentW - 14) / 2

        // Left: Revisions & Crew Instructions
        fillRounded(ctx, rect: r(margin, briefY, colW, briefH), radius: 6, fill: softBg, stroke: borderCol)
        text("CREW NOTES & ACTIVE CHECKLIST", x: margin + 12, y: briefY + 10, size: 8.2, weight: .bold, color: accentSlate)
        var ly = briefY + 28
        let openRevs = (project.crm?.revisions ?? []).filter { !$0.done }
        if !openRevs.isEmpty {
            for rev in openRevs.prefix(5) {
                drawCheckbox(ctx, x: margin + 12, y: ly + 1, size: 8.5)
                text(rev.title, x: margin + 26, y: ly, size: 8.4, maxW: colW - 36)
                ly += 17
            }
        }
        let notes = project.info.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        if !notes.isEmpty && ly < briefY + briefH - 22 {
            text("Site Notes: \(notes)", x: margin + 12, y: ly + 4, size: 8.2, color: inkMuted, maxW: colW - 24)
        } else if openRevs.isEmpty {
            text("Verify property stakes, utility locates (811), and irrigation sleeves prior to excavation.", x: margin + 12, y: ly, size: 8.3, color: inkMuted, maxW: colW - 24)
        }

        // Right: Live Site Compliance & Engineering Flags
        let rx = margin + colW + 14
        fillRounded(ctx, rect: r(rx, briefY, colW, briefH), radius: 6, fill: softBg, stroke: borderCol)
        text("SITE COMPLIANCE & GRADING ALERTS", x: rx + 12, y: briefY + 10, size: 8.2, weight: .bold, color: accentSlate)
        let comp = SiteCompliance.analyze(project, site: site)
        let drain = SiteAnalysis.computeDrainage(project, site: site, gridResolution: 14)
        var ry = briefY + 28
        func flagLine(_ label: String, _ value: String, warn: Bool = false) {
            guard ry + 16 < briefY + briefH - 8 else { return }
            text(label, x: rx + 12, y: ry, size: 8.2, color: inkMuted)
            text(value, x: rx + colW - 12, y: ry, size: 8.4, weight: .semibold, color: warn ? NSColor.systemRed : inkDark, align: .right, maxW: colW * 0.55)
            ry += 18
        }
        flagLine("Impervious Coverage", String(format: "%.1f%% (Max %.0f%%)", comp.impervious.imperviousPercent, comp.impervious.maxPercent), warn: comp.impervious.isOverLimit)
        flagLine("Setback Encroachments", comp.setbacks.violations.isEmpty ? "None" : "\(comp.setbacks.violations.count) flagged", warn: !comp.setbacks.violations.isEmpty)
        flagLine("Average / Max Slope", String(format: "%.1f%% / %.1f%%", drain.averageSlopePercent, drain.maxSlopePercent), warn: drain.maxSlopePercent > 10)
        flagLine("Ponding Depressions", drain.pondingZones.isEmpty ? "None detected" : "\(drain.pondingZones.count) low pocket(s)", warn: !drain.pondingZones.isEmpty)
        flagLine("Foundation Drainage", drain.foundationWarnings.isEmpty ? "Positive slope away" : "Check slope toward house", warn: !drain.foundationWarnings.isEmpty)

        drawFooter(in: ctx, pageNum: pageNum, totalPages: totalPages)
    }
}
