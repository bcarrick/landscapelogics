// Property Capture in the field: a crew member picks an address (or uses GPS) and the phone gathers the same capture
// Studio does on the web (aerials, maps and parcel, Street View, Google 3D views, context.md and the AI prompt).
// Then they add their own on-site photos, each with its GPS fix, compass heading and time, and the capture is saved
// to the account in the same place as Studio's saved captures, so the property's Capture data panel in Studio shows it.
//
// The engine is Studio's own code (runPropertyCapture), run in the bundled engine page (Google3D/google3d.html, built
// from apps/field/src/field/google3d/page.ts and apps/field/src/field/capture/run.ts) inside a WKWebView. The page
// posts every file as it is written, progress snapshots for the native progress screen, and a summary at the end.
// What goes where in Storage and Firestore also comes from the page (packages/studio/src/gis/fieldCapture.ts,
// fieldArchivePlan), so the layout stays the same as Studio's. Files live in Application Support/native-field/captures.

import Foundation
import FirebaseStorage
import SwiftUI
import UIKit
import WebKit

// MARK: - Model

struct CaptureStage: Codable, Equatable, Identifiable {
    var id: String
    var label: String
    var detail: String
    /// done, active, pending or skipped.
    var state: String
}

/// One progress snapshot from the engine page (FieldCaptureProgress in fieldCapture.ts).
struct CaptureProgressSnapshot: Codable, Equatable {
    var phase: String
    var percent: Double
    var message: String
    var background: String?
    var stage: String?
    var stages: [CaptureStage]
    var images: Int
    var lastTitle: String?
    var elapsedMs: Double
    var error: String?
}

struct CaptureHealth: Codable, Equatable {
    var score: Double
    var title: String
    var lines: [String]
}

/// A photo the crew took at the property (FieldOnsitePhoto in fieldCapture.ts).
struct CaptureOnsitePhoto: Codable, Equatable, Identifiable {
    var id: String { file }
    var file: String
    var created: Double
    var fix: Fix?
    var heading: Double?
    var lookDown: Double?
    var reference: String?
    var note: String?
}

struct PropertyCapture: Codable, Equatable, Identifiable {
    var id: String
    var address: String
    var resolvedAddress: String?
    var lat: Double
    var lon: Double
    var created: Double
    /// running, finished, cancelled or failed.
    var status: String
    var error: String?
    var images: Int
    var health: CaptureHealth?
    var onsite: [CaptureOnsitePhoto]
    /// The account the capture was saved to; a capture is only ever saved to that account.
    var owner: String?
    /// Files already in Storage: path to a size-and-date stamp, so a file is uploaded again only when it changed.
    var uploaded: [String: String]
    /// uploading, complete, partial or failed; nil when it hasn't been saved yet.
    var cloudStatus: String?
    var cloudError: String?

    init(id: String, address: String, lat: Double, lon: Double, created: Double) {
        self.id = id
        self.address = address
        self.lat = lat
        self.lon = lon
        self.created = created
        status = "running"
        images = 0
        onsite = []
        uploaded = [:]
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        address = try c.decodeIfPresent(String.self, forKey: .address) ?? ""
        resolvedAddress = try c.decodeIfPresent(String.self, forKey: .resolvedAddress)
        lat = try c.decodeIfPresent(Double.self, forKey: .lat) ?? 0
        lon = try c.decodeIfPresent(Double.self, forKey: .lon) ?? 0
        created = try c.decodeIfPresent(Double.self, forKey: .created) ?? 0
        status = try c.decodeIfPresent(String.self, forKey: .status) ?? "failed"
        error = try c.decodeIfPresent(String.self, forKey: .error)
        images = try c.decodeIfPresent(Int.self, forKey: .images) ?? 0
        health = try c.decodeIfPresent(CaptureHealth.self, forKey: .health)
        onsite = try c.decodeIfPresent([CaptureOnsitePhoto].self, forKey: .onsite) ?? []
        owner = try c.decodeIfPresent(String.self, forKey: .owner)
        uploaded = try c.decodeIfPresent([String: String].self, forKey: .uploaded) ?? [:]
        cloudStatus = try c.decodeIfPresent(String.self, forKey: .cloudStatus)
        cloudError = try c.decodeIfPresent(String.self, forKey: .cloudError)
    }

    var title: String { resolvedAddress?.isEmpty == false ? resolvedAddress! : address }
    var canAddPhotos: Bool { status == "finished" }
}

