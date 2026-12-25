import SwiftUI

struct ProposalsView: View {
    @EnvironmentObject private var model: AppModel
    var project: LoadedProject

    var lines: [ProposalMath.Line] { ProposalMath.lines(from: project.json) }
    var deposit: Double {
        ((project.json["crm"] as? [String: Any])?["depositPercent"] as? Double) ?? 30
    }
    var totals: ProposalMath.Totals { ProposalMath.totals(lines: lines, depositPercent: deposit) }

    var body: some View {
        HStack(alignment: .top, spacing: 32) {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    Text("Proposal").font(.largeTitle.weight(.bold))
                    if let share = project.share {
                        ForEach(share.options) { option in
                            optionCard(option, share: share)
                        }
                    } else {
                        localOptions
                    }
                    categoryBreakdown
                    feedback
                }
            }
            qrCard
                .frame(width: 460)
        }
    }

    private var localOptions: some View {
        let plan = ((project.json["crm"] as? [String: Any])?["aiPlan"] as? [String: Any])
        let options = plan?["options"] as? [[String: Any]] ?? []
        return VStack(alignment: .leading, spacing: 16) {
            if let brief = plan?["brief"] as? String { Text(brief).font(.title3) }
            ForEach(Array(options.enumerated()), id: \.offset) { _, option in
                VStack(alignment: .leading, spacing: 8) {
                    Text((option["tier"] as? String ?? "").uppercased()).foregroundStyle(BrandTheme.lime)
                    Text(option["name"] as? String ?? "Option").font(.title2.weight(.semibold))
                    Text(option["summary"] as? String ?? "")
                    if !model.presentationMode || project.share?.showPrices != false {
                        Text(ProposalMath.money(option["budget"] as? Double ?? 0)).font(.title.weight(.bold))
                    }
                }
                .padding(20)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            }
            if options.isEmpty {
                Text("Estimate \(ProposalMath.money(project.record.meta.estimateTotal ?? totals.grand))")
                    .font(.title)
            }
        }
    }

    private func optionCard(_ option: ShareOption, share: HomeownerShare) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(option.tier.uppercased()).foregroundStyle(BrandTheme.lime)
            Text(option.label).font(.title2.weight(.semibold))
            if share.showPrices {
                Text(ProposalMath.money(ProposalMath.optionTotal(share: share, option: option, fallback: totals.grand)))
                    .font(.title.weight(.bold))
            }
            ForEach(option.highlights, id: \.label) { h in
                Text("\(h.label): \(h.qty.formatted()) \(h.unit)")
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private var categoryBreakdown: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Category breakdown").font(.title2.weight(.semibold))
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                HStack {
                    Text("\(line.category) · \(line.label)")
                    Spacer()
                    Text("\(line.qty.formatted()) \(line.unit)")
                    if PresentationFilter.chrome(presentationMode: model.presentationMode).showMargins || project.share?.showPrices != false {
                        Text(ProposalMath.money(line.total)).frame(width: 160, alignment: .trailing)
                    }
                }
            }
            Divider()
            HStack {
                Text("Total").font(.title2.weight(.bold))
                Spacer()
                Text(ProposalMath.money(project.record.meta.estimateTotal ?? totals.grand)).font(.title.weight(.bold))
            }
            if PresentationFilter.chrome(presentationMode: model.presentationMode).showEstimateInternals {
                Text("Deposit \(Int(deposit))% · \(ProposalMath.money(totals.deposit))")
                    .foregroundStyle(BrandTheme.mist)
            }
        }
    }

    private var feedback: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Homeowner approval & comments").font(.title2.weight(.semibold))
            if project.feedback.isEmpty {
                Text("No homeowner response yet. The TV updates live when they submit from the QR link.")
                    .foregroundStyle(BrandTheme.mist)
            }
            ForEach(project.feedback) { item in
                VStack(alignment: .leading) {
                    Text("\(item.kind.rawValue.capitalized) · \(item.name)").font(.headline)
                    Text(item.text)
                }
                .padding(14)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
        }
    }

    private var qrCard: some View {
        VStack(spacing: 18) {
            Text("Share with homeowner").font(.title2.weight(.bold))
            if let share = project.share, !share.revoked {
                QRCodeView(payload: share.url.absoluteString, caption: "Scan to open the proposal, approve an option, leave feedback, or download the PDF.")
                Text(share.url.absoluteString).font(.caption).foregroundStyle(BrandTheme.mist)
            } else {
                Text("Publish Share with Homeowner from Landscape Logics on the web, Mac or Windows. The live link then appears here as a QR code.")
                    .foregroundStyle(BrandTheme.mist)
            }
        }
        .padding(24)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
    }
}
