// USGS lidar for Property Capture.
//
// Two parts:
// - 1 m bare-earth terrain from the USGS 3DEP elevation service, read here (US only).
// - The lidar point cloud, through lidar_analyze.py in a Python environment the app sets up on first
//   use (laspy, numpy, pyproj): building heights and roof planes, trees with heights and crowns,
//   and a point cloud and terrain mesh. The point data is public domain (USGS).

import Foundation

public struct LidarRoofPlane: Codable, Sendable, Equatable {
    public var pitchDeg: Double
    public var pitch12: Double?
    /// Compass direction the plane faces (downhill); nil for flat roofs.
    public var facesDeg: Double?
    public var areaM2: Double
}

public struct LidarBuilding: Codable, Sendable, Equatable {
    /// Ground elevation at the house (meters above the survey's vertical datum).
    public var groundZ: Double
    /// Heights above the ground at the house.
    public var ridgeM: Double
    public var eaveM: Double?
    public var meanRoofM: Double
    public var roofPoints: Int
    public var roofPlanes: [LidarRoofPlane]
}

public struct LidarTree: Codable, Sendable, Equatable {
    public var x: Double
    public var y: Double
    public var heightM: Double
    public var crownRadiusM: Double
    /// Inside the tax parcel's lot lines, when the lot is known.
    public var onLot: Bool?
    /// T1, T2…: the label in context.md, on the numbered aerial and on the tree's photos.
    public var id: String?
}

/// A patch of low vegetation (0.5–3 m): a shrub, a hedge or a group of them.
public struct LidarShrub: Codable, Sendable, Equatable {
    public var x: Double
    public var y: Double
    public var areaM2: Double
    public var heightM: Double
    public var lengthM: Double
    /// S1, S2…: the label in context.md and on the numbered aerial.
    public var id: String?
}

public struct LidarSummary: Codable, Sendable, Equatable {
    public var survey: String
    public var tiles: [String]
    public var radiusM: Double
    public var pointCount: Int
    public var classes: [String: Int]
    public var groundZ: Double
    public var terrainRangeM: Double
    public var building: LidarBuilding?
    public var trees: [LidarTree]
    public var shrubs: [LidarShrub]?
    /// Share of the lot under tree canopy taller than 3 m.
    public var canopyOnLotPercent: Double?
    public var files: [String]
    /// Which survey was used and why, when a newer one was passed over.
    public var notes: [String]?

    /// Labels every tree T1, T2… (on the lot first, then nearest the house) and every shrub patch
    /// S1, S2… (nearest first), and keeps both lists in that order, so the plant table, the numbered
    /// aerial, the tree photos and a returned survey all name the same plant the same way.
    public mutating func assignPlantIDs() {
        func onLot(_ t: LidarTree) -> Bool { t.onLot ?? (hypot(t.x, t.y) < 30) }
        trees.sort { a, b in
            if onLot(a) != onLot(b) { return onLot(a) }
            return hypot(a.x, a.y) < hypot(b.x, b.y)
        }
        for i in trees.indices { trees[i].id = "T\(i + 1)" }
        if var s = shrubs {
            s.sort { hypot($0.x, $0.y) < hypot($1.x, $1.y) }
            for i in s.indices { s[i].id = "S\(i + 1)" }
            shrubs = s
        }
    }
}

