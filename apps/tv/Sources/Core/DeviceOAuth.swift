import Foundation

struct DeviceCodeSession: Equatable, Sendable {
    var deviceCode: String
    var userCode: String
    var verificationURL: URL
    var verificationURLComplete: URL
    var interval: TimeInterval
    var expiresAt: Date
}

enum DeviceOAuth {
    static let deviceEndpoint = URL(string: "https://oauth2.googleapis.com/device/code")!
    static let tokenEndpoint = URL(string: "https://oauth2.googleapis.com/token")!
    static let grantType = "urn:ietf:params:oauth:grant-type:device_code"

    static func start(clientID: String, http: CloudHTTP, now: Date = Date()) async throws -> DeviceCodeSession {
        var request = URLRequest(url: deviceEndpoint)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = formEncoded([
            ("client_id", clientID),
            ("scope", "openid email profile"),
        ])
        let json = try await http.json(request)
        guard let device = json["device_code"] as? String,
              let user = json["user_code"] as? String else {
            throw CloudError.server(200, "Google didn’t return a device code.")
        }
        let verify = (json["verification_url"] as? String) ?? (json["verification_uri"] as? String) ?? "https://www.google.com/device"
        let complete = (json["verification_url_complete"] as? String)
            ?? (json["verification_uri_complete"] as? String)
            ?? "\(verify)?user_code=\(user)"
        let interval = (json["interval"] as? Double) ?? Double(json["interval"] as? Int ?? 5)
        let expires = (json["expires_in"] as? Double) ?? Double(json["expires_in"] as? Int ?? 1800)
        return DeviceCodeSession(
            deviceCode: device,
            userCode: user,
            verificationURL: URL(string: verify) ?? URL(string: "https://www.google.com/device")!,
            verificationURLComplete: URL(string: complete) ?? URL(string: verify)!,
            interval: max(interval, 5),
            expiresAt: now.addingTimeInterval(expires)
        )
    }

    /// Polls until Google returns tokens, the code expires, or the task is cancelled.
    static func poll(session: DeviceCodeSession, clientID: String, clientSecret: String, http: CloudHTTP) async throws -> String {
        var wait = session.interval
        while Date() < session.expiresAt {
            try Task.checkCancellation()
            try await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            var fields = [
                ("client_id", clientID),
                ("device_code", session.deviceCode),
                ("grant_type", grantType),
            ]
            if !clientSecret.isEmpty { fields.append(("client_secret", clientSecret)) }
            var request = URLRequest(url: tokenEndpoint)
            request.httpMethod = "POST"
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            request.httpBody = formEncoded(fields)
            let (data, response) = try await http.send(request)
            let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
            if (200..<300).contains(response.statusCode), let idToken = json["id_token"] as? String {
                return idToken
            }
            let error = (json["error"] as? String) ?? ""
            switch error {
            case "authorization_pending":
                continue
            case "slow_down":
                wait += 5
            case "expired_token":
                throw CloudError.timedOut
            case "access_denied":
                throw CloudError.interrupted
            default:
                let message = CloudHTTP.errorMessage(json)
                throw CloudError.server(response.statusCode, message.isEmpty ? "Google sign-in failed." : message)
            }
        }
        throw CloudError.timedOut
    }
}
