import Foundation
import Testing
@testable import LandscapeLogicsCore

@Suite struct DesktopSignInConfigTests {
    private func bundle(withSecret secret: String?) throws -> Bundle {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cfg-\(UUID().uuidString).bundle")
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        var plist: [String: Any] = ["CFBundleIdentifier": "test.cfg"]
        if let secret { plist[CloudConfig.desktopClientSecretInfoKey] = secret }
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: dir.appendingPathComponent("Contents/Info.plist"))
        return try #require(Bundle(path: dir.path))
    }

    @Test func theClientIDIsLandscapeLogics() {
        #expect(CloudConfig.desktopClientID == "604835957340-duj7dean02o98b4oldabsbt021hib1j3.apps.googleusercontent.com")
    }

    @Test func noSecretMeansNotConfigured() throws {
        #expect(CloudConfig.desktopClientSecret(environment: [:], bundle: try bundle(withSecret: nil)) == "")
        #expect(CloudError.notConfigured.localizedDescription.contains("isn’t configured"))
    }

    @Test func theEnvironmentVariableSuppliesTheSecret() throws {
        let env = [CloudConfig.desktopClientSecretEnvironmentKey: " s3cret\n"]
        #expect(CloudConfig.desktopClientSecret(environment: env, bundle: try bundle(withSecret: nil)) == "s3cret")
    }

    @Test func theInfoPlistWinsOverTheEnvironment() throws {
        let env = [CloudConfig.desktopClientSecretEnvironmentKey: "from-env"]
        #expect(CloudConfig.desktopClientSecret(environment: env, bundle: try bundle(withSecret: "from-plist")) == "from-plist")
    }

    @Test func theAuthURLAndTokenExchangeUseTheClientAndTheInjectedSecret() async throws {
        let pkce = PKCE(verifier: "v")
        let url = DesktopOAuth.authURL(clientID: CloudConfig.desktopClientID, pkce: pkce, state: "st", redirectURI: "http://127.0.0.1:1/")
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        #expect(items.first { $0.name == "client_id" }?.value == CloudConfig.desktopClientID)
        let http = RecordingHTTP()
        _ = try await DesktopOAuth.exchange(code: "c", pkce: pkce, redirectURI: "http://127.0.0.1:1/", clientID: CloudConfig.desktopClientID,
                                            clientSecret: "injected-secret", http: http)
        let body = String(decoding: http.request?.httpBody ?? Data(), as: UTF8.self)
        #expect(body.contains("client_id=\(CloudConfig.desktopClientID)") && body.contains("client_secret=injected-secret"))
    }
}

private final class RecordingHTTP: CloudHTTP, @unchecked Sendable {
    var request: URLRequest?
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        self.request = request
        return (Data(#"{"id_token":"i","access_token":"a"}"#.utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }
}
