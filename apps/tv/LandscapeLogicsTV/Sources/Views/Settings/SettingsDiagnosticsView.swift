import LLTVCore
import SwiftUI

/// Settings, Live AI Routing Status (`aiLocalConfigStatus` & `users/{uid}/preferences/aiRouting`),
/// Feature Toggles (`feature-parity.json`), Presentation Defaults, Account Switcher, and Diagnostics.
struct SettingsDiagnosticsView: View {
    @Environment(TVAppStore.self) private var store

    @State private var isTestingAI = false
    @State private var showAppCheckQR = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 36) {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Settings & Diagnostics")
                            .font(.system(size: 46, weight: .bold))
                            .foregroundStyle(BotanicalTheme.textPrimary)
                        Text("\(CloudConfig.displayName)  ·  \(CloudConfig.bundleIdentifier)")
                            .font(.system(size: 19, design: .monospaced))
                            .foregroundStyle(BotanicalTheme.sageAccent)
                    }
                    Spacer()
                    Button("Refresh Health & AI Status") {
                        Task { await store.refreshDiagnostics() }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(BotanicalTheme.emerald)
                }

                // 1. Account & Connection Health
                HStack(alignment: .top, spacing: 30) {
                    accountCard
                    healthDiagnosticsCard
                }

                // 2. Live AI Routing Status (Gemini vs Local Endpoint)
                aiRoutingCard

                // 3. Presentation Mode & Showroom Defaults
                presentationDefaultsCard

                // 4. Feature Toggles (aligned with feature-parity.json)
                featureTogglesCard
            }
            .padding(.horizontal, BotanicalTheme.tvHorizontalPadding)
            .padding(.vertical, BotanicalTheme.tvVerticalPadding)
        }
        .background(BotanicalTheme.background.ignoresSafeArea())
        .task {
            await store.refreshDiagnostics()
        }
        .sheet(isPresented: $showAppCheckQR) {
            VStack(spacing: 28) {
                Text("Apple TV App Check Debug Token")
                    .font(.system(size: 38, weight: .bold))
                    .foregroundStyle(.white)
                QRCodeCardView(
                    urlString: store.appCheckDebugToken,
                    size: 320,
                    caption: "Register this token in Firebase Console → App Check → Apps → Web App → Manage Debug Tokens"
                )
                Text(store.appCheckDebugToken)
                    .font(.system(size: 24, weight: .bold, design: .monospaced))
                    .foregroundStyle(BotanicalTheme.lime)
            }
            .padding(60)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(BotanicalTheme.ambientBackdrop.ignoresSafeArea())
        }
    }

    // MARK: - Account Card

    private var accountCard: some View {
        VStack(alignment: .leading, spacing: 18) {
            Label("ACCOUNT & SWITCHER", systemImage: "person.crop.circle.badge.checkmark")
                .font(.system(size: 16, weight: .bold))
                .tracking(1.6)
                .foregroundStyle(BotanicalTheme.lime)

            if let session = store.session {
                Text(session.displayName ?? session.email)
                    .font(.system(size: 28, weight: .bold))
                    .foregroundStyle(BotanicalTheme.textPrimary)
                Text(session.email)
                    .font(.system(size: 20))
                    .foregroundStyle(BotanicalTheme.textSecondary)

                HStack(spacing: 14) {
                    Text((store.role?.label ?? "Member").uppercased())
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(BotanicalTheme.botanicalInk)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .background(BotanicalTheme.lime, in: Capsule())
                    Text("Token expires \(session.expiresAt.formatted(date: .omitted, time: .shortened))")
                        .font(.system(size: 17))
                        .foregroundStyle(BotanicalTheme.textMuted)
                }

                if store.savedSessions.count > 1 {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("SWITCH ACCOUNT")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(BotanicalTheme.textMuted)
                        ForEach(store.savedSessions.filter { $0.uid != session.uid }) { other in
                            Button("Switch to \(other.email)") {
                                Task { await store.switchAccount(uid: other.uid) }
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                    .padding(.top, 6)
                }

                HStack(spacing: 16) {
                    Button("App Check Token QR") {
                        showAppCheckQR = true
                    }
                    .buttonStyle(.bordered)

                    Button("Sign Out", role: .destructive) {
                        store.signOut()
                    }
                    .buttonStyle(.borderedProminent)
                }
                .padding(.top, 8)
            }
        }
        .padding(28)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .botanicalGlass(cornerRadius: 26)
    }

    // MARK: - Live Firebase Health Diagnostics

    private var healthDiagnosticsCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("LIVE FIREBASE & SYSTEM HEALTH", systemImage: "waveform.path.ecg")
                .font(.system(size: 16, weight: .bold))
                .tracking(1.6)
                .foregroundStyle(BotanicalTheme.approvalMint)

            diagRow("Firebase Project", value: CloudConfig.projectID, ok: true)
            diagRow("Firestore Connection", value: store.healthStatus.ok ? "Connected (\(store.healthStatus.latencyMs) ms)" : store.healthStatus.message, ok: store.healthStatus.ok)
            diagRow("Storage Bucket", value: CloudConfig.storageBucket, ok: true)
            diagRow("Google Maps Key", value: store.mapsKeyStatus.set ? "Configured (…\(store.mapsKeyStatus.last4 ?? ""))" : "Esri Aerial Fallback", ok: store.mapsKeyStatus.set)
            diagRow("Native Catalogs", value: "\(store.catalog.plants.count) plants · \(store.catalog.materials.count) mats · \(store.catalog.items.count) items", ok: !store.catalog.plants.isEmpty)
            if let synced = store.lastSyncedAt {
                diagRow("Last Cloud Sync", value: synced.formatted(date: .omitted, time: .standard), ok: true)
            }
        }
        .padding(28)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .botanicalGlass(cornerRadius: 26)
    }

    // MARK: - AI Routing Status Card

    private var aiRoutingCard: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Label("AI ROUTING STATUS (GEMINI VS LOCAL ENDPOINT)", systemImage: "cpu.fill")
                        .font(.system(size: 16, weight: .bold))
                        .tracking(1.6)
                        .foregroundStyle(BotanicalTheme.lime)
                    Text(store.aiLocalStatus.configured
                        ? "Local endpoint configured: \(store.aiLocalStatus.baseUrl ?? "") (key …\(store.aiLocalStatus.last4 ?? "none"))"
                        : "Running on Vertex AI Gemini (no local OpenAI-compatible endpoint configured)")
                        .font(.system(size: 20))
                        .foregroundStyle(BotanicalTheme.textSecondary)
                }
                Spacer()
                Button {
                    Task {
                        isTestingAI = true
                        await store.runAIRoutingBenchmark()
                        isTestingAI = false
                    }
                } label: {
                    Label(isTestingAI ? "Testing…" : "Test AI Routing", systemImage: "bolt.fill")
                        .font(.system(size: 20, weight: .semibold))
                }
                .buttonStyle(.borderedProminent)
                .tint(BotanicalTheme.emerald)
                .disabled(isTestingAI)
            }

            HStack(spacing: 18) {
                ForEach(AIFeature.allCases) { feature in
                    let route = store.aiRoutingPrefs.route(for: feature)
                    VStack(alignment: .leading, spacing: 8) {
                        Text(feature.label)
                            .font(.system(size: 19, weight: .bold))
                            .foregroundStyle(BotanicalTheme.textPrimary)
                            .lineLimit(2)
                        Text(route.route.label)
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(route.route == .local ? BotanicalTheme.leafGold : BotanicalTheme.approvalMint)
                        Text(route.route == .local ? route.localModel : route.geminiModel)
                            .font(.system(size: 16, design: .monospaced))
                            .foregroundStyle(BotanicalTheme.textSecondary)
                    }
                    .padding(18)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .background(BotanicalTheme.surfaceRaised.opacity(0.8), in: RoundedRectangle(cornerRadius: 18))
                }
            }

            HStack(spacing: 24) {
                Text("Fallback to Gemini: \(store.aiRoutingPrefs.fallbackToGemini ? "Enabled" : "Off")")
                Text("Local Timeout: \(store.aiRoutingPrefs.localTimeoutMs / 1000)s")
                Text("Reasoning Effort: \(store.aiRoutingPrefs.localReasoningEffort.label)")
            }
            .font(.system(size: 18))
            .foregroundStyle(BotanicalTheme.textMuted)

            if let test = store.aiRoutingTestResult {
                HStack(spacing: 32) {
                    if let g = test.gemini {
                        Label("Gemini (\(g.model)): \(g.ok ? "\(Int(g.latencyMs)) ms" : (g.error ?? "Failed"))", systemImage: g.ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                            .foregroundStyle(g.ok ? BotanicalTheme.approvalMint : BotanicalTheme.warningAmber)
                    }
                    if let l = test.local {
                        Label("Local (\(l.model)): \(l.ok ? "\(Int(l.latencyMs)) ms" : (l.error ?? "Failed"))", systemImage: l.ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                            .foregroundStyle(l.ok ? BotanicalTheme.lime : BotanicalTheme.warningAmber)
                    }
                }
                .font(.system(size: 20, weight: .semibold))
            }
        }
        .padding(28)
        .botanicalGlass(cornerRadius: 26)
    }

    // MARK: - Presentation Defaults

    private var presentationDefaultsCard: some View {
        VStack(alignment: .leading, spacing: 18) {
            Label("CLIENT PRESENTATION & SHOWROOM DEFAULTS", systemImage: "sparkles.tv.fill")
                .font(.system(size: 16, weight: .bold))
                .tracking(1.6)
                .foregroundStyle(BotanicalTheme.sageAccent)

            HStack(spacing: 24) {
                Toggle("Launch in Client Presentation Mode", isOn: Binding(
                    get: { store.presentationPrefs.defaultPresentationMode },
                    set: { val in
                        store.updatePresentationPrefs { $0.defaultPresentationMode = val }
                        store.isClientPresentationMode = val
                    }
                ))
                Toggle("Hide Prices During Client Mode", isOn: Binding(
                    get: { store.presentationPrefs.hidePricesInPresentation },
                    set: { val in store.updatePresentationPrefs { $0.hidePricesInPresentation = val } }
                ))
                Toggle("Show Captions in Ambient 4K", isOn: Binding(
                    get: { store.presentationPrefs.ambientShowCaptions },
                    set: { val in store.updatePresentationPrefs { $0.ambientShowCaptions = val } }
                ))
            }
            .font(.system(size: 20, weight: .medium))

            HStack(spacing: 16) {
                Text("Display Units:")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(BotanicalTheme.textSecondary)
                ForEach(UnitsSystem.allCases, id: \.self) { unit in
                    Button(unit.label) {
                        store.updatePresentationPrefs { $0.units = unit }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(store.presentationPrefs.units == unit ? BotanicalTheme.emerald : BotanicalTheme.surfaceRaised)
                }
            }
        }
        .padding(28)
        .botanicalGlass(cornerRadius: 26)
    }

    // MARK: - Feature Toggles (feature-parity.json)

    private var featureTogglesCard: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Label("STUDIO FEATURE TOGGLES (FEATURE-PARITY.JSON)", systemImage: "slider.horizontal.3")
                    .font(.system(size: 16, weight: .bold))
                    .tracking(1.6)
                    .foregroundStyle(BotanicalTheme.sageAccent)
                Spacer()
                Button("Reset to Defaults") {
                    store.resetFeatureDefaults()
                }
                .buttonStyle(.bordered)
            }

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 24), GridItem(.flexible(), spacing: 24)], spacing: 18) {
                ForEach(StudioFeature.allCases) { feature in
                    Toggle(isOn: Binding(
                        get: { store.featureFlags.isOn(feature) },
                        set: { store.setFeature(feature, enabled: $0) }
                    )) {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 10) {
                                Text(feature.label)
                                    .font(.system(size: 21, weight: .bold))
                                    .foregroundStyle(BotanicalTheme.textPrimary)
                                if !feature.isSupportedOnTV {
                                    Text("DESKTOP ONLY")
                                        .font(.system(size: 13, weight: .bold))
                                        .foregroundStyle(BotanicalTheme.textMuted)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 3)
                                        .background(BotanicalTheme.surfaceRaised, in: Capsule())
                                }
                            }
                            Text(feature.tvDescription)
                                .font(.system(size: 16))
                                .foregroundStyle(BotanicalTheme.textSecondary)
                                .lineLimit(2)
                        }
                    }
                    .padding(18)
                    .background(BotanicalTheme.surfaceRaised.opacity(0.6), in: RoundedRectangle(cornerRadius: 18))
                }
            }
        }
        .padding(28)
        .botanicalGlass(cornerRadius: 26)
    }

    private func diagRow(_ title: String, value: String, ok: Bool) -> some View {
        HStack {
            Circle()
                .fill(ok ? BotanicalTheme.approvalMint : BotanicalTheme.warningAmber)
                .frame(width: 11, height: 11)
            Text(title)
                .font(.system(size: 20))
                .foregroundStyle(BotanicalTheme.textSecondary)
            Spacer()
            Text(value)
                .font(.system(size: 19, weight: .semibold, design: .monospaced))
                .foregroundStyle(BotanicalTheme.textPrimary)
                .lineLimit(1)
        }
    }
}
