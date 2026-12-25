// Accounts, AI routing, presentation and ambient defaults, feature toggles and live connection checks.

import GroundworkCore
import ShowroomKit
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var app
    @State private var leaving: FirebaseSession?
    @State private var cacheSize = 0

    var body: some View {
        @Bindable var app = app
        ScrollView {
            VStack(alignment: .leading, spacing: 46) {
                Text("Settings").font(.screen)
                HStack(alignment: .top, spacing: 60) {
                    VStack(alignment: .leading, spacing: 46) {
                        group("Accounts") {
                            ForEach(app.accounts.accounts, id: \.uid) { a in
                                let active = a.uid == app.accounts.uid
                                HStack(spacing: 18) {
                                    Button { app.switchTo(a.uid) } label: {
                                        HStack(spacing: 20) {
                                            Text(a.email.prefix(1).uppercased()).font(.cardTitle).foregroundStyle(Brand.ink).frame(width: 60, height: 60).background(Circle().fill(Brand.sweep))
                                            VStack(alignment: .leading, spacing: 4) { Text(a.email).font(.cardTitle).lineLimit(1).minimumScaleFactor(0.75); Text(active ? ["Signed in", app.accounts.role?.label].compactMap { $0 }.joined(separator: " · ") : "Switch to this account").font(.small).foregroundStyle(.white.opacity(0.7)) }
                                            Spacer(minLength: 0)
                                            if active { Image(systemName: "checkmark.circle.fill").font(.system(size: 34)).foregroundStyle(Brand.lime) }
                                        }.padding(22)
                                    }.buttonStyle(PanelStyle(selected: active))
                                    Button { leaving = a } label: { Image(systemName: "rectangle.portrait.and.arrow.right") }.buttonStyle(PillStyle()).accessibilityLabel("Sign out \(a.email)")
                                }
                            }
                            Button { app.addingAccount = true } label: { Label("Add Account", systemImage: "plus") }.buttonStyle(PillStyle())
                        }
                        group("AI routing") { routing }
                        group("Connection") {
                            ForEach(app.health.checks) { c in
                                row {
                                    HStack(spacing: 20) {
                                        switch c.state {
                                        case .checking: ProgressView().frame(width: 34)
                                        case .good: Image(systemName: "checkmark.circle.fill").foregroundStyle(Brand.emerald).font(.system(size: 32))
                                        case .bad: Image(systemName: "xmark.octagon.fill").foregroundStyle(.red).font(.system(size: 32))
                                        }
                                        VStack(alignment: .leading, spacing: 4) {
                                            Text(c.name).font(.cardTitle)
                                            Text({ if case .bad(let why) = c.state { why } else { c.detail } }()).font(.small).foregroundStyle(.white.opacity(0.7)).lineLimit(3).multilineTextAlignment(.leading)
                                        }
                                        Spacer(minLength: 0)
                                        if case .good(let ms) = c.state { Text("\(ms) ms").font(.small).monospacedDigit().foregroundStyle(.white.opacity(0.7)) }
                                    }
                                }
                            }
                            Button { Task { await app.health.run() } } label: { Label("Check Again", systemImage: "arrow.clockwise") }.buttonStyle(PillStyle())
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).shelfFocus()
                    VStack(alignment: .leading, spacing: 46) {
                        group("Client Presentation Mode") {
                            toggle("Open projects in presentation", "Private notes, leads and unit prices stay hidden from the start.", $app.presentOnOpen)
                            toggle("Show totals to clients", "Turn off to present designs without any prices.", $app.presentPrices)
                        }
                        group("Ambient Showcase") {
                            choice("Start after", [0, 5, 10, 20, 30], $app.ambientMinutes) { $0 == 0 ? "Never" : "\($0) min" }
                            choice("Each picture", [8, 12, 20, 30], $app.ambientSeconds) { "\($0) sec" }
                            toggle("Show captions", "Project and option names in the corner.", $app.ambientCaptions)
                        }
                        group("Features on this Apple TV") {
                            ForEach(StudioFeature.allCases) { f in
                                toggle(f.label, TVFeature.effect(f), Binding(get: { app.features.isOn(f) }, set: { app.features.set(f, $0) }))
                            }
                        }
                        group("About") {
                            row { VStack(alignment: .leading, spacing: 8) {
                                Text("LL TV (Claude) \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")").font(.cardTitle)
                                Text("Connected to landscape-logics. \(ByteCountFormatter.string(fromByteCount: Int64(cacheSize), countStyle: .file)) of pictures kept on this Apple TV.").font(.small).foregroundStyle(.white.opacity(0.7)).multilineTextAlignment(.leading)
                            } }
                            Button("Clear Pictures") { ImageStore.shared.clear(); cacheSize = ImageStore.shared.diskBytes }.buttonStyle(PillStyle())
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).shelfFocus()
                }
            }.padding(.horizontal, Brand.edge).padding(.bottom, 90)
        }
        .scrollClipDisabled().ignoresSafeArea(edges: .horizontal)
        .task(id: app.accounts.uid) { cacheSize = await Task.detached { ImageStore.shared.diskBytes }.value; if !app.isDemo { await app.health.run() } }
        .confirmationDialog("Sign out \(leaving?.email ?? "")?", isPresented: .init(get: { leaving != nil }, set: { if !$0 { leaving = nil } }), titleVisibility: .visible) {
            Button("Sign Out", role: .destructive) { if let l = leaving { app.signOut(l.uid) }; leaving = nil }
            Button("Cancel", role: .cancel) { leaving = nil }
        } message: { Text("Its designs, pictures and Top Shelf are removed from this Apple TV. Nothing is deleted from the studio.") }
    }

    @ViewBuilder private var routing: some View {
        if !app.health.canSeeRouting {
            row { Text("The studio’s owner chooses between Gemini and Local AI. Design with AI on this TV follows that choice.").font(.read).multilineTextAlignment(.leading) }
        } else {
            if let e = app.health.endpoint {
                row { HStack(spacing: 20) {
                    Image(systemName: e.configured ? "server.rack" : "cloud").font(.system(size: 34)).foregroundStyle(Brand.lime)
                    VStack(alignment: .leading, spacing: 4) { Text(e.configured ? "Local endpoint connected" : "No local endpoint").font(.cardTitle); Text(e.configured ? (e.baseUrl ?? "") : "Every AI feature uses Gemini.").font(.small).foregroundStyle(.white.opacity(0.7)).lineLimit(1) }
                    Spacer(minLength: 0)
                } }
            }
            if let r = app.health.routing {
                row { VStack(alignment: .leading, spacing: 16) {
                    ForEach(AIFeature.allCases) { f in
                        let route = r.route(f), local = route.route == .local && app.health.endpoint?.configured != false
                        HStack { Text(f.label).lineLimit(1); Spacer(); Text(local ? "Local · \(route.localModel)" : "Gemini\(route.geminiModel == "auto" ? "" : " · \(route.geminiModel)")").foregroundStyle(local ? Brand.leaf : Brand.lime).lineLimit(1) }.font(.small)
                    }
                    Text(r.fallbackToGemini ? "Falls back to Gemini when Local doesn’t answer." : "No fallback when Local doesn’t answer.").font(.system(size: 23)).foregroundStyle(.white.opacity(0.65))
                } }
            }
            if let p = app.health.routingProblem { row { Text(p).font(.read).foregroundStyle(Brand.leaf).multilineTextAlignment(.leading) } }
            if let t = app.health.test { row { VStack(alignment: .leading, spacing: 10) { answer("Local", t.local, t.localError ?? t.modelsError); answer("Gemini", t.gemini, nil) } } }
            Button { Task { await app.health.runTest() } } label: { Label(app.health.isTesting ? "Testing" : "Test Both", systemImage: "bolt.horizontal") }.buttonStyle(PillStyle()).disabled(app.health.isTesting)
        }
    }
    private func answer(_ name: String, _ a: AIRoutingTestResult.Answer?, _ problem: String?) -> some View {
        HStack { Text(name); Spacer(); Text(a.map { $0.ok ? "\($0.model) in \(AIRoutingTestResult.formatMs($0.latencyMs))" : $0.error ?? "No answer" } ?? problem ?? "Not tested").foregroundStyle(a?.ok == true ? Brand.lime : Brand.leaf).lineLimit(2) }.font(.small)
    }

    private func group(_ title: String, @ViewBuilder _ content: () -> some View) -> some View { VStack(alignment: .leading, spacing: 20) { Text(title).font(.shelf); content() } }
    private func row(@ViewBuilder _ content: () -> some View) -> some View { Button {} label: { content().padding(24).frame(maxWidth: .infinity, alignment: .leading) }.buttonStyle(PanelStyle()) }
    private func toggle(_ name: String, _ detail: String, _ on: Binding<Bool>) -> some View {
        Button { on.wrappedValue.toggle() } label: {
            HStack(spacing: 24) {
                VStack(alignment: .leading, spacing: 5) { Text(name).font(.cardTitle); Text(detail).font(.small).foregroundStyle(.white.opacity(0.7)).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true) }
                Spacer(minLength: 10)
                Capsule().fill(on.wrappedValue ? AnyShapeStyle(Brand.sweep) : AnyShapeStyle(.white.opacity(0.2))).frame(width: 84, height: 48).overlay(alignment: on.wrappedValue ? .trailing : .leading) { Circle().fill(.white).padding(5) }.animation(Brand.spring, value: on.wrappedValue)
            }.padding(24)
        }.buttonStyle(PanelStyle()).accessibilityValue(on.wrappedValue ? "On" : "Off").accessibilityAddTraits(.isToggle)
    }
    private func choice(_ name: String, _ values: [Int], _ v: Binding<Int>, _ label: @escaping (Int) -> String) -> some View {
        VStack(alignment: .leading, spacing: 14) { Text(name).font(.small).foregroundStyle(.white.opacity(0.75)); HStack(spacing: 14) { ForEach(values, id: \.self) { n in Button(label(n)) { v.wrappedValue = n }.buttonStyle(PillStyle(selected: v.wrappedValue == n)) } } }
    }
}

/// What each shared feature toggle turns on and off here.
enum TVFeature {
    static func effect(_ f: StudioFeature) -> String {
        switch f {
        case .propertyCapture: "The satellite map of the property."
        case .presentation: "The Present button and Client Presentation Mode."
        case .estimates: "Proposals, totals and catalog prices."
        case .construction: "Plan dimensions on the site plan."
        case .analysis: "Evening and daylight in the 3D model."
        case .camera: "Walking through the 3D model."
        case .assistants: "Design with AI."
        case .precision: "Switching plan layers."
        case .fieldVisits: "Field visits on Home and the site brief."
        }
    }
}
