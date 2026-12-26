// The Google Maps key for one Property Capture, from Landscape Logics' mapsKey Cloud Function (apps/web/functions),
// called over the callable protocol with the signed-in Firebase ID token, as the web Studio's fetchMapsKey() and
// the Field and Windows apps do. The function checks the sign-in and the access list and applies per-person
// limits, so the app neither ships nor asks for a Maps key. Keep the key in memory for that capture only.
//
//   POST https://us-central1-{project}.cloudfunctions.net/mapsKey   {"data": {}}  →  {"result": {"key": "…"}}

import Foundation

public enum MapsKey {
    /// Shown when the signed-in person has no Google Maps key of their own (details.code api-key-missing).
    public static let missingKeyMessage =
        "Set up your Google Maps key first: open Landscape Logics on the web or Windows, Settings → Google Maps key."
    /// Shown when the server couldn't check the App Check token right now (details.code APP_CHECK_TRACKING_UNAVAILABLE,
    /// the fail-closed replay check in apps/web/functions/src/guard.ts). Retrying usually works.
    public static let tryAgainMessage =
        "Landscape Logics couldn’t verify this request right now. Please try again in a moment."

    static var endpoint: URL { URL(string: "https://us-central1-\(CloudConfig.projectID).cloudfunctions.net/mapsKey")! }

    /// idToken is the signed-in Firebase session's ID token (AccountStore.validSession()); appCheckToken is a one-time
    /// App Check token (AppCheck.limitedUseToken), sent when there is one.
    public static func fetch(idToken: String, appCheckToken: String? = nil, http: CloudHTTP) async throws -> String {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(idToken)", forHTTPHeaderField: "Authorization")
        AppCheck.apply(appCheckToken, to: &request)
        request.httpBody = try JSONSerialization.data(withJSONObject: ["data": [String: Any]()])
        let (body, response) = try await http.send(request)
        let json = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]
        guard (200..<300).contains(response.statusCode) else {
            // Callable errors come back as {"error": {"status": "...", "message": "...", "details": {...}}}.
            let error = json["error"] as? [String: Any]
            let code = (error?["details"] as? [String: Any])?["code"] as? String
            if code == "api-key-missing" {
                throw CloudError.server(response.statusCode, missingKeyMessage)
            }
            if code == "APP_CHECK_TRACKING_UNAVAILABLE" {
                throw CloudError.server(response.statusCode, tryAgainMessage)
            }
            let message = error?["message"] as? String
            throw CloudError.server(response.statusCode, message.map(AppCheck.explain) ?? "Couldn’t get Google Maps access (HTTP \(response.statusCode)).")
        }
        let key = ((json["result"] as? [String: Any])?["key"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !key.isEmpty else { throw CloudError.server(response.statusCode, "The server sent no Google Maps key.") }
        return key
    }
}
