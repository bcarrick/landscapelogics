import LLTVCore
import SwiftUI

/// Executive 10-foot Proposals, Good / Better / Best Option Breakdown, SmartData Category Totals,
/// Homeowner Approval & Feedback Stream, and Live Scannable QR Handoff Card with 8-second live polling.
struct ProposalShowroomView: View {
    @Environment(TVAppStore.self) private var store
    let project: CloudProjectRecord

    @State private var selectedOptionIndex: Int = 0
    @State private var showFullQRModal: Bool = false

    private var filter: PresentationFilter { store.presentationFilter }
    private var doc: ProjectDocument? { store.loadedDocuments[project.id] }
    private var share: HomeownerShare? { store.shareFor(project: project) }
    private var feedback: [ShareFeedback] {
        guard let share else { return [] }
        return store.shareFeedbackByShareID[share.id] ?? []
    }
    private var approval: ShareFeedback? { ShareFeedback.currentApproval(feedback) }
    private var favorite: ShareFeedback? { ShareFeedback.currentFavorite(feedback) }

    private var estimateLines: [EstimateLine] {
        guard let doc else { return [] }
        return SmartDataCalculator.estimate(doc, catalog: store.catalog)
    }

    private var categories: [CategoryBreakdown] {
        SmartDataCalculator.groupedCategories(estimateLines)
    }

    private var computedTotal: Double {
        let sum = estimateLines.reduce(0.0) { $0 + $1.total }
        return sum > 0 ? sum : (project.meta.estimateTotal ?? 0)
    }

    private var siblingOptions: [CloudProjectRecord] {
        store.siblingOptions(for: project)
    }