public enum LidarHelper {
    static var support: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Landscape Logics for Mac", isDirectory: true)
    }
    static var venv: URL { support.appendingPathComponent("lidar-venv", isDirectory: true) }
    static var python: URL { venv.appendingPathComponent("bin/python") }
    static var cache: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Landscape Logics for Mac/lidar", isDirectory: true)
    }
    /// In the app's Resources folder, or in the package bundle when testing.
    static var script: URL? {
        Bundle.main.url(forResource: "lidar_analyze", withExtension: "py") ?? Bundle.module.url(forResource: "Resources/lidar_analyze", withExtension: "py")
    }

    /// Collects a process's output and splits it into lines, from the pipe's background thread.
    final class LineBuffer: @unchecked Sendable {
        private let lock = NSLock()
        private var partial = Data()
        private(set) var text = ""
        let onLine: ((String) -> Void)?
        init(onLine: ((String) -> Void)?) { self.onLine = onLine }

        func append(_ d: Data, final: Bool = false) {
            lock.lock(); defer { lock.unlock() }
            partial.append(d)
            while let nl = partial.firstIndex(of: 0x0A) {
                let line = String(decoding: partial[partial.startIndex..<nl], as: UTF8.self)
                partial = Data(partial[partial.index(after: nl)...])
                text += line + "\n"
                onLine?(line)
            }
            if final, !partial.isEmpty {
                let line = String(decoding: partial, as: UTF8.self)
                partial = Data()
                text += line
                onLine?(line)
            }
        }

        var all: String { lock.lock(); defer { lock.unlock() }; return text }
    }

    /// Holds the running process so a cancel can stop it.
    final class ProcessBox: @unchecked Sendable {
        private let lock = NSLock()
        private var process: Process?
        private var cancelled = false
        func set(_ p: Process) -> Bool { lock.lock(); defer { lock.unlock() }; process = p; return !cancelled }
        func cancel() {
            lock.lock(); cancelled = true; let p = process; lock.unlock()
            if let p, p.isRunning { p.terminate() }
        }
    }

    /// Runs a command and returns its exit status and combined output. Cancelling the task stops the process.
    static func run(_ exe: URL, _ args: [String], stdin: Data? = nil, onLine: ((String) -> Void)? = nil) async throws -> (Int32, String) {
        let box = ProcessBox()
        let result: (Int32, String) = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { cont in
                let p = Process()
                p.executableURL = exe
                p.arguments = args
                let out = Pipe(), inp = Pipe()
                p.standardOutput = out
                p.standardError = out
                p.standardInput = inp
                let buf = LineBuffer(onLine: onLine)
                out.fileHandleForReading.readabilityHandler = { h in
                    let d = h.availableData
                    if !d.isEmpty { buf.append(d) }
                }
                p.terminationHandler = { proc in
                    out.fileHandleForReading.readabilityHandler = nil
                    buf.append(out.fileHandleForReading.readDataToEndOfFile(), final: true)
                    cont.resume(returning: (proc.terminationStatus, buf.all))
                }
                do {
                    try p.run()
                    if !box.set(p) { p.terminate() }
                    if let stdin { inp.fileHandleForWriting.write(stdin) }
                    try? inp.fileHandleForWriting.close()
                } catch { cont.resume(throwing: error) }
            }
        } onCancel: { box.cancel() }
        try Task.checkCancellation()
        return result
    }

    /// Creates the Python environment with laspy, numpy and pyproj if it isn't there yet.
    public static func ensureEnvironment(progress: @escaping @Sendable (String) -> Void) async throws {
        let fm = FileManager.default
        if fm.isExecutableFile(atPath: python.path),
           let (status, _) = try? await run(python, ["-c", "import laspy, lazrs, numpy, pyproj"]), status == 0 { return }
        guard let sys = ["/usr/bin/python3", "/opt/homebrew/bin/python3", "/usr/local/bin/python3"].first(where: { fm.isExecutableFile(atPath: $0) }) else {
            throw ToolError("Lidar needs Python 3. Install the Xcode Command Line Tools (xcode-select --install) and try again.")
        }
        try fm.createDirectory(at: support, withIntermediateDirectories: true)
        progress("Setting up Python for lidar (one time, about a minute)…")
        var (status, out) = try await run(URL(fileURLWithPath: sys), ["-m", "venv", venv.path])
        guard status == 0 else { throw ToolError("Couldn't create the Python environment: \(out.suffix(300))") }
        (status, out) = try await run(venv.appendingPathComponent("bin/pip"), ["install", "-q", "--disable-pip-version-check", "laspy[lazrs]", "numpy", "pyproj"])
        guard status == 0 else { throw ToolError("Couldn't install the lidar packages: \(out.suffix(300))") }
    }

    /// Runs the analysis for a building and writes its files into `folder/lidar`.
    public static func analyze(lat: Double, lon: Double, radiusM: Double, footprint: [[Double]]?, buildings: [[[Double]]], lot: [[Double]]? = nil, folder: URL,
                               progress: @escaping @Sendable (String) -> Void) async throws -> LidarSummary {
        guard let script else { throw ToolError("The lidar script is missing from the app.") }
        try await ensureEnvironment(progress: progress)
        let input: [String: Any] = ["lat": lat, "lon": lon, "radius": radiusM, "footprint": footprint ?? [], "buildings": buildings, "lot": lot ?? [],
                                    "out": folder.path, "cache": cache.path, "user_agent": "LandscapeLogicsNative/0.1 (landscape design app)"]
        let data = try JSONSerialization.data(withJSONObject: input)
        final class Box: @unchecked Sendable { var result: Data?; var error: String? }
        let box = Box()
        let (status, out) = try await run(python, ["-I", script.path], stdin: data) { line in
            guard let d = line.data(using: .utf8), let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return }
            if let p = obj["progress"] as? String { progress(p) }
            if let e = obj["error"] as? String { box.error = e }
            if let r = obj["result"], let rd = try? JSONSerialization.data(withJSONObject: r) { box.result = rd }
        }
        if let e = box.error { throw ToolError(e) }
        guard status == 0, let r = box.result else { throw ToolError("The lidar analysis stopped: \(out.suffix(400))") }
        return try JSONDecoder().decode(LidarSummary.self, from: r)
    }
}

