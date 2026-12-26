// Runs Property Capture's shared engine, the same TypeScript every Landscape Logics app uses (packages/studio
// src/gis/propertyCapture.ts, bundled into Resources/capture by the monorepo's scripts/export-native-interop.mjs;
// edit it there), in a hidden web view, the way Google 3D views ran before it.
//
// The page is served from the gwcap: scheme. Everything native it needs is a message this answers
// (WKScriptMessageHandlerWithReply):
// - fetch: network requests through URLSession (no CORS, no referrer trouble for the Google key),
// - mkdir / write / read: the capture folder,
// - lidar: the point-cloud analysis in the app's Python environment (LidarHelper),
// - numbers: house numbers read with Apple's Vision,
// - source: Apple's satellite, 3D Flyover and Look Around, rendered by MapKit (PropertyCaptureEngine),
// - event / folder: progress for the capture window.

import AppKit
import Foundation
import WebKit

@MainActor
public final class SharedCapture: NSObject, WKURLSchemeHandler, WKScriptMessageHandlerWithReply {
    private var webView: WKWebView?
    private var window: NSWindow?
    private var ready: CheckedContinuation<Void, Never>?
    private var isReady = false
    private let onEvent: (CaptureEvent) -> Void
    private let session = URLSession(configuration: .ephemeral)
    /// The capture folder, once the engine has made it.
    private var folder: URL?
    private var lastDone = 0
    private var lastTotal = 0

    init(onEvent: @escaping (CaptureEvent) -> Void) {
        self.onEvent = onEvent
    }

