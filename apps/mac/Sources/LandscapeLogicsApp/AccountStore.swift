// The Landscape Logics account on this Mac: Google sign-in through the default browser (the same desktop flow and OAuth
// client as Landscape Logics for Windows), the access-list check, and a session kept in the keychain across launches. The
// same states as the web app's sign-in gate (src/cloud/auth.ts there).

import AppKit
import LandscapeLogicsCore
import Observation

@MainActor
@Observable
final class AccountStore {
    static let shared = AccountStore()

    enum Status: Equatable { case loading, signedOut, denied, signedIn }

    private(set) var status: Status = .loading
    private(set) var email: String?
    private(set) var role: AccountRole?
    private(set) var error: String?
    /// Google's sign-in page is open in the default browser.
    private(set) var waitingForBrowser = false
    private(set) var isSigningOut = false

    @ObservationIgnored private var session: FirebaseSession?
    @ObservationIgnored private var pendingRedirect: LoopbackRedirect?
    @ObservationIgnored private var restoring = false
    @ObservationIgnored private var operationGeneration: UInt64 = 0
    @ObservationIgnored private var sessionGeneration: UInt64 = 0
    @ObservationIgnored private let keychain = SessionKeychain()
    @ObservationIgnored let http: CloudHTTP = URLSessionHTTP()

    var isSignedIn: Bool { status == .signedIn }
    var uid: String? { isSignedIn ? session?.uid : nil }
    /// The identity whose keychain session is still installed, even while access is being verified.
    var identityUID: String? { session?.uid }

    /// This account's projects on this Mac (Field visit imports go here). Shown in Projects & CRM while signed in.
    var projectsFolder: URL? {
        guard let uid, FieldVisits.isSafeSegment(uid) else { return nil }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Landscape Logics for Mac/Account/\(uid)/Projects", isDirectory: true)
    }

    /// Picks up the session saved at the last launch (once per launch).
    func restore() {
        guard !restoring else { return }
        restoring = true
        Task { await restoreSaved() }
    }

    private func restoreSaved() async {
        guard let saved = keychain.load() else {
            status = .signedOut
            return
        }
        let operation = beginOperation()
        installSession(saved)
        email = saved.email
        CRMStore.shared.prepareForAccountVerification()
        AccountSync.shared.stop()
        do {
            let fresh = try await FirebaseAuthREST.refresh(saved, http: http)
            guard isCurrent(operation), session?.uid == saved.uid else { return }
            installSession(fresh)
            try? keychain.save(fresh)
            await checkAccess(fresh, operation: operation)
        } catch CloudError.server(let code, _) where (400..<500).contains(code) {
            // The sign-in was revoked or expired for good: sign in again.
            guard isCurrent(operation), session?.uid == saved.uid else { return }
            await signOut()
        } catch {
            guard isCurrent(operation), session?.uid == saved.uid else { return }
            status = .denied
            self.error = "Couldn’t check your access because you’re offline. Connect and try again."
        }
    }

    /// Signs in with Google in the default browser. Returns quietly if the person cancels.
    func signIn() async {
        guard CloudConfig.isSignInConfigured else {
            error = CloudError.notConfigured.localizedDescription
            return
        }
        error = nil
        let operation = beginOperation()
        pendingRedirect?.cancel()
        waitingForBrowser = true
        let redirect = LoopbackRedirect()
        pendingRedirect = redirect
        defer {
            if pendingRedirect === redirect {
                waitingForBrowser = false
                pendingRedirect = nil
            }
        }
        do {
            let redirectURI = try await redirect.start()
            guard isCurrent(operation) else { return }
            let pkce = PKCE.make()
            let state = DesktopOAuth.randomState()
            NSWorkspace.shared.open(DesktopOAuth.authURL(clientID: CloudConfig.desktopClientID, pkce: pkce, state: state, redirectURI: redirectURI))
            let query = try await redirect.waitForRedirect(timeout: 300)
            guard isCurrent(operation) else { return }
            if let failure = query["error"] {
                if failure == "access_denied" { return }
                throw CloudError.server(0, "Google sign-in failed (\(failure)).")
            }
            // A redirect without our state didn't come from the sign-in we started.
            guard let code = query["code"], query["state"] == state else { throw CloudError.interrupted }
            let tokens = try await DesktopOAuth.exchange(code: code, pkce: pkce, redirectURI: redirectURI,
                                                         clientID: CloudConfig.desktopClientID, clientSecret: CloudConfig.desktopClientSecret, http: http)
            guard isCurrent(operation) else { return }
            let signedIn = try await FirebaseAuthREST.signIn(googleIDToken: tokens.idToken, http: http)
            guard isCurrent(operation) else { return }
            guard prepareForIdentityChange(to: signedIn.uid) else {
                error = "Account switch was cancelled. Your current account is still signed in."
                return
            }
            do {
                try keychain.save(signedIn)
            } catch {
                restoreAccountSurfacesAfterFailedSwitch()
                throw error
            }
            guard isCurrent(operation) else { return }
            await checkAccess(signedIn, operation: operation)
        } catch is CancellationError {
            return
        } catch {
            guard isCurrent(operation) else { return }
            self.error = error.localizedDescription
        }
    }

    /// Stops a sign-in that is waiting for the browser.
    func cancelSignIn() {
        pendingRedirect?.cancel()
    }

    /// Checks the access list again (after an error, or once an admin has added you).
    func recheckAccess() async {
        guard session != nil else { return }
        let operation = beginOperation()
        error = nil
        StudioAppearanceStore.shared.deactivate()
        FieldVisitsStore.shared.accountDidChange(to: nil)
        status = .loading
        CRMStore.shared.prepareForAccountVerification()
        AccountSync.shared.stop()
        do {
            let current = try await validSession()
            guard isCurrent(operation) else { return }
            await checkAccess(current, operation: operation)
        } catch {
            guard isCurrent(operation) else { return }
            status = .denied
            self.error = "Couldn’t check your access: \(error.localizedDescription)"
        }
    }