enum PropertyCaptureNames {
    /// cap-20261216-150405-k3j9x2, the same form as Studio's capture ids (newCaptureId in captureArchiveModel.ts).
    static func newId(now: Date = Date()) -> String {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.timeZone = TimeZone(identifier: "UTC")
        fmt.dateFormat = "yyyyMMdd-HHmmss"
        let chars = Array("0123456789abcdefghijklmnopqrstuvwxyz")
        let tail = String((0..<6).map { _ in chars.randomElement()! })
        return "cap-\(fmt.string(from: now))-\(tail)"
    }

    /// onsite/onsite_03_h092.jpg (onsiteFileName in fieldCapture.ts).
    static func onsiteFile(index: Int, heading: Double?) -> String {
        let n = String(format: "%02d", max(1, index))
        guard let h = heading, h.isFinite else { return "onsite/onsite_\(n).jpg" }
        let deg = Int((h.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360).rounded()) % 360
        return "onsite/onsite_\(n)_h\(String(format: "%03d", deg)).jpg"
    }

    /// A path inside a capture folder from the page, with nothing that could leave the folder.
    static func safeRelative(_ path: String) -> String? {
        let parts = path.replacingOccurrences(of: "\\", with: "/").split(separator: "/").map(String.init)
        guard !parts.isEmpty, !parts.contains(where: { $0 == ".." || $0 == "." || $0.isEmpty }) else { return nil }
        return parts.joined(separator: "/")
    }

    static let textFiles: Set<String> = ["metadata.json", "context.md", "prompt.txt", "prompt-1-survey.txt", "prompt-2-build.txt"]
}

// MARK: - Engine page (WKWebView)

private final class CaptureScriptHandler: NSObject, WKScriptMessageHandler {
    weak var target: FieldCaptureEngine?
    init(_ target: FieldCaptureEngine) { self.target = target }
    func userContentController(_ ucc: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.receive(message.body)
    }
}

/// The engine page, loaded once and kept: it runs captures (on screen, so WebKit keeps drawing the 3D views) and
/// writes the capture's text files and upload plan.
@MainActor
final class FieldCaptureEngine: NSObject, WKNavigationDelegate {
    let webView: WKWebView
    private var ready = false
    private var waiting: [CheckedContinuation<Bool, Never>] = []
    var onMessage: (@MainActor ([String: Any]) -> Void)?

    override init() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 360, height: 240), configuration: config)
        webView.isOpaque = false
        webView.scrollView.isScrollEnabled = false
        super.init()
        webView.navigationDelegate = self
        config.userContentController.add(CaptureScriptHandler(self), name: "gw")
    }

    /// Loads the page if needed; false when this build doesn't have it or it didn't load.
    func load() async -> Bool {
        if ready { return true }
        guard let page = Field3D.googlePageURL else { return false }
        if waiting.isEmpty {
            webView.loadFileURL(page, allowingReadAccessTo: page.deletingLastPathComponent())
        }
        return await withCheckedContinuation { waiting.append($0) }
    }

    /// Runs a script and returns its string result.
    func string(_ script: String) async -> String? {
        guard await load() else { return nil }
        return await withCheckedContinuation { c in
            webView.evaluateJavaScript(script) { result, _ in c.resume(returning: result as? String) }
        }
    }

    func run(_ script: String) {
        webView.evaluateJavaScript(script, completionHandler: nil)
    }

    private func finishLoading(_ ok: Bool) {
        ready = ok
        let w = waiting
        waiting = []
        w.forEach { $0.resume(returning: ok) }
    }

    fileprivate func receive(_ body: Any) {
        guard let m = body as? [String: Any], let type = m["type"] as? String else { return }
        if type == "ready" { finishLoading(true); return }
        onMessage?(m)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        finishLoading(false)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        finishLoading(false)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        // The page is gone; the next call loads it again.
        ready = false
        webView.loadHTMLString("", baseURL: nil)
        onMessage?(["type": "engine.lost"])
    }

    /// A Swift string as a JavaScript string literal.
    static func literal(_ s: String) -> String {
        guard let data = try? JSONEncoder().encode(s), let text = String(data: data, encoding: .utf8) else { return "\"\"" }
        return text
    }

    static func json(_ value: Any) -> String? {
        guard JSONSerialization.isValidJSONObject(value),
              let data = try? JSONSerialization.data(withJSONObject: value) else { return nil }
        return String(data: data, encoding: .utf8)
    }
}

// MARK: - Captures on this phone

@MainActor
final class FieldCaptures: ObservableObject {
    @Published private(set) var list: [PropertyCapture] = []
    @Published var openId: String?
    @Published private(set) var activeId: String?
    @Published private(set) var progress: CaptureProgressSnapshot?
    @Published private(set) var preview: String = ""
    @Published private(set) var syncing: Set<String> = []
    @Published var notice = ""

