// One-click Branded Client Proposal PDF renderer.
// Combines company branding/logo, hero 3D renders, vector 2D site plan, plant schedule,
// itemized Smart Data estimate, optional add-ons, deposit/payment schedule, terms,
// and a client approval signature block into a polished multi-page Letter PDF.

import AppKit
import LandscapeLogicsCore
import PDFKit
import simd

@MainActor
final class ProposalPDFRenderer {
    struct RenderBundle {
        var coverHero: CGImage?
        var perspectives: [(title: String, image: CGImage)] = []
    }

    let project: Project
    let site: SiteModel
    let brand: CompanyBrandProfile
    let client: ClientRecord?
    let settings: ProposalSettings
    var bundle = RenderBundle()

    private let pageW: CGFloat = 612
    private let pageH: CGFloat = 792
    private let margin: CGFloat = 40
    private var contentW: CGFloat { pageW - margin * 2 }

    // Brand palette
    private let brandGreen = NSColor(srgbRed: 0.137, green: 0.259, blue: 0.204, alpha: 1) // #234234
    private let brandSage = NSColor(srgbRed: 0.651, green: 0.796, blue: 0.690, alpha: 1)  // #A6CBB0
    private let softTint = NSColor(srgbRed: 0.957, green: 0.969, blue: 0.957, alpha: 1)   // #F4F7F4
    private let altRow = NSColor(srgbRed: 0.973, green: 0.984, blue: 0.973, alpha: 1)     // #F8FBF8
    private let borderCol = NSColor(srgbRed: 0.855, green: 0.886, blue: 0.863, alpha: 1)  // #DAE2DC
    private let inkDark = NSColor(srgbRed: 0.110, green: 0.141, blue: 0.125, alpha: 1)    // #1C2420
    private let inkMuted = NSColor(srgbRed: 0.353, green: 0.400, blue: 0.376, alpha: 1)   // #5A6660

    init(
        project: Project,
        brand: CompanyBrandProfile,
        client: ClientRecord? = nil,
        settings: ProposalSettings? = nil
    ) {
        self.project = project
        self.site = SiteModel(project)
        self.brand = brand
        self.client = client
        self.settings = settings ?? project.crm?.proposal ?? ProposalSettings(
            quoteNumber: ProposalSettings.defaultQuoteNumber(sequence: max(1, brand.nextQuoteSequence)),
            depositPercent: brand.defaultDepositPercent,
            paymentSchedule: brand.defaultPaymentSchedule,
            terms: brand.defaultTerms
        )
    }

    // MARK: - 3D Preparation

    /// Renders up to 3 high-resolution 3D perspectives using OffscreenScene (cover hero + 2 showcase views).
    func prepareRenders(previewQuality: Bool = false) async {
        let size = previewQuality ? CGSize(width: 960, height: 540) : CGSize(width: 1600, height: 900)
        let settle = previewQuality ? 2 : 4
        guard let scene = try? await OffscreenScene(project, size: size) else { return }

        let s = project.site
        let cx = Float(s.x + s.width / 2)
        let cz = Float(-(s.y + s.depth / 2))
        let span = Float(max(s.width, s.depth))

        // Camera 1: Hero 3/4 Architectural View (or first saved camera)
        let heroCam: Renderers.Camera
        if let first = project.savedCameras.first, first.position.count == 3, first.target.count == 3 {
            heroCam = Renderers.Camera(
                eye: SIMD3(first.position.map(Float.init)),
                target: SIMD3(first.target.map(Float.init)),
                fov: Float(first.fov)
            )
            if let t = first.time { await scene.setTime(t) }
        } else {
            let dist = max(14, span * 0.56)
            let yaw: Float = -0.62
            let pitch: Float = 0.24
            let target = SIMD3<Float>(cx, 1.4, cz)
            let eye = target + SIMD3<Float>(
                sin(yaw) * cos(pitch) * dist,
                sin(pitch) * dist,
                cos(yaw) * cos(pitch) * dist
            )
            heroCam = Renderers.Camera(eye: eye, target: target, fov: 46)
        }
        scene.setCamera(heroCam)
        bundle.coverHero = try? await scene.render(settle: settle)

        guard settings.includeHeroRenders else {
            bundle.perspectives = []
            return
        }

        var extra: [(String, CGImage)] = []
        if project.savedCameras.count >= 2 {
            for c in project.savedCameras.dropFirst().prefix(2) where c.position.count == 3 && c.target.count == 3 {
                let cam = Renderers.Camera(
                    eye: SIMD3(c.position.map(Float.init)),
                    target: SIMD3(c.target.map(Float.init)),
                    fov: Float(c.fov)
                )
                if let t = c.time { await scene.setTime(t) }
                scene.setCamera(cam)
                if let img = try? await scene.render(settle: settle) {
                    extra.append((c.name, img))
                }
            }
        } else {
            // Aerial Site Overview
            await scene.setTime(project.env.time)
            scene.setCamera(Renderers.Camera.overview(project))
            if let img = try? await scene.render(settle: settle) {
                extra.append(("Aerial Property Overview", img))
            }
            // Eye-Level Backyard Perspective
            let dist = max(9.5, span * 0.36)
            let yaw: Float = -0.32
            let pitch: Float = 0.09
            let target = SIMD3<Float>(cx, 1.5, cz)
            let eye = target + SIMD3<Float>(
                sin(yaw) * cos(pitch) * dist,
                sin(pitch) * dist,
                cos(yaw) * cos(pitch) * dist
            )
            scene.setCamera(Renderers.Camera(eye: eye, target: target, fov: 48))
            if let img = try? await scene.render(settle: settle) {
                extra.append(("Eye-Level Outdoor Living Perspective", img))
            }
        }
        bundle.perspectives = extra
    }

    // MARK: - PDF Generation

