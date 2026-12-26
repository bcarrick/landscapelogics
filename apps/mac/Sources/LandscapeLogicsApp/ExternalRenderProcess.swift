import Foundation
import LandscapeLogicsCore

@MainActor
enum ExternalRenderProcess {
    nonisolated static let blender = URL(fileURLWithPath: "/Applications/Blender.app/Contents/MacOS/Blender")

    static func run(_ executable: URL, arguments: [String], logAt logURL: URL) async throws {
        guard FileManager.default.isExecutableFile(atPath: executable.path) else {
            throw ToolError("Couldn’t find \(executable.lastPathComponent).")
        }
        try Task.checkCancellation()
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        try Data().write(to: logURL)
        let log = try FileHandle(forWritingTo: logURL)
        defer { try? log.close() }
        process.standardOutput = log
        process.standardError = log
        try await withTaskCancellationHandler(operation: {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                process.terminationHandler = { _ in continuation.resume() }
                do { try process.run() } catch { continuation.resume(throwing: error) }
                if Task.isCancelled, process.isRunning { process.terminate() }
            }
        }, onCancel: {
            if process.isRunning { process.terminate() }
        })
        try Task.checkCancellation()
        guard process.terminationStatus == 0 else {
            let text = (try? String(contentsOf: logURL, encoding: .utf8)) ?? ""
            let lines = text.split(whereSeparator: \.isNewline)
            let diagnostics = lines.filter { $0.localizedCaseInsensitiveContains("error") || $0.localizedCaseInsensitiveContains("unavailable") }
            let message = (diagnostics.isEmpty ? lines : diagnostics).suffix(4).joined(separator: "\n")
            throw ToolError(message.isEmpty ? "\(executable.lastPathComponent) exited with code \(process.terminationStatus)." : message)
        }
    }

    static func runBlender(_ executable: URL, script: URL, arguments: [String], directory: URL) async throws {
        try await run(executable, arguments: [
            "--background", "--factory-startup", "--disable-autoexec", "--threads",
            String(max(2, min(12, ProcessInfo.processInfo.processorCount))),
            "--python-exit-code", "5", "--python", script.path, "--"
        ] + arguments, logAt: directory.appendingPathComponent("blender.log"))
    }
}