    let engine = FieldCaptureEngine()
    private let root: URL
    private let writes = DispatchQueue(label: "app.landscapelogics.field.capture-files")
    private var lastProgressSave = Date.distantPast

    init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        root = base.appendingPathComponent("native-field/captures", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        load()
        // A capture that was running when the app quit can't be resumed.
        for i in list.indices where list[i].status == "running" {
            list[i].status = "cancelled"
            list[i].error = "Field closed before the capture finished."
        }
        engine.onMessage = { [weak self] m in self?.receive(m) }
    }

    var open: PropertyCapture? { list.first { $0.id == openId } }
    func capture(_ id: String) -> PropertyCapture? { list.first { $0.id == id } }
    func folder(_ id: String) -> URL { root.appendingPathComponent(id, isDirectory: true) }
    func fileURL(_ id: String, _ path: String) -> URL { folder(id).appendingPathComponent(path) }

    // MARK: index

    private var indexURL: URL { root.appendingPathComponent("index.json") }

    private func load() {
        guard let data = try? Data(contentsOf: indexURL),
              let saved = try? JSONDecoder().decode([PropertyCapture].self, from: data) else { return }
        list = saved
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(list) else { return }
        try? data.write(to: indexURL, options: .atomic)
    }

    private func update(_ id: String, _ change: (inout PropertyCapture) -> Void) {
        guard let i = list.firstIndex(where: { $0.id == id }) else { return }
        change(&list[i])
        save()
    }

    // MARK: running a capture

    func start(address: String, lat: Double, lon: Double, source: String) {
        guard activeId == nil else {
            notice = "A capture is already running. Stop it or wait for it to finish."
            return
        }
        let id = PropertyCaptureNames.newId()
        try? FileManager.default.createDirectory(at: folder(id), withIntermediateDirectories: true)
        list.insert(PropertyCapture(id: id, address: address, lat: lat, lon: lon, created: Date().timeIntervalSince1970 * 1000), at: 0)
        save()
        activeId = id
        openId = id
        notice = ""
        preview = ""
        progress = CaptureProgressSnapshot(phase: "running", percent: 0, message: "Starting…", background: nil, stage: nil,
                                           stages: [], images: 0, lastTitle: nil, elapsedMs: 0, error: nil)
        // A capture takes a few minutes; keep the screen on so the phone doesn't pause it.
        UIApplication.shared.isIdleTimerDisabled = true
        Task {
            var key: String?
            if FieldNoteSummary.isSignedIn {
                progress?.message = "Getting Google access…"
                do {
                    key = try await FieldFunctions.mapsKey()
                } catch {
                    notice = FieldFunctions.message(for: error, feature: "Google sources",
                                                    fallback: "Couldn’t get Google access, so Google’s satellite, Street View and 3D views are skipped.")
                }
            } else {
                notice = "Sign in under Settings to add Google’s satellite, Street View and 3D views to captures."
            }
            guard activeId == id else { return }
            guard await engine.load() else {
                finish(id, status: "failed", error: "This build of Field doesn’t include the capture engine. Build it with npm run build:native.")
                return
            }
            var request: [String: Any] = [
                "captureId": id, "address": address, "lat": lat, "lon": lon, "source": source, "coverage": "standard",
                "generator": ["app": "Landscape Logics Field for iPhone", "version": Self.appVersion],
            ]
            if let key { request["googleKey"] = key }
            guard let json = FieldCaptureEngine.json(request) else { return }
            engine.run("window.gwPropertyCapture.start(\(json));")
        }
    }

    func cancel() {
        guard let id = activeId else { return }
        progress?.message = "Stopping…"
        engine.run("window.gwPropertyCapture && window.gwPropertyCapture.cancel(\(FieldCaptureEngine.literal(id)));")
    }