    func renderPDF() -> Data {
        // Two-pass approach: collect page drawing closures so we know exact total page count for "Page X of Y".
        var pages: [(CGContext, Int, Int) -> Void] = []

        pages.append { ctx, num, total in
            self.drawCoverPage(in: ctx, pageNum: num, totalPages: total)
        }

        if settings.includePlan {
            pages.append { ctx, num, total in
                self.drawSitePlanPage(in: ctx, pageNum: num, totalPages: total)
            }
        }

        if settings.includeHeroRenders && !bundle.perspectives.isEmpty {
            pages.append { ctx, num, total in
                self.drawPerspectivesPage(in: ctx, pageNum: num, totalPages: total)
            }
        }

        if settings.includePlantSchedule {
            let plantRows = groupedPlants()
            if !plantRows.isEmpty {
                let perPage = 21
                var start = 0
                while start < plantRows.count {
                    let end = min(plantRows.count, start + perPage)
                    let slice = Array(plantRows[start..<end])
                    let isLast = end == plantRows.count
                    let totalPlantCount = plantRows.reduce(0) { $0 + $1.qty }
                    pages.append { ctx, num, total in
                        self.drawPlantSchedulePage(rows: slice, showGrandTotal: isLast, totalPlantCount: totalPlantCount, in: ctx, pageNum: num, totalPages: total)
                    }
                    start = end
                }
            }
        }

        if settings.includeBloomCalendar {
            let report = BloomCalendar.compute(project)
            if !report.rows.isEmpty {
                pages.append { ctx, num, total in
                    self.drawBloomCalendarPage(report: report, in: ctx, pageNum: num, totalPages: total)
                }
            }
        }

        if settings.includeEstimate {
            let lines = SmartData.estimate(project, site: site)
            let chunks = paginateEstimate(lines)
            for (idx, chunk) in chunks.enumerated() {
                let isLastEstimateChunk = idx == chunks.count - 1
                pages.append { ctx, num, total in
                    self.drawEstimatePage(
                        lines: chunk,
                        allLines: lines,
                        showTotalsAndAddOns: isLastEstimateChunk,
                        in: ctx,
                        pageNum: num,
                        totalPages: total
                    )
                }
            }
        }

        if settings.includeSignatureBlock {
            pages.append { ctx, num, total in
                self.drawTermsAndApprovalPage(in: ctx, pageNum: num, totalPages: total)
            }
        }

        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data as CFMutableData) else { return Data() }
        var mediaBox = CGRect(x: 0, y: 0, width: pageW, height: pageH)
        let title = "\(project.name) — Client Proposal (\(settings.quoteNumber))"
        let info: [CFString: Any] = [
            kCGPDFContextTitle: title,
            kCGPDFContextCreator: "Landscape Logics for Mac",
            kCGPDFContextAuthor: effectiveCompanyName,
        ]
        guard let ctx = CGContext(consumer: consumer, mediaBox: &mediaBox, info as CFDictionary) else { return Data() }

