import Foundation

public protocol CloudHTTP: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

public struct URLSessionHTTP: CloudHTTP {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw CloudError.network("No HTTP response received from server.")
        }
        return (data, http)
    }
}

public enum CloudError: LocalizedError, Equatable, Sendable {
    case notConfigured(String)
    case network(String)
    case server(Int, String)
    case interrupted
    case timedOut
    case unauthorized(String)
    case apiKeyMissing
    case appCheckRequired(String)

    public var errorDescription: String? {
        switch self {
        case .notConfigured(let msg): msg
        case .network(let msg): msg
        case .server(let code, let msg): msg.isEmpty ? "The server answered with HTTP \(code)." : msg
        case .interrupted: "Sign-in or request was interrupted. Please try again."
        case .timedOut: "The request timed out. Please try again."
        case .unauthorized(let msg): msg
        case .apiKeyMissing: "Set up your Google Maps key in Landscape Logics Web or Windows (Settings → Google Maps key) first."
        case .appCheckRequired(let msg): msg
        }
    }
}

public extension CloudHTTP {
    func jsonObject(_ request: URLRequest) async throws -> [String: JSONValue] {
        let (data, response) = try await sendWrapped(request)
        let decoded = try? JSONDecoder().decode(JSONValue.self, from: data)
        let obj = decoded?.objectValue ?? [:]
        guard (200..<300).contains(response.statusCode) else {
            throw CloudError.server(response.statusCode, Self.extractErrorMessage(obj))
        }
        return obj
    }

    func jsonArray(_ request: URLRequest) async throws -> [JSONValue] {
        let (data, response) = try await sendWrapped(request)
        let decoded = try? JSONDecoder().decode(JSONValue.self, from: data)
        guard (200..<300).contains(response.statusCode) else {
            let msg = decoded?.objectValue.map { Self.extractErrorMessage($0) } ?? ""
            throw CloudError.server(response.statusCode, msg)
        }
        return decoded?.arrayValue ?? []
    }

    func sendWrapped(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        do {
            return try await send(request)
        } catch let err as CloudError {
            throw err
        } catch let err as URLError where err.code == .timedOut {
            throw CloudError.timedOut
        } catch {
            throw CloudError.network("Couldn’t reach Landscape Logics. Check Apple TV network connectivity and try again.")
        }
    }

    static func extractErrorMessage(_ object: [String: JSONValue]) -> String {
        if let msg = object["error"]?["message"]?.stringValue, !msg.isEmpty { return msg }
        if let desc = object["error_description"]?.stringValue, !desc.isEmpty { return desc }
        if let err = object["error"]?.stringValue, !err.isEmpty { return err }
        return ""
    }
}

public func formEncoded(_ fields: [(String, String)]) -> Data {
    var allowed = CharacterSet.alphanumerics
    allowed.insert(charactersIn: "-._~")
    let body = fields.map { key, value in
        let k = key.addingPercentEncoding(withAllowedCharacters: allowed) ?? key
        let v = value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
        return "\(k)=\(v)"
    }.joined(separator: "&")
    return Data(body.utf8)
}
