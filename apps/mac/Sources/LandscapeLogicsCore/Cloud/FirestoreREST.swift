// Firestore over REST, signed in as the account (Bearer ID token). Documents come back as typed values
// ({"stringValue": …}); they're converted to JSONValue, with timestamps as ISO 8601 strings.

import Foundation

public enum FirestoreREST {
    static let base = "https://firestore.googleapis.com/v1/projects/\(CloudConfig.projectID)/databases/(default)/documents"

    /// The document at a slash-separated path ("access/someone@example.com"), or nil if it doesn't exist.
    public static func getDocument(_ path: String, idToken: String, http: CloudHTTP) async throws -> [String: JSONValue]? {
        var request = URLRequest(url: url(path))
        request.setValue("Bearer \(idToken)", forHTTPHeaderField: "Authorization")
        do {
            let json = try await http.json(request)
            return fields(json["fields"])
        } catch CloudError.server(404, _) {
            return nil
        }
    }

    /// The URL of a document path, each segment percent-encoded (an email's @ stays readable but safe).
    static func url(_ path: String) -> URL {
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/?#")
        let encoded = path.split(separator: "/").map { String($0).addingPercentEncoding(withAllowedCharacters: allowed) ?? String($0) }
        return URL(string: base + "/" + encoded.joined(separator: "/"))!
    }

    /// A document's "fields" map as JSONValues.
    public static func fields(_ raw: Any?) -> [String: JSONValue] {
        guard let raw = raw as? [String: Any] else { return [:] }
        return raw.compactMapValues { value($0) }
    }

    /// One typed Firestore value as a JSONValue.
    public static func value(_ raw: Any) -> JSONValue? {
        guard let typed = raw as? [String: Any], let (kind, v) = typed.first else { return nil }
        switch kind {
        case "nullValue": return .null
        case "booleanValue": return (v as? Bool).map(JSONValue.bool)
        case "integerValue": return (v as? String).flatMap(Double.init).map(JSONValue.number) ?? (v as? Double).map(JSONValue.number)
        case "doubleValue": return (v as? Double).map(JSONValue.number) ?? (v as? String).flatMap(Double.init).map(JSONValue.number)
        case "stringValue", "timestampValue", "referenceValue", "bytesValue": return (v as? String).map(JSONValue.string)
        case "mapValue": return .object(fields((v as? [String: Any])?["fields"]))
        case "arrayValue": return .array(((v as? [String: Any])?["values"] as? [Any] ?? []).compactMap { value($0) })
        case "geoPointValue":
            let g = v as? [String: Any] ?? [:]
            return .object(["latitude": .number(g["latitude"] as? Double ?? 0), "longitude": .number(g["longitude"] as? Double ?? 0)])
        default: return nil
        }
    }

    /// A Firestore timestamp ("2026-12-06T15:30:00.123456Z") as a Date.
    public static func date(_ value: JSONValue?) -> Date? {
        guard let s = value?.stringValue else { return nil }
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: s)
    }
}