        let totalPages = pages.count
        for (i, drawPage) in pages.enumerated() {
            var box = mediaBox
            let pageInfo = [kCGPDFContextMediaBox: Data(bytes: &box, count: MemoryLayout<CGRect>.size)] as CFDictionary
            ctx.beginPDFPage(pageInfo)
            let ns = NSGraphicsContext(cgContext: ctx, flipped: false)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = ns
            ctx.setFillColor(NSColor.white.cgColor)
            ctx.fill(mediaBox)
            drawPage(ctx, i + 1, totalPages)
            NSGraphicsContext.restoreGraphicsState()
            ctx.endPDFPage()
        }
        ctx.closePDF()
        return data as Data
    }

    // MARK: - Helpers

    private var effectiveCompanyName: String {
        if !brand.companyName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return brand.companyName }
        if !project.info.company.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return project.info.company }
        if let d = UserDefaults.standard.string(forKey: "company"), !d.isEmpty { return d }
        return "Landscape Design Studio"
    }

    private var effectiveClientName: String {
        if let c = client?.name, !c.isEmpty { return c }
        if !project.info.client.isEmpty { return project.info.client }
        return "Valued Client"
    }

    private var effectiveClientEmail: String {
        if let c = client?.email, !c.isEmpty { return c }
        return project.info.clientEmail
    }

    private var effectiveClientPhone: String {
        if let c = client?.phone, !c.isEmpty { return c }
        return project.info.clientPhone
    }

    private var effectiveAddress: String {
        if let c = client?.address, !c.isEmpty { return c }
        if !project.info.address.isEmpty { return project.info.address }
        return project.site.address
    }

    private var effectiveDesigner: String {
        if !project.info.designer.isEmpty { return project.info.designer }
        return UserDefaults.standard.string(forKey: "designer") ?? ""
    }

    private func estimateTotals() -> (base: Double, includedAddOns: Double, grand: Double, deposit: Double) {
        let lines = SmartData.estimate(project, site: site)
        let base = lines.reduce(0) { $0 + $1.total }
        let inc = settings.addOns.filter(\.included).reduce(0) { $0 + $1.price }
        let grand = base + inc
        let dep = grand * max(0, min(100, settings.depositPercent)) / 100.0
        return (base, inc, grand, dep)
    }

    private func autoScopeSummary() -> String {
        let manual = settings.scopeSummary.trimmingCharacters(in: .whitespacesAndNewlines)
        if !manual.isEmpty { return manual }
        let notes = project.info.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        if !notes.isEmpty { return notes }

        var parts: [String] = []
        let cats = SmartData.compute(project, site: site)
        for cat in cats.prefix(4) {
            if cat.id == "plants" {
                let count = project.objects.reduce(0) { if case .plant(let p) = $1, p.hidden != true { return $0 + 1 }; return $0 }
                if count > 0 { parts.append("\(count) custom-selected plants & trees") }
            } else {
                parts.append(cat.label.lowercased())
            }
        }
        if parts.isEmpty {
            return "Comprehensive custom landscape architecture, site preparation, material supply, and professional installation tailored to the property."
        }
        return "Custom landscape design & installation encompassing " + parts.joined(separator: ", ") + ", complete with site preparation, grading, and final walkthrough."
    }

    private func money(_ v: Double) -> String {
        let f = NumberFormatter()
        f.numberStyle = .currency
        f.currencyCode = "USD"
        f.maximumFractionDigits = 0
        return f.string(from: NSNumber(value: v)) ?? "$\(Int(v.rounded()))"
    }

    private func moneyExact(_ v: Double) -> String {
        let f = NumberFormatter()
        f.numberStyle = .currency
        f.currencyCode = "USD"
        f.maximumFractionDigits = 2
        f.minimumFractionDigits = 2
        return f.string(from: NSNumber(value: v)) ?? String(format: "$%.2f", v)
    }

    /// Top-left y-down rect to CoreGraphics y-up rect.
    private func r(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
        CGRect(x: x, y: pageH - y - h, width: w, height: h)
    }

    private func fillRounded(_ ctx: CGContext, rect: CGRect, radius: CGFloat, fill: NSColor? = nil, stroke: NSColor? = nil, lineWidth: CGFloat = 0.75) {
        let path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
        if let fill {
            ctx.saveGState()
            ctx.setFillColor(fill.cgColor)
            ctx.addPath(path)
            ctx.fillPath()
            ctx.restoreGState()
        }
        if let stroke {
            ctx.saveGState()
            ctx.setStrokeColor(stroke.cgColor)
            ctx.setLineWidth(lineWidth)
            ctx.addPath(path)
            ctx.strokePath()
            ctx.restoreGState()
        }
    }

    @discardableResult
    private func drawText(
        _ s: String,
        x: CGFloat,
        y: CGFloat,
        size: CGFloat,
        weight: NSFont.Weight = .regular,
        color: NSColor? = nil,
        align: NSTextAlignment = .left,
        maxW: CGFloat? = nil
    ) -> CGSize {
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

    /// Draws wrapped multi-line text inside a top-left rect and returns actual height used.
    @discardableResult
    private func drawWrappedText(
        _ s: String,
        x: CGFloat,
        y: CGFloat,
        w: CGFloat,
        maxH: CGFloat,
        size: CGFloat,
        weight: NSFont.Weight = .regular,
        color: NSColor? = nil,
        lineSpacing: CGFloat = 3
    ) -> CGFloat {
        let para = NSMutableParagraphStyle()
        para.lineSpacing = lineSpacing
        para.lineBreakMode = .byWordWrapping
        let attr = NSAttributedString(string: s, attributes: [
            .font: NSFont.systemFont(ofSize: size, weight: weight),
            .foregroundColor: color ?? inkDark,
            .paragraphStyle: para,
        ])
        let bounding = attr.boundingRect(with: NSSize(width: w, height: maxH), options: [.usesLineFragmentOrigin, .usesFontLeading])
        let usedH = min(maxH, ceil(bounding.height) + 2)
        attr.draw(in: r(x, y, w, usedH))
        return usedH
    }

    private func drawAspectFillImage(_ img: CGImage, in rect: CGRect, ctx: CGContext, cornerRadius: CGFloat = 8) {
        ctx.saveGState()
        let clip = CGPath(roundedRect: rect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)
        ctx.addPath(clip)
        ctx.clip()
        let iw = CGFloat(img.width), ih = CGFloat(img.height)
        let scale = max(rect.width / iw, rect.height / ih)
        let dw = iw * scale, dh = ih * scale
        ctx.interpolationQuality = .high
        ctx.draw(img, in: CGRect(x: rect.midX - dw / 2, y: rect.midY - dh / 2, width: dw, height: dh))
        ctx.restoreGState()
        fillRounded(ctx, rect: rect, radius: cornerRadius, stroke: borderCol, lineWidth: 0.9)
    }

    private func drawPageHeader(sectionTitle: String, subtitle: String? = nil, in ctx: CGContext) {
        // Subtle green accent bar at top
        ctx.setFillColor(brandGreen.cgColor)
        ctx.fill(r(0, 0, pageW, 6))

        drawText(sectionTitle.uppercased(), x: margin, y: 26, size: 15, weight: .bold, color: brandGreen)
        if let subtitle, !subtitle.isEmpty {
            drawText(subtitle, x: margin, y: 46, size: 9.2, color: inkMuted, maxW: contentW * 0.72)
        }
        drawText(project.name, x: pageW - margin, y: 27, size: 10.5, weight: .semibold, color: inkDark, align: .right, maxW: 210)
        drawText("Quote \(settings.quoteNumber)  ·  \(CRMDate.displayShort(settings.issueDate))", x: pageW - margin, y: 43, size: 8.5, color: inkMuted, align: .right, maxW: 210)

        ctx.setFillColor(borderCol.cgColor)
        ctx.fill(r(margin, 64, contentW, 1))
    }

    private func drawPageFooter(in ctx: CGContext, pageNum: Int, totalPages: Int) {
        let fy: CGFloat = pageH - 36
        ctx.setFillColor(borderCol.cgColor)
        ctx.fill(r(margin, fy - 6, contentW, 0.75))
        let leftParts = [effectiveCompanyName, brand.phone, brand.website].filter { !$0.isEmpty }
        drawText(leftParts.joined(separator: "  ·  "), x: margin, y: fy, size: 8, color: inkMuted, maxW: contentW * 0.65)
        drawText("Quote \(settings.quoteNumber)  ·  Page \(pageNum) of \(totalPages)", x: pageW - margin, y: fy, size: 8, weight: .medium, color: inkMuted, align: .right)
    }

    // MARK: - Page 1: Branded Executive Cover

    private func drawCoverPage(in ctx: CGContext, pageNum: Int, totalPages: Int) {
        // Forest green header band
        let bandH: CGFloat = 112
        ctx.setFillColor(brandGreen.cgColor)
        ctx.fill(r(0, 0, pageW, bandH))
        // Crisp sage accent hairline under banner
        ctx.setFillColor(brandSage.cgColor)
        ctx.fill(r(0, bandH, pageW, 3))

        // Company logo or clean monogram badge
        var textX = margin
        if let logoData = brand.logoData,
           let src = CGImageSourceCreateWithData(logoData as CFData, nil),
           let logoImg = CGImageSourceCreateImageAtIndex(src, 0, nil) {
            let boxRect = r(margin, 22, 68, 68)
            fillRounded(ctx, rect: boxRect, radius: 10, fill: .white)
            let inset = boxRect.insetBy(dx: 6, dy: 6)
            let iw = CGFloat(logoImg.width), ih = CGFloat(logoImg.height)
            let s = min(inset.width / iw, inset.height / ih)
            ctx.saveGState()
            ctx.interpolationQuality = .high
            ctx.draw(logoImg, in: CGRect(x: inset.midX - iw * s / 2, y: inset.midY - ih * s / 2, width: iw * s, height: ih * s))
            ctx.restoreGState()
            textX = margin + 82
        } else {
            let boxRect = r(margin, 28, 52, 52)
            fillRounded(ctx, rect: boxRect, radius: 10, fill: NSColor.white.withAlphaComponent(0.14), stroke: brandSage.withAlphaComponent(0.6), lineWidth: 1)
            let initials = effectiveCompanyName.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined().uppercased()
            drawText(initials.isEmpty ? "GW" : initials, x: margin + 26, y: 42, size: 18, weight: .bold, color: .white, align: .center)
            textX = margin + 66
        }

        drawText(effectiveCompanyName, x: textX, y: 24, size: 18, weight: .bold, color: .white, maxW: 290)
        if !brand.tagline.isEmpty {
            drawText(brand.tagline, x: textX, y: 48, size: 9.5, weight: .medium, color: brandSage, maxW: 290)
        }
        let contactLine = [brand.phone, brand.email, brand.website].filter { !$0.isEmpty }.joined(separator: "  ·  ")
        if !contactLine.isEmpty {
            drawText(contactLine, x: textX, y: 68, size: 8.0, color: NSColor.white.withAlphaComponent(0.85), maxW: pageW - margin - 148 - textX)
        }
        if !brand.licenseNumber.isEmpty {
            drawText("License # \(brand.licenseNumber)", x: textX, y: 82, size: 8, color: NSColor.white.withAlphaComponent(0.75), maxW: 260)
        }

        // Right-side proposal badge + quote metadata
        let badgeRect = r(pageW - margin - 138, 20, 138, 22)
        fillRounded(ctx, rect: badgeRect, radius: 5, fill: brandSage.withAlphaComponent(0.22), stroke: brandSage.withAlphaComponent(0.55), lineWidth: 0.75)
        drawText("DESIGN PROPOSAL", x: pageW - margin - 69, y: 25, size: 8.5, weight: .bold, color: brandSage, align: .center)

        drawText(settings.quoteNumber, x: pageW - margin, y: 49, size: 12.5, weight: .bold, color: .white, align: .right)
        drawText("Issued: \(CRMDate.displayShort(settings.issueDate))", x: pageW - margin, y: 67, size: 8.5, color: NSColor.white.withAlphaComponent(0.85), align: .right)
        drawText("Valid Until: \(CRMDate.displayShort(settings.expirationDate))", x: pageW - margin, y: 80, size: 8.5, color: brandSage, align: .right)

        // Project Title + Option Pill
        var y: CGFloat = bandH + 22
        drawText(project.name, x: margin, y: y, size: 22, weight: .bold, color: inkDark, maxW: contentW - 140)
        if let opt = project.crm?.optionLabel, !opt.isEmpty {
            let optAttr = NSAttributedString(string: opt.uppercased(), attributes: [.font: NSFont.systemFont(ofSize: 8.5, weight: .bold)])
            let pillW = min(145, optAttr.size().width + 18)
            fillRounded(ctx, rect: r(pageW - margin - pillW, y + 4, pillW, 20), radius: 10, fill: softTint, stroke: brandGreen.withAlphaComponent(0.4), lineWidth: 0.8)
            drawText(opt.uppercased(), x: pageW - margin - pillW / 2, y: y + 8, size: 8.5, weight: .bold, color: brandGreen, align: .center, maxW: pillW - 10)
        }
        y += 30
        if !effectiveAddress.isEmpty {
            drawText(effectiveAddress, x: margin, y: y, size: 10.5, weight: .medium, color: inkMuted, maxW: contentW)
            y += 20
        } else {
            y += 6
        }

        // Hero 3D Render
        let heroH: CGFloat = 286
        let heroRect = r(margin, y, contentW, heroH)
        if let hero = bundle.coverHero {
            drawAspectFillImage(hero, in: heroRect, ctx: ctx, cornerRadius: 10)
        } else {
            fillRounded(ctx, rect: heroRect, radius: 10, fill: softTint, stroke: borderCol)
            drawText("3D Hero Perspective Preview", x: pageW / 2, y: y + heroH / 2 - 8, size: 12, weight: .medium, color: inkMuted, align: .center)
        }
        y += heroH + 22

        // Bottom Two-Column Section: Prepared For + Scope (Left) | Investment Summary Card (Right)
        let leftW = contentW * 0.56
        let rightW = contentW - leftW - 18
        let rightX = margin + leftW + 18

        // Left: Prepared For
        drawText("PREPARED FOR", x: margin, y: y, size: 8.5, weight: .bold, color: brandGreen)
        drawText(effectiveClientName, x: margin, y: y + 14, size: 13.5, weight: .bold, color: inkDark, maxW: leftW)
        var ly = y + 34
        let clientDetails = [effectiveClientPhone, effectiveClientEmail].filter { !$0.isEmpty }.joined(separator: "  ·  ")
        if !clientDetails.isEmpty {
            drawText(clientDetails, x: margin, y: ly, size: 9, color: inkMuted, maxW: leftW)
            ly += 15
        }
        if !effectiveDesigner.isEmpty {
            drawText("Lead Designer: \(effectiveDesigner)", x: margin, y: ly, size: 9, color: inkMuted, maxW: leftW)
            ly += 18
        } else {
            ly += 8
        }

        drawText("PROJECT SCOPE OVERVIEW", x: margin, y: ly, size: 8.5, weight: .bold, color: brandGreen)
        ly += 15
        drawWrappedText(autoScopeSummary(), x: margin, y: ly, w: leftW, maxH: 130, size: 9.5, color: inkDark, lineSpacing: 3.5)

        // Right: Investment Summary Highlight Card
        let totals = estimateTotals()
        let showFin = settings.showFinancing && totals.grand > 0
        let cardH: CGFloat = showFin ? 206 : 186
        let cardRect = r(rightX, y, rightW, cardH)
        fillRounded(ctx, rect: cardRect, radius: 10, fill: softTint, stroke: borderCol, lineWidth: 1)
        // Left forest green bar
        ctx.saveGState()
        ctx.addPath(CGPath(roundedRect: cardRect, cornerWidth: 10, cornerHeight: 10, transform: nil))
        ctx.clip()
        ctx.setFillColor(brandGreen.cgColor)
        ctx.fill(r(rightX, y, 5, cardH))
        ctx.restoreGState()

        let ix = rightX + 16
        let iw = rightW - 28
        drawText("ESTIMATED INVESTMENT", x: ix, y: y + 14, size: 8.5, weight: .bold, color: brandGreen)
        drawText(money(totals.grand), x: ix, y: y + 29, size: 24, weight: .bold, color: brandGreen, maxW: iw)

        var ry: CGFloat
        if showFin {
            let mo = FinancingCalculator.formattedMonthly(principal: totals.grand, aprPercent: settings.financingAPR, termMonths: settings.financingTermMonths)
            drawText("As low as \(mo) · \(settings.financingTermMonths) mo @ \(String(format: "%.2f", settings.financingAPR))%", x: ix, y: y + 59, size: 8.0, weight: .semibold, color: inkDark, maxW: iw)
            ctx.setFillColor(borderCol.cgColor)
            ctx.fill(r(ix, y + 76, iw, 0.75))
            ry = y + 85
        } else {
            ctx.setFillColor(borderCol.cgColor)
            ctx.fill(r(ix, y + 66, iw, 0.75))
            ry = y + 76
        }

        func summaryRow(_ k: String, _ v: String, boldValue: Bool = false) {
            drawText(k, x: ix, y: ry, size: 8.6, color: inkMuted)
            drawText(v, x: ix + iw, y: ry, size: 8.6, weight: boldValue ? .semibold : .medium, color: inkDark, align: .right)
            ry += 17
        }
        summaryRow("Base Scope", money(totals.base))
        if totals.includedAddOns > 0 {
            summaryRow("Included Add-Ons", money(totals.includedAddOns))
        }
        summaryRow("Deposit (\(Int(settings.depositPercent.rounded()))%)", money(totals.deposit), boldValue: true)
        summaryRow("Valid Through", CRMDate.displayShort(settings.expirationDate))
        let optionalCount = settings.addOns.filter { !$0.included }.count
        if optionalCount > 0 {
            summaryRow("Optional Upgrades", "\(optionalCount) listed")
        }
        if showFin && !settings.financingPromoNote.isEmpty {
            drawText(settings.financingPromoNote, x: ix, y: y + cardH - 17, size: 7.4, weight: .medium, color: brandGreen, maxW: iw)
        }

        drawPageFooter(in: ctx, pageNum: pageNum, totalPages: totalPages)
    }

    // MARK: - Page 2: 2D Site Plan

    private func drawSitePlanPage(in ctx: CGContext, pageNum: Int, totalPages: Int) {
        drawPageHeader(sectionTitle: "2D Site Plan", subtitle: "Scaled conceptual layout with labeled features and planting locations.", in: ctx)

        let planY: CGFloat = 80
        let planH: CGFloat = 560
        let planRect = r(margin, planY, contentW, planH)

        // Draw PlanCanvas vector artwork inside clipped frame
        ctx.saveGState()
        let clipPath = CGPath(roundedRect: planRect, cornerWidth: 8, cornerHeight: 8, transform: nil)
        ctx.addPath(clipPath)
        ctx.clip()
        ctx.translateBy(x: planRect.minX, y: planRect.minY)

        let canvas = PlanCanvas(frame: CGRect(x: 0, y: 0, width: planRect.width, height: planRect.height))
        canvas.update(project: project, selection: nil, tool: .select, fitRequest: 0)
        canvas.printMode = true
        canvas.showDims = false
        canvas.showLabels = true
        canvas.plantTags = true
        canvas.showBackground = false

        let extent = planExtent()
        let ptsPerM = min(planRect.width * 0.90 / max(1, extent.width), planRect.height * 0.90 / max(1, extent.height))
        let fpi = 72.0 / (ptsPerM * FT)
        canvas.setView(center: extent.center, scale: ptsPerM)
        canvas.draw(canvas.bounds)
        ctx.restoreGState()

        fillRounded(ctx, rect: planRect, radius: 8, stroke: borderCol, lineWidth: 1)

        // Scale & North badge overlaid cleanly at bottom-left of plan
        let badgeY = planY + planH - 28
        fillRounded(ctx, rect: r(margin + 10, badgeY, 195, 20), radius: 5, fill: NSColor.white.withAlphaComponent(0.92), stroke: borderCol, lineWidth: 0.6)
        drawText("SCALE: \(Paper.scaleLabel(feetPerInch: fpi))   ·   NORTH ↑", x: margin + 18, y: badgeY + 4, size: 8.2, weight: .semibold, color: inkDark)

        // Bottom Site Metrics Strip
        let stripY = planY + planH + 16
        let stripH: CGFloat = 76
        fillRounded(ctx, rect: r(margin, stripY, contentW, stripH), radius: 8, fill: softTint, stroke: borderCol)

        let lotW = LengthFormat.format(project.site.width, units: project.units)
        let lotD = LengthFormat.format(project.site.depth, units: project.units)
        let plantCount = project.objects.reduce(0) { if case .plant(let p) = $1, p.hidden != true { return $0 + 1 }; return $0 }
        let featureCount = project.objects.filter { !$0.isHidden && $0.type != "plant" && $0.type != "markup" }.count
        let hardscapeAreaM2 = project.objects.reduce(0.0) { acc, obj in
            guard !obj.isHidden else { return acc }
            if case .hardscape(let h) = obj, h.water == nil { return acc + PathOps.area(h.points, holes: h.holes) }
            if case .deck(let d) = obj { return acc + PathOps.area(d.points, holes: d.holes) }
            return acc
        }
        let hardscapeText = hardscapeAreaM2 > 0 ? DataValue.area(hardscapeAreaM2).formatted(project.units) : "—"

        let kpis: [(String, String)] = [
            ("PROPERTY EXTENT", "\(lotW) × \(lotD)"),
            ("HARDSCAPE & DECK", hardscapeText),
            ("PLANTS & TREES", "\(plantCount) installed"),
            ("SITE FEATURES", "\(featureCount) elements"),
        ]
        let colW = contentW / CGFloat(kpis.count)
        for (i, kpi) in kpis.enumerated() {
            let kx = margin + CGFloat(i) * colW + 14
            if i > 0 {
                ctx.setFillColor(borderCol.cgColor)
                ctx.fill(r(margin + CGFloat(i) * colW, stripY + 14, 0.75, stripH - 28))
            }
            drawText(kpi.0, x: kx, y: stripY + 16, size: 7.5, weight: .bold, color: brandGreen)
            drawText(kpi.1, x: kx, y: stripY + 34, size: 12.5, weight: .semibold, color: inkDark, maxW: colW - 20)
        }

        drawPageFooter(in: ctx, pageNum: pageNum, totalPages: totalPages)
    }

    private func planExtent() -> Rect2 {
        let s = project.site
        var rect = Rect2(minX: s.x, minY: s.y, maxX: s.x + s.width, maxY: s.y + s.depth)
        for o in project.objects where !o.isHidden && o.type != "markup" && o.type != "section" {
            if let b = o.bounds { rect = rect.union(b) }
        }
        return rect
    }

    // MARK: - Page 3: 3D Perspective Showcase

    private func drawPerspectivesPage(in ctx: CGContext, pageNum: Int, totalPages: Int) {
        drawPageHeader(sectionTitle: "3D Perspective Views", subtitle: "Photorealistic design visualizations from key property vantage points.", in: ctx)

        var y: CGFloat = 82
        let count = min(2, bundle.perspectives.count)
        let slotH: CGFloat = count == 1 ? 560 : 284
        for (idx, item) in bundle.perspectives.prefix(2).enumerated() {
            let imgH = slotH - 26
            let imgRect = r(margin, y, contentW, imgH)
            drawAspectFillImage(item.image, in: imgRect, ctx: ctx, cornerRadius: 8)
            drawText("VIEW \(idx + 1)  ·  \(item.title.uppercased())", x: margin + 2, y: y + imgH + 7, size: 8.5, weight: .semibold, color: brandGreen)
            y += slotH + 18
        }

        drawPageFooter(in: ctx, pageNum: pageNum, totalPages: totalPages)
    }

    // MARK: - Page 4+: Plant Schedule

    private struct PlantScheduleRow {
        var tag: Int?
        var common: String
        var botanical: String
        var container: String
        var foliageHex: String
        var qty: Int
    }

    private func groupedPlants() -> [PlantScheduleRow] {
        var groups: [String: (species: String, container: String, n: Int)] = [:]
        for case .plant(let p) in project.objects where p.hidden != true {
            let k = p.species + "|" + p.container
            groups[k, default: (p.species, p.container, 0)].n += 1
        }
        let numbers = Dictionary(uniqueKeysWithValues: project.plantKeys.map { ($0.species, $0.number) })
        let cat = Catalog.shared
        return groups.values.compactMap { g in
            guard let d = cat.plant(g.species) else { return nil }
            return PlantScheduleRow(
                tag: numbers[g.species],
                common: d.common,
                botanical: d.botanical,
                container: cat.container(g.container)?.label ?? g.container,
                foliageHex: d.foliage,
                qty: g.n
            )
        }.sorted { $0.common.localizedCaseInsensitiveCompare($1.common) == .orderedAscending }
    }

    private func drawPlantSchedulePage(rows: [PlantScheduleRow], showGrandTotal: Bool, totalPlantCount: Int, in ctx: CGContext, pageNum: Int, totalPages: Int) {
        drawPageHeader(sectionTitle: "Plant Schedule", subtitle: "Curated botanical palette keyed to the 2D Site Plan tags.", in: ctx)

        var y: CGFloat = 82
        let hdrH: CGFloat = 24
        fillRounded(ctx, rect: r(margin, y, contentW, hdrH), radius: 5, fill: brandGreen)
        drawText("TAG", x: margin + 12, y: y + 7, size: 8, weight: .bold, color: .white)
        drawText("COMMON NAME", x: margin + 56, y: y + 7, size: 8, weight: .bold, color: .white)
        drawText("BOTANICAL NAME", x: margin + 230, y: y + 7, size: 8, weight: .bold, color: .white)
        drawText("SIZE", x: margin + 412, y: y + 7, size: 8, weight: .bold, color: .white)
        drawText("QTY", x: pageW - margin - 12, y: y + 7, size: 8, weight: .bold, color: .white, align: .right)
        y += hdrH + 4

        let rowH: CGFloat = 28
        for (idx, row) in rows.enumerated() {
            if idx % 2 == 1 {
                ctx.setFillColor(altRow.cgColor)
                ctx.fill(r(margin, y, contentW, rowH))
            }
            // Foliage color swatch circle with tag number
            let swatchRect = r(margin + 12, y + 5, 18, 18)
            ctx.setFillColor(NSColor(hex: row.foliageHex).cgColor)
            ctx.fillEllipse(in: swatchRect)
            ctx.setStrokeColor(NSColor(white: 0.25, alpha: 0.5).cgColor)
            ctx.setLineWidth(0.6)
            ctx.strokeEllipse(in: swatchRect)
            if let tag = row.tag {
                drawText("\(tag)", x: margin + 21, y: y + 8.5, size: 7.8, weight: .bold, color: .white, align: .center)
            }

            drawText(row.common, x: margin + 56, y: y + 8, size: 9.5, weight: .semibold, color: inkDark, maxW: 168)
            drawText(row.botanical, x: margin + 230, y: y + 8.5, size: 8.8, color: inkMuted, maxW: 175)
            drawText(row.container, x: margin + 412, y: y + 8.5, size: 8.8, color: inkDark, maxW: 72)
            drawText("\(row.qty)", x: pageW - margin - 12, y: y + 8, size: 9.5, weight: .bold, color: brandGreen, align: .right)

            ctx.setFillColor(borderCol.withAlphaComponent(0.6).cgColor)
            ctx.fill(r(margin, y + rowH, contentW, 0.5))
            y += rowH
        }

        if showGrandTotal {
            y += 10
            fillRounded(ctx, rect: r(margin, y, contentW, 30), radius: 6, fill: softTint, stroke: borderCol)
            drawText("Total Plants & Trees Scheduled", x: margin + 14, y: y + 9, size: 10, weight: .bold, color: brandGreen)
            drawText("\(totalPlantCount) plants", x: pageW - margin - 14, y: y + 9, size: 10.5, weight: .bold, color: brandGreen, align: .right)
        }

        drawPageFooter(in: ctx, pageNum: pageNum, totalPages: totalPages)
    }

    // MARK: - 4-Season Bloom & Visual Interest Calendar Page

    private func drawBloomCalendarPage(report: BloomCalendarReport, in ctx: CGContext, pageNum: Int, totalPages: Int) {
        drawPageHeader(sectionTitle: "4-Season Bloom & Color Calendar", subtitle: "Year-round bloom sequence, fall foliage display, and evergreen winter structure.", in: ctx)

        var y: CGFloat = 80
        // Top 4-Season KPI Banner
        let stripH: CGFloat = 54
        fillRounded(ctx, rect: r(margin, y, contentW, stripH), radius: 8, fill: softTint, stroke: borderCol)
        let stats: [(String, String)] = [
            ("SPRING BLOOM", "\(report.springSpecies) species"),
            ("SUMMER BLOOM", "\(report.summerSpecies) species"),
            ("FALL COLOR", "\(report.fallSpecies) species"),
            ("WINTER STRUCTURE", "\(report.winterSpecies) species"),
            ("4-SEASON SCORE", "\(report.fourSeasonScore) / 100"),
        ]
        let sw = contentW / CGFloat(stats.count)
        for (i, st) in stats.enumerated() {
            let sx = margin + CGFloat(i) * sw + 10
            if i > 0 {
                ctx.setFillColor(borderCol.cgColor)
                ctx.fill(r(margin + CGFloat(i) * sw, y + 10, 0.75, stripH - 20))
            }
            drawText(st.0, x: sx, y: y + 11, size: 7.2, weight: .bold, color: brandGreen)
            drawText(st.1, x: sx, y: y + 26, size: 11.5, weight: .bold, color: inkDark, maxW: sw - 16)
        }
        y += stripH + 16

        // Table Header: Species + 12 Months
        let nameW: CGFloat = 176
        let monthW = (contentW - nameW - 12) / 12.0
        let hdrH: CGFloat = 22
        fillRounded(ctx, rect: r(margin, y, contentW, hdrH), radius: 5, fill: brandGreen)
        drawText("SPECIES (QTY)", x: margin + 10, y: y + 6, size: 7.8, weight: .bold, color: .white)
        for (m, label) in BloomCalendarReport.monthShortNames.enumerated() {
            let mx = margin + nameW + CGFloat(m) * monthW + monthW / 2
            drawText(label.uppercased(), x: mx, y: y + 6.5, size: 7.2, weight: .bold, color: .white, align: .center)
        }
        y += hdrH + 4

        let rowH: CGFloat = 23
        for (idx, row) in report.rows.prefix(21).enumerated() {
            if idx % 2 == 1 {
                ctx.setFillColor(altRow.cgColor)
                ctx.fill(r(margin, y, contentW, rowH))
            }
            drawText("\(row.common) (\(row.qty))", x: margin + 10, y: y + 6, size: 8.6, weight: .medium, color: inkDark, maxW: nameW - 16)
            for m in 0..<12 {
                let kind = row.months[m]
                let cellX = margin + nameW + CGFloat(m) * monthW + 2.5
                let cellW = monthW - 5
                switch kind {
                case .bloom:
                    let col = NSColor(hex: row.flowerHex ?? "#D95F87")
                    fillRounded(ctx, rect: r(cellX, y + 4.5, cellW, 13.5), radius: 4, fill: col)
                case .fallColor:
                    let col = NSColor(hex: row.fallHex ?? "#D97724")
                    fillRounded(ctx, rect: r(cellX, y + 4.5, cellW, 13.5), radius: 4, fill: col)
                case .evergreen:
                    let col = NSColor(hex: row.foliageHex)
                    fillRounded(ctx, rect: r(cellX, y + 6.5, cellW, 9.5), radius: 3, fill: col.withAlphaComponent(0.78))
                case .foliage:
                    let col = NSColor(hex: row.foliageHex)
                    fillRounded(ctx, rect: r(cellX, y + 8.5, cellW, 5.5), radius: 2.5, fill: col.withAlphaComponent(0.28))
                case .dormant:
                    ctx.setFillColor(borderCol.cgColor)
                    ctx.fillEllipse(in: r(cellX + cellW / 2 - 1.5, y + 10, 3, 3))
                }
            }
            ctx.setFillColor(borderCol.withAlphaComponent(0.55).cgColor)
            ctx.fill(r(margin, y + rowH, contentW, 0.5))
            y += rowH
        }

        // Legend Strip at bottom
        let legY = max(y + 16, pageH - 86)
        fillRounded(ctx, rect: r(margin, legY, contentW, 30), radius: 6, fill: softTint, stroke: borderCol)
        let legendItems: [(String, NSColor)] = [
            ("Peak Bloom", NSColor(hex: "#D95F87")),
            ("Fall Foliage", NSColor(hex: "#D97724")),
            ("Winter Evergreen", NSColor(hex: "#2D5A3F")),
            ("Summer Foliage", NSColor(hex: "#A6CBB0")),
        ]
        let lw = (contentW - 24) / CGFloat(legendItems.count)
        for (i, item) in legendItems.enumerated() {
            let lx = margin + 12 + CGFloat(i) * lw
            fillRounded(ctx, rect: r(lx, legY + 10, 12, 9), radius: 3, fill: item.1)
            drawText(item.0, x: lx + 17, y: legY + 9.5, size: 7.8, weight: .medium, color: inkMuted, maxW: lw - 20)
        }

        drawPageFooter(in: ctx, pageNum: pageNum, totalPages: totalPages)
    }

    // MARK: - Page 5+: Itemized Smart Data Estimate & Optional Upgrades

    private func paginateEstimate(_ lines: [EstimateLine]) -> [[EstimateLine]] {
        guard !lines.isEmpty else { return [[]] }
        var pages: [[EstimateLine]] = []
        var current: [EstimateLine] = []
        let regularLimit = 22
        let lastPageLimit = settings.addOns.isEmpty ? 16 : 11
        for line in lines {
            current.append(line)
            if current.count >= regularLimit {
                pages.append(current)
                current = []
            }
        }
        if !current.isEmpty {
            if current.count > lastPageLimit {
                let firstCount = min(17, max(lastPageLimit, current.count - min(lastPageLimit, 6)))
                let first = Array(current.prefix(firstCount))
                let rest = Array(current.dropFirst(firstCount))
                pages.append(first)
                pages.append(rest)
            } else {
                pages.append(current)
            }
        }
        return pages
    }

    private func drawEstimatePage(
        lines: [EstimateLine],
        allLines: [EstimateLine],
        showTotalsAndAddOns: Bool,
        in ctx: CGContext,
        pageNum: Int,
        totalPages: Int
    ) {
        drawPageHeader(sectionTitle: "Itemized Investment Estimate", subtitle: "Installed material, labor, and planting allowances from Smart Data.", in: ctx)

        var y: CGFloat = 82
        let hdrH: CGFloat = 24
        fillRounded(ctx, rect: r(margin, y, contentW, hdrH), radius: 5, fill: brandGreen)
        drawText("DESCRIPTION", x: margin + 12, y: y + 7, size: 8, weight: .bold, color: .white)
        drawText("CATEGORY", x: margin + 258, y: y + 7, size: 8, weight: .bold, color: .white)
        drawText("QTY", x: margin + 372, y: y + 7, size: 8, weight: .bold, color: .white, align: .right)
        drawText("RATE", x: margin + 448, y: y + 7, size: 8, weight: .bold, color: .white, align: .right)
        drawText("TOTAL", x: pageW - margin - 12, y: y + 7, size: 8, weight: .bold, color: .white, align: .right)
        y += hdrH + 4

        let rowH: CGFloat = 24
        if lines.isEmpty {
            drawText("No priced items calculated yet. Add features or custom estimate lines in Smart Data.", x: margin + 12, y: y + 12, size: 9.5, color: inkMuted)
            y += 38
        } else {
            for (idx, line) in lines.enumerated() {
                if idx % 2 == 1 {
                    ctx.setFillColor(altRow.cgColor)
                    ctx.fill(r(margin, y, contentW, rowH))
                }
                let qtyTxt = line.unit == "ea" ? String(format: "%.0f %@", line.qty, line.unit) : String(format: "%.1f %@", line.qty, line.unit)
                drawText(line.label, x: margin + 12, y: y + 6.5, size: 9.2, weight: .medium, color: inkDark, maxW: 238)
                drawText(line.category.capitalized, x: margin + 258, y: y + 7, size: 8.5, color: inkMuted, maxW: 78)
                drawText(qtyTxt, x: margin + 372, y: y + 7, size: 8.8, color: inkDark, align: .right, maxW: 68)
                drawText(moneyExact(line.unitPrice), x: margin + 448, y: y + 7, size: 8.8, color: inkMuted, align: .right, maxW: 68)
                drawText(money(line.total), x: pageW - margin - 12, y: y + 6.5, size: 9.2, weight: .semibold, color: inkDark, align: .right, maxW: 80)

                ctx.setFillColor(borderCol.withAlphaComponent(0.55).cgColor)
                ctx.fill(r(margin, y + rowH, contentW, 0.5))
                y += rowH
            }
        }

        if showTotalsAndAddOns {
            let totals = estimateTotals()
            y += 12

            // Included Add-Ons (if any)
            let included = settings.addOns.filter(\.included)
            if !included.isEmpty {
                drawText("INCLUDED UPGRADES & ADD-ONS", x: margin, y: y, size: 8.5, weight: .bold, color: brandGreen)
                y += 15
                for add in included {
                    drawText("✓  \(add.label)", x: margin + 8, y: y + 3, size: 9.2, weight: .medium, color: inkDark, maxW: 360)
                    drawText(money(add.price), x: pageW - margin - 12, y: y + 3, size: 9.2, weight: .semibold, color: inkDark, align: .right)
                    y += 20
                }
                y += 6
            }

            // Grand Total Box
            let boxW: CGFloat = 250
            let boxX = pageW - margin - boxW
            let boxH: CGFloat = totals.includedAddOns > 0 ? 84 : 66
            fillRounded(ctx, rect: r(boxX, y, boxW, boxH), radius: 8, fill: softTint, stroke: brandGreen.withAlphaComponent(0.45), lineWidth: 1)
            var ty = y + 10
            drawText("Base Estimate Subtotal", x: boxX + 12, y: ty, size: 8.8, color: inkMuted)
            drawText(money(totals.base), x: boxX + boxW - 12, y: ty, size: 9, weight: .medium, color: inkDark, align: .right)
            ty += 17
            if totals.includedAddOns > 0 {
                drawText("Included Add-Ons", x: boxX + 12, y: ty, size: 8.8, color: inkMuted)
                drawText(money(totals.includedAddOns), x: boxX + boxW - 12, y: ty, size: 9, weight: .medium, color: inkDark, align: .right)
                ty += 17
            }
            ctx.setFillColor(borderCol.cgColor)
            ctx.fill(r(boxX + 12, ty - 2, boxW - 24, 0.75))
            ty += 5
            drawText("TOTAL INVESTMENT", x: boxX + 12, y: ty, size: 10, weight: .bold, color: brandGreen)
            drawText(money(totals.grand), x: boxX + boxW - 12, y: ty - 2, size: 13.5, weight: .bold, color: brandGreen, align: .right)

            // Deposit summary on the left of the total box
            drawText("DEPOSIT UPON APPROVAL", x: margin, y: y + 10, size: 8.5, weight: .bold, color: brandGreen)
            drawText("\(Int(settings.depositPercent.rounded()))%  ·  \(money(totals.deposit))", x: margin, y: y + 26, size: 13, weight: .bold, color: inkDark)
            drawText("Valid through \(CRMDate.displayShort(settings.expirationDate))", x: margin, y: y + 46, size: 8.8, color: inkMuted)

            y += boxH + 22

            // Optional Upgrades (unchecked add-ons for client selection)
            let optionals = settings.addOns.filter { !$0.included }
            if !optionals.isEmpty && y < pageH - 130 {
                drawText("OPTIONAL UPGRADES (CHECK TO ADD TO SCOPE)", x: margin, y: y, size: 8.5, weight: .bold, color: brandGreen)
                y += 16
                for opt in optionals {
                    guard y + 32 < pageH - 54 else { break }
                    let rowRect = r(margin, y, contentW, 28)
                    fillRounded(ctx, rect: rowRect, radius: 5, fill: .white, stroke: borderCol, lineWidth: 0.75)
                    // Checkbox square
                    let cb = r(margin + 10, y + 8, 12, 12)
                    ctx.setStrokeColor(brandGreen.cgColor)
                    ctx.setLineWidth(1)
                    ctx.stroke(cb)

                    drawText(opt.label, x: margin + 30, y: y + 5, size: 9.2, weight: .semibold, color: inkDark, maxW: 380)
                    if !opt.description.isEmpty {
                        drawText(opt.description, x: margin + 30, y: y + 16.5, size: 7.8, color: inkMuted, maxW: 380)
                    }
                    drawText("+ \(money(opt.price))", x: pageW - margin - 12, y: y + 8, size: 9.5, weight: .bold, color: brandGreen, align: .right)
                    y += 33
                }
            }
        }

        drawPageFooter(in: ctx, pageNum: pageNum, totalPages: totalPages)
    }

    // MARK: - Final Page: Payment Schedule, Terms & Client Approval Signature Block

    private func drawTermsAndApprovalPage(in ctx: CGContext, pageNum: Int, totalPages: Int) {
        drawPageHeader(sectionTitle: "Terms, Payment & Approval", subtitle: "Review the payment schedule and terms, then sign below to authorize work.", in: ctx)

        let totals = estimateTotals()
        var y: CGFloat = 84

        // Payment Schedule Callout Card
        let showFin = settings.showFinancing && totals.grand > 0
        let payCardH: CGFloat = showFin ? 124 : 94
        fillRounded(ctx, rect: r(margin, y, contentW, payCardH), radius: 8, fill: softTint, stroke: borderCol)
        drawText("PAYMENT SCHEDULE", x: margin + 14, y: y + 12, size: 8.5, weight: .bold, color: brandGreen)
        drawText("Proposal Total: \(money(totals.grand))   ·   Initial Deposit (\(Int(settings.depositPercent.rounded()))%): \(money(totals.deposit))",
                 x: margin + 14, y: y + 28, size: 11, weight: .bold, color: inkDark)
        drawWrappedText(settings.paymentSchedule, x: margin + 14, y: y + 48, w: contentW - 28, maxH: 38, size: 9.2, color: inkMuted, lineSpacing: 3)
        if showFin {
            let mo = FinancingCalculator.formattedMonthly(principal: totals.grand, aprPercent: settings.financingAPR, termMonths: settings.financingTermMonths)
            let finText = "Financing Option: As low as \(mo) (\(settings.financingTermMonths) mo @ \(String(format: "%.2f", settings.financingAPR))% APR) · \(settings.financingPromoNote)"
            drawWrappedText(finText, x: margin + 14, y: y + 90, w: contentW - 28, maxH: 28, size: 8.6, weight: .semibold, color: brandGreen, lineSpacing: 2)
        }
        y += payCardH + 22

        // Terms & Conditions
        drawText("TERMS & CONDITIONS", x: margin, y: y, size: 9, weight: .bold, color: brandGreen)
        y += 16
        let termsH = drawWrappedText(settings.terms, x: margin, y: y, w: contentW, maxH: 300, size: 9.2, color: inkDark, lineSpacing: 4.5)
        y += termsH + 28

        // Client Approval Signature Block (anchored cleanly in lower third)
        let sigY = max(y, 498)
        let sigH: CGFloat = 224
        fillRounded(ctx, rect: r(margin, sigY, contentW, sigH), radius: 10, fill: .white, stroke: brandGreen.withAlphaComponent(0.5), lineWidth: 1.1)

        // Header bar inside signature card
        ctx.saveGState()
        ctx.addPath(CGPath(roundedRect: r(margin, sigY, contentW, sigH), cornerWidth: 10, cornerHeight: 10, transform: nil))
        ctx.clip()
        ctx.setFillColor(brandGreen.cgColor)
        ctx.fill(r(margin, sigY, contentW, 30))
        ctx.restoreGState()
        drawText("CLIENT APPROVAL & AUTHORIZATION", x: margin + 14, y: sigY + 9, size: 9.5, weight: .bold, color: .white)
        drawText("Quote \(settings.quoteNumber)", x: pageW - margin - 14, y: sigY + 9.5, size: 8.5, weight: .medium, color: brandSage, align: .right)

        let authText = "By signing below, Client approves the design scope, investment estimate (\(money(totals.grand))), and terms stated in this proposal, and authorizes \(effectiveCompanyName) to proceed with scheduling and material procurement."
        drawWrappedText(authText, x: margin + 16, y: sigY + 42, w: contentW - 32, maxH: 44, size: 8.8, color: inkMuted, lineSpacing: 3)

        let halfW = (contentW - 56) / 2
        let col1X = margin + 16
        let col2X = margin + 16 + halfW + 24

        // Row 1: Signatures
        let line1Y = sigY + 128
        ctx.setFillColor(inkMuted.cgColor)
        ctx.fill(r(col1X, line1Y, halfW, 0.85))
        ctx.fill(r(col2X, line1Y, halfW, 0.85))
        drawText("Client Signature", x: col1X, y: line1Y + 5, size: 8.2, weight: .semibold, color: inkMuted)
        drawText("\(effectiveCompanyName) Representative", x: col2X, y: line1Y + 5, size: 8.2, weight: .semibold, color: inkMuted)

        // Row 2: Printed Name + Date
        let line2Y = sigY + 184
        let nameW = halfW * 0.64
        let dateW = halfW * 0.30
        let dateOffset = nameW + halfW * 0.06

        ctx.setFillColor(inkMuted.cgColor)
        ctx.fill(r(col1X, line2Y, nameW, 0.85))
        ctx.fill(r(col1X + dateOffset, line2Y, dateW, 0.85))
        ctx.fill(r(col2X, line2Y, nameW, 0.85))
        ctx.fill(r(col2X + dateOffset, line2Y, dateW, 0.85))

        drawText(effectiveClientName, x: col1X + 2, y: line2Y - 16, size: 9.5, color: inkDark, maxW: nameW - 4)
        drawText("Printed Name", x: col1X, y: line2Y + 5, size: 8, color: inkMuted)
        drawText("Date", x: col1X + dateOffset, y: line2Y + 5, size: 8, color: inkMuted)

        if !effectiveDesigner.isEmpty {
            drawText(effectiveDesigner, x: col2X + 2, y: line2Y - 16, size: 9.5, color: inkDark, maxW: nameW - 4)
        }
        drawText("Printed Name", x: col2X, y: line2Y + 5, size: 8, color: inkMuted)
        drawText("Date", x: col2X + dateOffset, y: line2Y + 5, size: 8, color: inkMuted)

        drawPageFooter(in: ctx, pageNum: pageNum, totalPages: totalPages)
    }
}
