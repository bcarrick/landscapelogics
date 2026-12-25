#if os(macOS)
// Apple Maps snapshots for Property Capture, rendered in a helper process (landscapelogics-snapshot).
//
// MapKit's snapshot renderer can hit a Metal assertion and abort the whole process, for example when
// GPU memory runs short after many snapshots while the app's own 3D view is busy. An abort can't be
// caught, so the snapshots run in a separate process: if it dies, the capture restarts it and goes
// on, and the app keeps running. The helper is also recycled every so often so nothing accumulates.

import AppKit
import Foundation
import ImageIO
import MapKit
import UniformTypeIdentifiers

public struct SnapshotRequest: Codable, Sendable {
    public enum Kind: String, Codable, Sendable { case camera, region, lookAround }
    public var id = 0
    public var kind: Kind
    public var lat: Double
    public var lon: Double
    /// Size in points; the image is rendered at the screen's scale.
    public var width: Double
    public var height: Double
    /// camera: distance from the target, MapKit pitch (off straight down) and heading.
    public var distance: Double?
    public var pitch: Double?
    public var heading: Double?
    /// region: meters square.
    public var spanM: Double?
    /// realistic (3D), satellite or map.
    public var style = "realistic"
    /// Where to write the JPEG; nil to only measure.
    public var out: String?
    /// [lat, lon] points to locate in the image (in points).
    public var probes: [[Double]] = []

    public init(kind: Kind, lat: Double, lon: Double, width: Double, height: Double) {
        self.kind = kind; self.lat = lat; self.lon = lon; self.width = width; self.height = height
    }
}

public struct SnapshotResult: Codable, Sendable {
    public var id: Int
    public var ok: Bool
    public var error: String?
    /// Look Around has no imagery here.
    public var noScene = false
    /// Image positions of the request's probes, in points.
    public var points: [[Double]] = []
    public init(id: Int, ok: Bool, error: String? = nil) { self.id = id; self.ok = ok; self.error = error }
}

/// Renders one snapshot in this process. The helper runs this; the app uses it directly only when the
/// helper isn't available.
@MainActor
public enum SnapshotRenderer {
    public static func render(_ r: SnapshotRequest) async -> SnapshotResult {
        var res = SnapshotResult(id: r.id, ok: false)
        let center = CLLocationCoordinate2D(latitude: r.lat, longitude: r.lon)
        let size = CGSize(width: r.width, height: r.height)
        do {
            let image: NSImage
            switch r.kind {
            case .camera, .region:
                let o = MKMapSnapshotter.Options()
                o.size = size
                switch r.style {
                case "map":
                    o.preferredConfiguration = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .default)
                    o.appearance = NSAppearance(named: .aqua)
                case "satellite": o.preferredConfiguration = MKImageryMapConfiguration(elevationStyle: .flat)
                default: o.preferredConfiguration = MKImageryMapConfiguration(elevationStyle: .realistic)
                }
                if r.kind == .camera {
                    o.camera = MKMapCamera(lookingAtCenter: center, fromDistance: r.distance ?? 300, pitch: r.pitch ?? 0, heading: r.heading ?? 0)
                } else {
                    let span = r.spanM ?? 100
                    o.region = MKCoordinateRegion(center: center, latitudinalMeters: span, longitudinalMeters: span)
                }
                let snap = try await MKMapSnapshotter(options: o).start()
                res.points = r.probes.map { p in
                    let pt = snap.point(for: CLLocationCoordinate2D(latitude: p[0], longitude: p[1]))
                    return [Double(pt.x), Double(pt.y)]
                }
                image = snap.image
            case .lookAround:
                var scene: MKLookAroundScene?
                for attempt in 0..<3 {
                    do { scene = try await MKLookAroundSceneRequest(coordinate: center).scene; break } catch {
                        if (error as? MKError)?.code == .loadingThrottled, attempt < 2 { try await Task.sleep(nanoseconds: 2_000_000_000); continue }
                        break
                    }
                }
                guard let scene else { res.noScene = true; return res }
                let o = MKLookAroundSnapshotter.Options()
                o.size = size
                o.pointOfInterestFilter = .excludingAll
                image = try await MKLookAroundSnapshotter(scene: scene, options: o).snapshot.image
            }
            if let out = r.out {
                guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { res.error = "The snapshot was empty."; return res }
                try writeJPEG(cg, to: URL(fileURLWithPath: out))
            }
            res.ok = true
        } catch {
            res.error = error.localizedDescription
        }
        return res
    }

    public static func writeJPEG(_ img: CGImage, to url: URL, quality: Double = 0.9) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { throw ToolError("Couldn't write \(url.lastPathComponent).") }
        CGImageDestinationAddImage(dest, img, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw ToolError("Couldn't write \(url.lastPathComponent).") }
    }
}

