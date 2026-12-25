import Foundation

enum JSONValue: Equatable, Sendable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    var stringValue: String? { if case .string(let s) = self { s } else { nil } }
    var doubleValue: Double? {
        switch self {
        case .number(let n): n
        case .string(let s): Double(s)
        default: nil
        }
    }
    var boolValue: Bool? { if case .bool(let b) = self { b } else { nil } }
    subscript(_ key: String) -> JSONValue? {
        if case .object(let o) = self { o[key] } else { nil }
    }
}

enum FirestoreREST {
    static let base = "https://firestore.googleapis.com/v1/projects/\(CloudConfig.projectID)/databases/(default)/documents"

    static func getDocument(_ path: String, idToken: String, http: CloudHTTP) async throws -> [String: JSONValue]? {
        var request = URLRequest(url: url(path))
        request.setValue("Bearer \(idToken)", forHTTPHeaderField: "Authorization")
        do {
            let json = try await http.json(request)
            return fields(json["fields"])
        } catch CloudError.server(404, _) {
            return nil
        }
    }

    static func url(_ path: String) -> URL {
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/?#")
        let encoded = path.split(separator: "/").map { String($0).addingPercentEncoding(withAllowedCharacters: allowed) ?? String($0) }
        return URL(string: base + "/" + encoded.joined(separator: "/"))!
    }

    static func fields(_ raw: Any?) -> [String: JSONValue] {
        guard let raw = raw as? [String: Any] else { return [:] }
        return raw.compactMapValues { value($0) }
    }

    static func value(_ raw: Any) -> JSONValue? {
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

    static func date(_ value: JSONValue?) -> Date? {
        guard let s = value?.stringValue else { return nil }
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: s)
    }

    static func listDocuments(_ path: String, idToken: String, http: CloudHTTP) async throws -> [(String, [String: Any])] {
        var out: [(String, [String: Any])] = []
        var pageToken: String?
        repeat {
            var c = URLComponents(url: url(path), resolvingAgainstBaseURL: false)!
            c.queryItems = [URLQueryItem(name: "pageSize", value: "300")] + (pageToken.map { [URLQueryItem(name: "pageToken", value: $0)] } ?? [])
            var request = URLRequest(url: c.url!)
            request.setValue("Bearer \(idToken)", forHTTPHeaderField: "Authorization")
            let json = try await http.json(request)
            for doc in json["documents"] as? [[String: Any]] ?? [] {
                guard let name = doc["name"] as? String, let id = name.split(separator: "/").last.map(String.init) else { continue }
                out.append((id, plainFields(doc["fields"])))
            }
            pageToken = json["nextPageToken"] as? String
        } while pageToken != nil
        return out
    }

    static func getPlain(_ path: String, idToken: String, http: CloudHTTP) async throws -> [String: Any]? {
        var request = URLRequest(url: url(path))
        request.setValue("Bearer \(idToken)", forHTTPHeaderField: "Authorization")
        do {
            return plainFields(try await http.json(request)["fields"])
        } catch CloudError.server(404, _) {
            return nil
        }
    }

    static func documentName(_ path: String) -> String {
        "projects/\(CloudConfig.projectID)/databases/(default)/documents/\(path)"
    }

    static func update(_ path: String, _ fields: [String: Any]) -> [String: Any] {
        ["update": ["name": documentName(path), "fields": fields.mapValues(firestoreValue)]]
    }

    static func commit(_ writes: [[String: Any]], idToken: String, http: CloudHTTP) async throws {
        guard !writes.isEmpty else { return }
        var request = URLRequest(url: URL(string: base + ":commit")!)
        request.httpMethod = "POST"
        request.setValue("Bearer \(idToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["writes": writes])
        _ = try await http.json(request)
    }

    static func firestoreValue(_ value: Any) -> [String: Any] {
        switch value {
        case is NSNull: return ["nullValue": NSNull()]
        case let s as String: return ["stringValue": s]
        case let n as NSNumber where CFGetTypeID(n) == CFBooleanGetTypeID(): return ["booleanValue": n.boolValue]
        case let n as NSNumber:
            let d = n.doubleValue
            return d.rounded() == d && abs(d) < 9e15 ? ["integerValue": String(Int64(d))] : ["doubleValue": d]
        case let b as Bool: return ["booleanValue": b]
        case let d as Double: return d.rounded() == d && abs(d) < 9e15 ? ["integerValue": String(Int64(d))] : ["doubleValue": d]
        case let i as Int: return ["integerValue": String(i)]
        case let a as [Any]: return ["arrayValue": ["values": a.map(firestoreValue)]]
        case let o as [String: Any]: return ["mapValue": ["fields": o.mapValues(firestoreValue)]]
        default: return ["nullValue": NSNull()]
        }
    }

    static func plainFields(_ raw: Any?) -> [String: Any] {
        (raw as? [String: Any] ?? [:]).compactMapValues(plainValue)
    }

    static func plainValue(_ raw: Any) -> Any? {
        guard let typed = raw as? [String: Any], let (kind, v) = typed.first else { return nil }
        switch kind {
        case "nullValue": return NSNull()
        case "booleanValue": return v as? Bool
        case "integerValue": return (v as? String).flatMap(Double.init) ?? (v as? Double)
        case "doubleValue": return (v as? Double) ?? (v as? String).flatMap(Double.init)
        case "stringValue", "timestampValue", "referenceValue", "bytesValue": return v as? String
        case "mapValue": return plainFields((v as? [String: Any])?["fields"])
        case "arrayValue": return ((v as? [String: Any])?["values"] as? [Any] ?? []).compactMap(plainValue)
        default: return nil
        }
    }
}
