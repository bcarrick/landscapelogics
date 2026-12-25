import Foundation

/// Same Firebase project as the web, Windows, Field and Mac apps (`landscape-logics`).
enum CloudConfig {
    static let apiKey = "AIzaSyBEScI1v5FL1dj4bnzBAa6Z1iMUIt2DUGg"
    static let projectID = "landscape-logics"
    static let storageBucket = "landscape-logics.firebasestorage.app"
    static let ownerEmail = "armstrongpropertycareco@gmail.com"
    static let appID = "1:604835957340:web:258718b2a7128d5b153499"
    static let projectNumber = "604835957340"
    static let functionsHost = "https://us-central1-landscape-logics.cloudfunctions.net"
    static let publicOrigin = "https://landscape-logics.web.app"
    static let appOrigin = "https://app.landscapelogics.com"

    /// Desktop OAuth client used by Mac and Windows. Device flow needs a TV client when Google refuses this one.
    static let desktopClientID = "604835957340-duj7dean02o98b4oldabsbt021hib1j3.apps.googleusercontent.com"

    static let tvClientIDInfoKey = "LLTVOAuthClientID"
    static let tvClientSecretInfoKey = "LLTVOAuthClientSecret"
    static let tvClientIDEnvironmentKey = "LL_TV_OAUTH_CLIENT_ID"
    static let tvClientSecretEnvironmentKey = "LL_TV_OAUTH_CLIENT_SECRET"

    static var tvClientID: String {
        let stamped = (Bundle.main.object(forInfoDictionaryKey: tvClientIDInfoKey) as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !stamped.isEmpty && !stamped.hasPrefix("$(") { return stamped }
        let env = (ProcessInfo.processInfo.environment[tvClientIDEnvironmentKey] ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return env.isEmpty ? desktopClientID : env
    }

    static var tvClientSecret: String {
        let stamped = (Bundle.main.object(forInfoDictionaryKey: tvClientSecretInfoKey) as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !stamped.isEmpty && !stamped.hasPrefix("$(") { return stamped }
        return (ProcessInfo.processInfo.environment[tvClientSecretEnvironmentKey] ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func functionURL(_ name: String) -> URL {
        URL(string: "\(functionsHost)/\(name)")!
    }
}
