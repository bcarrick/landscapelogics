// A one-time HTTP listener on a free loopback port for Google's sign-in redirect (OAuth for installed apps, RFC 8252).
// Landscape Logics for Windows does the same in apps/winui/LandscapeLogics.WinUI/Services/OAuthLoopback.cs.

import Foundation
import Network

public final class LoopbackRedirect: @unchecked Sendable {
    private let queue = DispatchQueue(label: "app.landscapelogics.native.loopback-redirect")
    // Touched only on `queue`.
    private var listener: NWListener?
    private var continuation: CheckedContinuation<[String: String], Error>?
    private var result: Result<[String: String], Error>?

    static let page = """
    <!doctype html><meta charset="utf-8"><title>Landscape Logics</title>\
    <body style="font-family:system-ui,sans-serif;text-align:center;padding:4em;color:#1f2a1f">\
    <h2>Back to Landscape Logics</h2><p>You can close this tab and return to the app.</p></body>
    """

    public init() {}

    /// Starts listening on 127.0.0.1 and returns the redirect URI to give Google (http://127.0.0.1:<port>).
    public func start() async throws -> String {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let listener: NWListener
        do {
            listener = try NWListener(using: parameters)
        } catch {
            throw CloudError.network("Couldn’t start sign-in: \(error.localizedDescription)")
        }
        let once = Once()
        let port: UInt16 = try await withCheckedThrowingContinuation { cont in
            listener.stateUpdateHandler = { [weak listener] state in
                switch state {
                case .ready: once.run { cont.resume(returning: listener?.port?.rawValue ?? 0) }
                case .failed(let error): once.run { cont.resume(throwing: CloudError.network("Couldn’t start sign-in: \(error.localizedDescription)")) }
                case .cancelled: once.run { cont.resume(throwing: CloudError.interrupted) }
                default: break
                }
            }
            listener.newConnectionHandler = { [weak self] connection in self?.handle(connection) }
            queue.async { self.listener = listener }
            listener.start(queue: queue)
        }
        return "http://127.0.0.1:\(port)"
    }

    /// Waits for the redirect's query (code and state, or error). Throws CloudError.timedOut, or CancellationError
    /// after cancel().
    public func waitForRedirect(timeout: TimeInterval) async throws -> [String: String] {
        queue.asyncAfter(deadline: .now() + timeout) { [weak self] in self?.finish(.failure(CloudError.timedOut)) }
        return try await withCheckedThrowingContinuation { cont in
            queue.async {
                if let result = self.result {
                    cont.resume(with: result)
                } else {
                    self.continuation = cont
                }
            }
        }
    }

    /// Stops waiting (the person pressed Cancel in the app).
    public func cancel() {
        queue.async { self.finish(.failure(CancellationError())) }
    }

    // MARK: - On `queue`

    private func finish(_ result: Result<[String: String], Error>) {
        guard self.result == nil else { return }
        self.result = result
        listener?.cancel()
        listener = nil
        if let continuation {
            self.continuation = nil
            continuation.resume(with: result)
        }
    }

    private func handle(_ connection: NWConnection) {
        connection.start(queue: queue)
        receive(connection, buffer: Data())
    }

    private func receive(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            var buffer = buffer
            if let data { buffer.append(data) }
            let headersDone = buffer.range(of: Data("\r\n\r\n".utf8)) != nil
            if !headersDone && !isComplete && error == nil && buffer.count < 16_384 {
                self.receive(connection, buffer: buffer)
                return
            }
            self.respond(to: connection, request: String(decoding: buffer, as: UTF8.self))
        }
    }

    private func respond(to connection: NWConnection, request: String) {
        let query = Self.redirectQuery(fromRequest: request)
        let isRedirect = query?["code"] != nil || query?["error"] != nil
        let body = isRedirect ? Self.page : ""
        let status = isRedirect ? "200 OK" : "404 Not Found"
        let response = "HTTP/1.1 \(status)\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
        connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in connection.cancel() })
        // Anything else (the browser asking for /favicon.ico, say) is answered and ignored.
        if isRedirect, let query { finish(.success(query)) }
    }

    /// The query of an HTTP GET request ("GET /?code=…&state=… HTTP/1.1"), percent-decoded; nil for anything else.
    public static func redirectQuery(fromRequest text: String) -> [String: String]? {
        guard let line = text.components(separatedBy: "\r\n").first else { return nil }
        let parts = line.split(separator: " ")
        guard parts.count >= 2, parts[0] == "GET", let components = URLComponents(string: "http://127.0.0.1" + parts[1]) else { return nil }
        var query: [String: String] = [:]
        for item in components.queryItems ?? [] { query[item.name] = item.value ?? "" }
        return query
    }
}

/// Runs its closure the first time only (thread-safe).
private final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    func run(_ body: () -> Void) {
        lock.lock()
        let first = !done
        done = true
        lock.unlock()
        if first { body() }
    }
}
