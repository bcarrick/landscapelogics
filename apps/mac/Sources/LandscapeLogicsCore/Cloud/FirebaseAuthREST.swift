// Firebase Authentication over REST: turns a Google ID token into a Firebase session (the same user the web app and
// Landscape Logics for Windows see) and refreshes its short-lived ID token.

import Foundation

public struct FirebaseSession: Codable, Equatable, Sendable {
    public var uid: String
    public var email: String
    public var emailVerified: Bool
    /// Sent as the Bearer token to Firestore and Storage; lasts an hour.
    public var idToken: String
    public var refreshToken: String
    public var expiresAt: Date

    public init(uid: String, email: String, emailVerified: Bool, idToken: String, refreshToken: String, expiresAt: Date) {
        self.uid = uid
        self.email = email
        self.emailVerified = emailVerified
        self.idToken = idToken
        self.refreshToken = refreshToken
        self.expiresAt = expiresAt
    }

    /// True when the ID token runs out within `margin` seconds.
    public func expiresSoon(margin: TimeInterval = 300, now: Date = Date()) -> Bool { expiresAt.timeIntervalSince(now) < margin }
}

public enum FirebaseAuthREST {
    /// Signs in to Firebase with a Google ID token (accounts:signInWithIdp).
    public static func signIn(googleIDToken: String, http: CloudHTTP, now: Date = Date()) async throws -> FirebaseSession {
        var request = URLRequest(url: URL(string: "https://identitytoolkit.googleapis.com/v1/accounts:signInWithIdp?key=\(CloudConfig.apiKey)")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "postBody": String(decoding: formEncoded([("id_token", googleIDToken), ("providerId", "google.com")]), as: UTF8.self),
            "requestUri": "http://localhost",
            "returnSecureToken": true,
        ])
        let json = try await http.json(request)
        guard let uid = json["localId"] as? String, let idToken = json["idToken"] as? String,
              let refreshToken = json["refreshToken"] as? String else {
            throw CloudError.server(200, "Firebase didn’t return a session.")
        }
        return FirebaseSession(
            uid: uid,
            email: json["email"] as? String ?? "",
            emailVerified: json["emailVerified"] as? Bool ?? false,
            idToken: idToken,
            refreshToken: refreshToken,
            expiresAt: now.addingTimeInterval(seconds(json["expiresIn"]))
        )
    }

    /// A new ID token for the session (securetoken.googleapis.com). The refresh token may change too.
    public static func refresh(_ session: FirebaseSession, http: CloudHTTP, now: Date = Date()) async throws -> FirebaseSession {
        var request = URLRequest(url: URL(string: "https://securetoken.googleapis.com/v1/token?key=\(CloudConfig.apiKey)")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = formEncoded([("grant_type", "refresh_token"), ("refresh_token", session.refreshToken)])
        let json = try await http.json(request)
        guard let idToken = json["id_token"] as? String else { throw CloudError.server(200, "Firebase didn’t return a new token.") }
        var next = session
        next.idToken = idToken
        next.refreshToken = json["refresh_token"] as? String ?? session.refreshToken
        next.uid = json["user_id"] as? String ?? session.uid
        next.expiresAt = now.addingTimeInterval(seconds(json["expires_in"]))
        return next
    }

    /// The APIs send lifetimes as strings ("3600"); assume an hour if missing.
    private static func seconds(_ value: Any?) -> TimeInterval {
        if let s = value as? String, let n = TimeInterval(s) { return n }
        if let n = value as? Double { return n }
        return 3600
    }
}
