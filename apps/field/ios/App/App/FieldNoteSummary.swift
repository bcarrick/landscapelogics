import FirebaseAppCheck
import FirebaseAuth
import FirebaseCore
import FirebaseFunctions
import FirebaseStorage
import SwiftUI
import UIKit

enum FieldNoteSummary {
    struct Input: Identifiable {
        let id = UUID()
        let text: String

        init(notes: [String]) {
            text = notes.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .joined(separator: "\n\n")
        }

        /// Every walk and talk stretch of the visit first, in the order it was said and each with its photo number
        /// (as in the visit's context.md), then the other notes in this scope.
        init(visit: Visit, scoped: [FieldNote]) {
            let walk = visit.notes
                .filter { $0.walkId != nil && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                .sorted { $0.created < $1.created }
            var parts: [String] = []
            if !walk.isEmpty {
                let lines = walk.map { note -> String in
                    let index = note.photoId.flatMap { id in visit.photos.firstIndex { $0.id == id } }
                    let text = note.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    return "- " + (index.map { "Photo \($0 + 1): " } ?? "") + text
                }
                parts.append((["Walk and talk (said while walking the yard, in order):"] + lines).joined(separator: "\n"))
            }
            parts.append(contentsOf: scoped.filter { $0.walkId == nil }.map(\.text))
            self.init(notes: parts)
        }
    }

    // Gemini runs behind Landscape Logics' summarizeNotes Cloud Function (apps/web/functions in the monorepo), which picks
    // the model and instructions, checks the Google sign-in and the access list, and applies per-person limits.
    // Nothing that grants Google API access on its own is built into the app.
    static let maxInputSize = 24_000
    static let signInMessage = "Sign in with Google under Settings > Landscape Logics cloud sync to use AI summaries. Your notes stay saved."
    static var isAvailable: Bool { FirebaseApp.app() != nil }
    static var isSignedIn: Bool { isAvailable && Auth.auth().currentUser != nil }

    static func configureFirebase() {
        guard let path = Bundle.main.path(forResource: "GoogleService-Info", ofType: "plist",
                                          inDirectory: "Firebase"),
              let options = FirebaseOptions(contentsOfFile: path),
              options.bundleID == Bundle.main.bundleIdentifier else { return }
        #if DEBUG
        // The local emulators don't check App Check, so a test run skips it rather than waiting on the real
        // token exchange.
        AppCheck.setAppCheckProviderFactory(FieldTestMode.isActive ? NoAppCheckProviderFactory() : AppCheckDebugProviderFactory())
        #else
        AppCheck.setAppCheckProviderFactory(AppAttestProviderFactory())
        #endif
        FirebaseApp.configure(options: options)
        #if DEBUG
        if let host = FieldTestMode.host {
            Auth.auth().useEmulator(withHost: host, port: 9099)
            Storage.storage().useEmulator(withHost: host, port: 9199)
            Functions.functions(region: "us-central1").useEmulator(withHost: host, port: 5001)
        }
        #endif
    }