    nonisolated static var resourceDir: URL? {
        // The app bundle's copy (scripts/build-app.sh), else SwiftPM's resource bundle (swift run, tests).
        (Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "capture")
            ?? Bundle.module.url(forResource: "Resources/capture/index", withExtension: "html"))?.deletingLastPathComponent()
    }

    /// Runs a capture into a new `<address>.landscapelogics` folder inside `baseFolder`, and returns that folder.
    /// Cancelling the task stops the capture; what it collected so far stays in the folder.
    public static func run(match: AddressMatch, address: String, options: CaptureOptions, googleKey: String?, baseFolder: URL,
                           onEvent: @escaping (CaptureEvent) -> Void) async throws -> URL {
        let host = SharedCapture(onEvent: onEvent)
        defer { host.close() }
        return try await host.capture(match: match, address: address, options: options, googleKey: googleKey, baseFolder: baseFolder)
    }

    /// The engine's options for this capture (CaptureOptions in propertyCapture.ts).
    nonisolated static func engineOptions(_ o: CaptureOptions) -> [String: Any] {
        var d: [String: Any] = [
            "siteInfo": o.siteInfo, "aerial": o.aerial, "usgsAerial": false, "osmMap": false, "streetView": o.streetView,
            "googleSatellite": false, "google3d": o.google3d, "coverage": o.coverage.rawValue.lowercased(), "lidar": o.lidar,
            "closeups": o.closeups, "treePhotos": o.treePhotos,
        ]
        if let lat = o.targetLat, let lon = o.targetLon { d["targetLat"] = lat; d["targetLon"] = lon }
        return d
    }

    private func capture(match: AddressMatch, address: String, options: CaptureOptions, googleKey: String?, baseFolder: URL) async throws -> URL {
        guard Self.resourceDir != nil else { throw ToolError("Property Capture is missing from this build of Landscape Logics.") }
        let config = WKWebViewConfiguration()
        config.setURLSchemeHandler(self, forURLScheme: "gwcap")
        config.userContentController.addScriptMessageHandler(self, contentWorld: .page, name: "gwcap")
        // Keep rendering and timers at full speed although nobody sees the view.
        config.preferences.inactiveSchedulingPolicy = .none
        let size = NSRect(x: 0, y: 0, width: 1024, height: 768)
        let web = WKWebView(frame: size, configuration: config)
        // Off screen, but in a window, so WebKit treats the page as live (the Google 3D views render in it).
        let win = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: size.width, height: size.height),
                           styleMask: [.borderless], backing: .buffered, defer: false)
        win.isReleasedWhenClosed = false
        win.ignoresMouseEvents = true
        win.alphaValue = 0
        win.contentView = web
        win.orderBack(nil)
        webView = web
        window = win

        web.load(URLRequest(url: URL(string: "gwcap://app/index.html")!))
        let timeout = Task { @MainActor in
            try? await Task.sleep(for: .seconds(30))
            if let c = self.ready { self.ready = nil; c.resume() }
        }
        await withCheckedContinuation { c in
            if isReady { c.resume() } else { ready = c }
        }
        timeout.cancel()
        guard isReady else { throw ToolError("The Property Capture page didn't start.") }

        let sources = PropertyCaptureEngine.appleSources(options).map { ["id": $0.id, "stage": $0.stage, "planned": $0.planned] as [String: Any] }
        var args: [String: Any] = [
            "match": ["id": match.id, "lat": match.lat, "lon": match.lon, "label": match.label, "source": match.source],
            "address": address, "options": Self.engineOptions(options), "baseFolder": baseFolder.path, "sources": sources,
            "generator": BuildInfo.generator,
        ]
        if let key = googleKey?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty { args["googleKey"] = key }
        let task = Task { @MainActor in
            try await web.callAsyncJavaScript("return await LandscapeLogicsCapture.run(p)", arguments: ["p": args], contentWorld: .page)
        }
        do {
            // Cancelling the capture tears the page down, which ends the script.
            let value = try await withTaskCancellationHandler {
                try await task.value
            } onCancel: {
                Task { @MainActor in self.close() }
            }
            try Task.checkCancellation()
            guard let d = value as? [String: Any], let path = d["folder"] as? String else { throw ToolError("Property Capture returned nothing.") }
            return URL(fileURLWithPath: path, isDirectory: true)
        } catch {
            if Task.isCancelled { throw CancellationError() }
            throw error
        }
    }

    private func close() {
        webView?.stopLoading()
        webView?.configuration.userContentController.removeScriptMessageHandler(forName: "gwcap", contentWorld: .page)
        window?.contentView = nil
        window?.close()
        webView = nil
        window = nil
        if let c = ready { ready = nil; c.resume() }
    }

    /// Calls a function of the page's LandscapeLogicsCapture with JSON-able arguments, without waiting.
    private func notify(_ function: String, _ args: [Any]) {
        guard let web = webView, let data = try? JSONSerialization.data(withJSONObject: args), let json = String(data: data, encoding: .utf8) else { return }
        web.evaluateJavaScript("LandscapeLogicsCapture.\(function).apply(null, \(json))", completionHandler: nil)
    }

    // MARK: Messages from the page

    public func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) async -> (Any?, String?) {
        guard let m = message.body as? [String: Any], let type = m["type"] as? String else { return (nil, "bad message") }
        do {
            return (try await answer(type, m), nil)
        } catch {
            return (nil, error.localizedDescription)
        }
    }

    private func answer(_ type: String, _ m: [String: Any]) async throws -> Any? {
        switch type {
        case "ready":
            isReady = true
            if let c = ready { ready = nil; c.resume() }
            return nil
        case "folder":
            if let f = m["folder"] as? String { folder = URL(fileURLWithPath: f, isDirectory: true) }
            return nil
        case "event":
            lastDone = (m["done"] as? NSNumber)?.intValue ?? lastDone
            lastTotal = (m["total"] as? NSNumber)?.intValue ?? lastTotal
            let file = (m["file"] as? String).flatMap { f in folder.map { $0.appendingPathComponent(f) } }
            onEvent(CaptureEvent(done: lastDone, total: lastTotal, message: m["message"] as? String ?? "", image: file, background: m["background"] as? String))
            return nil
        case "fetch":
            return try await fetch(m)
        case "mkdir":
            guard let base = m["baseDir"] as? String, let name = m["name"] as? String else { throw ToolError("mkdir needs a folder and a name.") }
            let url = PropertyCapture.uniqueFolder(in: URL(fileURLWithPath: base, isDirectory: true), name: PropertyCapture.folderName(name),
                                                   suffix: m["suffix"] as? String ?? "")
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            folder = url
            return url.path
        case "write":
            let url = try inFolder(m["folder"] as? String, m["path"] as? String)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let text = m["text"] as? String {
                try Data(text.utf8).write(to: url, options: .atomic)
            } else if let b64 = m["base64"] as? String, let data = Data(base64Encoded: b64) {
                try data.write(to: url, options: .atomic)
            } else {
                throw ToolError("Nothing to write to \(url.lastPathComponent).")
            }
            return url.path
        case "read":
            let url = try inFolder(m["folder"] as? String, m["file"] as? String)
            guard let data = try? Data(contentsOf: url) else { return nil }
            let mime = url.pathExtension.lowercased() == "png" ? "image/png" : "image/jpeg"
            return "data:\(mime);base64,\(data.base64EncodedString())"
        case "numbers":
            let url = try inFolder(m["folder"] as? String, m["file"] as? String)
            let expected = m["expected"] as? String
            let narrow = url.path.contains("/numbers/")
            return await Task.detached { HouseNumberReader.numbers(at: url, expected: expected, upscaleIfEmpty: narrow) }.value
        case "lidar":
            return try await lidar(m)
        case "source":
            return try await source(m)
        default:
            throw ToolError("Unknown message \(type).")
        }
    }

    /// A path inside the capture folder: never outside it.
    private func inFolder(_ folderPath: String?, _ relative: String?) throws -> URL {
        guard let folderPath, let relative, !relative.contains(".."), !relative.hasPrefix("/") else { throw ToolError("Bad capture file path.") }
        let base = URL(fileURLWithPath: folderPath, isDirectory: true)
        guard let folder, base.standardizedFileURL.path == folder.standardizedFileURL.path else { throw ToolError("That isn't this capture's folder.") }
        return base.appendingPathComponent(relative)
    }

    private func fetch(_ m: [String: Any]) async throws -> [String: Any] {
        guard let s = m["url"] as? String, let url = URL(string: s), url.scheme == "https" else { throw ToolError("Only https requests are allowed.") }
        var req = URLRequest(url: url)
        req.httpMethod = m["method"] as? String ?? "GET"
        req.timeoutInterval = (m["timeoutSecs"] as? NSNumber)?.doubleValue ?? 30
        req.setValue("LandscapeLogicsNative/0.1 (landscape design app)", forHTTPHeaderField: "User-Agent")
        if let body = m["body"] as? String { req.httpBody = Data(body.utf8) }
        if let type = m["contentType"] as? String { req.setValue(type, forHTTPHeaderField: "Content-Type") }
        do {
            let (data, response) = try await session.data(for: req)
            let http = response as? HTTPURLResponse
            return ["status": http?.statusCode ?? 599, "contentType": http?.value(forHTTPHeaderField: "Content-Type") ?? "application/octet-stream",
                    "base64": data.base64EncodedString()]
        } catch {
            // The engine treats a failed request like a server error and moves on.
            return ["status": 599, "contentType": "text/plain", "base64": Data(error.localizedDescription.utf8).base64EncodedString()]
        }
    }

    private func lidar(_ m: [String: Any]) async throws -> Any {
        guard let lat = (m["lat"] as? NSNumber)?.doubleValue, let lon = (m["lon"] as? NSNumber)?.doubleValue,
              let folderPath = m["folder"] as? String else { throw ToolError("Lidar needs a position and a folder.") }
        let jobId = m["jobId"] as? String ?? ""
        func points(_ v: Any?) -> [[Double]]? {
            (v as? [[NSNumber]]).map { $0.map { $0.map(\.doubleValue) } }
        }
        let footprint = points(m["footprint"])
        let buildings = (m["buildings"] as? [[[NSNumber]]])?.map { $0.map { $0.map(\.doubleValue) } } ?? []
        let lot = points(m["lot"])
        let summary = try await LidarHelper.analyze(lat: lat, lon: lon, radiusM: (m["radiusM"] as? NSNumber)?.doubleValue ?? 60,
                                                    footprint: footprint, buildings: buildings, lot: lot,
                                                    folder: URL(fileURLWithPath: folderPath, isDirectory: true)) { [weak self] msg in
            Task { @MainActor in self?.notify("lidarStatus", [jobId, msg]) }
        }
        return try JSONSerialization.jsonObject(with: JSONEncoder().encode(summary))
    }

    private func source(_ m: [String: Any]) async throws -> Any {
        guard let id = m["id"] as? String, let folderPath = m["folder"] as? String, let r = m["report"] as? [String: Any],
              let lat = (r["lat"] as? NSNumber)?.doubleValue, let lon = (r["lon"] as? NSNumber)?.doubleValue else {
            throw ToolError("A capture source needs the site.")
        }
        func points(_ v: Any?) -> [[Double]]? {
            (v as? [[NSNumber]]).map { $0.map { $0.map(\.doubleValue) } }
        }
        var site = PropertyReport(address: r["address"] as? String ?? "", resolvedAddress: r["resolvedAddress"] as? String ?? "", lat: lat, lon: lon)
        site.footprint = points(r["footprint"])
        site.parcelOutline = points(r["parcelOutline"])
        site.neighbors = ((r["neighbors"] as? [[String: Any]]) ?? []).compactMap { n in
            points(n["outline"]).map { NearbyBuilding(address: n["address"] as? String, center: [0, 0], outline: $0, areaM2: nil) }
        }
        let coverage = CaptureOptions.Coverage.allCases.first { $0.rawValue.lowercased() == (m["coverage"] as? String ?? "") } ?? .standard
        return try await PropertyCaptureEngine.runSource(
            id, site: site, coverage: coverage, buildingSize: (m["buildingSize"] as? NSNumber)?.doubleValue,
            folder: URL(fileURLWithPath: folderPath, isDirectory: true),
            onStatus: { [weak self] msg in self?.notify("sourceStatus", [id, msg]) },
            onStep: { [weak self] msg, file in self?.notify("sourceStep", [id, msg, file ?? NSNull()]) })
    }

    // MARK: gwcap: scheme (the page and its files)

    public func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard let url = task.request.url, url.host == "app" else { return fail(task, 404) }
        let name = url.lastPathComponent
        guard let dir = Self.resourceDir, !name.contains(".."), let data = try? Data(contentsOf: dir.appendingPathComponent(name)) else {
            return fail(task, 404)
        }
        let type = name.hasSuffix(".html") ? "text/html; charset=utf-8" : name.hasSuffix(".wasm") ? "application/wasm" : "text/javascript; charset=utf-8"
        respond(task, url: url, status: 200, type: type, data: data)
    }

    public func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}

    private func respond(_ task: WKURLSchemeTask, url: URL, status: Int, type: String, data: Data) {
        let headers = ["Content-Type": type, "Content-Length": "\(data.count)", "Access-Control-Allow-Origin": "*"]
        guard let res = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers) else { return }
        task.didReceive(res)
        task.didReceive(data)
        task.didFinish()
    }

    private func fail(_ task: WKURLSchemeTask, _ status: Int) {
        respond(task, url: task.request.url ?? URL(string: "gwcap://app/")!, status: status, type: "text/plain", data: Data())
    }
}
