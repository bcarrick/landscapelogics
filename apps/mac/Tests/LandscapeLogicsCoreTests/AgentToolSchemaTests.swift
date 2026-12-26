import Foundation
import Testing
@testable import LandscapeLogicsCore

// The Mac connector offers the tools in LandscapeLogicsConnector/ToolSchemas.swift; this checks that the Mac code actually
// reads every option offered there, so an assistant is never told about an option that does nothing. Tools that need
// the app (rendering, export, files) run in LandscapeLogicsApp/AgentHost.swift and are checked inside their own handler;
// the rest run in LandscapeLogicsCore/Agent/AgentTools.swift. (scripts/check-tool-schemas.mjs compares the list with the
// web connector's.)
@Suite struct AgentToolSchemaTests {
    static let sources = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Sources")

    /// App-side tools and the AgentHost functions that read their options.
    static let appHandlers: [String: [String]] = [
        "new_project": ["newProject"],
        "load_lot_from_address": ["loadLot"],
        "save_project": ["save"],
        "export_ar": ["exportAR"],
        "render_plan": ["renderPlan", "size"],
        "render_3d": ["render3D", "size"],
        "compare_view": ["compareView", "view"],
        "ground_point": ["groundPoint", "view"],
        "undo": ["perform"],
    ]

    func source(_ path: String) throws -> String {
        try String(contentsOf: Self.sources.appendingPathComponent(path), encoding: .utf8)
    }

    func tools() throws -> [[String: Any]] {
        let swift = try source("LandscapeLogicsConnector/ToolSchemas.swift")
        let start = try #require(swift.range(of: "#\"\"\"\n")).upperBound
        let end = try #require(swift.range(of: "\n\"\"\"#")).lowerBound
        let json = try JSONSerialization.jsonObject(with: Data(swift[start..<end].utf8)) as! [String: Any]
        return json["tools"] as! [[String: Any]]
    }

    /// The text of a function in AgentHost.swift, up to the next function or section.
    func body(of name: String, in host: String) throws -> String {
        let start = try #require(host.range(of: "func \(name)("), "AgentHost.swift has no func \(name)")
        let rest = host[start.upperBound...]
        let ends = ["\n    private static func ", "\n    static func ", "\n    // MARK:"].compactMap { rest.range(of: $0)?.lowerBound }
        return String(rest[..<(ends.min() ?? rest.endIndex)])
    }

    /// Option names in a JSON schema, including those of nested objects (e.g. shape.rect.width).
    func options(_ schema: [String: Any]) -> [String] {
        (schema["properties"] as? [String: Any] ?? [:]).flatMap { key, value -> [String] in
            [key] + options(value as? [String: Any] ?? [:])
        }
    }

    @Test func everyToolIsHandled() throws {
        let host = try source("LandscapeLogicsApp/AgentHost.swift")
        for tool in try tools() {
            let name = tool["name"] as! String
            let inApp = Self.appHandlers[name] != nil && (host.contains("case \"\(name)\"") || host.contains("tool == \"\(name)\""))
            #expect(inApp || AgentTools.names.contains(name), "\(name) isn't handled by AgentHost or AgentTools")
        }
    }

    @Test func everyOfferedOptionIsRead() throws {
        let host = try source("LandscapeLogicsApp/AgentHost.swift") + "\n" + source("LandscapeLogicsApp/PhotoCheck.swift")
        let core = try source("LandscapeLogicsCore/Agent/AgentTools.swift")
        for tool in try tools() {
            let name = tool["name"] as! String
            let code = try Self.appHandlers[name].map { try $0.map { try body(of: $0, in: host) }.joined(separator: "\n") } ?? core
            for option in options(tool["inputSchema"] as? [String: Any] ?? [:]) {
                #expect(code.contains("\"\(option)\""), "\(name) offers \(option), but its code never reads it")
            }
        }
    }
}
