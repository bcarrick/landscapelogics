import Foundation
import SwiftUI
import ShowroomCore

@MainActor
final class AppStore: ObservableObject {
    @Published private(set) var session: FirebaseSession?
    @Published private(set) var showroom = ShowroomSnapshot()
    @Published private(set) var challenge: DeviceChallenge?
    @Published private(set) var isSigningIn = false
    @Published private(set) var isRefreshing = false
    @Published private(set) var lastRefresh: Date?
    @Published private(set) var errorMessage: String?
    @Published private(set) var statusMessage = ""
    @Published private(set) var generatedConcept = ""
    @Published private(set) var isGenerating = false
    @Published var presentationMode: Bool {
        didSet { UserDefaults.standard.set(presentationMode, forKey: "landscapelogics.tv.presentationMode") }
    }

    private let vault = SessionVault()
    private let repository = ShowroomRepository()
    private var signInTask: Task<Void, Never>?
    private let imageCache = NSCache<NSString, NSData>()

    init() {
        session = vault.load()
        presentationMode = UserDefaults.standard.bool(forKey: "landscapelogics.tv.presentationMode")
        imageCache.countLimit = 40
        imageCache.totalCostLimit = 120 * 1024 * 1024
    }

    var accountLabel: String { session?.email ?? "Not signed in" }
    var connectionLabel: String {
        guard session != nil else { return "Signed out" }
        guard let lastRefresh else { return "Connecting…" }
        return "Synced \(lastRefresh.formatted(date: .omitted, time: .shortened))"
    }
    var appCheckConfigured: Bool { !TVCloudConfig.firebaseAppID.isEmpty && !TVCloudConfig.appCheckDebugToken.isEmpty }

    func signIn() {
        guard signInTask == nil else { return }
        isSigningIn = true
        challenge = nil
        errorMessage = nil
        statusMessage = "Preparing secure Google sign-in…"
        signInTask = Task {
            defer { isSigningIn = false; signInTask = nil }
            do {
                let code = try await GoogleDeviceAuthorization.begin()
                try Task.checkCancellation()
                challenge = code
                statusMessage = "On a phone or computer, visit the address and enter the code shown here."
                let googleAccessToken = try await GoogleDeviceAuthorization.waitForApproval(code)
                try Task.checkCancellation()
                statusMessage = "Connecting to Landscape Logics…"
                let firebaseSession = try await FirebaseAuthREST.signIn(googleAccessToken: googleAccessToken)
                try Task.checkCancellation()
                try vault.save(firebaseSession)
                session = firebaseSession
                challenge = nil
                statusMessage = ""
                await refreshNow()
            } catch is CancellationError {
                challenge = nil
                statusMessage = "Sign-in cancelled."
            } catch {
                errorMessage = error.localizedDescription
                statusMessage = ""
                challenge = nil
            }
        }
    }

    func cancelSignIn() {
        signInTask?.cancel()
        signInTask = nil
        challenge = nil
        isSigningIn = false
    }

    func signOut() {
        cancelSignIn()
        vault.clear()
        session = nil
        showroom = ShowroomSnapshot()
        lastRefresh = nil
        generatedConcept = ""
        errorMessage = nil
        imageCache.removeAllObjects()
        statusMessage = "Signed out."
    }

    func dismissError() { errorMessage = nil }

    func refreshNow() async {
        guard var current = session, !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        do {
            if current.expiresSoon() {
                current = try await repository.freshSession(current)
                try vault.save(current)
                guard session?.uid == current.uid else { return }
                session = current
            }
            let next = try await repository.refresh(uid: current.uid, token: current.idToken)
            guard session?.uid == current.uid else { return }
            showroom = next
            lastRefresh = .now
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func imageData(for media: ShowroomMedia) async -> Data? {
        let key = "\(media.projectID)/\(media.id)" as NSString
        if let cached = imageCache.object(forKey: key) { return cached as Data }
        guard let session else { return nil }
        do {
            let data = try await repository.mediaData(media, uid: session.uid, token: session.idToken)
            imageCache.setObject(data as NSData, forKey: key, cost: data.count)
            return data
        } catch { return nil }
    }

    func generateConcept(for project: ProjectCard) {
        guard !isGenerating else { return }
        guard let session else { errorMessage = "Sign in before asking Landscape Logics AI."; return }
        guard appCheckConfigured else {
            errorMessage = "AI requests are locked until this TV app has its own Firebase App Check registration and limited-use token configuration. No request was sent."
            return
        }
        isGenerating = true
        generatedConcept = ""
        errorMessage = nil
        Task {
            defer { isGenerating = false }
            do {
                let checkToken = try await AppCheckREST.limitedUseDebugToken()
                let summaries = showroom.summaries[project.id, default: []].map(\.text).filter { !$0.isEmpty }.prefix(4)
                let brief = "Create a client-ready landscape design concept for project \(project.name).\nAddress: \(project.address.isEmpty ? "not supplied" : project.address)\nExisting design elements: \(project.objectCount).\nField visit briefs: \(summaries.joined(separator: "\n"))\n\nGive a concise planting, hardscape, lighting, and phased investment concept. Do not invent measured quantities or prices. This is a written concept only; do not claim to create a 3D render or modify the saved project."
                let selectedModel = showroom.settings.routes.first(where: { $0.feature == "designGenerate" })?.model
                let model = ["gemini-3.1-flash-lite", "gemini-3.5-flash-lite", "gemini-3.8-flash"].contains(selectedModel ?? "") ? selectedModel! : "gemini-3.1-flash-lite"
                let schema = JSONValue.object([
                    "type": .string("OBJECT"),
                    "properties": .object(["concept": .object(["type": .string("STRING")])]),
                    "required": .array([.string("concept")])
                ])
                let request = DesignGenerateRequest(model: model,
                    systemInstruction: "You are the Landscape Logics design assistant. Return practical, specific landscape concept writing grounded only in the provided project facts. Do not reveal internal project notes, lead status, or pricing not provided.",
                    responseSchema: schema, prompt: brief)
                generatedConcept = try await DesignGenerateREST.generate(request, idToken: session.idToken, appCheckToken: checkToken)
            } catch { errorMessage = error.localizedDescription }
        }
    }
}