    @discardableResult
    func signOut() async -> Bool {
        guard !isSigningOut else { return false }
        isSigningOut = true
        defer { isSigningOut = false }
        _ = beginOperation()
        pendingRedirect?.cancel()
        guard prepareForIdentityChange(to: nil) else { return false }
        invalidateSession()
        email = nil
        role = nil
        error = nil
        keychain.delete()
        status = .signedOut
        AccountSync.shared.stop()
        StudioAppearanceStore.shared.deactivate()
        CRMStore.shared.switchToLocalClients()
        return true
    }

    /// The session with an ID token good for a few more minutes, for Firestore and Storage requests.
    func validSession() async throws -> FirebaseSession {
        guard var current = session else { throw CloudError.interrupted }
        let expectedGeneration = sessionGeneration
        if current.expiresSoon() {
            current = try await FirebaseAuthREST.refresh(current, http: http)
            guard sessionGeneration == expectedGeneration, session?.uid == current.uid else {
                throw CloudError.interrupted
            }
            installSession(current)
            try? keychain.save(current)
        }
        return current
    }

    private func checkAccess(_ signedIn: FirebaseSession, operation: UInt64) async {
        guard isCurrent(operation) else { return }
        StudioAppearanceStore.shared.deactivate()
        FieldVisitsStore.shared.accountDidChange(to: nil)
        installSession(signedIn)
        email = signedIn.email
        status = .loading
        CRMStore.shared.prepareForAccountVerification()
        AccountSync.shared.stop()
        do {
            let found = try await AccountAccess.role(for: signedIn, http: http)
            guard isCurrent(operation), session?.uid == signedIn.uid else { return }
            if found == nil {
                guard closeAccountContent(for: signedIn.uid) else {
                    restoreAccountSurfacesAfterFailedSwitch()
                    status = role == nil ? .denied : .signedIn
                    error = "Your account still has an open project. Close it before continuing."
                    return
                }
            }
            role = found
            error = nil
            FieldVisitsStore.shared.accountDidChange(to: found == nil ? nil : signedIn.uid)
            status = found == nil ? .denied : .signedIn
            if let folder = projectsFolder {
                try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            }
            if found != nil {
                StudioAppearanceStore.shared.activate(uid: signedIn.uid)
                CRMStore.shared.switchToAccount(uid: signedIn.uid)
                AccountSync.shared.startBackground(for: signedIn.uid)
            }
        } catch {
            guard isCurrent(operation), session?.uid == signedIn.uid else { return }
            guard closeAccountContent(for: signedIn.uid) else {
                restoreAccountSurfacesAfterFailedSwitch()
                status = role == nil ? .denied : .signedIn
                self.error = "Your account still has an open project. Close it before continuing."
                return
            }
            role = nil
            status = .denied
            self.error = "Couldn’t check your access: \(error.localizedDescription)"
        }
    }

    private func beginOperation() -> UInt64 {
        operationGeneration &+= 1
        return operationGeneration
    }

    private func isCurrent(_ operation: UInt64) -> Bool {
        operationGeneration == operation
    }

    private func installSession(_ newSession: FirebaseSession) {
        if session?.uid != newSession.uid {
            role = nil
            FieldVisitsStore.shared.accountDidChange(to: nil)
        }
        session = newSession
        sessionGeneration &+= 1
        EditorRegistry.shared.refreshAllAccountAccess()
    }

    private func invalidateSession() {
        session = nil
        sessionGeneration &+= 1
        FieldVisitsStore.shared.accountDidChange(to: nil)
        EditorRegistry.shared.refreshAllAccountAccess()
    }

    /// All account-owned editors must finish their normal close flow before any credential or visible
    /// CRM/Field state changes. Local Documents/Desktop editors are deliberately left alone.
    private func prepareForIdentityChange(to newUID: String?) -> Bool {
        let previousUID = session?.uid
        guard previousUID != newUID || (previousUID == nil && !EditorRegistry.shared.openAccountUIDs.isEmpty) else {
            return true
        }
        let owners = previousUID.map { [$0] } ?? Array(EditorRegistry.shared.openAccountUIDs)
        for ownerUID in owners {
            let closed = EditorRegistry.shared.closeAccountOwnedEditors(for: ownerUID)
            guard closed.canClearIdentity else { return false }
        }

        AccountViewWindowRegistry.closeForIdentityTransition()
        AccountSync.shared.stop()
        StudioAppearanceStore.shared.deactivate()
        FieldVisitsStore.shared.accountDidChange(to: nil)
        CRMStore.shared.prepareForAccountVerification()
        return true
    }

    private func closeAccountContent(for uid: String) -> Bool {
        guard EditorRegistry.shared.closeAccountOwnedEditors(for: uid).canClearIdentity else { return false }
        AccountViewWindowRegistry.closeForIdentityTransition()
        return true
    }

    private func restoreAccountSurfacesAfterFailedSwitch() {
        guard let currentUID = session?.uid else { return }
        if role != nil {
            status = .signedIn
            FieldVisitsStore.shared.accountDidChange(to: currentUID)
            StudioAppearanceStore.shared.activate(uid: currentUID)
            CRMStore.shared.switchToAccount(uid: currentUID)
            AccountSync.shared.startBackground(for: currentUID)
        } else {
            FieldVisitsStore.shared.accountDidChange(to: nil)
            CRMStore.shared.prepareForAccountVerification()
        }
    }
}
