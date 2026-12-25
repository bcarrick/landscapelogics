import Foundation
import Security

enum TVError: LocalizedError, Equatable {
    case message(String)
    var errorDescription: String? { if case .message(let text) = self { text } else { nil } }
}

struct JSONDictionary: @unchecked Sendable {
    let value: [String: Any]
}

actor HTTPClient {
    static let shared = HTTPClient()
    private let session: URLSession

    init(session: URLSession = .shared) { self.session = session }

    func json(_ request: URLRequest) async throws -> JSONDictionary {
        let (data, response) = try await send(request)
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        guard let http = response as? HTTPURLResponse else { throw TVError.message("Landscape Logics returned an invalid response.") }
        guard (200..<300).contains(http.statusCode) else {
            let message = ((json["error"] as? [String: Any])?["message"] as? String) ?? String(decoding: data.prefix(500), as: UTF8.self)
            throw TVError.message("Landscape Logics could not complete that request (HTTP \(http.statusCode)): \(message)")
        }
        return JSONDictionary(value: json)
    }

    func send(_ request: URLRequest) async throws -> (Data, URLResponse) {
        do { return try await session.data(for: request) }
        catch { throw TVError.message("Landscape Logics is offline. Check the Apple TV connection and try again.") }
    }
}

enum FirebaseREST {
    private static let firestore = "https://firestore.googleapis.com/v1/projects/\(TVConfig.projectID)/databases/(default)/documents"
    private static let functions = "https://us-central1-\(TVConfig.projectID).cloudfunctions.net"

    static func document(_ path: String, token: String) async throws -> [String: FirestoreValue]? {
        var request = URLRequest(url: url(path))
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        do {
            let json = try await HTTPClient.shared.json(request)
            return FirestoreValue.decodeFields(json.value["fields"])
        } catch TVError.message(let text) where text.contains("HTTP 404") {
            return nil
        }
    }

    static func collection(_ path: String, token: String) async throws -> [(String, [String: FirestoreValue])] {
        var output: [(String, [String: FirestoreValue])] = []
        var page: String?
        repeat {
            var components = URLComponents(url: url(path), resolvingAgainstBaseURL: false)!
            components.queryItems = [URLQueryItem(name: "pageSize", value: "300")]
                + (page.map { [URLQueryItem(name: "pageToken", value: $0)] } ?? [])
            var request = URLRequest(url: components.url!)
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            let json = try await HTTPClient.shared.json(request)
            for document in json.value["documents"] as? [[String: Any]] ?? [] {
                guard let name = document["name"] as? String,
                      let id = name.split(separator: "/").last.map(String.init) else { continue }
                output.append((id, FirestoreValue.decodeFields(document["fields"])))
            }
            page = json.value["nextPageToken"] as? String
        } while page != nil
        return output
    }

    static func callable(_ name: String, data: [String: Any], token: String, timeout: TimeInterval = 30) async throws -> [String: Any] {
        var request = URLRequest(url: URL(string: "\(functions)/\(name)")!)
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["data": data])
        let json = try await HTTPClient.shared.json(request)
        return json.value["result"] as? [String: Any] ?? [:]
    }

    static func storageList(prefix: String, token: String) async throws -> [[String: Any]] {
        let base = "https://firebasestorage.googleapis.com/v0/b/\(TVConfig.storageBucket)/o"
        var output: [[String: Any]] = []
        var page: String?
        repeat {
            var components = URLComponents(string: base)!
            components.queryItems = [
                URLQueryItem(name: "prefix", value: prefix),
                URLQueryItem(name: "delimiter", value: "/"),
                URLQueryItem(name: "maxResults", value: "1000"),
            ] + (page.map { [URLQueryItem(name: "pageToken", value: $0)] } ?? [])
            var request = URLRequest(url: components.url!)
            request.setValue("Firebase \(token)", forHTTPHeaderField: "Authorization")
            let json = try await HTTPClient.shared.json(request)
            output.append(contentsOf: json.value["items"] as? [[String: Any]] ?? [])
            page = json.value["nextPageToken"] as? String
        } while page != nil
        return output
    }

    static func storageMediaURL(path: String) -> URL? {
        let encoded = path.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-._~")))
        return encoded.flatMap { URL(string: "https://firebasestorage.googleapis.com/v0/b/\(TVConfig.storageBucket)/o/\($0)?alt=media") }
    }

    static func downloadProject(uid: String, project: TVProject, token: String) async throws -> Data? {
        var text = ""
        for index in 0..<project.chunks {
            let chunk = "\(Int64(project.version))_\(index)"
            guard let fields = try await document("users/\(uid)/projects/\(project.id)/chunks/\(chunk)", token: token),
                  let value = fields["d"]?.string else { return nil }
            text += value
        }
        return Data(text.utf8)
    }

    private static func url(_ path: String) -> URL {
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/?#")
        let encoded = path.split(separator: "/").map { String($0).addingPercentEncoding(withAllowedCharacters: allowed) ?? String($0) }
        return URL(string: "\(firestore)/\(encoded.joined(separator: "/"))")!
    }
}