// MARK: - 1 m terrain (USGS 3DEP)

extension GIS {
    /// Bare-earth elevation from the USGS 3DEP service on an nx × ny grid over a square around a point
    /// (row 0 to the south). US only; nil elsewhere or on failure.
    public static func fetch3DEP(lat: Double, lon: Double, sizeM: Double, n: Int) async -> [Float]? {
        await fetch3DEPDetailed(lat: lat, lon: lon, sizeM: sizeM, n: n).grid
    }

    /// Same as `fetch3DEP`, keeping the HTTP status, endpoint and error of every attempt.
    public static func fetch3DEPDetailed(lat: Double, lon: Double, sizeM: Double, n: Int) async -> (grid: [Float]?, url: String, status: Int?, error: String?) {
        let dLat = sizeM / 2 / 111_320, dLon = sizeM / 2 / (111_320 * cos(lat * .pi / 180))
        var c = URLComponents(string: "https://elevation.nationalmap.gov/arcgis/rest/services/3DEPElevation/ImageServer/exportImage")!
        c.queryItems = [URLQueryItem(name: "bbox", value: "\(lon - dLon),\(lat - dLat),\(lon + dLon),\(lat + dLat)"), URLQueryItem(name: "bboxSR", value: "4326"),
                        URLQueryItem(name: "imageSR", value: "4326"), URLQueryItem(name: "size", value: "\(n),\(n)"), URLQueryItem(name: "format", value: "tiff"),
                        URLQueryItem(name: "pixelType", value: "F32"), URLQueryItem(name: "noData", value: "-9999"),
                        URLQueryItem(name: "interpolation", value: "RSP_BilinearInterpolation"), URLQueryItem(name: "f", value: "image")]
        let url = c.url!.absoluteString
        var req = request(c.url!)
        // The service often takes 10-30 s and answers 502/504; allow a minute, and retry.
        req.timeoutInterval = 60
        var got: (Int, Int, [Float])?
        var lastStatus: Int?
        var lastError: String?
        for attempt in 0..<3 where got == nil {
            if attempt > 0 { try? await Task.sleep(nanoseconds: UInt64(attempt) * 1_500_000_000) }
            do {
                let (d, r) = try await URLSession.shared.data(for: req)
                let status = (r as? HTTPURLResponse)?.statusCode
                lastStatus = status
                if status == 200 {
                    got = floatTIFF(d)
                    if got == nil { lastError = "USGS 3DEP returned \(d.count) bytes that were not a float GeoTIFF" }
                    else { lastError = nil }
                } else {
                    lastError = "USGS 3DEP HTTP \(status ?? 0) from \(url)"
                }
            } catch {
                lastError = error.localizedDescription
            }
        }
        guard let (w, h, px) = got, w == n, h == n else {
            return (nil, url, lastStatus, lastError ?? "USGS 3DEP returned no elevation grid")
        }
        // TIFF rows run north to south; flip so row 0 is the south edge.
        var out = [Float](repeating: 0, count: n * n)
        for j in 0..<n { for i in 0..<n { out[j * n + i] = px[(n - 1 - j) * n + i] } }
        guard !out.contains(where: { $0 < -1000 }) else {
            return (nil, url, lastStatus, "USGS 3DEP grid had no-data or invalid elevations")
        }
        return (out, url, lastStatus ?? 200, nil)
    }