    static var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    }

    private func receive(_ m: [String: Any]) {
        let type = m["type"] as? String ?? ""
        if type == "engine.lost", let id = activeId {
            finish(id, status: "failed", error: "The capture engine stopped (the phone may have run low on memory). Try again.")
            return
        }
        guard let id = m["captureId"] as? String, id == activeId else { return }
        switch type {
        case "capture.file":
            guard let path = (m["path"] as? String).flatMap(PropertyCaptureNames.safeRelative) else { return }
            let data: Data?
            if let b64 = m["base64"] as? String { data = Data(base64Encoded: b64) } else { data = (m["text"] as? String)?.data(using: .utf8) }
            guard let data else { return }
            let url = fileURL(id, path)
            writes.async {
                try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? data.write(to: url, options: .atomic)
            }
            if path.hasSuffix(".jpg") || path.hasSuffix(".png") { preview = path }
        case "capture.progress":
            if let p = decodeProgress(m["progress"]) {
                progress = p
                if Date().timeIntervalSince(lastProgressSave) > 5 {
                    lastProgressSave = Date()
                    update(id) { $0.images = p.images }
                }
            }
        case "capture.done":
            let p = decodeProgress(m["progress"])
            if let p { progress = p }
            let summary = m["summary"] as? [String: Any]
            update(id) { c in
                c.images = p?.images ?? c.images
                if let s = summary {
                    c.resolvedAddress = s["resolvedAddress"] as? String
                    c.images = (s["images"] as? NSNumber)?.intValue ?? c.images
                    if let h = s["health"] as? [String: Any] {
                        c.health = CaptureHealth(score: (h["score"] as? NSNumber)?.doubleValue ?? 0,
                                                 title: h["title"] as? String ?? "", lines: h["lines"] as? [String] ?? [])
                    }
                }
            }
            finish(id, status: p?.phase ?? "failed", error: p?.error)
        default:
            break
        }
    }

    private func decodeProgress(_ value: Any?) -> CaptureProgressSnapshot? {
        guard let value, JSONSerialization.isValidJSONObject(value),
              let data = try? JSONSerialization.data(withJSONObject: value) else { return nil }
        return try? JSONDecoder().decode(CaptureProgressSnapshot.self, from: data)
    }

    private func finish(_ id: String, status: String, error: String?) {
        UIApplication.shared.isIdleTimerDisabled = false
        activeId = nil
        Task {
            // Let the queued file writes land before anything reads the folder.
            await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in writes.async { c.resume() } }
            update(id) {
                $0.status = status
                $0.error = status == "failed" ? (error ?? "The capture stopped.") : nil
            }
            if status == "finished" { saveToAccount(id) }
        }
    }

    // MARK: on-site photos

    /// Adds a photo taken at the property and writes the capture's text files again so it leads the images to attach.
    func addOnsitePhoto(_ id: String, jpeg: Data, fix: Fix?, pose: OrientationPose, note: String) {
        guard let c = capture(id), c.canAddPhotos else { return }
        let index = (c.onsite.compactMap { photo -> Int? in
            let name = (photo.file as NSString).lastPathComponent
            return Int(name.dropFirst("onsite_".count).prefix(2))
        }.max() ?? 0) + 1
        let file = PropertyCaptureNames.onsiteFile(index: index, heading: pose.heading)
        let url = fileURL(id, file)
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try jpeg.write(to: url, options: .atomic)
        } catch {
            notice = "Couldn’t save the photo: \(error.localizedDescription)"
            return
        }
        let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
        let photo = CaptureOnsitePhoto(file: file, created: Date().timeIntervalSince1970 * 1000, fix: fix,
                                       heading: pose.heading, lookDown: pose.lookDown, reference: pose.reference,
                                       note: trimmed.isEmpty ? nil : trimmed)
        update(id) { $0.onsite.append(photo) }
        Task {
            await rewriteTextFiles(id)
            saveToAccount(id)
        }
    }

    func removeOnsitePhoto(_ id: String, file: String) {
        guard capture(id)?.onsite.contains(where: { $0.file == file }) == true else { return }
        try? FileManager.default.removeItem(at: fileURL(id, file))
        update(id) { $0.onsite.removeAll { $0.file == file } }
        Task {
            await rewriteTextFiles(id)
            saveToAccount(id)
        }
    }

    private func rewriteTextFiles(_ id: String) async {
        guard let c = capture(id),
              let metadata = try? String(contentsOf: fileURL(id, "metadata.json"), encoding: .utf8),
              let photos = try? JSONEncoder().encode(c.onsite), let photosText = String(data: photos, encoding: .utf8) else { return }
        guard let result = await engine.string("window.gwPropertyCapture.onsite(\(FieldCaptureEngine.literal(metadata)), \(FieldCaptureEngine.literal(photosText)))"),
              let data = result.data(using: .utf8),
              let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            notice = "Couldn’t update the capture’s notes with the photo. It’s saved; try adding another."
            return
        }
        if let error = parsed["error"] as? String { notice = error; return }
        for (path, text) in parsed["files"] as? [String: String] ?? [:] {
            guard let safe = PropertyCaptureNames.safeRelative(path) else { continue }
            try? text.data(using: .utf8)?.write(to: fileURL(id, safe), options: .atomic)
        }
    }

    // MARK: saving to the account

    private func filesOnDisk(_ id: String) -> [(path: String, size: Int, stamp: String)] {
        let base = folder(id)
        guard let items = FileManager.default.enumerator(at: base, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]) else { return [] }
        var out: [(path: String, size: Int, stamp: String)] = []
        let prefix = base.standardizedFileURL.path + "/"
        for case let url as URL in items {
            guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]),
                  values.isRegularFile == true else { continue }
            let full = url.standardizedFileURL.path
            guard full.hasPrefix(prefix) else { continue }
            let size = values.fileSize ?? 0
            let stamp = "\(size)-\(Int((values.contentModificationDate?.timeIntervalSince1970 ?? 0) * 1000))"
            out.append((path: String(full.dropFirst(prefix.count)), size: size, stamp: stamp))
        }
        return out
    }

    /// Saves the capture to the signed-in account, uploading only files that are new or changed.
    func saveToAccount(_ id: String) {
        guard let c = capture(id), c.status == "finished", !syncing.contains(id) else { return }
        guard let uid = FieldCrm.cloudUserID else { return }
        if let owner = c.owner, owner != uid {
            update(id) { $0.cloudError = "This capture was saved to a different Landscape Logics account." }
            return
        }
        syncing.insert(id)
        update(id) {
            $0.owner = uid
            $0.cloudStatus = "uploading"
            $0.cloudError = nil
        }
        Task {
            defer { syncing.remove(id) }
            let files = filesOnDisk(id)
            let metadata = (try? String(contentsOf: fileURL(id, "metadata.json"), encoding: .utf8)) ?? ""
            @MainActor func plan(uploaded: Int, complete: Bool, only: Set<String>? = nil) async -> [String: Any]? {
                let list = files.filter { only?.contains($0.path) ?? true }.map { ["path": $0.path, "size": $0.size] as [String: Any] }
                let request: [String: Any] = [
                    "uid": uid, "captureId": id, "address": c.address, "createdAt": Int(c.created),
                    "files": list, "uploaded": uploaded, "complete": complete,
                ]
                guard let json = FieldCaptureEngine.json(request),
                      let text = await engine.string("window.gwPropertyCapture.archive(\(FieldCaptureEngine.literal(json)), \(FieldCaptureEngine.literal(metadata)))"),
                      let data = text.data(using: .utf8),
                      let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
                if let error = parsed["error"] as? String {
                    notice = error
                    return nil
                }
                return parsed
            }
            guard let first = await plan(uploaded: 0, complete: false),
                  let planned = first["files"] as? [[String: Any]], var record = first["record"] as? [String: Any] else {
                update(id) { $0.cloudStatus = "failed"; $0.cloudError = "Couldn’t plan the upload." }
                return
            }
            let stamps = Dictionary(files.map { ($0.path, $0.stamp) }, uniquingKeysWith: { a, _ in a })
            let already = capture(id)?.uploaded ?? [:]
            var done = Set(planned.compactMap { $0["path"] as? String }.filter { already[$0] != nil && already[$0] == stamps[$0] })
            do {
                record["uploadedCount"] = done.count
                try await FieldCrm.saveCaptureRecord(uid: uid, id: id, data: record)
            } catch {
                update(id) { $0.cloudStatus = "failed"; $0.cloudError = "Couldn’t save the capture to your account: \(error.localizedDescription)" }
                return
            }
            let todo = planned.filter { item in
                guard let path = item["path"] as? String else { return false }
                return !done.contains(path)
            }
            for item in todo {
                guard let path = item["path"] as? String, let storagePath = item["storagePath"] as? String,
                      FieldCrm.cloudUserID == uid else { continue }
                let meta = StorageMetadata()
                meta.contentType = item["contentType"] as? String
                meta.customMetadata = ["path": String(path.prefix(500))]
                var ok = false
                for attempt in 0..<3 where !ok {
                    do {
                        _ = try await Storage.storage().reference(withPath: storagePath).putFileAsync(from: fileURL(id, path), metadata: meta)
                        ok = true
                    } catch {
                        if attempt < 2 { try? await Task.sleep(nanoseconds: UInt64(1_000_000_000 * (1 << attempt))) }
                    }
                }
                if ok {
                    done.insert(path)
                    let stamp = stamps[path] ?? ""
                    update(id) { $0.uploaded[path] = stamp }
                }
            }
            // Files that are gone from the phone (a removed photo) drop out of the list.
            update(id) { c in c.uploaded = c.uploaded.filter { stamps[$0.key] != nil } }
            let allDone = done.count >= planned.count
            guard let final = await plan(uploaded: done.count, complete: true),
                  var finalRecord = final["record"] as? [String: Any],
                  var manifest = final["manifest"] as? [String: Any],
                  let manifestPath = final["manifestPath"] as? String else {
                update(id) { $0.cloudStatus = "failed"; $0.cloudError = "Couldn’t finish the upload." }
                return
            }
            // The manifest lists only what's in Storage, as Studio's does.
            manifest["files"] = (manifest["files"] as? [[String: Any]] ?? []).filter { done.contains($0["path"] as? String ?? "") }
            do {
                guard let data = try? JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted]) else { throw CocoaError(.coderInvalidValue) }
                let meta = StorageMetadata()
                meta.contentType = "application/json"
                _ = try await Storage.storage().reference(withPath: manifestPath).putDataAsync(data, metadata: meta)
                finalRecord["uploadedCount"] = done.count
                try await FieldCrm.saveCaptureRecord(uid: uid, id: id, data: finalRecord)
                update(id) {
                    $0.cloudStatus = allDone ? "complete" : "partial"
                    $0.cloudError = allDone ? nil : "\(planned.count - done.count) files didn’t upload. Try again when you have a better connection."
                }
            } catch {
                update(id) { $0.cloudStatus = "failed"; $0.cloudError = "Couldn’t finish saving the capture: \(error.localizedDescription)" }
            }
        }
    }

    /// Saves every finished capture that has files waiting (when the phone comes back online or signs in).
    func saveWaiting() {
        guard FieldCrm.cloudUserID != nil else { return }
        for c in list where c.status == "finished" && c.cloudStatus != "complete" { saveToAccount(c.id) }
    }

    func remove(_ id: String) {
        guard id != activeId else { return }
        try? FileManager.default.removeItem(at: folder(id))
        list.removeAll { $0.id == id }
        if openId == id { openId = nil }
        save()
    }
}

