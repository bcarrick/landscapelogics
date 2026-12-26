// Google sign-in for a desktop app (OAuth for installed apps, RFC 8252, with PKCE, RFC 7636): Google's sign-in page
// opens in the default browser and redirects to a one-time loopback listener (LoopbackRedirect), then the code is
// exchanged for Google tokens. The same flow and OAuth client as Landscape Logics for Windows.

import CryptoKit
import Foundation

public struct PKCE: Sendable, Equatable {
    public let verifier: String
    public let challenge: String

    public init(verifier: String) {
        self.verifier = verifier
        challenge = base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
    }

    /// A fresh verifier: 32 random bytes, base64url-encoded (43 characters).
    public static func make() -> PKCE { PKCE(verifier: randomBase64URL(bytes: 32)) }
}

public struct GoogleTokens: Sendable, Equatable {
    public let idToken: String
    public let accessToken: String?
}

public enum DesktopOAuth {
    /// Google's sign-in page for this client, redirecting to `redirectURI` with `state`.
    public static func authURL(clientID: String, pkce: PKCE, state: String, redirectURI: String) -> URL {
        var c = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        c.queryItems = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: "openid email profile"),
            URLQueryItem(name: "code_challenge", value: pkce.challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "prompt", value: "select_account"),
        ]
        return c.url!
    }

    public static func randomState() -> String { randomBase64URL(bytes: 16) }

    /// Exchanges the code from the redirect for Google tokens.
    public static func exchange(code: String, pkce: PKCE, redirectURI: String, clientID: String, clientSecret: String,
                                http: CloudHTTP) async throws -> GoogleTokens {
        var request = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = formEncoded([
            ("code", code),
            ("client_id", clientID),
            ("client_secret", clientSecret),
            ("code_verifier", pkce.verifier),
            ("redirect_uri", redirectURI),
            ("grant_type", "authorization_code"),
        ])
        let json = try await http.json(request)
        guard let idToken = json["id_token"] as? String else { throw CloudError.server(200, "Google didn’t return an ID token.") }
        return GoogleTokens(idToken: idToken, accessToken: json["access_token"] as? String)
    }
}

func base64URL(_ data: Data) -> String {
    data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
        .replacingOccurrences(of: "=", with: "")
}

func randomBase64URL(bytes: Int) -> String {
    var generator = SystemRandomNumberGenerator()
    return base64URL(Data((0..<bytes).map { _ in UInt8.random(in: 0...255, using: &generator) }))
}
