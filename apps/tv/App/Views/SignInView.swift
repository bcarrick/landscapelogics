// Sign in by phone: a QR code and a short code from Google's device flow. Nothing is typed on the TV.

import CoreImage.CIFilterBuiltins
import GroundworkCore
import ShowroomKit
import SwiftUI

struct QRCode: View {
    let text: String
    var body: some View {
        if let image = Self.draw(text) {
            Image(decorative: image, scale: 1).resizable().interpolation(.none).aspectRatio(1, contentMode: .fit)
                .padding(26).background(RoundedRectangle(cornerRadius: 28, style: .continuous).fill(.white))
                .accessibilityElement().accessibilityLabel("QR code")
        }
    }
    static func draw(_ text: String) -> CGImage? {
        let f = CIFilter.qrCodeGenerator()
        f.message = Data(text.utf8)
        f.correctionLevel = "M"
        guard let out = f.outputImage else { return nil }
        return CIContext().createCGImage(out, from: out.extent)
    }
}

struct SignInView: View {
    /// Adding another account from Settings, with a way back.
    var isExtra = false
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var code: DeviceCode?
    @State private var problem: String?
    @State private var note: String?
    @State private var canRetry = true
    @State private var attempt = 0

    var body: some View {
        HStack(alignment: .center, spacing: 90) {
            VStack(alignment: .leading, spacing: 30) {
                Wordmark(size: 74)
                Text(isExtra ? "Add another account" : "Your studio,\non the big screen.").font(.hero).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                VStack(alignment: .leading, spacing: 22) {
                    step(1, "Scan the code with your phone’s camera.")
                    step(2, "Choose the Google account you use for Landscape Logics.")
                    step(3, "This screen opens by itself. There’s nothing to type here.")
                }
                if let note { Label(note, systemImage: "info.circle").font(.small).foregroundStyle(Brand.leaf) }
                if let why = app.accounts.needsSignIn { Label(why, systemImage: "exclamationmark.circle").font(.small).foregroundStyle(Brand.leaf) }
                HStack(spacing: 24) {
                    if problem != nil, canRetry { Button("Try Again") { attempt += 1 }.buttonStyle(PillStyle(prominent: true)) }
                    else if code != nil { Button("Get a New Code") { attempt += 1 }.buttonStyle(PillStyle()) }
                    if isExtra { Button("Cancel") { dismiss() }.buttonStyle(PillStyle()) }
                }
                .padding(.top, 8)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            card.frame(width: 640)
        }
        .padding(.horizontal, Brand.edge + 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: attempt) { await run() }
    }

    private func step(_ n: Int, _ text: String) -> some View {
        HStack(spacing: 22) {
            Text("\(n)").font(.system(size: 27, weight: .bold)).foregroundStyle(Brand.ink).frame(width: 50, height: 50).background(Circle().fill(Brand.lime))
            Text(text).font(.read).foregroundStyle(.white.opacity(0.88)).fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private var card: some View {
        VStack(spacing: 28) {
            if let code {
                QRCode(text: code.scanURL.absoluteString).frame(width: 400, height: 400)
                VStack(spacing: 10) {
                    Text("or go to \(code.verificationURL.host() ?? "")\(code.verificationURL.path()) and enter").font(.small).foregroundStyle(.white.opacity(0.75)).lineLimit(1).minimumScaleFactor(0.8)
                    Text(code.userCode).font(.system(size: 62, weight: .bold, design: .monospaced)).kerning(3).foregroundStyle(Brand.lime).lineLimit(1).minimumScaleFactor(0.7)
                        .accessibilityLabel("Code \(code.userCode.map(String.init).joined(separator: " "))")
                }
                HStack(spacing: 16) { ProgressView(); Text("Waiting for your phone").font(.small) }.foregroundStyle(.white.opacity(0.8))
            } else if let problem {
                Image(systemName: "exclamationmark.triangle").font(.system(size: 70, weight: .light)).foregroundStyle(Brand.leaf)
                Text("Can’t start sign-in").font(.shelf)
                Text(problem).font(.read).foregroundStyle(.white.opacity(0.8)).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            } else {
                ProgressView().controlSize(.large)
                Text("Getting a code from Google").font(.read)
            }
        }
        .padding(48).frame(maxWidth: .infinity, minHeight: 640).glass(44)
        .animation(Brand.spring, value: code)
    }

    private func run() async {
        code = nil; problem = nil; canRetry = true
        guard let client = DeviceClient.bundled() else { problem = DeviceSignInError.notConfigured.localizedDescription; canRetry = false; return }
        do {
            let c = try await DeviceSignIn.start(client: client, http: app.accounts.http)
            code = c
            let session = try await DeviceSignIn.finish(c, client: client, http: app.accounts.http)
            try await app.accounts.add(session)
            note = nil
            if isExtra { app.store.clear(); dismiss() }
        } catch is CancellationError {
        } catch DeviceSignInError.expired {
            note = DeviceSignInError.expired.localizedDescription
            attempt += 1
        } catch { code = nil; problem = error.localizedDescription }
    }
}