    static func generate(_ text: String) async throws -> String? {
        let result = try await FieldFunctions.call("summarizeNotes", ["text": text], timeout: 120)
        let summary = (result["summary"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return summary.isEmpty ? nil : summary
    }
}

/// Landscape Logics' Cloud Functions, the only way Field reaches Gemini and the Google Maps key. Each call carries the
/// Firebase sign-in and a one-time App Check token.
enum FieldFunctions {
    static func call(_ name: String, _ data: [String: Any], timeout: TimeInterval) async throws -> [String: Any] {
        guard FieldNoteSummary.isAvailable else { throw FieldFunctionsError.notConfigured }
        let callable = Functions.functions(region: "us-central1")
            .httpsCallable(name, options: HTTPSCallableOptions(requireLimitedUseAppCheckTokens: true))
        callable.timeoutInterval = timeout
        let result = try await callable.call(data)
        return result.data as? [String: Any] ?? [:]
    }

    /// The Google Maps key for one capture. Keep it in memory for that capture only; never save it.
    static func mapsKey() async throws -> String {
        let result = try await call("mapsKey", [:], timeout: 20)
        guard let key = result["key"] as? String, !key.isEmpty else { throw FieldFunctionsError.noKey }
        return key
    }

    static let apiKeyMissingMessage =
        "Set up your Google Maps key first: open Landscape Logics on the web or Windows, Settings → Google Maps key."

    /// True when a function refused because the signed-in person has no Google Maps key (details.code api-key-missing).
    static func isApiKeyMissing(_ error: NSError) -> Bool {
        (error.userInfo[FunctionsErrorDetailsKey] as? [String: Any])?["code"] as? String == "api-key-missing"
    }

    /// What went wrong, in words a crew member can act on.
    static func message(for error: Error, feature: String, fallback: String) -> String {
        if error is FieldFunctionsError { return "\(feature.prefix(1).uppercased() + feature.dropFirst()) aren’t available in this build." }
        let error = error as NSError
        guard error.domain == FunctionsErrorDomain, let code = FunctionsErrorCode(rawValue: error.code) else { return fallback }
        switch code {
        case .unauthenticated:
            return Auth.auth().currentUser == nil
                ? "Your Google session ended. Sign in again to use \(feature)."
                : "This copy of Landscape Logics Field couldn’t be verified. Install it from TestFlight or update it."
        case .failedPrecondition:
            // No Google Maps key of the person's own yet (details.code from the functions' userKeys.ts).
            if isApiKeyMissing(error) { return apiKeyMissingMessage }
            return error.localizedDescription
        case .permissionDenied, .invalidArgument, .resourceExhausted:
            return error.localizedDescription
        case .notFound:
            return "\(feature.prefix(1).uppercased() + feature.dropFirst()) aren’t set up on the server yet."
        case .unavailable:
            // The server couldn't check the App Check token right now (fail-closed replay check).
            if (error.userInfo[FunctionsErrorDetailsKey] as? [String: Any])?["code"] as? String == "APP_CHECK_TRACKING_UNAVAILABLE" {
                return "Landscape Logics couldn’t verify this request right now. Please try again in a moment."
            }
            return fallback
        case .deadlineExceeded:
            return "Google took too long. Try again."
        default:
            return fallback
        }
    }
}

enum FieldFunctionsError: Error {
    case notConfigured
    case noKey
}

struct FieldNoteSummarySheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: FieldStore
    let input: FieldNoteSummary.Input
    let visitID: String

    @State private var summary: String?
    @State private var reviewedText = ""
    @State private var pendingSave: String?
    @State private var isSaving = false
    @State private var saveStatus = ""
    @State private var saved = false
    @State private var status = ""
    @State private var isGenerating = false
    @State private var showCrm = false
    @State private var crm: FieldCrm.Context?
    private var palette: FieldPalette { FieldPalette(theme: store.appearance) }

    private var prompt: String {
        var sources: [String] = []
        if let crm, !crm.text.isEmpty { sources.append("CRM context\n" + crm.text) }
        if !input.text.isEmpty { sources.append("Field notes\n" + input.text) }
        return sources.joined(separator: "\n\n")
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let summary {
                        if let crm {
                            Text(crm.projectName).font(.headline)
                            if let pendingSave {
                                Text(pendingSave).textSelection(.enabled)
                            } else {
                                Text("Review and edit the AI draft before saving.").foregroundStyle(palette.muted)
                                TextEditor(text: $reviewedText)
                                    .frame(minHeight: 180)
                                    .accessibilityLabel("Reviewed summary")
                            }
                            if isSaving {
                                ProgressView("Saving to Landscape Logics…")
                            } else if !saved {
                                Button(pendingSave == nil ? "Save reviewed summary" : "Retry save") {
                                    save(to: crm)
                                }
                                .buttonStyle(.borderedProminent)
                                .disabled(reviewedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                          || reviewedText.utf8.count > FieldNoteSummary.maxInputSize)
                            }
                            if !saveStatus.isEmpty { Text(saveStatus).foregroundStyle(palette.muted) }
                            Button("Copy summary") { UIPasteboard.general.string = pendingSave ?? reviewedText }
                        } else {
                            Text("AI draft. Review against the original notes.").foregroundStyle(palette.muted)
                            Text(summary).textSelection(.enabled)
                            Button("Copy summary") { UIPasteboard.general.string = summary }
                        }
                    } else if isGenerating {
                        ProgressView("Generating summary…")
                    } else {
                        if let crm {
                            Text(crm.projectName).font(.headline)
                            if crm.text.isEmpty {
                                Text("This project has no client wish list or open change requests.").foregroundStyle(palette.muted)
                            } else {
                                Text(crm.text).textSelection(.enabled)
                            }
                            Button("Remove CRM context") { self.crm = nil; status = "" }
                        } else if FieldCrm.isAvailable {
                            Button("Add CRM context") { showCrm = true }
                        }
                        if prompt.utf8.count > FieldNoteSummary.maxInputSize {
                            Text("This context is too long to summarize together. Choose a smaller note scope or remove the CRM context.")
                        } else if !prompt.isEmpty {
                            Text(crm?.text.isEmpty != false
                                 ? "Send the saved note text and transcripts in this scope to Google Gemini."
                                 : "Send this CRM text and any saved notes and transcripts in this scope to Google Gemini.")
                            if !FieldNoteSummary.isSignedIn {
                                Text(FieldNoteSummary.signInMessage).foregroundStyle(palette.muted)
                            }
                            Button(status.isEmpty ? "Send to Gemini" : "Try again") { isGenerating = true }
                                .buttonStyle(.borderedProminent)
                                .disabled(!FieldNoteSummary.isSignedIn)
                        }
                        if !status.isEmpty { Text(status).foregroundStyle(palette.muted) }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
            }
            .background(palette.bg)
            .navigationTitle("AI note summary")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }.disabled(isSaving)
                }
            }
        }
        .foregroundStyle(palette.ink)
        .preferredColorScheme(palette.colorScheme)
        .tint(palette.accentDot)
        .interactiveDismissDisabled(isSaving)
        .sheet(isPresented: $showCrm) {
            FieldCrmPicker { crm = $0; status = "" }
        }
        .task(id: isGenerating) {
            guard isGenerating else { return }
            do {
                let result = try await FieldNoteSummary.generate(prompt)
                try Task.checkCancellation()
                summary = result
                reviewedText = result ?? ""
                status = result == nil ? "Gemini returned no summary for these notes." : ""
            } catch {
                guard !Task.isCancelled else { return }
                status = FieldFunctions.message(for: error, feature: "AI summaries",
                                                fallback: "Couldn’t generate a summary. Check your connection and try again.")
            }
            isGenerating = false
        }
    }

    private func save(to crm: FieldCrm.Context) {
        let text = pendingSave ?? reviewedText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.utf8.count <= FieldNoteSummary.maxInputSize else { return }
        pendingSave = text
        isSaving = true
        saveStatus = ""
        Task {
            defer { isSaving = false }
            do {
                try await FieldCrm.saveSummary(text, id: input.id, visitID: visitID, context: crm)
                saved = true
                saveStatus = "Saved to the Landscape Logics project."
            } catch {
                saveStatus = "Couldn’t save to Landscape Logics. Check your connection and project access, then retry."
            }
        }
    }
}

#if DEBUG
/// Used only by automated test runs against the local emulators: no App Check provider at all.
private final class NoAppCheckProviderFactory: NSObject, AppCheckProviderFactory {
    func createProvider(with app: FirebaseApp) -> AppCheckProvider? { nil }
}
#endif
