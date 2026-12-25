import Foundation

protocol CloudHTTP: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

struct URLSessionHTTP: CloudHTTP {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw CloudError.network("No response from the server.") }
        return (data, http)
    }
}

enum CloudError: LocalizedError, Equatable {
    case notConfigured(String)
    case network(String)
    case server(Int, String)
    case interrupted
    case timedOut
    case accessDenied

    var errorDescription: String? {
        switch self {
        case .notConfigured(let m), .network(let m): m
        case .server(let status, let message): message.isEmpty ? "The server answered with an error (HTTP \(status))." : message
        case .interrupted: "Sign-in was interrupted. Try again."
        case .timedOut: "Sign-in timed out. Try again."
        case .accessDenied: "This Google account is not on the Landscape Logics access list."
        }
    }
}

extension CloudHTTP {
    func json(_ request: URLRequest) async throws -> [String: Any] {
        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await send(request)
        } catch let error as CloudError {
            throw error
        } catch {
            throw CloudError.network("Couldn’t reach the server. Check the Apple TV’s connection and try again.")
        }
        let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        guard (200..<300).contains(response.statusCode) else {
            throw CloudError.server(response.statusCode, Self.errorMessage(object))
        }
        return object
    }

    func jsonArray(_ request: URLRequest) async throws -> [[String: Any]] {
        let (data, response) = try await send(request)
        let object = try? JSONSerialization.jsonObject(with: data)
        guard (200..<300).contains(response.statusCode) else {
            let dict = object as? [String: Any] ?? [:]
            throw CloudError.server(response.statusCode, Self.errorMessage(dict))
        }
        return object as? [[String: Any]] ?? []
    }

    static func errorMessage(_ object: [String: Any]) -> String {
        if let error = object["error"] as? [String: Any], let message = error["message"] as? String { return message }
        if let description = object["error_description"] as? String { return description }
        if let error = object["error"] as? String { return error }
        return ""
    }
}

func formEncoded(_ fields: [(String, String)]) -> Data {
    var allowed = CharacterSet.alphanumerics
    allowed.insert(charactersIn: "-._~")
    let body = fields.map { key, value in
        "\(key.addingPercentEncoding(withAllowedCharacters: allowed) ?? key)=\(value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value)"
    }.joined(separator: "&")
    return Data(body.utf8)
}
