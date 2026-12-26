// The Landscape Logics account in the cloud: the same Firebase project as the web app and Landscape Logics for Windows, so the same
// people, projects, clients and Field visits show up everywhere. This app talks to it over Firebase's REST APIs.
//
// The web config is public by design: Firebase protects the data with security rules (firestore.rules and
// storage.rules in the web repo), not by hiding the key. Who may sign in is the owner below plus the people on
// the access list (access/{email}), which admins edit from the web app's Manage access screen.

import Foundation

public enum CloudConfig {
    public static let apiKey = "AIzaSyBEScI1v5FL1dj4bnzBAa6Z1iMUIt2DUGg"
    public static let projectID = "landscape-logics"
    public static let storageBucket = "landscape-logics.firebasestorage.app"
    /// Always allowed and always an admin (also hard-coded in firestore.rules, so the list can't lock it out).
    public static let ownerEmail = "armstrongpropertycareco@gmail.com"

    /// Google sign-in uses the same OAuth client of type "Desktop app" as Landscape Logics for Windows (DESKTOP_OAUTH_CLIENT_ID
    /// in packages/studio/src/cloud/firebase.ts), created in this Firebase project's Google Cloud console
    /// (APIs & Services > Credentials). The client ID is public. The client secret is not committed to the repository:
    /// scripts/build-app.sh stamps it into the app's Info.plist (key LLDesktopOAuthClientSecret) from the
    /// LL_DESKTOP_OAUTH_CLIENT_SECRET environment variable, and the same variable works for swift run and tests.
    /// Without it the app builds and runs, and Sign In says desktop sign-in isn't configured.
    public static let desktopClientID = "604835957340-duj7dean02o98b4oldabsbt021hib1j3.apps.googleusercontent.com"

    public static let desktopClientSecretEnvironmentKey = "LL_DESKTOP_OAUTH_CLIENT_SECRET"
    public static let desktopClientSecretInfoKey = "LLDesktopOAuthClientSecret"

    /// The injected desktop OAuth client secret ("" when this build has none). The Info.plist value wins; the
    /// environment variable is for swift run, tests and local builds.
    public static var desktopClientSecret: String { desktopClientSecret() }

    static func desktopClientSecret(environment: [String: String] = ProcessInfo.processInfo.environment,
                                    bundle: Bundle = .main) -> String {
        let stamped = (bundle.object(forInfoDictionaryKey: desktopClientSecretInfoKey) as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !stamped.isEmpty { return stamped }
        return (environment[desktopClientSecretEnvironmentKey] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static var isSignInConfigured: Bool { !desktopClientID.isEmpty && !desktopClientSecret.isEmpty }

    // The AI designer goes through this project's designGenerate Cloud Function (see AI/Gemini.swift), so there is no
    // separate AI project or Gemini key.
}
