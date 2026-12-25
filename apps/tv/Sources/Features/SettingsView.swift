import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @AppStorage("lltv.presentationDefault") private var presentationDefault = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                Text("Settings").font(.largeTitle.weight(.bold))
                section("Account") {
                    Text(model.session?.email ?? "Signed out")
                    Text(model.session?.displayName ?? "")
                    ForEach(model.roster) { account in
                        Button("Switch to \(account.email)") {
                            Task { await model.switchAccount(account) }
                        }
                    }
                    Button("Sign out") { model.signOut() }
                }
                section("AI routing") {
                    let design = ((model.aiRouting["features"] as? [String: Any])?["designGenerate"] as? [String: Any])
                    Text("Design & Proposals: \((design?["route"] as? String) ?? "gemini")")
                    Text("Gemini model: \((design?["geminiModel"] as? String) ?? "auto")")
                    Text("Local model: \((design?["localModel"] as? String) ?? "—")")
                    Text(model.localAI.configured
                         ? "Local endpoint configured (\(model.localAI.baseUrl), key ••••\(model.localAI.last4))"
                         : "Local endpoint is not configured. designGenerate uses Vertex AI Gemini.")
                }
                section("Feature toggles") {
                    ForEach(StudioFeature.allCases) { feature in
                        HStack {
                            Text(feature.label)
                            Spacer()
                            Text(model.features.isOn(feature) ? "On" : "Off")
                                .foregroundStyle(model.features.isOn(feature) ? BrandTheme.lime : BrandTheme.mist)
                        }
                    }
                }
                section("Presentation") {
                    Toggle("Start projects in Client Presentation Mode", isOn: $presentationDefault)
                        .onChange(of: presentationDefault) { _, value in
                            model.presentationMode = value
                        }
                }
                section("Connection health") {
                    Text(model.health)
                    Text("Firebase project landscape-logics")
                    Text("App Check debug token (register in Firebase console):")
                    Text(AppCheckDebugToken().value() ?? "Unavailable")
                        .font(.system(.body, design: .monospaced))
                    if let error = model.errorMessage { Text(error).foregroundStyle(.orange) }
                    Button("Refresh now") { Task { await model.refreshAll() } }
                }
            }
            .padding(80)
        }
    }

    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.title2.weight(.bold)).foregroundStyle(BrandTheme.lime)
            content()
        }
        .padding(24)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }
}
