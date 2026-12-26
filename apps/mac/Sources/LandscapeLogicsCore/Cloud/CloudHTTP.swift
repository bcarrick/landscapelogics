// HTTP for the cloud code, behind a protocol so tests can answer requests without a network.

import Foundation

public protocol CloudHTTP: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

public struct URLSessionHTTP: CloudHTTP {
    public init() {}
    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw CloudError.network("No response from the server.") }
        return (data, http)
    }
}

public enum CloudError: LocalizedError, Equatable {
    case notConfigured
    case network(String)
    /// A server answered with an error: HTTP status and its message.
    case server(Int, String)
    case interrupted
    case timedOut

    public var errorDescription: String? {
        switch self {
        case .notConfigured:
            "Desktop sign-in isn’t configured: this build of Landscape Logics for Mac has no Google OAuth client secret. Build it with LL_DESKTOP_OAUTH_CLIENT_SECRET set (see apps/mac/README.md)."
        case .network(let message): message
        case .server(let status, let message): message.isEmpty ? "The server answered with an error (HTTP \(status))." : message
        case .interrupted: "Sign-in was interrupted. Try again."
        case .timedOut: "Sign-in timed out. Try again."
        }
    }
}

extension CloudHTTP {
    /// Sends a request and decodes a JSON object, turning HTTP errors into CloudError.server with the API's message.
    func json(_ request: URLRequest) async throws -> [String: Any] {
        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await send(request)
        } catch let error as CloudError {
            throw error
        } catch {
            throw CloudError.network("Couldn’t reach the server. Check your connection and try again.")
        }
        let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        guard (200..<300).contains(response.statusCode) else {
            throw CloudError.server(response.statusCode, Self.errorMessage(object))
        }
        return object
    }

    /// The message in a Google API error body ({"error": {"message"}} or {"error", "error_description"}).
    static func errorMessage(_ object: [String: Any]) -> String {
        if let error = object["error"] as? [String: Any], let message = error["message"] as? String { return message }
        if let description = object["error_description"] as? String { return description }
        return object["error"] as? String ?? ""
    }
}

/// application/x-www-form-urlencoded, with the strict character set OAuth servers expect.
func formEncoded(_ fields: [(String, String)]) -> Data {
    var allowed = CharacterSet.alphanumerics
    allowed.insert(charactersIn: "-._~")
    let body = fields.map { key, value in
        "\(key.addingPercentEncoding(withAllowedCharacters: allowed) ?? key)=\(value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value)"
    }.joined(separator: "&")
    return Data(body.utf8)
}
