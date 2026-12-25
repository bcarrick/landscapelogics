import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var store: TVStore
    @State private var featureValues = [
        "Property capture": true, "Presentation": true, "Estimates & proposals": true,
        "Construction plans": false, "Site analysis": false, "Advanced camera": false,
        "AI assistants": true, "Precision drawing aids": true, "Field visits": false,
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 34) {
                Text("Settings & Diagnostics").font(.largeTitle.weight(.bold))
                HStack(alignment: .top, spacing: 32) {
                    GlassPanel {
                        VStack(alignment: .leading, spacing: 18) {
                            Label("Account", systemImage: "person.crop.circle.fill").font(.title2.weight(.semibold)).foregroundStyle(Color.llLime)
                            Text(store.session?.displayName.isEmpty == false ? store.session!.displayName : store.session?.email ?? "")
                                .font(.title3)
                            Text(store.session?.email ?? "").foregroundStyle(.secondary)
                            Divider()
                            Button("Switch Account", role: .destructive) {
                                store.signOut()
                                store.signIn()
                            }
                            Button("Sign Out", role: .destructive) { store.signOut() }
                        }.frame(width: 520)
                    }
                    GlassPanel {
                        VStack(alignment: .leading, spacing: 18) {
                            Label("Live AI Routing", systemImage: "sparkles").font(.title2.weight(.semibold)).foregroundStyle(Color.llLime)
                            DiagnosticRow(title: "Active route", value: store.aiRoute, good: true)
                            DiagnosticRow(title: "Local endpoint", value: store.aiEndpoint, good: store.aiEndpoint != "Gemini only")
                            DiagnosticRow(title: "Firebase", value: store.connectionHealthy ? "Connected" : "Unavailable",
                                          good: store.connectionHealthy)
                            DiagnosticRow(title: "Project ID", value: TVConfig.projectID, good: true)
                            Text("Routing is managed in LandscapeLogics Settings and read from aiLocalConfigStatus. No endpoint key is stored on the TV.")
                                .foregroundStyle(.secondary).font(.callout)
                        }.frame(width: 680)
                    }
                }

                GlassPanel {
                    VStack(alignment: .leading, spacing: 18) {
                        Label("Presentation Defaults", systemImage: "tv.fill").font(.title2.weight(.semibold)).foregroundStyle(Color.llLime)
                        Toggle("Start projects in Client Presentation Mode", isOn: Binding(
                            get: { store.presentationMode }, set: store.togglePresentation
                        ))
                        Text("Presentation Mode hides internal notes and pipeline chrome while preserving shared project data.")
                            .foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }

                GlassPanel {
                    VStack(alignment: .leading, spacing: 18) {
                        Label("Feature Parity", systemImage: "checklist").font(.title2.weight(.semibold)).foregroundStyle(Color.llLime)
                        ForEach(featureValues.keys.sorted(), id: \.self) { key in
                            Toggle(key, isOn: Binding(
                                get: { featureValues[key] ?? false },
                                set: { featureValues[key] = $0 }
                            ))
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(80)
        }
        .background(BotanicalBackground())
    }
}

struct DiagnosticRow: View {
    let title: String
    let value: String
    let good: Bool
    var body: some View {
        HStack {
            Circle().fill(good ? Color.green : Color.orange).frame(width: 13)
            Text(title).foregroundStyle(.secondary)
            Spacer()
            Text(value).font(.callout.weight(.semibold))
        }
    }
}