// MARK: - Store hooks

extension FieldStore {
    func startPropertyCapture(from candidate: ParcelCandidate) {
        guard candidate.point.count >= 2 else { return }
        captures.start(address: candidate.label, lat: candidate.point[1], lon: candidate.point[0],
                       source: candidate.gps != nil ? "Phone GPS" : "Field address search")
        setupForCapture = false
        go(.capture)
    }

    func openPropertyCapture(_ capture: PropertyCapture) {
        captures.openId = capture.id
        captures.notice = ""
        go(.capture)
    }
}

// MARK: - Screens

/// The home page's list of captures.
struct PropertyCapturesCard: View {
    @EnvironmentObject var store: FieldStore
    @ObservedObject var captures: FieldCaptures
    let palette: FieldPalette

    var body: some View {
        if !captures.list.isEmpty {
            FieldCard(palette: palette) {
                Text("Property captures").font(.headline).foregroundColor(palette.ink)
                ForEach(captures.list.prefix(6)) { c in
                    Button { store.openPropertyCapture(c) } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(c.title).font(.subheadline.bold()).foregroundColor(palette.ink).lineLimit(2)
                                Text(PropertyCaptureScreen.statusLine(c, active: captures.activeId == c.id))
                                    .font(.caption2).foregroundColor(palette.muted)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").foregroundColor(palette.muted)
                        }
                        .padding(10)
                        .background(palette.well)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

/// The engine page's view. WebKit only keeps drawing a web view that's on screen, so the capture runs in this one.
private struct CaptureEngineView: UIViewRepresentable {
    let engine: FieldCaptureEngine
    func makeUIView(context: Context) -> WKWebView { engine.webView }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

struct PropertyCaptureScreen: View {
    @EnvironmentObject var store: FieldStore
    @ObservedObject var captures: FieldCaptures
    let palette: FieldPalette
    @State private var showCamera = false
    @State private var note = ""
    @State private var confirmRemove = false

    static func statusLine(_ c: PropertyCapture, active: Bool) -> String {
        let when = DateFormatter.localizedString(from: Date(timeIntervalSince1970: c.created / 1000), dateStyle: .medium, timeStyle: .short)
        if active { return "\(when) · Capturing…" }
        var parts = [when]
        switch c.status {
        case "finished": parts.append("\(c.images) images")
        case "cancelled": parts.append("Stopped")
        default: parts.append("Didn’t finish")
        }
        if !c.onsite.isEmpty { parts.append("\(c.onsite.count) on-site photo\(c.onsite.count == 1 ? "" : "s")") }
        switch c.cloudStatus {
        case "complete": parts.append("Saved to account")
        case "uploading": parts.append("Saving…")
        case "partial", "failed": parts.append("Not fully saved")
        default: if c.status == "finished" { parts.append("On this phone") }
        }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        let capture = captures.open
        let active = capture != nil && captures.activeId == capture?.id
        VStack(spacing: 0) {
            HStack {
                Button("← My visits") { store.go(.visits) }
                    .font(.subheadline.bold())
                    .foregroundColor(palette.ink)
                    .disabled(active)
                Spacer()
                if let capture { PillBadge(text: active ? "Capturing" : Self.badge(capture), palette: palette) }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let capture {
                        Text(capture.title).font(.title2.bold()).foregroundColor(palette.ink).lineLimit(3)
                        if !captures.notice.isEmpty {
                            Text(captures.notice).font(.caption).foregroundColor(palette.warningInk)
                        }
                        if active { progressCard } else { summaryCard(capture); photosCard(capture) }
                    } else {
                        Text("This capture is no longer on this phone.").foregroundColor(palette.muted)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 32)
            }
        }
        .sheet(isPresented: $showCamera) {
            if let capture {
                CameraCaptureSheet(title: capture.title, fix: store.location.fix, palette: palette) { jpeg, fix, pose in
                    captures.addOnsitePhoto(capture.id, jpeg: jpeg, fix: fix, pose: pose, note: note)
                    note = ""
                }
            }
        }
    }

    private static func badge(_ c: PropertyCapture) -> String {
        switch c.status {
        case "finished": return c.cloudStatus == "complete" ? "Saved to account" : "Captured"
        case "cancelled": return "Stopped"
        default: return "Didn’t finish"
        }
    }

    // MARK: live progress (the same stages as Studio's live view)

    private var progressCard: some View {
        let p = captures.progress
        return VStack(alignment: .leading, spacing: 12) {
            CaptureEngineView(engine: captures.engine)
                .frame(height: 220)
                .background(palette.well)
                .clipShape(RoundedRectangle(cornerRadius: 12))
            FieldCard(palette: palette) {
                HStack {
                    Text("\(Int((p?.percent ?? 0).rounded()))%").font(.title3.bold()).foregroundColor(palette.ink)
                    Spacer()
                    Text("\(p?.images ?? 0) images · \(Self.elapsed(p?.elapsedMs ?? 0))").font(.caption).foregroundColor(palette.muted)
                }
                ProgressView(value: min(1, max(0, (p?.percent ?? 0) / 100))).tint(palette.primaryBg)
                Text(p?.message ?? "Starting…").font(.caption).foregroundColor(palette.ink).lineLimit(3)
                if let bg = p?.background, !bg.isEmpty { Text(bg).font(.caption2).foregroundColor(palette.muted) }
                ForEach(p?.stages ?? []) { stage in
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: Self.icon(stage.state))
                            .foregroundColor(stage.state == "active" ? palette.accentDot : stage.state == "done" ? palette.ink : palette.muted)
                            .frame(width: 18)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(stage.label).font(.subheadline.bold())
                                .foregroundColor(stage.state == "pending" || stage.state == "skipped" ? palette.muted : palette.ink)
                            if !stage.detail.isEmpty { Text(stage.detail).font(.caption2).foregroundColor(palette.muted) }
                        }
                    }
                }
                Button { captures.cancel() } label: {
                    Text("Stop capture")
                        .font(.subheadline.bold())
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(palette.secondaryBg)
                        .foregroundColor(palette.secondaryInk)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                }
                Text("Keep Field open on this screen until the capture finishes.").font(.caption2).foregroundColor(palette.muted)
            }
        }
    }

    private static func icon(_ state: String) -> String {
        switch state {
        case "done": return "checkmark.circle.fill"
        case "active": return "circle.dotted"
        case "skipped": return "minus.circle"
        default: return "circle"
        }
    }

    private static func elapsed(_ ms: Double) -> String {
        let s = Int(ms / 1000)
        return s >= 60 ? "\(s / 60) min \(s % 60) s" : "\(s) s"
    }

    // MARK: finished capture

    private func summaryCard(_ c: PropertyCapture) -> some View {
        FieldCard(palette: palette) {
            Text(Self.statusLine(c, active: false)).font(.caption).foregroundColor(palette.muted)
            if let error = c.error { Text(error).font(.caption).foregroundColor(palette.warningInk) }
            if let h = c.health {
                Text(h.title).font(.subheadline.bold()).foregroundColor(palette.ink)
                ForEach(h.lines.prefix(4), id: \.self) { Text($0).font(.caption2).foregroundColor(palette.muted) }
            }
            if c.status == "finished" {
                if captures.syncing.contains(c.id) {
                    HStack(spacing: 8) {
                        ProgressView().tint(palette.primaryBg)
                        Text("Saving to your account…").font(.caption).foregroundColor(palette.muted)
                    }
                } else if FieldCrm.cloudUserID == nil {
                    Text("Sign in under Settings to save this capture to your account, where Studio shows it on the property.")
                        .font(.caption).foregroundColor(palette.muted)
                } else if c.cloudStatus == "complete" {
                    Text("Saved to your account. Studio shows it under Capture data on any project at this address.")
                        .font(.caption).foregroundColor(palette.muted)
                } else {
                    if let e = c.cloudError { Text(e).font(.caption).foregroundColor(palette.warningInk) }
                    actionButton("Save to my account", primary: false) { captures.saveToAccount(c.id) }
                }
            }
            HStack {
                if FileManager.default.fileExists(atPath: captures.fileURL(c.id, "context.md").path) {
                    Button("Share context.md") { store.shareURL = captures.fileURL(c.id, "context.md") }
                        .font(.caption.bold()).foregroundColor(palette.secondaryInk)
                }
                Spacer()
                Button("Remove from phone") { confirmRemove = true }
                    .font(.caption.bold()).foregroundColor(palette.warningInk)
            }
            .confirmationDialog("Remove this capture from the phone?", isPresented: $confirmRemove, titleVisibility: .visible) {
                Button("Remove", role: .destructive) {
                    captures.remove(c.id)
                    store.go(.visits)
                }
            } message: {
                Text(c.cloudStatus == "complete" ? "The copy in your account stays; delete it from Studio’s Capture data." : "It hasn’t been saved to your account, so it will be gone.")
            }
        }
    }

    private func photosCard(_ c: PropertyCapture) -> some View {
        FieldCard(palette: palette) {
            Text("On-site photos").font(.headline).foregroundColor(palette.ink)
            if c.canAddPhotos {
                Text("Photos of the yard as it is today. Each keeps its GPS location, compass heading and time, and the AI is told to trust them over the map sources.")
                    .font(.caption).foregroundColor(palette.muted)
                TextField("Note for the next photo (optional)", text: $note)
                    .padding(10)
                    .background(palette.well)
                    .foregroundColor(palette.ink)
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(palette.line, lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                actionButton("Take on-site photo", primary: true) { showCamera = true }
            } else {
                Text("On-site photos can be added once a capture finishes.").font(.caption).foregroundColor(palette.muted)
            }
            ForEach(c.onsite.reversed()) { photo in
                HStack(spacing: 10) {
                    CaptureThumbnail(url: captures.fileURL(c.id, photo.file))
                        .frame(width: 64, height: 48)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(Self.photoTitle(photo)).font(.caption.bold()).foregroundColor(palette.ink)
                        Text(Self.photoDetail(photo)).font(.caption2).foregroundColor(palette.muted).lineLimit(2)
                    }
                    Spacer()
                    Button { captures.removeOnsitePhoto(c.id, file: photo.file) } label: {
                        Image(systemName: "trash").foregroundColor(palette.muted)
                    }
                    .accessibilityLabel("Remove photo")
                }
            }
        }
    }

    private static func photoTitle(_ p: CaptureOnsitePhoto) -> String {
        let heading = p.heading.map { " facing \(Field3D.compass($0))" } ?? ""
        return "Photo\(heading)"
    }

    private static func photoDetail(_ p: CaptureOnsitePhoto) -> String {
        let time = DateFormatter.localizedString(from: Date(timeIntervalSince1970: p.created / 1000), dateStyle: .none, timeStyle: .short)
        let gps = p.fix.map { "GPS ±\(Int($0.accuracy.rounded())) m" } ?? "No GPS fix"
        return [time, gps, p.note].compactMap { $0 }.joined(separator: " · ")
    }

    private func actionButton(_ title: String, primary: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.bold())
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(primary ? palette.primaryBg : palette.secondaryBg)
                .foregroundColor(primary ? palette.primaryInk : palette.secondaryInk)
                .clipShape(RoundedRectangle(cornerRadius: 10))
        }
    }
}

private struct CaptureThumbnail: View {
    let url: URL
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image { Image(uiImage: image).resizable().scaledToFill() } else { Color.gray.opacity(0.2) }
        }
        .task(id: url) {
            let url = url
            image = await Task.detached { () -> UIImage? in
                guard let full = UIImage(contentsOfFile: url.path) else { return nil }
                return full.preparingThumbnail(of: CGSize(width: 160, height: 120))
            }.value
        }
    }
}
