import SwiftUI

struct SignInView: View {
    @EnvironmentObject private var store: TVStore

    var body: some View {
        HStack(spacing: 90) {
            VStack(alignment: .leading, spacing: 28) {
                Image("Wordmark").resizable().scaledToFit().frame(width: 720)
                Text("Studio & Client Showroom")
                    .font(.system(size: 54, weight: .semibold, design: .rounded))
                Text("Your live projects, AI landscape designs, Field visits, proposals, and shared catalogs—beautifully presented on the biggest screen in the room.")
                    .font(.title3).foregroundStyle(.secondary).frame(maxWidth: 850)
                HStack(spacing: 26) {
                    Label("Same Firebase account", systemImage: "cloud.fill")
                    Label("No TV typing", systemImage: "iphone")
                    Label("Keychain protected", systemImage: "key.fill")
                }.foregroundStyle(Color.llLime)
                if store.deviceCode == nil {
                    Button {
                        store.signIn()
                    } label: {
                        HStack(spacing: 16) {
                            if store.isSigningIn { ProgressView().tint(.white) }
                            Image(systemName: "qrcode.viewfinder")
                            Text(store.isSigningIn ? "Preparing secure sign-in…" : "Sign In with Google")
                        }
                        .font(.title3.weight(.semibold)).padding(.horizontal, 36).padding(.vertical, 18)
                    }
                    .buttonStyle(.borderedProminent).tint(.llEmerald)
                    .disabled(store.isSigningIn)
                }
            }

            if let code = store.deviceCode {
                GlassPanel {
                    VStack(spacing: 24) {
                        Text("Scan to sign in").font(.largeTitle.weight(.bold))
                        QRCodeView(text: code.verificationURL.absoluteString, size: 360)
                        Text("Then enter this code").font(.title3).foregroundStyle(.secondary)
                        Text(code.userCode).font(.system(size: 58, weight: .bold, design: .monospaced))
                            .tracking(7).foregroundStyle(Color.llLeaf)
                            .padding(.horizontal, 34).padding(.vertical, 20)
                            .background(.black.opacity(0.28), in: RoundedRectangle(cornerRadius: 16))
                        Text(code.verificationURL.host ?? code.verificationURL.absoluteString)
                            .font(.callout).foregroundStyle(.secondary)
                        Text("Code expires in \(Int(max(0, code.expiresAt.timeIntervalSinceNow) / 60)) minutes")
                            .font(.caption).foregroundStyle(.secondary)
                        Button("Cancel") { store.cancelSignIn() }
                    }.frame(width: 620)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(100)
    }
}
