import Foundation
import GroundworkCore
@testable import ShowroomKit

/// Answers requests from a closure and remembers them, so no test touches the network.
final class FakeHTTP: CloudHTTP, @unchecked Sendable {
    typealias Reply = (status: Int, body: Any)
    private let lock = NSLock()
    private var log: [URLRequest] = []
    private let answer: @Sendable (URLRequest) async throws -> Reply
    init(_ answer: @escaping @Sendable (URLRequest) async throws -> Reply) { self.answer = answer }
    var requests: [URLRequest] { lock.withLock { log } }
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        lock.withLock { log.append(request) }
        let r = try await answer(request)
        let data = try r.body as? Data ?? JSONSerialization.data(withJSONObject: r.body)
        return (data, HTTPURLResponse(url: request.url!, statusCode: r.status, httpVersion: nil, headerFields: nil)!)
    }
}

/// Replies in order, one per request.
final class Script: @unchecked Sendable {
    private let lock = NSLock()
    private var left: [FakeHTTP.Reply]
    init(_ r: [FakeHTTP.Reply]) { left = r }
    func next() -> FakeHTTP.Reply { lock.withLock { left.isEmpty ? (500, [:]) : left.removeFirst() } }
}

final class Box<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var v: T
    init(_ v: T) { self.v = v }
    var value: T { get { lock.withLock { v } } set { lock.withLock { v = newValue } } }
}

/// A value the way Firestore's REST API writes it.
func fs(_ v: Any) -> [String: Any] {
    switch v {
    case let b as Bool: ["booleanValue": b]
    case let i as Int: ["integerValue": "\(i)"]
    case let d as Double: ["doubleValue": d]
    case let s as String: ["stringValue": s]
    case let a as [Any]: ["arrayValue": ["values": a.map(fs)]]
    case let m as [String: Any]: ["mapValue": ["fields": m.mapValues(fs)]]
    default: ["nullValue": NSNull()]
    }
}
func doc(_ id: String, _ fields: [String: Any]) -> [String: Any] { ["name": "projects/landscape-logics/databases/(default)/documents/x/\(id)", "fields": fields.mapValues(fs)] }

func session(_ uid: String = "u1", email: String = "crew@example.com", expiresIn: TimeInterval = 3600) -> FirebaseSession {
    FirebaseSession(uid: uid, email: email, emailVerified: true, idToken: "id-\(uid)", refreshToken: "refresh-\(uid)", expiresAt: Date().addingTimeInterval(expiresIn))
}

let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../mac/Tests/GroundworkCoreTests/Fixtures").standardizedFileURL
func sample() throws -> Project { try Project.decode(Data(contentsOf: fixtures.appendingPathComponent("Sample-Backyard.groundwork.json"))) }