    /// Reads an uncompressed, single-band, 32-bit float TIFF (strips, little or big endian).
    static func floatTIFF(_ d: Data) -> (Int, Int, [Float])? {
        let b = [UInt8](d)
        guard b.count > 8 else { return nil }
        let le = b[0] == 0x49
        func u16(_ o: Int) -> Int { o + 1 < b.count ? Int(le ? UInt16(b[o]) | UInt16(b[o + 1]) << 8 : UInt16(b[o]) << 8 | UInt16(b[o + 1])) : 0 }
        func u32(_ o: Int) -> Int {
            guard o + 3 < b.count else { return 0 }
            let v = le ? UInt32(b[o]) | UInt32(b[o + 1]) << 8 | UInt32(b[o + 2]) << 16 | UInt32(b[o + 3]) << 24
                       : UInt32(b[o]) << 24 | UInt32(b[o + 1]) << 16 | UInt32(b[o + 2]) << 8 | UInt32(b[o + 3])
            return Int(v)
        }
        let ifd = u32(4)
        let count = u16(ifd)
        var w = 0, h = 0, bits = 0, compression = 1, format = 1, tw = 0, th = 0
        var offsets: [Int] = [], tileOffsets: [Int] = []
        for k in 0..<count {
            let e = ifd + 2 + k * 12
            let tag = u16(e), type = u16(e + 2), cnt = u32(e + 4)
            func val() -> Int { type == 3 ? u16(e + 8) : u32(e + 8) }
            switch tag {
            case 256: w = val()
            case 257: h = val()
            case 258: bits = val()
            case 259: compression = val()
            case 339: format = val()
            case 273, 324:
                let list: [Int]
                if cnt == 1 { list = [val()] } else {
                    let base = u32(e + 8)
                    list = (0..<cnt).map { type == 3 ? u16(base + $0 * 2) : u32(base + $0 * 4) }
                }
                if tag == 273 { offsets = list } else { tileOffsets = list }
            case 322: tw = val()
            case 323: th = val()
            default: break
            }
        }
        guard w > 0, h > 0, bits == 32, compression == 1, format == 3 else { return nil }
        if !tileOffsets.isEmpty, tw > 0, th > 0 {
            // Tiled: tiles run left to right, top to bottom, each tw × th (padded at the edges).
            var px = [Float](repeating: 0, count: w * h)
            let across = (w + tw - 1) / tw
            for (t, off) in tileOffsets.enumerated() {
                let tx = (t % across) * tw, ty = (t / across) * th
                for r in 0..<th where ty + r < h {
                    for c in 0..<tw where tx + c < w {
                        let o = off + (r * tw + c) * 4
                        guard o + 3 < b.count else { return nil }
                        px[(ty + r) * w + tx + c] = Float(bitPattern: UInt32(u32(o)))
                    }
                }
            }
            return (w, h, px)
        }
        guard !offsets.isEmpty else { return nil }
        var px: [Float] = []
        px.reserveCapacity(w * h)
        let rowsPerStrip = max(1, h / offsets.count)
        for (si, off) in offsets.enumerated() {
            let rows = min(rowsPerStrip, h - si * rowsPerStrip)
            for k in 0..<(rows * w) {
                let o = off + k * 4
                guard o + 3 < b.count else { return nil }
                px.append(Float(bitPattern: UInt32(u32(o))))
            }
        }
        return px.count == w * h ? (w, h, px) : nil
    }
}
