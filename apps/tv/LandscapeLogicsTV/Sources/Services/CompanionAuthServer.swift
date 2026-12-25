import Foundation
import LLTVCore
import Network

/// Zero-typing LAN Companion QR Sign-In Server on Apple TV.
/// Spins up a lightweight local HTTP server so a designer can scan an on-screen QR code with their iPhone,
/// sign into `landscape-logics` on their phone (or hand off a Google ID token / Firebase refresh token),
/// and authenticate the Apple TV with zero TV keyboard input.
final class CompanionAuthServer: @unchecked Sendable {
    enum HandoffPayload: Sendable {
        case googleIDToken(String)
        case firebaseRefreshToken(String)
    }

    private let queue = DispatchQueue(label: "com.brettcarrick.landscapelogics.tv.gemini.companion")
    private var listener: NWListener?
    private var pairingCode: String = ""
    private var onToken: (@Sendable (HandoffPayload) -> Void)?

    private(set) var pairingURL: String?
    private(set) var activeCode: String = ""

    func start(onToken: @escaping @Sendable (HandoffPayload) -> Void) throws -> (url: String, code: String) {
        stop()
        let code = String(format: "%06d", Int.random(in: 100_000...999_999))
        self.pairingCode = code
        self.activeCode = code
        self.onToken = onToken

        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        let listener = try NWListener(using: params, on: .any)
        self.listener = listener

        let portBox = LockedBox<UInt16?>(nil)
        let semaphore = DispatchSemaphore(value: 0)

        listener.stateUpdateHandler = { state in
            switch state {
            case .ready:
                portBox.set(listener.port?.rawValue)
                semaphore.signal()
            case .failed, .cancelled:
                semaphore.signal()
            default:
                break
            }
        }

        listener.newConnectionHandler = { [weak self] conn in
            self?.handle(connection: conn)
        }
        listener.start(queue: queue)
        _ = semaphore.wait(timeout: .now() + 2.0)

        let port = portBox.get() ?? 8765
        let host = Self.localIPv4Address() ?? "apple-tv.local"
        let url = "http://\(host):\(port)/pair?code=\(code)"
        self.pairingURL = url
        return (url, code)
    }

    func stop() {
        listener?.cancel()
        listener = nil
        pairingURL = nil
    }

    private func handle(connection: NWConnection) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, _, _ in
            guard let self, let data, let raw = String(data: data, encoding: .utf8) else {
                connection.cancel()
                return
            }
            let lines = raw.components(separatedBy: "\r\n")
            let requestLine = lines.first ?? ""
            let parts = requestLine.split(separator: " ")
            let method = parts.first.map(String.init) ?? "GET"
            let path = parts.dropFirst().first.map(String.init) ?? "/"

            if method == "POST", path.hasPrefix("/complete") {
                let body = raw.components(separatedBy: "\r\n\r\n").dropFirst().joined(separator: "\r\n\r\n")
                if let json = (try? JSONSerialization.jsonObject(with: Data(body.utf8))) as? [String: Any],
                   let code = json["code"] as? String,
                   code == self.pairingCode {
                    if let idToken = json["googleIdToken"] as? String, !idToken.isEmpty {
                        self.sendHTTP(connection, status: "200 OK", contentType: "application/json", body: "{\"ok\":true}")
                        self.onToken?(.googleIDToken(idToken))
                        return
                    }
                    if let refresh = json["refreshToken"] as? String, !refresh.isEmpty {
                        self.sendHTTP(connection, status: "200 OK", contentType: "application/json", body: "{\"ok\":true}")
                        self.onToken?(.firebaseRefreshToken(refresh))
                        return
                    }
                }
                self.sendHTTP(connection, status: "400 Bad Request", contentType: "application/json", body: "{\"error\":\"Invalid pairing code or token\"}")
                return
            }