/// Talks to the landscapelogics-snapshot helper: one request at a time, one JSON line each way.
@MainActor
public final class SnapshotHelper {
    /// Requests served before the helper is replaced with a fresh one.
    static let recycleAfter = 40
    /// A snapshot that takes longer than this is treated as hung.
    static let timeout: UInt64 = 90

    let executable: URL?
    private var process: Process?
    private var input: FileHandle?
    private var buffer = Data()
    private var pending: (id: Int, continuation: CheckedContinuation<SnapshotResult?, Never>)?
    private var served = 0
    private var nextID = 1
    /// How many times the helper died or hung and was restarted.
    public private(set) var restarts = 0

    public init(executable: URL? = SnapshotHelper.defaultExecutable) {
        self.executable = executable
    }

    /// In the app bundle's Helpers folder, or next to the running executable (SwiftPM builds and tests).
    public nonisolated static var defaultExecutable: URL? {
        let candidates = [
            Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/landscapelogics-snapshot"),
            Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("landscapelogics-snapshot"),
        ].compactMap { $0 }
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    /// Renders a snapshot, restarting the helper and retrying once if it crashes or hangs.
    public func render(_ request: SnapshotRequest) async -> SnapshotResult {
        guard executable != nil else { return await SnapshotRenderer.render(request) }
        var req = request
        for _ in 0..<2 {
            if served >= Self.recycleAfter { stop() }
            if process?.isRunning != true {
                do { try launch() } catch { return SnapshotResult(id: req.id, ok: false, error: "Couldn't start the map renderer: \(error.localizedDescription)") }
            }
            req.id = nextID
            nextID += 1
            if let result = await send(req) {
                served += 1
                return result
            }
            restarts += 1
            stop()
        }
        return SnapshotResult(id: req.id, ok: false, error: "The map renderer stopped twice on this view.")
    }

    public func stop() {
        finish(nil)
        if let p = process {
            p.terminationHandler = nil
            (p.standardOutput as? Pipe)?.fileHandleForReading.readabilityHandler = nil
            if p.isRunning { p.terminate() }
        }
        try? input?.close()
        process = nil
        input = nil
        buffer = Data()
        served = 0
    }

    private func launch() throws {
        guard let executable else { return }
        // A write to a helper that just died must not kill the app.
        signal(SIGPIPE, SIG_IGN)
        let p = Process()
        p.executableURL = executable
        let stdin = Pipe(), stdout = Pipe()
        p.standardInput = stdin
        p.standardOutput = stdout
        p.standardError = FileHandle.nullDevice
        // Output and exit notices from a helper that was already replaced are ignored: a dead
        // helper's end-of-file can arrive after its successor took a new request.
        stdout.fileHandleForReading.readabilityHandler = { [weak self, weak p] h in
            let data = h.availableData
            Task { @MainActor in if let self, let p, self.process === p { self.received(data) } }
        }
        p.terminationHandler = { [weak self] proc in
            Task { @MainActor in if self?.process === proc { self?.finish(nil) } }
        }
        try p.run()
        process = p
        input = stdin.fileHandleForWriting
    }

    private func send(_ req: SnapshotRequest) async -> SnapshotResult? {
        guard let input, var line = try? JSONEncoder().encode(req) else { return nil }
        line.append(0x0A)
        return await withCheckedContinuation { (c: CheckedContinuation<SnapshotResult?, Never>) in
            pending = (req.id, c)
            do { try input.write(contentsOf: line) } catch { finish(nil); return }
            let id = req.id
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: Self.timeout * 1_000_000_000)
                if self?.pending?.id == id { self?.finish(nil) }
            }
        }
    }

    private func received(_ data: Data) {
        guard !data.isEmpty else { finish(nil); return }
        buffer.append(data)
        while let nl = buffer.firstIndex(of: 0x0A) {
            let line = buffer[buffer.startIndex..<nl]
            buffer = Data(buffer[buffer.index(after: nl)...])
            if let r = try? JSONDecoder().decode(SnapshotResult.self, from: line), r.id == pending?.id { finish(r) }
        }
    }

    private func finish(_ result: SnapshotResult?) {
        guard let p = pending else { return }
        pending = nil
        p.continuation.resume(returning: result)
    }
}
#endif