    var body: some View {
        HStack(alignment: .top, spacing: 36) {
            // Left: Proposal Options + Category Breakdown
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    // Live Homeowner Approval Celebration Banner
                    if let approval {
                        HStack(spacing: 20) {
                            Image(systemName: "checkmark.seal.fill")
                                .font(.system(size: 42))
                                .foregroundStyle(BotanicalTheme.approvalMint)
                            VStack(alignment: .leading, spacing: 4) {
                                Text("HOMEOWNER APPROVED")
                                    .font(.system(size: 16, weight: .bold))
                                    .tracking(1.6)
                                    .foregroundStyle(BotanicalTheme.approvalMint)
                                Text("\(approval.name) approved \(optionTitle(for: approval.optionId))")
                                    .font(.system(size: 28, weight: .bold))
                                    .foregroundStyle(.white)
                                Text(approval.createdDate.formatted(date: .abbreviated, time: .shortened))
                                    .font(.system(size: 18))
                                    .foregroundStyle(BotanicalTheme.textSecondary)
                            }
                            Spacer()
                        }
                        .padding(26)
                        .botanicalGlass(cornerRadius: 26, tint: BotanicalTheme.botanicalInk)
                        .overlay(RoundedRectangle(cornerRadius: 26).strokeBorder(BotanicalTheme.approvalMint, lineWidth: 2))
                    }

                    // Good / Better / Best Option Cards
                    proposalOptionsRow

                    // Investment Summary & Financing Card
                    if filter.showsClientFacingTotals && computedTotal > 0 {
                        investmentSummaryCard
                    }

                    // Line-Item Category Breakdown
                    if !categories.isEmpty {
                        VStack(alignment: .leading, spacing: 18) {
                            HStack {
                                Text("SCOPE & QUANTITY BREAKDOWN")
                                    .font(.system(size: 17, weight: .bold))
                                    .tracking(1.6)
                                    .foregroundStyle(BotanicalTheme.lime)
                                Spacer()
                                if !filter.showsInternalMarginsAndUnitRates {
                                    Text("Client Presentation View")
                                        .font(.system(size: 17, weight: .semibold))
                                        .foregroundStyle(BotanicalTheme.approvalMint)
                                }
                            }

                            ForEach(categories) { cat in
                                VStack(alignment: .leading, spacing: 12) {
                                    HStack {
                                        Text(cat.displayName)
                                            .font(.system(size: 24, weight: .bold))
                                            .foregroundStyle(BotanicalTheme.textPrimary)
                                        Spacer()
                                        if filter.showsClientFacingTotals {
                                            Text(SmartDataCalculator.formatCurrency(cat.subtotal))
                                                .font(.system(size: 24, weight: .bold, design: .monospaced))
                                                .foregroundStyle(BotanicalTheme.lime)
                                        }
                                    }

                                    ForEach(cat.lines) { line in
                                        let visible = filter.visibleEstimateLine(line)
                                        HStack {
                                            Text(visible.label)
                                                .font(.system(size: 19))
                                                .foregroundStyle(BotanicalTheme.textSecondary)
                                            Spacer()
                                            Text("\(formatQty(visible.qty)) \(visible.unit)")
                                                .font(.system(size: 18, design: .monospaced))
                                                .foregroundStyle(BotanicalTheme.textMuted)
                                            if let rate = visible.unitPrice, rate > 0 {
                                                Text("@ \(SmartDataCalculator.formatCurrency(rate))/\(visible.unit)")
                                                    .font(.system(size: 17, design: .monospaced))
                                                    .foregroundStyle(BotanicalTheme.sageAccent)
                                                    .frame(width: 150, alignment: .trailing)
                                            }
                                            if let total = visible.total, total > 0 {
                                                Text(SmartDataCalculator.formatCurrency(total))
                                                    .font(.system(size: 20, weight: .semibold, design: .monospaced))
                                                    .foregroundStyle(BotanicalTheme.textPrimary)
                                                    .frame(width: 130, alignment: .trailing)
                                            }
                                        }
                                    }
                                }
                                .padding(24)
                                .botanicalGlass(cornerRadius: 22)
                            }
                        }
                    }

                    // Homeowner Feedback & Comments Feed
                    if !feedback.isEmpty {
                        VStack(alignment: .leading, spacing: 14) {
                            Text("HOMEOWNER FEEDBACK & ACTIVITY")
                                .font(.system(size: 17, weight: .bold))
                                .tracking(1.6)
                                .foregroundStyle(BotanicalTheme.sageAccent)

                            ForEach(feedback) { entry in
                                HStack(alignment: .top, spacing: 14) {
                                    Image(systemName: entry.kind == .approve ? "checkmark.seal.fill" : (entry.kind == .favorite ? "heart.fill" : "text.bubble.fill"))
                                        .font(.system(size: 22))
                                        .foregroundStyle(entry.kind == .approve ? BotanicalTheme.approvalMint : (entry.kind == .favorite ? BotanicalTheme.leafGold : BotanicalTheme.unreadBlue))
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text("\(entry.name.isEmpty ? "Homeowner" : entry.name)  ·  \(entry.createdDate.formatted(date: .abbreviated, time: .shortened))")
                                            .font(.system(size: 18, weight: .semibold))
                                            .foregroundStyle(BotanicalTheme.textPrimary)
                                        if !entry.text.isEmpty {
                                            Text("“\(entry.text)”")
                                                .font(.system(size: 20))
                                                .foregroundStyle(BotanicalTheme.textSecondary)
                                        } else if entry.kind == .favorite {
                                            Text("Selected \(optionTitle(for: entry.optionId)) as favorite")
                                                .font(.system(size: 19))
                                                .foregroundStyle(BotanicalTheme.leafGold)
                                        }
                                    }
                                    Spacer()
                                }
                                .padding(20)
                                .botanicalGlass(cornerRadius: 20)
                            }
                        }
                    }
                }
                .padding(.vertical, 12)
            }
            .frame(maxWidth: .infinity)

            // Right: Live Scannable QR Handoff Card
            qrHandoffColumn
                .frame(width: 500)
        }
        .padding(.horizontal, BotanicalTheme.tvHorizontalPadding)
        .padding(.vertical, 24)
        .task(id: share?.id) {
            guard let shareID = share?.id else { return }
            while !Task.isCancelled {
                await store.pollShareFeedback(shareID: shareID)
                try? await Task.sleep(for: .seconds(8))
            }
        }
        .sheet(isPresented: $showFullQRModal) {
            if let share {
                VStack(spacing: 30) {
                    BrandMarkView(size: 76)
                    Text("Scan to Review & Approve on Your Phone")
                        .font(.system(size: 42, weight: .bold))
                        .foregroundStyle(.white)
                    QRCodeCardView(urlString: share.url.absoluteString, size: 420, caption: share.url.absoluteString)
                    Text("Open 3D designs, compare options, download the proposal PDF, or approve directly from the couch.")
                        .font(.system(size: 22))
                        .foregroundStyle(BotanicalTheme.textSecondary)
                }
                .padding(60)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(BotanicalTheme.ambientBackdrop.ignoresSafeArea())
            }
        }
    }

    // MARK: - Options Row

    private var proposalOptionsRow: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("PROPOSAL OPTIONS")
                .font(.system(size: 17, weight: .bold))
                .tracking(1.6)
                .foregroundStyle(BotanicalTheme.sageAccent)

            if let share, !share.options.isEmpty {
                HStack(spacing: 22) {
                    ForEach(Array(share.options.enumerated()), id: \.element.id) { idx, opt in
                        let isApproved = approval?.optionId == opt.id
                        let isFav = favorite?.optionId == opt.id
                        Button {
                            selectedOptionIndex = idx
                        } label: {
                            VStack(alignment: .leading, spacing: 10) {
                                HStack {
                                    Text((opt.tier.isEmpty ? "Option \(idx + 1)" : opt.tier).uppercased())
                                        .font(.system(size: 16, weight: .bold))
                                        .foregroundStyle(BotanicalTheme.leafGold)
                                    Spacer()
                                    if isApproved {
                                        Label("Approved", systemImage: "checkmark.seal.fill")
                                            .font(.system(size: 15, weight: .bold))
                                            .foregroundStyle(BotanicalTheme.approvalMint)
                                    } else if isFav {
                                        Label("Favorite", systemImage: "heart.fill")
                                            .font(.system(size: 15, weight: .bold))
                                            .foregroundStyle(BotanicalTheme.leafGold)
                                    }
                                }
                                Text(opt.label)
                                    .font(.system(size: 25, weight: .bold))
                                    .foregroundStyle(BotanicalTheme.textPrimary)
                                    .lineLimit(2)
                                if let total = opt.total, filter.showsClientFacingTotals && share.showPrices {
                                    Text(SmartDataCalculator.formatCurrency(total))
                                        .font(.system(size: 32, weight: .heavy))
                                        .foregroundStyle(BotanicalTheme.lime)
                                }
                                ForEach(opt.highlights.prefix(4), id: \.label) { h in
                                    Text("• \(h.label): \(formatQty(h.qty)) \(h.unit)")
                                        .font(.system(size: 17))
                                        .foregroundStyle(BotanicalTheme.textSecondary)
                                        .lineLimit(1)
                                }
                            }
                            .padding(24)
                            .frame(maxWidth: .infinity, minHeight: 230, alignment: .topLeading)
                            .botanicalGlass(cornerRadius: 24)
                            .overlay(
                                RoundedRectangle(cornerRadius: 24)
                                    .strokeBorder(isApproved ? BotanicalTheme.approvalMint : (selectedOptionIndex == idx ? BotanicalTheme.lime : .clear), lineWidth: 2.5)
                            )
                        }
                        .buttonStyle(.card)
                    }
                }
            } else {
                HStack(spacing: 22) {
                    ForEach(Array(siblingOptions.prefix(3).enumerated()), id: \.element.id) { idx, opt in
                        let meta = filter.visibleProjectMeta(opt.meta)
                        Button {
                            selectedOptionIndex = idx
                        } label: {
                            VStack(alignment: .leading, spacing: 10) {
                                Text((meta.tierLabel ?? "Option \(idx + 1)").uppercased())
                                    .font(.system(size: 16, weight: .bold))
                                    .foregroundStyle(BotanicalTheme.leafGold)
                                Text(meta.name)
                                    .font(.system(size: 25, weight: .bold))
                                    .foregroundStyle(BotanicalTheme.textPrimary)
                                    .lineLimit(2)
                                if let total = meta.estimateTotal, total > 0, filter.showsClientFacingTotals {
                                    Text(SmartDataCalculator.formatCurrency(total))
                                        .font(.system(size: 32, weight: .heavy))
                                        .foregroundStyle(BotanicalTheme.lime)
                                }
                                Text("\(meta.objects) landscape elements")
                                    .font(.system(size: 18))
                                    .foregroundStyle(BotanicalTheme.textSecondary)
                            }
                            .padding(24)
                            .frame(maxWidth: .infinity, minHeight: 200, alignment: .topLeading)
                            .botanicalGlass(cornerRadius: 24)
                            .overlay(
                                RoundedRectangle(cornerRadius: 24)
                                    .strokeBorder(selectedOptionIndex == idx ? BotanicalTheme.lime : .clear, lineWidth: 2.5)
                            )
                        }
                        .buttonStyle(.card)
                    }
                }
            }
        }
    }

    private var investmentSummaryCard: some View {
        let depositPct = doc?.crmDepositPercent ?? 30
        let deposit = computedTotal * (depositPct / 100.0)
        let monthly = SmartDataCalculator.monthlyFinancingPayment(
            principal: computedTotal,
            aprPercent: doc?.crmFinancingAPR ?? 8.99,
            months: doc?.crmFinancingTermMonths ?? 120
        )
        return HStack(spacing: 28) {
            VStack(alignment: .leading, spacing: 6) {
                Text("TOTAL INVESTMENT")
                    .font(.system(size: 15, weight: .bold))
                    .tracking(1.4)
                    .foregroundStyle(BotanicalTheme.sageAccent)
                Text(SmartDataCalculator.formatCurrency(computedTotal))
                    .font(.system(size: 46, weight: .heavy, design: .rounded))
                    .foregroundStyle(BotanicalTheme.lime)
                if let quote = doc?.crmQuoteNumber ?? project.meta.quoteNumber {
                    Text("Quote #\(quote)")
                        .font(.system(size: 18, design: .monospaced))
                        .foregroundStyle(BotanicalTheme.textMuted)
                }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 6) {
                Text("EST. MONTHLY FINANCING")
                    .font(.system(size: 15, weight: .bold))
                    .tracking(1.4)
                    .foregroundStyle(BotanicalTheme.textMuted)
                Text("\(SmartDataCalculator.formatCurrency(monthly))/mo")
                    .font(.system(size: 34, weight: .bold))
                    .foregroundStyle(BotanicalTheme.textPrimary)
                Text("\(Int(depositPct))% deposit: \(SmartDataCalculator.formatCurrency(deposit))")
                    .font(.system(size: 18))
                    .foregroundStyle(BotanicalTheme.textSecondary)
            }
        }
        .padding(28)
        .botanicalGlass(cornerRadius: 26, tint: BotanicalTheme.botanicalInk)
    }

    // MARK: - Live QR Handoff Card

    private var qrHandoffColumn: some View {
        VStack(spacing: 24) {
            if let share, !share.revoked {
                VStack(spacing: 20) {
                    HStack(spacing: 10) {
                        Circle().fill(BotanicalTheme.approvalMint).frame(width: 10, height: 10)
                        Text("LIVE PHONE HANDOFF")
                            .font(.system(size: 16, weight: .bold))
                            .tracking(1.6)
                            .foregroundStyle(BotanicalTheme.approvalMint)
                    }

                    Text("Scan on Your Phone")
                        .font(.system(size: 30, weight: .bold))
                        .foregroundStyle(BotanicalTheme.textPrimary)

                    QRCodeCardView(
                        urlString: share.url.absoluteString,
                        size: 290,
                        caption: "Compare 3D options, approve, leave comments, or download proposal PDF"
                    )

                    Text(share.url.absoluteString)
                        .font(.system(size: 15, design: .monospaced))
                        .foregroundStyle(BotanicalTheme.sageAccent)
                        .lineLimit(2)
                        .multilineTextAlignment(.center)

                    if let pdf = share.pdf {
                        Label("PDF attached: \(pdf.fileName)", systemImage: "doc.fill")
                            .font(.system(size: 17, weight: .medium))
                            .foregroundStyle(BotanicalTheme.lime)
                    }

                    Button("Full-Screen QR Code") {
                        showFullQRModal = true
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(BotanicalTheme.emerald)

                    Text("TV updates live every 8 seconds when homeowner submits feedback or approval.")
                        .font(.system(size: 16))
                        .foregroundStyle(BotanicalTheme.textMuted)
                        .multilineTextAlignment(.center)
                }
                .padding(30)
                .botanicalGlass(cornerRadius: 30)
            } else {
                VStack(spacing: 20) {
                    Image(systemName: "qrcode.viewfinder")
                        .font(.system(size: 62))
                        .foregroundStyle(BotanicalTheme.sageAccent)
                    Text("No Active Homeowner Link")
                        .font(.system(size: 28, weight: .bold))
                        .foregroundStyle(BotanicalTheme.textPrimary)
                    Text("Publish a Homeowner Proposal Link from Landscape Logics Web, Windows, or Mac (`Share with Homeowner`) and the live QR handoff card will appear here immediately.")
                        .font(.system(size: 19))
                        .foregroundStyle(BotanicalTheme.textSecondary)
                        .multilineTextAlignment(.center)
                }
                .padding(32)
                .botanicalGlass(cornerRadius: 30)
            }
            Spacer()
        }
    }

    private func optionTitle(for optionID: String) -> String {
        share?.options.first(where: { $0.id == optionID })?.label
            ?? siblingOptions.first(where: { $0.id == optionID })?.meta.name
            ?? "selected option"
    }

    private func formatQty(_ q: Double) -> String {
        q.rounded() == q ? "\(Int(q))" : String(format: "%.1f", q)
    }
}