struct SessionKeychain {
    let service = "com.brettcarrick.landscapelogics.tv.mai.session"
    let account = "firebase"

    func load() -> FirebaseSession? {
        var query = base
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return try? JSONDecoder().decode(FirebaseSession.self, from: data)
    }

    func save(_ session: FirebaseSession) throws {
        let data = try JSONEncoder().encode(session)
        SecItemDelete(base as CFDictionary)
        var add = base
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(add as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw TVError.message("Apple TV could not save this sign-in to the Keychain (\(status)).")
        }
    }

    func delete() { SecItemDelete(base as CFDictionary) }

    private var base: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecUseDataProtectionKeychain as String: true,
        ]
    }
}

struct DeviceCode: Equatable {
    let deviceCode: String
    let userCode: String
    let verificationURL: URL
    let expiresAt: Date
    let interval: TimeInterval
}

enum FirebaseAuth {
    static func requestDeviceCode() async throws -> DeviceCode {
        var request = URLRequest(url: URL(string: "https://oauth2.googleapis.com/device/code")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = formEncoded([
            ("client_id", TVConfig.googleClientID),
            ("scope", "openid email profile"),
        ])
        let json = try await HTTPClient.shared.json(request)
        guard let device = json.value["device_code"] as? String,
              let user = json.value["user_code"] as? String,
              let urlString = json.value["verification_url"] as? String ?? json.value["verification_uri"] as? String,
              let url = URL(string: urlString) else {
            throw TVError.message("Google did not return an Apple TV sign-in code.")
        }
        return DeviceCode(
            deviceCode: device, userCode: user, verificationURL: url,
            expiresAt: Date().addingTimeInterval((json.value["expires_in"] as? Double) ?? 900),
            interval: (json.value["interval"] as? Double) ?? 5
        )
    }

    static func waitForGoogleToken(_ code: DeviceCode) async throws -> String {
        while Date() < code.expiresAt {
            try Task.checkCancellation()
            do {
                var request = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
                request.httpMethod = "POST"
                request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
                request.httpBody = formEncoded([
                    ("client_id", TVConfig.googleClientID),
                    ("device_code", code.deviceCode),
                    ("grant_type", "urn:ietf:params:oauth:grant-type:device_code"),
                ])
                let json = try await HTTPClient.shared.json(request)
                guard let token = json.value["id_token"] as? String else {
                    throw TVError.message("Google did not return an identity token.")
                }
                return token
            } catch TVError.message(let text) where text.contains("authorization_pending") || text.contains("slow_down") {
                try await Task.sleep(for: .seconds(code.interval))
            }
        }
        throw TVError.message("That sign-in code expired. Select Try Again for a new code.")
    }

    static func firebaseSession(googleIDToken: String) async throws -> FirebaseSession {
        var request = URLRequest(url: URL(string: "https://identitytoolkit.googleapis.com/v1/accounts:signInWithIdp?key=\(TVConfig.apiKey)")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "postBody": String(decoding: formEncoded([("id_token", googleIDToken), ("providerId", "google.com")]), as: UTF8.self),
            "requestUri": "http://localhost",
            "returnSecureToken": true,
        ])
        let json = try await HTTPClient.shared.json(request)
        guard let uid = json.value["localId"] as? String,
              let idToken = json.value["idToken"] as? String,
              let refresh = json.value["refreshToken"] as? String else {
            throw TVError.message("Firebase did not return a session.")
        }
        return FirebaseSession(
            uid: uid, email: json.value["email"] as? String ?? "",
            displayName: json.value["displayName"] as? String ?? "",
            idToken: idToken, refreshToken: refresh,
            expiresAt: Date().addingTimeInterval(seconds(json.value["expiresIn"]))
        )
    }

    static func refresh(_ session: FirebaseSession) async throws -> FirebaseSession {
        var request = URLRequest(url: URL(string: "https://securetoken.googleapis.com/v1/token?key=\(TVConfig.apiKey)")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = formEncoded([("grant_type", "refresh_token"), ("refresh_token", session.refreshToken)])
        let json = try await HTTPClient.shared.json(request)
        guard let token = json.value["id_token"] as? String else { throw TVError.message("Firebase could not refresh the session.") }
        var next = session
        next.idToken = token
        next.refreshToken = json.value["refresh_token"] as? String ?? session.refreshToken
        next.expiresAt = Date().addingTimeInterval(seconds(json.value["expires_in"]))
        return next
    }

    static func seconds(_ value: Any?) -> TimeInterval {
        if let value = value as? String, let parsed = Double(value) { return parsed }
        return value as? TimeInterval ?? 3600
    }

    private static func formEncoded(_ values: [(String, String)]) -> Data {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        let text = values.map {
            "\($0.0.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")=\($0.1.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")"
        }.joined(separator: "&")
        return Data(text.utf8)
    }
}
