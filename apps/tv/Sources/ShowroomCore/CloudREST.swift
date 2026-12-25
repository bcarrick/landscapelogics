import Foundation

public enum FirestoreREST {
    public static let base = "https://firestore.googleapis.com/v1/projects/\(TVCloudConfig.projectID)/databases/(default)/documents"

    public static func url(_ path: String) -> URL {
        let allowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/?#"))
        let encoded = path.split(separator: "/").map { String($0).addingPercentEncoding(withAllowedCharacters: allowed) ?? String($0) }
        return URL(string: base + "/" + encoded.joined(separator: "/"))!
    }

    public static func getDocument(_ path: String, token: String, session: URLSession = .shared) async throws -> FirestoreDocument? {
        var request = URLRequest(url: url(path))
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        do {
            let json = try await sendJSON(request, session: session)
            return document(json)
        } catch CloudAPIError.http(404, _) { return nil }
    }

    public static func listDocuments(_ path: String, token: String, session: URLSession = .shared) async throws -> [FirestoreDocument] {
        var result: [FirestoreDocument] = []
        var page: String?
        repeat {
            var components = URLComponents(url: url(path), resolvingAgainstBaseURL: false)!
            components.queryItems = [URLQueryItem(name: "pageSize", value: "300")]
                + (page.map { [URLQueryItem(name: "pageToken", value: $0)] } ?? [])
            var request = URLRequest(url: components.url!)
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            let json = try await sendJSON(request, session: session)
            result += (json["documents"] as? [[String: Any]] ?? []).compactMap(document)
            page = json["nextPageToken"] as? String
        } while page != nil
        return result
    }

    public static func queryOwnerShares(uid: String, token: String, session: URLSession = .shared) async throws -> [FirestoreDocument] {
        let filter: [String: Any] = ["fieldFilter": [
            "field": ["fieldPath": "ownerUid"], "op": "EQUAL", "value": ["stringValue": uid]
        ]]
        let body: [String: Any] = ["structuredQuery": [
            "from": [["collectionId": "shares"]], "where": filter, "limit": 100
        ]]
        var request = URLRequest(url: URL(string: base + ":runQuery")!)
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await send(request, session: session)
        guard (200..<300).contains(response.statusCode) else { throw httpError(data, response) }
        let rows = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] ?? []
        return rows.compactMap { row in (row["document"] as? [String: Any]).flatMap(document) }
    }

    private static func document(_ raw: [String: Any]) -> FirestoreDocument? {
        guard let name = raw["name"] as? String, let id = name.split(separator: "/").last.map(String.init) else { return nil }
        let fields = raw["fields"] as? [String: Any] ?? [:]
        return FirestoreDocument(id: id, fields: fields.compactMapValues(FirestoreValue.decode))
    }
}

public enum FirebaseStorageREST {
    private static let base = "https://firebasestorage.googleapis.com/v0/b/\(TVCloudConfig.storageBucket)/o"

    public static func listImages(uid: String, projectID: String, token: String, session: URLSession = .shared) async throws -> [ShowroomMedia] {
        guard FieldVisitCard.safeSegment(uid), FieldVisitCard.safeSegment(projectID) else { return [] }
        let prefix = "users/\(uid)/media/\(projectID)/"
        var result: [ShowroomMedia] = []
        var page: String?
        repeat {
            var components = URLComponents(string: base)!
            components.queryItems = [URLQueryItem(name: "prefix", value: prefix), URLQueryItem(name: "maxResults", value: "100")]
                + (page.map { [URLQueryItem(name: "pageToken", value: $0)] } ?? [])
            var request = URLRequest(url: components.url!)
            request.setValue("Firebase \(token)", forHTTPHeaderField: "Authorization")
            let json = try await sendJSON(request, session: session)
            for object in json["items"] as? [[String: Any]] ?? [] {
                guard let path = object["name"] as? String, path.hasPrefix(prefix),
                      let id = path.split(separator: "/").last.map(String.init), FieldVisitCard.safeSegment(id) else { continue }
                var metadataRequest = URLRequest(url: objectURL(path))
                metadataRequest.setValue("Firebase \(token)", forHTTPHeaderField: "Authorization")
                guard let meta = try? await sendJSON(metadataRequest, session: session) else { continue }
                let custom = meta["metadata"] as? [String: String] ?? [:]
                let kind = custom["kind"] ?? "image"
                guard kind == "photo" || kind == "image", let contentType = meta["contentType"] as? String,
                      contentType.hasPrefix("image/") else { continue }
                result.append(ShowroomMedia(id: id, projectID: projectID, name: custom["name"] ?? id, kind: kind,
                                            contentType: contentType, created: Double(custom["created"] ?? "0") ?? 0))
            }
            page = json["nextPageToken"] as? String
        } while page != nil
        return result.sorted { $0.created > $1.created }
    }

    public static func download(_ media: ShowroomMedia, uid: String, token: String, session: URLSession = .shared) async throws -> Data {
        let path = "users/\(uid)/media/\(media.projectID)/\(media.id)"
        var request = URLRequest(url: objectURL(path, media: true))
        request.setValue("Firebase \(token)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await send(request, session: session)
        guard (200..<300).contains(response.statusCode) else { throw httpError(data, response) }
        guard data.count <= 40_000_000 else { throw CloudAPIError.http(413, "This image is too large to display on Apple TV.") }
        return data
    }

    private static func objectURL(_ path: String, media: Bool = false) -> URL {
        let encoded = path.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-._~"))) ?? path
        return URL(string: "\(base)/\(encoded)\(media ? "?alt=media" : "")")!
    }
}

public enum AppCheckREST {
    /// Firebase App Check must be configured for the app in Firebase Console before AI calls are enabled.
    /// The debug-token exchange is deliberately dev-only and uses a per-install token held in Keychain.
    public static func limitedUseDebugToken(appID: String = TVCloudConfig.firebaseAppID,
                                            debugToken: String = TVCloudConfig.appCheckDebugToken,
                                            session: URLSession = .shared) async throws -> String {
        guard !appID.isEmpty, !debugToken.isEmpty else { throw CloudAPIError.network("App Check is not configured for this Apple TV app.") }
        let url = URL(string: "https://firebaseappcheck.googleapis.com/v1/projects/604835957340/apps/\(appID):exchangeDebugToken?key=\(TVCloudConfig.firebaseAPIKey)")!
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["debugToken": debugToken, "limitedUse": true])
        let json = try await sendJSON(request, session: session)
        guard let token = json["token"] as? String, !token.isEmpty else { throw CloudAPIError.invalidResponse }
        return token
    }
}

private func send(_ request: URLRequest, session: URLSession) async throws -> (Data, HTTPURLResponse) {
    let data: Data
    let response: URLResponse
    do { (data, response) = try await session.data(for: request) }
    catch { throw CloudAPIError.network("Could not reach Firebase: \(error.localizedDescription)") }
    guard let http = response as? HTTPURLResponse else { throw CloudAPIError.invalidResponse }
    return (data, http)
}

private func httpError(_ data: Data, _ response: HTTPURLResponse) -> CloudAPIError {
    let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    let message = ((json["error"] as? [String: Any])?["message"] as? String) ?? HTTPURLResponse.localizedString(forStatusCode: response.statusCode)
    return .http(response.statusCode, String(message.prefix(500)))
}
