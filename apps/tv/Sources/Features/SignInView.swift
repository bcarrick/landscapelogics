import SwiftUI

struct SignInView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        TVSafeArea {
            HStack(alignment: .center, spacing: 80) {
                VStack(alignment: .leading, spacing: 28) {
                    Image("BrandMark")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 140, height: 140)
                    Text("LL TV (Grok)")
                        .font(.system(size: 64, weight: .bold))
                    Text("Sign in with Google on your phone. Landscape Logics never asks you to type a password on the Apple TV keyboard.")
                        .font(.title2)
                        .foregroundStyle(BrandTheme.mist)
                        .frame(maxWidth: 820, alignment: .leading)
                    if let error = model.errorMessage {
                        Text(error).foregroundStyle(.orange).font(.title3)
                    }
                    HStack(spacing: 24) {
                        Button(model.signInBusy ? "Waiting for Google…" : "Show sign-in code") {
                            model.startSignIn()
                        }
                        .buttonStyle(FocusCardButtonStyle())
                        if model.signInBusy {
                            Button("Cancel") { model.cancelSignIn() }
                        }
                    }
                    if !model.roster.isEmpty {
                        Text("Accounts on this Apple TV")
                            .font(.headline)
                            .padding(.top, 20)
                        ForEach(model.roster) { account in
                            Button(account.email) {
                                Task { await model.switchAccount(account) }
                            }
                        }
                    }
                }
                Spacer()
                if let session = model.signIn {
                    VStack(spacing: 24) {
                        Text(session.userCode)
                            .font(.system(size: 72, weight: .heavy, design: .rounded))
                            .tracking(8)
                        QRCodeView(payload: session.verificationURLComplete.absoluteString, caption: "Scan to open \(session.verificationURL.host ?? "google.com/device")")
                        Text("Or visit \(session.verificationURL.absoluteString) and enter the code.")
                            .font(.title3)
                            .foregroundStyle(BrandTheme.mist)
                    }
                    .padding(36)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 32, style: .continuous))
                }
            }
        }
        .onAppear {
            if model.signIn == nil { model.startSignIn() }
        }
    }
}
