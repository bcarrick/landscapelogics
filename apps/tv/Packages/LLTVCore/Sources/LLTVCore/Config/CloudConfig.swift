import Foundation

/// Live configuration matching the `landscape-logics` Firebase project (`app.landscapelogics.com`)
/// and the isolated tvOS Gemini bake-off identity (`LL TV (Gemini)`).
public enum CloudConfig: Sendable {
    public static let apiKey = "AIzaSyBEScI1v5FL1dj4bnzBAa6Z1iMUIt2DUGg"
    public static let projectID = "landscape-logics"
    public static let storageBucket = "landscape-logics.firebasestorage.app"
    public static let ownerEmail = "armstrongpropertycareco@gmail.com"
    public static let aiRoutingAdminEmail = "brett.carrick@gmail.com"

    public static let appCheckProjectNumber = "604835957340"
    public static let appCheckAppID = "1:604835957340:web:258718b2a7128d5b153499"

    public static let publicShareOrigin = "https://landscape-logics.web.app"
    public static let customAppOrigin = "https://app.landscapelogics.com"
    public static let functionsRegion = "us-central1"

    public static let bundleIdentifier = "com.brettcarrick.landscapelogics.tv.gemini"
    public static let topShelfBundleIdentifier = "com.brettcarrick.landscapelogics.tv.gemini.topshelf"
    public static let appGroupIdentifier = "group.com.brettcarrick.landscapelogics.tv.gemini"
    public static let displayName = "LL TV (Gemini)"
    public static let deepLinkScheme = "lltv-gemini"

    public static let defaultAIModel = "gemini-3.1-flash-lite"
    public static let fallbackAIModels = ["gemini-3.1-flash-lite", "gemini-3.5-flash-lite", "gemini-3.8-flash"]
    public static let buildAIModel = "gemini-3.8-flash"

    /// Default desktop/installed OAuth client ID in `landscape-logics`.
    /// For Google OAuth 2.0 Device Authorization Grant on Apple TV, set `LLTVOAuthClientID` / `LLTVOAuthClientSecret`
    /// in Info.plist or environment (`LL_TV_OAUTH_CLIENT_ID`, `LL_TV_OAUTH_CLIENT_SECRET`).
    public static let desktopOAuthClientID = "604835957340-duj7dean02o98b4oldabsbt021hib1j3.apps.googleusercontent.com"

    public static let tvOAuthClientIDInfoKey = "LLTVOAuthClientID"
    public static let tvOAuthClientSecretInfoKey = "LLTVOAuthClientSecret"
    public static let tvOAuthClientIDEnvKey = "LL_TV_OAUTH_CLIENT_ID"
    public static let tvOAuthClientSecretEnvKey = "LL_TV_OAUTH_CLIENT_SECRET"
    public static let desktopOAuthClientSecretEnvKey = "LL_DESKTOP_OAUTH_CLIENT_SECRET"

    public static func tvOAuthCredentials(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        bundle: Bundle = .main
    ) -> (clientID: String, clientSecret: String) {
        let plistID = (bundle.object(forInfoDictionaryKey: tvOAuthClientIDInfoKey) as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let envID = (environment[tvOAuthClientIDEnvKey] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let clientID = !plistID.isEmpty ? plistID : (!envID.isEmpty ? envID : desktopOAuthClientID)

        let plistSecret = (bundle.object(forInfoDictionaryKey: tvOAuthClientSecretInfoKey) as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let envSecret = (environment[tvOAuthClientSecretEnvKey] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let fallbackSecret = (environment[desktopOAuthClientSecretEnvKey] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let clientSecret = !plistSecret.isEmpty ? plistSecret : (!envSecret.isEmpty ? envSecret : fallbackSecret)

        return (clientID, clientSecret)
    }

    public static var isDeviceOAuthConfigured: Bool {
        let creds = tvOAuthCredentials()
        return !creds.clientID.isEmpty && !creds.clientSecret.isEmpty
    }

    public static func functionURL(_ name: String) -> URL {
        URL(string: "https://\(functionsRegion)-\(projectID).cloudfunctions.net/\(name)")!
    }

    public static var firestoreBaseURL: String {
        "https://firestore.googleapis.com/v1/projects/\(projectID)/databases/(default)/documents"
    }

    public static var storageBaseURL: String {
        "https://firebasestorage.googleapis.com/v0/b/\(storageBucket)/o"
    }
}
