import LLTVCore
import SwiftUI

/// Zero-friction Apple TV Sign-In screen:
/// 1. Google OAuth 2.0 Device Authorization Grant (short code + scannable QR code)
/// 2. Companion Phone QR Sign-In (local Wi-Fi handoff page)
/// 3. Multi-account Keychain switcher when prior accounts exist
struct SignInView: View {
    @Environment(TVAppStore.self) private var store
    @State private var authMode: AuthMode = .googleDevice

    enum AuthMode: String, CaseIterable {
        case googleDevice = "Google Device Sign-In"
        case companionQR = "Phone QR Handoff"
    }

    var body: some View {
        ZStack {
            BotanicalTheme.ambientBackdrop
                .ignoresSafeArea()

            // Atmospheric emerald radial bloom
            RadialGradient(
                colors: [BotanicalTheme.emerald.opacity(0.24), BotanicalTheme.teal.opacity(0.08), .clear],
                center: .topTrailing,
                startRadius: 40,
                endRadius: 900
            )
            .ignoresSafeArea()

            if store.authStatus == .denied {
                accessDeniedContent
            } else {
                signInContent
            }
        }
        .task {
            if store.authStatus == .signedOut {
                if CloudConfig.isDeviceOAuthConfigured {
                    await store.startDeviceSignIn()
                } else {
                    authMode = .companionQR
                    store.startCompanionQRSignIn()
                }
            }
        }
        .onDisappear {
            store.stopAuthFlows()
        }
    }

    private var signInContent: some View {
        HStack(spacing: 72) {
            // Left column: Brand identity & flow selection
            VStack(alignment: .leading, spacing: 28) {
                HStack(spacing: 22) {
                    BrandMarkView(size: 86)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Landscape Logics")
                            .font(.system(size: 46, weight: .bold))
                            .foregroundStyle(BotanicalTheme.textPrimary)
                        Text("STUDIO & 4K CLIENT SHOWROOM  ·  LL TV (GEMINI)")
                            .font(.system(size: 18, weight: .semibold))
                            .tracking(1.6)
                            .foregroundStyle(BotanicalTheme.sageAccent)
                    }
                }

                Text("Sign in with your phone — no TV keyboard required.")
                    .font(.system(size: 28, weight: .medium))
                    .foregroundStyle(BotanicalTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                VStack(alignment: .leading, spacing: 14) {
                    modeButton(.googleDevice, icon: "qrcode.viewfinder", detail: "Scan QR or visit google.com/device")
                    modeButton(.companionQR, icon: "iphone.radiowaves.left.and.right", detail: "Pair directly over local Wi-Fi")
                }

                if !store.savedSessions.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("SAVED ACCOUNTS")
                            .font(.system(size: 16, weight: .bold))
                            .tracking(1.4)
                            .foregroundStyle(BotanicalTheme.textMuted)
                        ForEach(store.savedSessions) { saved in
                            Button {
                                Task { await store.switchAccount(uid: saved.uid) }
                            } label: {
                                HStack(spacing: 14) {
                                    Image(systemName: "person.crop.circle.fill")
                                        .font(.system(size: 26))
                                        .foregroundStyle(BotanicalTheme.emerald)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(saved.displayName ?? saved.email)
                                            .font(.system(size: 21, weight: .semibold))
                                        Text(saved.email)
                                            .font(.system(size: 17))
                                            .foregroundStyle(BotanicalTheme.textSecondary)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right")
                                        .foregroundStyle(BotanicalTheme.sageAccent)
                                }
                                .padding(.horizontal, 20)
                                .padding(.vertical, 14)
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                    .padding(.top, 8)
                }

                if let error = store.authError {
                    HStack(spacing: 12) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(BotanicalTheme.warningAmber)
                        Text(error)
                            .font(.system(size: 19))
                            .foregroundStyle(BotanicalTheme.warningAmber)
                    }
                    .padding(18)
                    .botanicalGlass(cornerRadius: 16, tint: Color(hex: "#2E2414"))
                }

                Spacer()

                HStack(spacing: 10) {
                    Image(systemName: "lock.shield.fill")
                        .foregroundStyle(BotanicalTheme.emerald)
                    Text("Firebase project: \(CloudConfig.projectID)  ·  Keychain encrypted")
                        .font(.system(size: 17))
                        .foregroundStyle(BotanicalTheme.textMuted)
                }
            }
            .frame(maxWidth: 680, alignment: .leading)

            // Right column: Interactive QR & Device Code panel
            VStack(spacing: 28) {
                if authMode == .googleDevice {
                    googleDevicePanel
                } else {
                    companionQRPanel
                }
            }
            .padding(44)
            .frame(maxWidth: 740, maxHeight: .infinity)
            .botanicalGlass(cornerRadius: 34)
        }
        .padding(.horizontal, BotanicalTheme.tvHorizontalPadding)
        .padding(.vertical, BotanicalTheme.tvVerticalPadding)
    }