            // Serve clean mobile companion sign-in page
            let html = Self.companionHTML(code: self.pairingCode)
            self.sendHTTP(connection, status: "200 OK", contentType: "text/html; charset=utf-8", body: html)
        }
    }

    private func sendHTTP(_ connection: NWConnection, status: String, contentType: String, body: String) {
        let bodyData = Data(body.utf8)
        let header = "HTTP/1.1 \(status)\r\nContent-Type: \(contentType)\r\nContent-Length: \(bodyData.count)\r\nConnection: close\r\n\r\n"
        var payload = Data(header.utf8)
        payload.append(bodyData)
        connection.send(content: payload, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    private static func companionHTML(code: String) -> String {
        """
        <!doctype html>
        <html lang="en">
        <head>
          <meta charset="utf-8" />
          <meta name="viewport" content="width=device-width,initial-scale=1" />
          <title>Sign in to LL TV (Gemini)</title>
          <style>
            body { margin:0; font-family:-apple-system,BlinkMacSystemFont,sans-serif; background:#0E1413; color:#F2F5F4; display:flex; align-items:center; justify-content:center; min-height:100vh; padding:24px; box-sizing:border-box; }
            .card { max-width:440px; width:100%; background:#18211E; border:1px solid rgba(166,203,176,0.25); border-radius:22px; padding:28px; box-shadow:0 24px 60px rgba(0,0,0,0.5); }
            h1 { margin:0 0 6px; font-size:22px; }
            p { color:#A5B0AC; font-size:14px; line-height:1.5; }
            .code { font-family:ui-monospace,monospace; letter-spacing:4px; font-size:24px; font-weight:700; color:#B6F23A; background:#0E2A22; padding:10px 14px; border-radius:12px; display:inline-block; margin:8px 0 18px; }
            textarea { width:100%; min-height:92px; border-radius:12px; border:1px solid rgba(255,255,255,0.18); background:#0E1413; color:#fff; padding:12px; box-sizing:border-box; font-family:ui-monospace,monospace; font-size:12px; }
            button { margin-top:14px; width:100%; padding:14px; border-radius:14px; border:0; background:linear-gradient(135deg,#B6F23A,#19C37D,#0B9FC4); color:#0E2A22; font-weight:700; font-size:16px; cursor:pointer; }
            #msg { margin-top:14px; font-size:14px; }
          </style>
        </head>
        <body>
          <div class="card">
            <h1>Landscape Logics · Apple TV</h1>
            <p>Pairing code for <strong>LL TV (Gemini)</strong>:</p>
            <div class="code">\(code)</div>
            <p>Paste your Firebase refresh token or Google ID token from Landscape Logics to connect this Apple TV immediately:</p>
            <textarea id="tok" placeholder="Paste Firebase refresh token or Google ID token..."></textarea>
            <button onclick="send()">Connect Apple TV</button>
            <div id="msg"></div>
          </div>
          <script>
            async function send() {
              const v = document.getElementById('tok').value.trim();
              const msg = document.getElementById('msg');
              if (!v) { msg.textContent = 'Paste a token first.'; return; }
              const isJWT = v.split('.').length === 3 && v.length > 200;
              const body = isJWT ? { code: '\(code)', googleIdToken: v } : { code: '\(code)', refreshToken: v };
              const res = await fetch('/complete', { method:'POST', headers:{'Content-Type':'application/json'}, body:JSON.stringify(body) });
              msg.textContent = res.ok ? 'Connected! Look back at your Apple TV.' : 'Could not pair. Check the code and token.';
            }
          </script>
        </body>
        </html>
        """
    }

    static func localIPv4Address() -> String? {
        var address: String?
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }
        for ptr in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let flags = Int32(ptr.pointee.ifa_flags)
            guard (flags & (IFF_UP | IFF_RUNNING)) == (IFF_UP | IFF_RUNNING),
                  (flags & IFF_LOOPBACK) == 0,
                  let sa = ptr.pointee.ifa_addr,
                  sa.pointee.sa_family == UInt8(AF_INET) else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(sa, socklen_t(sa.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                let ip = String(cString: host)
                let name = String(cString: ptr.pointee.ifa_name)
                if name == "en0" || name == "en1" { return ip }
                if address == nil { address = ip }
            }
        }
        return address
    }
}

private final class LockedBox<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: T
    init(_ value: T) { self.value = value }
    func get() -> T { lock.lock(); defer { lock.unlock() }; return value }
    func set(_ next: T) { lock.lock(); defer { lock.unlock() }; value = next }
}
