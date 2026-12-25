// The proposal at ten feet, and the homeowner's link as a QR code that brings their answer back to this screen.

import GroundworkCore
import ShowroomKit
import SwiftUI

struct ProposalSection: View {
    let session: PropertySession
    @Environment(AppModel.self) private var app
    @State private var asksToShare = false
    @State private var working: String?
    @State private var shareProblem: String?
    @State private var showsQR = false

    private var view: ClientView { app.view }
    private var showsMoney: Bool { view.showsTotals(share: session.share) }

    var body: some View {
        HStack(alignment: .top, spacing: 50) {
            ScrollView {
                VStack(alignment: .leading, spacing: 34) {
                    ScrollView(.horizontal) {
                        HStack(alignment: .top, spacing: 30) { ForEach(session.sheets) { option($0) } }.padding(18)
                    }.scrollClipDisabled().shelfFocus()
                    if let s = session.selectedSheet { detail(s).id(s.id).transition(.opacity) }
                }
                .padding(.bottom, 80)
            }
            .scrollClipDisabled().frame(maxWidth: .infinity)
            handoff.frame(width: 500)
        }
        .padding(.leading, Brand.edge - 18).padding(.trailing, Brand.edge)
        .animation(Brand.spring, value: session.selectedID)
        .animation(Brand.spring, value: session.feedback)
        .task { if !app.isDemo { await session.followShare() } }
        .confirmationDialog(session.share == nil ? "Create a link for \(session.clientName)?" : "Update \(session.clientName)’s link?", isPresented: $asksToShare, titleVisibility: .visible) {
            Button("Share With Prices") { share(prices: true) }
            Button("Share Without Prices") { share(prices: false) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Anyone with the link can see \(session.designs.count == 1 ? "this design" : "these \(session.designs.count) designs") and leave feedback. You can turn the link off from the web or Mac app.")
        }
        .alert("Couldn’t share", isPresented: .init(get: { shareProblem != nil }, set: { if !$0 { shareProblem = nil } })) { Button("OK") {} } message: { Text(shareProblem ?? "") }
        .fullScreenCover(isPresented: $showsQR) { if let s = session.share { QRFull(session: session, share: s) } }
    }

    private func option(_ s: ProposalSheet) -> some View {
        let picked = session.selected?.id == s.projectID, approved = session.approval?.optionId == s.projectID, favorite = session.favorite?.optionId == s.projectID
        return Button { session.selectedID = s.projectID } label: {
            VStack(alignment: .leading, spacing: 14) {
                HStack { Text(s.tierLabel.uppercased()).font(.eyebrow).kerning(2).foregroundStyle(Brand.lime); Spacer(); if approved { Tag(text: "Approved", symbol: "checkmark.seal.fill", color: Brand.lime) } else if favorite { Tag(text: "Favorite", symbol: "heart.fill", color: .pink) } }
                Text(s.name).font(.cardTitle).lineLimit(2, reservesSpace: true).multilineTextAlignment(.leading)
                if showsMoney { Text(Money.whole(s.totals.grand)).font(.system(size: 46, weight: .bold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7) }
                Tag(text: "\(s.plantCount) plants", symbol: "leaf", color: .white.opacity(0.75))
            }
            .padding(28).frame(width: 370, alignment: .leading)
        }
        .buttonStyle(PanelStyle(radius: 28, selected: picked)).accessibilityAddTraits(picked ? .isSelected : []).accessibilityIdentifier("option-\(s.projectID)")
    }

    @ViewBuilder private func detail(_ s: ProposalSheet) -> some View {
        VStack(alignment: .leading, spacing: 22) {
            if !s.summary.isEmpty { Text(s.summary).font(.read).foregroundStyle(.white.opacity(0.88)).fixedSize(horizontal: false, vertical: true) }
            if !s.scope.isEmpty { panel("What’s included") { ForEach(s.scope, id: \.self) { t in HStack(alignment: .top, spacing: 16) { Image(systemName: "checkmark").foregroundStyle(Brand.lime); Text(t).multilineTextAlignment(.leading) }.font(.read) } } }
            ForEach(view.categories(s.categories)) { c in
                panel(CatalogBook.title(c.name), trailing: showsMoney ? Money.whole(c.total) : nil) {
                    ForEach(c.lines) { l in
                        HStack(spacing: 20) {
                            Text(l.label).lineLimit(1)
                            Spacer(minLength: 16)
                            Text(l.quantityText).foregroundStyle(.white.opacity(0.72)).fixedSize()
                            if view.showsUnitPrices { Text("× \(Money.exact(l.unitPrice))").foregroundStyle(.white.opacity(0.6)).frame(width: 170, alignment: .trailing) }
                            if showsMoney { Text(Money.whole(l.total)).monospacedDigit().frame(width: 150, alignment: .trailing) }
                        }.font(.small)
                    }
                }
            }
            if !s.addOns.isEmpty {
                panel("Add-ons") { ForEach(s.addOns) { a in HStack { Image(systemName: a.included ? "checkmark.circle.fill" : "plus.circle").foregroundStyle(a.included ? Brand.lime : .white.opacity(0.6)); Text(a.label).lineLimit(1); Spacer(); if showsMoney { Text(Money.whole(a.price)) } }.font(.small) } }
            }
            if showsMoney {
                panel("Total", trailing: Money.whole(s.totals.grand)) {
                    if s.totals.includedAddOns > 0 { line("Work", s.totals.work); line("Chosen add-ons", s.totals.includedAddOns) }
                    if s.totals.depositPercent > 0 { line("Deposit, \(s.totals.depositPercent.formatted())%", s.totals.deposit); line("Balance", s.totals.balance) }
                    if let set = s.settings, set.showFinancing, let m = s.totals.monthly(apr: set.financingAPR, months: set.financingTermMonths) {
                        HStack { Text("About \(Money.whole(m)) a month for \(set.financingTermMonths) months at \(set.financingAPR.formatted())% APR"); Spacer() }.font(.small).foregroundStyle(.white.opacity(0.75))
                    }
                }
            }
            if session.sheets.count > 1, showsMoney, let other = session.sheets.first(where: { $0.projectID != s.projectID }) {
                let c = ProposalComparison(other, s)
                panel("Compared with \(other.name)", trailing: "\(c.difference >= 0 ? "+" : "−")\(Money.whole(abs(c.difference)))") {
                    ForEach(c.rows) { r in HStack { Text(CatalogBook.title(r.name)); Spacer(); Text(Money.whole(r.a)).foregroundStyle(.white.opacity(0.6)).frame(width: 160, alignment: .trailing); Text(Money.whole(r.b)).frame(width: 160, alignment: .trailing) }.font(.small).monospacedDigit() }
                }
            }
        }
        .padding(.horizontal, 18).shelfFocus()
    }
    private func line(_ name: String, _ v: Double) -> some View { HStack { Text(name); Spacer(); Text(Money.whole(v)).monospacedDigit() }.font(.small) }
    private func panel(_ title: String, trailing: String? = nil, @ViewBuilder _ content: () -> some View) -> some View {
        Button {} label: {
            VStack(alignment: .leading, spacing: 16) {
                HStack { Text(title).font(.cardTitle).lineLimit(1); Spacer(); if let trailing { Text(trailing).font(.cardTitle).foregroundStyle(Brand.lime).monospacedDigit() } }
                content()
            }.padding(28).frame(maxWidth: .infinity, alignment: .leading)
        }.buttonStyle(PanelStyle())
    }

    // MARK: Phone handoff

    private var handoff: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                if let s = session.share, !s.revoked {
                    Button { showsQR = true } label: {
                        VStack(spacing: 20) {
                            QRCode(text: s.url.absoluteString).frame(width: 300, height: 300)
                            Text("Scan to open on your phone").font(.cardTitle).multilineTextAlignment(.center)
                            Text(s.pdf == nil ? "Pick a favorite, approve or ask a question." : "Pick a favorite, approve, ask a question or save the PDF.").font(.small).foregroundStyle(.white.opacity(0.75)).multilineTextAlignment(.center)
                        }.padding(32).frame(maxWidth: .infinity)
                    }.buttonStyle(PanelStyle(radius: 34)).accessibilityIdentifier("qr-card")
                    HStack(spacing: 14) { Circle().fill(session.problems["share"] == nil ? Brand.emerald : Brand.leaf).frame(width: 14, height: 14); Text(session.problems["share"] == nil ? "Live. Answers appear here." : "Can’t reach the link right now.").font(.small).foregroundStyle(.white.opacity(0.75)) }
                    if !app.presenting { Button(working ?? "Update the Link") { asksToShare = true }.buttonStyle(PillStyle()).disabled(working != nil) }
                } else if !session.shareChecked { HStack(spacing: 18) { ProgressView(); Text("Looking for the homeowner’s link").font(.small) }.padding(30) }
                else {
                    VStack(alignment: .leading, spacing: 20) {
                        Image(systemName: "qrcode").font(.system(size: 64, weight: .light)).foregroundStyle(Brand.lime)
                        Text(session.share?.revoked == true ? "This link is turned off" : "Hand it to the homeowner").font(.shelf)
                        Text(session.client == nil ? "Give this project a client on the web or Mac app first. Then a link can be made here." : "Make a link and a QR code so they can open these designs on their phone.").font(.read).foregroundStyle(.white.opacity(0.78)).fixedSize(horizontal: false, vertical: true)
                        if session.client != nil, session.share?.revoked != true { Button(working ?? "Share With Homeowner") { asksToShare = true }.buttonStyle(PillStyle(prominent: true)).disabled(working != nil) }
                        if let why = session.problems["share"] { Text(why).font(.small).foregroundStyle(Brand.leaf) }
                    }.padding(32).frame(maxWidth: .infinity, alignment: .leading).glass(34)
                }
                if let a = session.approval { answer("checkmark.seal.fill", Brand.lime, "Approved by \(a.name)", session.optionName(a.optionId), a.createdAt) }
                if let f = session.favorite { answer("heart.fill", .pink, "\(f.name)’s favorite", session.optionName(f.optionId), f.createdAt) }
                ForEach(view.feedback(session.comments).filter { $0.kind == .comment }.prefix(12)) { c in answer("text.bubble.fill", Brand.teal, c.name, c.text, c.createdAt) }
            }
            .padding(16).padding(.bottom, 80)
        }
        .scrollClipDisabled().shelfFocus()
    }
    private func answer(_ symbol: String, _ color: Color, _ title: String, _ text: String, _ at: Double) -> some View {
        Button {} label: {
            HStack(alignment: .top, spacing: 20) {
                Image(systemName: symbol).font(.system(size: 32)).foregroundStyle(color)
                VStack(alignment: .leading, spacing: 8) {
                    Text(title).font(.cardTitle).lineLimit(2).multilineTextAlignment(.leading)
                    Text(text).font(.small).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    Text(Date(timeIntervalSince1970: at / 1000).formatted(.relative(presentation: .named))).font(.system(size: 23)).foregroundStyle(.white.opacity(0.6))
                }
                Spacer(minLength: 0)
            }.padding(26)
        }.buttonStyle(PanelStyle()).transition(.move(edge: .top).combined(with: .opacity))
    }
    private func share(prices: Bool) {
        working = "Preparing…"
        Task {
            defer { working = nil }
            do { try await session.publishShare(showPrices: prices) { working = $0 } } catch { shareProblem = error.localizedDescription }
        }
    }
}

/// The code filling the screen, readable from the couch.
struct QRFull: View {
    let session: PropertySession
    let share: HomeownerShare
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        ZStack {
            BotanicalBackground()
            HStack(spacing: 100) {
                QRCode(text: share.url.absoluteString).frame(width: 720, height: 720)
                VStack(alignment: .leading, spacing: 26) {
                    Wordmark(size: 60)
                    Text(share.title).font(.screen).lineLimit(3)
                    Text("Point your phone’s camera at the code.").font(.shelf).foregroundStyle(Brand.lime)
                    Text("You can spin each design around, choose a favorite, approve it, or send a question. Your answer shows up on this TV.").font(.read).foregroundStyle(.white.opacity(0.85))
                    if let a = session.approval { Label("\(a.name) approved \(session.optionName(a.optionId))", systemImage: "checkmark.seal.fill").font(.shelf).foregroundStyle(Brand.lime) }
                    Button("Done") { dismiss() }.buttonStyle(PillStyle(prominent: true)).padding(.top, 10)
                }.frame(maxWidth: 800, alignment: .leading)
            }.padding(Brand.edge)
        }
    }
}