    private func modeButton(_ mode: AuthMode, icon: String, detail: String) -> some View {
        let active = authMode == mode
        return Button {
            authMode = mode
            store.stopAuthFlows()
            if mode == .googleDevice {
                Task { await store.startDeviceSignIn() }
            } else {
                store.startCompanionQRSignIn()
            }
        } label: {
            HStack(spacing: 18) {
                Image(systemName: icon)
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(active ? BotanicalTheme.lime : BotanicalTheme.sageAccent)
                    .frame(width: 40)
                VStack(alignment: .leading, spacing: 4) {
                    Text(mode.rawValue)
                        .font(.system(size: 23, weight: .bold))
                        .foregroundStyle(BotanicalTheme.textPrimary)
                    Text(detail)
                        .font(.system(size: 17))
                        .foregroundStyle(BotanicalTheme.textSecondary)
                }
                Spacer()
                if active {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 24))
                        .foregroundStyle(BotanicalTheme.emerald)
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 18)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(active ? BotanicalTheme.accentFill.opacity(0.45) : BotanicalTheme.surfaceRaised.opacity(0.65))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(active ? BotanicalTheme.emerald : BotanicalTheme.border, lineWidth: active ? 2 : 1)
            )
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
    }

    private var googleDevicePanel: some View {
        VStack(spacing: 28) {
            Text("Scan with iPhone or iPad Camera")
                .font(.system(size: 32, weight: .bold))
                .foregroundStyle(BotanicalTheme.textPrimary)

            if let dc = store.deviceCode {
                QRCodeCardView(
                    urlString: dc.qrURLString,
                    size: 280,
                    caption: "Opens \(dc.verificationURL) with your code prefilled"
                )

                VStack(spacing: 8) {
                    Text("OR ENTER CODE AT \(dc.verificationURL.replacingOccurrences(of: "https://", with: "").uppercased())")
                        .font(.system(size: 16, weight: .bold))
                        .tracking(1.4)
                        .foregroundStyle(BotanicalTheme.textMuted)
                    Text(dc.userCode)
                        .font(.system(size: 56, weight: .heavy, design: .monospaced))
                        .tracking(6)
                        .foregroundStyle(BotanicalTheme.lime)
                        .padding(.horizontal, 36)
                        .padding(.vertical, 16)
                        .background(BotanicalTheme.botanicalInk, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                }

                HStack(spacing: 16) {
                    if store.isPollingDeviceAuth {
                        ProgressView()
                        Text("Waiting for approval on your phone…")
                            .font(.system(size: 20, weight: .medium))
                            .foregroundStyle(BotanicalTheme.sageAccent)
                    } else {
                        Text(store.devicePollMessage)
                            .font(.system(size: 20))
                            .foregroundStyle(BotanicalTheme.textSecondary)
                    }
                }

                Button("Refresh Verification Code") {
                    Task { await store.startDeviceSignIn() }
                }
                .buttonStyle(.borderedProminent)
            } else {
                VStack(spacing: 22) {
                    Image(systemName: "qrcode")
                        .font(.system(size: 72))
                        .foregroundStyle(BotanicalTheme.sageAccent)
                    Text("Configure a Google OAuth 2.0 TV / Limited Input client (`LLTVOAuthClientID` & `LLTVOAuthClientSecret`) or switch to Phone QR Handoff.")
                        .font(.system(size: 22))
                        .foregroundStyle(BotanicalTheme.textSecondary)
                        .multilineTextAlignment(.center)
                    HStack(spacing: 20) {
                        Button("Retry Google Device Flow") {
                            Task { await store.startDeviceSignIn() }
                        }
                        .buttonStyle(.borderedProminent)
                        Button("Use Phone QR Handoff") {
                            authMode = .companionQR
                            store.startCompanionQRSignIn()
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }
        }
    }

    private var companionQRPanel: some View {
        VStack(spacing: 26) {
            Text("Scan to Pair on Local Wi-Fi")
                .font(.system(size: 32, weight: .bold))
                .foregroundStyle(BotanicalTheme.textPrimary)

            if let url = store.companionPairingURL, let code = store.companionPairingCode {
                QRCodeCardView(
                    urlString: url,
                    size: 280,
                    caption: url
                )
                VStack(spacing: 6) {
                    Text("PAIRING CODE")
                        .font(.system(size: 16, weight: .bold))
                        .tracking(1.6)
                        .foregroundStyle(BotanicalTheme.textMuted)
                    Text(code)
                        .font(.system(size: 48, weight: .heavy, design: .monospaced))
                        .tracking(8)
                        .foregroundStyle(BotanicalTheme.leafGold)
                }
                HStack(spacing: 12) {
                    ProgressView()
                    Text("Listening for your iPhone on this Wi-Fi network…")
                        .font(.system(size: 20))
                        .foregroundStyle(BotanicalTheme.sageAccent)
                }
                Button("Generate New Pairing Code") {
                    store.startCompanionQRSignIn()
                }
                .buttonStyle(.bordered)
            } else {
                ProgressView("Starting Companion Server…")
            }
        }
    }

    private var accessDeniedContent: some View {
        VStack(spacing: 28) {
            BrandMarkView(size: 96)
            Text("Access Not Enabled")
                .font(.system(size: 44, weight: .bold))
                .foregroundStyle(BotanicalTheme.textPrimary)
            if let email = store.session?.email {
                Text("Signed in as \(email)")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(BotanicalTheme.sageAccent)
            }
            Text(store.authError ?? "This account is not on the Landscape Logics access list.")
                .font(.system(size: 22))
                .foregroundStyle(BotanicalTheme.textSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 820)

            HStack(spacing: 24) {
                Button("Recheck Access") {
                    Task { await store.recheckAccess() }
                }
                .buttonStyle(.borderedProminent)
                Button("Sign Out") {
                    store.signOut()
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(60)
        .botanicalGlass(cornerRadius: 34)
    }
}
