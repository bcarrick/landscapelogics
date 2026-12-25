import SwiftUI

struct ProposalView: View {
    @EnvironmentObject private var store: TVStore
    let project: TVProject
    @State private var selectedOptionID: String?

    private var proposal: Proposal? {
        store.proposals.first { $0.clientID == project.clientID } ?? store.proposals.first
    }

    var body: some View {
        if let proposal {
            HStack(alignment: .top, spacing: 30) {
                VStack(alignment: .leading, spacing: 22) {
                    Text(proposal.title).font(.largeTitle.weight(.bold))
                    Text(proposal.clientName).foregroundStyle(.secondary)
                    ScrollView {
                        HStack(alignment: .top, spacing: 24) {
                            ForEach(proposal.options) { option in
                                OptionCard(option: option, selected: selectedOptionID == option.id,
                                           approved: proposal.approvedOptionID == option.id) {
                                    selectedOptionID = option.id
                                }
                            }
                        }.padding(.vertical, 22)
                    }
                    if let selected = proposal.options.first(where: { $0.id == (selectedOptionID ?? proposal.options.first?.id) }) {
                        GlassPanel {
                            VStack(alignment: .leading, spacing: 14) {
                                HStack {
                                    Text(selected.label).font(.title.weight(.semibold))
                                    Spacer()
                                    Text(formatCurrency(selected.total ?? selected.calculatedTotal))
                                        .font(.system(size: 42, weight: .bold, design: .rounded)).foregroundStyle(Color.llLime)
                                }
                                if selected.categories.isEmpty {
                                    Text("Category details and quantities come directly from the shared proposal line items when the homeowner link includes them.")
                                        .foregroundStyle(.secondary)
                                } else {
                                    ForEach(Dictionary(grouping: selected.categories, by: \.category).keys.sorted(), id: \.self) { category in
                                        Text(category).font(.headline).foregroundStyle(Color.llEmerald)
                                        ForEach(selected.categories.filter { $0.category == category }) { line in
                                            HStack {
                                                Text(line.label)
                                                Spacer()
                                                Text("\(NumberFormatter.localizedString(from: NSNumber(value: line.quantity), number: .decimal)) \(line.unit)")
                                                    .foregroundStyle(.secondary)
                                            }
                                        }
                                        if !store.presentationMode && !proposal.feedback.isEmpty {
                                            GlassPanel {
                                                VStack(alignment: .leading, spacing: 12) {
                                                    Text("Homeowner Feedback").font(.title3.weight(.semibold))
                                                    ForEach(proposal.feedback, id: \.self) { comment in
                                                        Text(comment).foregroundStyle(.secondary)
                                                    }
                                                }.frame(maxWidth: .infinity, alignment: .leading)
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity)

                GlassPanel {
                    VStack(spacing: 24) {
                        Image(systemName: "iphone.and.arrow.forward").font(.system(size: 58)).foregroundStyle(Color.llLime)
                        Text("Continue on your phone").font(.title2.weight(.bold))
                        QRCodeView(text: proposal.url.absoluteString, size: 300)
                        Text("Approve an option, leave feedback, or download the proposal PDF. This screen updates from the same live share record.")
                            .multilineTextAlignment(.center).foregroundStyle(.secondary).frame(width: 380)
                        if let approved = proposal.approvedOptionID {
                            Label("Approved: \(proposal.options.first { $0.id == approved }?.label ?? approved)",
                                  systemImage: "checkmark.seal.fill")
                                .font(.headline).foregroundStyle(.green)
                        }
                    }.frame(width: 430)
                }
            }
            .padding(50)
            .onAppear { selectedOptionID = proposal.options.first?.id }
        } else {
            VStack(spacing: 18) {
                Image(systemName: "doc.badge.clock").font(.system(size: 90)).foregroundStyle(Color.llEmerald)
                Text("No homeowner proposal link yet").font(.title.weight(.semibold))
                Text("Create Share with Homeowner on web, Windows, or Mac. The TV updates as soon as that proposal is published.")
                    .foregroundStyle(.secondary).frame(maxWidth: 860).multilineTextAlignment(.center)
            }
        }
    }

    private func formatCurrency(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.maximumFractionDigits = 0
        return formatter.string(from: NSNumber(value: value)) ?? "$0"
    }
}

struct OptionCard: View {
    let option: ProposalOption
    let selected: Bool
    let approved: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text(option.tier.isEmpty ? "Custom" : option.tier.capitalized)
                        .font(.caption.weight(.bold)).foregroundStyle(Color.llLime)
                    Spacer()
                    if approved { Image(systemName: "checkmark.seal.fill").foregroundStyle(.green) }
                }
                Text(option.label).font(.title2.weight(.semibold))
                ForEach(Array(option.highlights.prefix(4)), id: \.self) { highlight in
                    Label(highlight, systemImage: "checkmark").font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                if let total = option.total {
                    Text(total.formatted(.currency(code: "USD").precision(.fractionLength(0))))
                        .font(.title.weight(.bold))
                }
            }
            .padding(28).frame(width: 390, height: 300, alignment: .topLeading)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24))
            .overlay { RoundedRectangle(cornerRadius: 24).stroke(selected ? Color.llLime : Color.white.opacity(0.1), lineWidth: 4) }
        }
        .buttonStyle(.plain).hoverEffect(.highlight)
    }
}
