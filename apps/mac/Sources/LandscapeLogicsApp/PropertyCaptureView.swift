// Property Capture window: enter an address, collect imagery and facts about the property from public
// sources into a folder named after it, with a context.md for building it in Landscape Logics through an AI assistant (MCP).

import AppKit
import LandscapeLogicsCore
import ImageIO
import Security
import SwiftUI

@MainActor
final class PropertyCaptureModel: ObservableObject {
    enum Phase: Equatable { case setup, running, finished, cancelled, failed(String) }

    struct Thumb: Identifiable { let id: URL; let image: NSImage }

    @Published var address = ""
    @Published var matches: [AddressMatch] = []
    @Published var selection: AddressMatch.ID?
    @Published var searching = false
    @Published var searchStatus = ""
    /// The address the current matches are for.
    @Published var searchedAddress = ""
    @Published var options = CaptureOptions()
    @Published var baseFolder: URL
    @Published var phase: Phase = .setup
    @Published var progress = 0.0
    @Published var done = 0
    @Published var total = 0
    @Published var message = ""
    /// The lidar analysis, which runs alongside the images: its progress, then its result.
    @Published var lidarStatus: String?
    /// When the capture started and ended, for the clock on the progress screen.
    @Published var startedAt: Date?
    @Published var endedAt: Date?
    @Published var thumbs: [Thumb] = []
    @Published var imageCount = 0
    @Published var folder: URL?
    /// The finished capture's report, for the address check and the Landscape Logics export.
    @Published var report: PropertyReport?
    /// Recorded building outlines around the match, for picking the house on the map.
    @Published var buildings: [BuildingRecord] = []
    @Published var picked: BuildingRecord?
    @Published var loadingBuildings = false
    /// A tax parcel found for the selected address, when the county publishes one.
    @Published var parcel: ParcelRecord?
    @Published var loadingParcel = false
    /// The user clicked a building (rather than the capture finding it from the address).
    @Published var userPicked = false
    private var task: Task<Void, Never>?

    static let folderKey = "PropertyCaptureFolder"

    /// The chosen folder, or Documents/Landscape Logics Property Captures.
    static func savedFolder() -> URL {
        UserDefaults.standard.string(forKey: folderKey).map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Landscape Logics Property Captures", isDirectory: true)
    }

    init() {
        baseFolder = Self.savedFolder()
        // Google Street View and 3D views get a Maps key from the mapsKey Cloud Function after sign-in; a key typed
        // into older builds is no longer used, so remove it from the keychain.
        GoogleKeyStore.forget()
        options.streetView = AccountStore.shared.isSignedIn
        options.google3d = AccountStore.shared.isSignedIn
    }

    var selectedMatch: AddressMatch? { matches.first { $0.id == selection } }

    func search() {
        let q = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, !searching else { return }
        searching = true
        searchStatus = "Searching…"
        Task {
            let found = await PropertyCaptureEngine.search(q)
            matches = found
            searchedAddress = address
            selection = found.first?.id
            searchStatus = found.isEmpty ? "No matches. Try adding the city and state or ZIP code." : ""
            searching = false
            loadBuildings()
        }
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Choose"
        panel.message = "Each capture goes in its own folder named after the address and ending in .landscapelogics, inside this folder."
        panel.directoryURL = FileManager.default.fileExists(atPath: baseFolder.path) ? baseFolder : baseFolder.deletingLastPathComponent()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        baseFolder = url
        UserDefaults.standard.set(url.path, forKey: Self.folderKey)
    }

    /// Picks up a folder change made elsewhere: the window stays alive (hidden) when closed.
    func refreshFolder() { baseFolder = Self.savedFolder() }

    func start() {
        guard let match = selectedMatch else { return }
        refreshFolder()
        let typed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = typed.isEmpty ? match.label : typed
        phase = .running
        progress = 0; done = 0; total = 0; imageCount = 0
        message = "Starting…"
        lidarStatus = nil
        startedAt = Date(); endedAt = nil
        thumbs = []
        folder = nil
        var opts = options
        if userPicked, let p = picked { opts.targetLat = p.lat; opts.targetLon = p.lon } else { opts.targetLat = nil; opts.targetLon = nil }
        let base = baseFolder
        task = Task {
            defer { endedAt = Date() }
            do {
                try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
                let key = opts.streetView || opts.google3d ? try await Self.mapsKey() : nil
                let f = try await PropertyCaptureEngine.run(match: match, address: name, options: opts, googleKey: key, baseFolder: base) { [weak self] e in
                    self?.handle(e)
                }
                folder = f
                report = Self.loadReport(f)
                progress = 1
                phase = .finished
                // The design stays in the capture folder; signed in, it is also kept in the account and uploaded.
                CRMStore.shared.keepFinishedCapture(in: f)
            } catch is CancellationError {
                phase = .cancelled
            } catch {
                phase = .failed(error.localizedDescription)
            }
        }
    }

    struct SignInRequired: LocalizedError {
        var errorDescription: String? { "Sign in with Google (Account menu) to use Google Street View and 3D views, or turn them off." }
    }

    /// The Google Maps key for this capture, from the mapsKey Cloud Function; kept in memory only.
    private static func mapsKey() async throws -> String {
        let account = AccountStore.shared
        guard account.isSignedIn else { throw SignInRequired() }
        let idToken = try await account.validSession().idToken
        return try await MapsKey.fetch(idToken: idToken, appCheckToken: await AppCheck.limitedUseToken(http: account.http), http: account.http)
    }

    private func handle(_ e: CaptureEvent) {
        done = e.done
        total = e.total
        progress = e.fraction
        message = e.message
        lidarStatus = e.background
        if let url = e.image {
            if folder == nil { folder = url.deletingLastPathComponent().deletingLastPathComponent() }
            imageCount += 1
            if let img = Self.thumbnail(url) {
                thumbs.insert(Thumb(id: url, image: img), at: 0)
                // Keep every image a capture takes (about 100): a cap of 48 pushed the Street View photos out of
                // the grid once the 3D views came in, which looked like they were missing.
                if thumbs.count > 400 { thumbs.removeLast() }
            }
        }
    }

    func cancel() { task?.cancel() }

    static func loadReport(_ folder: URL) -> PropertyReport? {
        (try? Data(contentsOf: folder.appendingPathComponent("metadata.json"))).flatMap(PropertyReport.read)
    }

    func reset() {
        phase = .setup
        refreshFolder()
        thumbs = []
        folder = nil
        report = nil
    }

    func reveal() {
        guard let folder else { return }
        NSWorkspace.shared.activateFileViewerSelecting([folder.appendingPathComponent("context.md")])
    }

    func openDesign() {
        guard let folder else { return }
        let url = CRMStore.shared.urlForOpeningCapture(in: folder)
            ?? report?.designFile.map { folder.appendingPathComponent($0) }
        guard let url else { return }
        NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { _, _, error in
            if let error { NSAlert(error: error).runModal() }
        }
    }

    func openContext() {
        guard let folder else { return }
        NSWorkspace.shared.open(folder.appendingPathComponent("context.md"))
    }

    static func thumbnail(_ url: URL) -> NSImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 320] as CFDictionary)
        else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
    }
}

struct PropertyCaptureView: View {
    @StateObject private var model = PropertyCaptureModel()

    var body: some View {
        VStack(spacing: 0) {
            WorkspaceHeader(title: "Capture Property", symbol: "camera.viewfinder") {
                // Which build is capturing: also written at the top of each capture's context.md.
                Text("Landscape Logics for Mac \(BuildInfo.short)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            Group {
                if model.phase == .setup { setup } else { progressView }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            footer
        }
        .frame(minWidth: 640, minHeight: 620)
        .onAppear { if model.phase == .setup { model.refreshFolder() } }
    }

    // MARK: Setup

    private var setup: some View {
        Form {
            Section {
                HStack {
                    TextField("Address", text: $model.address, prompt: Text("Street address, city, state"))
                        .textFieldStyle(.roundedBorder)
                        .labelsHidden()
                    // Return searches until there is a match for the address as typed; then it starts the capture.
                    if model.matches.isEmpty || model.address != model.searchedAddress {
                        Button("Find", action: model.search)
                            .keyboardShortcut(.defaultAction)
                            .disabled(model.address.trimmingCharacters(in: .whitespaces).isEmpty || model.searching)
                    } else {
                        Button("Find", action: model.search)
                            .disabled(model.address.trimmingCharacters(in: .whitespaces).isEmpty || model.searching)
                    }
                }
                if model.searching || !model.searchStatus.isEmpty {
                    HStack(spacing: 6) {
                        if model.searching { ProgressView().controlSize(.small) }
                        Text(model.searchStatus).foregroundStyle(.secondary)
                    }
                }
                if !model.matches.isEmpty {
                    Picker("Match", selection: $model.selection) {
                        ForEach(model.matches) { m in
                            VStack(alignment: .leading, spacing: 1) {
                                Text(m.label).lineLimit(2)
                                Text(m.source).font(.caption).foregroundStyle(.secondary)
                            }
                            .tag(Optional(m.id))
                        }
                    }
                    .pickerStyle(.radioGroup)
                    .labelsHidden()
                    .onChange(of: model.selection) { model.loadBuildings() }
                    BuildingPickMap(model: model)
                }
            } header: {
                Text("Address")
            } footer: {
                Text("The address is looked up with Apple Maps and OpenStreetMap.").font(.caption).foregroundStyle(.secondary)
            }

            Section("Sources") {
                toggle("3D orbit (Apple Maps Flyover)", "Views from every side and angle, all aimed at the building", $model.options.flyover)
                toggle("3D views (Google Photorealistic 3D)", "Framed on the lot, landscape first: the lot and its trees, the yard from above and low, then the house. Needs Google sign-in", $model.options.google3d)
                toggle("Street level (Apple Look Around)", "Photos from the street toward the house", $model.options.lookAround)
                toggle("Top-down imagery", "Esri aerial photo to scale with the outline marked, plus Apple satellite and street map", $model.options.aerial)
                toggle("Site facts and address check", "Building outline and address (USA Structures, OpenStreetMap), lot lines and assessor record, nearby street and features, slope", $model.options.siteInfo)
                toggle("USGS lidar (US)", "Measured roof heights and pitch, trees with heights and crowns, a point cloud and 1 m terrain. The first time, sets up a small Python environment (about a minute)", $model.options.lidar)
                toggle("Google Street View", "Photos from Google's street-level imagery. Needs Google sign-in", $model.options.streetView)
                if model.options.streetView {
                    Toggle("Close-ups of the front, entry, beds and side yards (about 15 more images)", isOn: $model.options.closeups)
                        .font(.callout)
                    Toggle("Photos of each tree the street can see, for naming species (needs lidar; up to \(PropertyCaptureEngine.treePhotoLimit(model.options.coverage) * 2) more images)", isOn: $model.options.treePhotos)
                        .font(.callout)
                        .disabled(!model.options.lidar)
                }
                if model.options.streetView || model.options.google3d {
                    Text(AccountStore.shared.isSignedIn
                         ? "Uses Landscape Logics’ Google Maps access for your account; nothing to enter."
                         : "Sign in with Google (Account menu) to use Google Street View and 3D views.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }

            Section {
                Picker("Coverage", selection: $model.options.coverage) {
                    ForEach(CaptureOptions.Coverage.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                Text("About \(PropertyCaptureEngine.estimatedImages(model.options)) images. \(coverageNote)")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Save to") {
                HStack {
                    Image(systemName: "folder").foregroundStyle(.secondary)
                    Text(model.baseFolder.path(percentEncoded: false).replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                        .lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button("Choose…", action: model.chooseFolder)
                }
                Text("A new folder named after the address and ending in .landscapelogics, with the images, context.md and metadata.json.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private var coverageNote: String {
        switch model.options.coverage {
        case .quick: "Two rings of 3D views; under a minute."
        case .standard: "Three rings plus wide views; a minute or two."
        case .detailed: "Dense rings for photogrammetry; several minutes."
        }
    }

    private func toggle(_ title: String, _ detail: String, _ isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    // MARK: Progress

    private var progressView: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                    Text(statusTitle).font(.headline)
                    Spacer()
                    if model.total > 0 {
                        Text("\(model.done) of \(model.total) · \(Int((model.progress * 100).rounded()))%")
                            .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
                clock
                ProgressView(value: model.progress)
                    .tint(LandscapeLogicsStyle.accent)
                Text(statusDetail)
                    .font(.callout).foregroundStyle(.secondary).lineLimit(2)
                if let l = model.lidarStatus {
                    Label { Text("Lidar: " + l).lineLimit(2) } icon: { Image(systemName: "dot.radiowaves.up.forward") }
                        .font(.callout).foregroundStyle(.secondary)
                        .help("The USGS lidar analysis runs alongside the images.")
                }
                if model.phase == .finished, let c = model.report?.addressCheck { addressBanner(c) }
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)

            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 132), spacing: 8)], spacing: 8) {
                    ForEach(model.thumbs) { t in
                        Image(nsImage: t.image)
                            .resizable()
                            .aspectRatio(4 / 3, contentMode: .fill)
                            .frame(minWidth: 0, maxWidth: .infinity)
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .help(t.id.lastPathComponent)
                            .onTapGesture(count: 2) { NSWorkspace.shared.open(t.id) }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 16)
            }
        }
    }

    /// Time since the capture started, and a rough time left once enough of it is done.
    private var clock: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            if let start = model.startedAt {
                let end = model.endedAt ?? ctx.date
                let elapsed = max(0, end.timeIntervalSince(start))
                HStack(spacing: 6) {
                    Image(systemName: "clock")
                    Text(model.endedAt == nil ? "\(Self.duration(elapsed)) elapsed" : "Took \(Self.duration(elapsed))")
                    if model.endedAt == nil, let left = Self.timeLeft(elapsed: elapsed, fraction: model.progress) {
                        Text("· about \(left) left")
                    }
                }
                .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
            }
        }
    }

    static func duration(_ t: TimeInterval) -> String {
        let s = Int(t)
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }

    /// Straight-line estimate from the share done; shown only after 20 s and 5 %, when it means something.
    static func timeLeft(elapsed: TimeInterval, fraction: Double) -> String? {
        guard elapsed >= 20, fraction >= 0.05, fraction < 1 else { return nil }
        let left = elapsed / fraction * (1 - fraction)
        if left < 60 { return "\(max(5, Int(left / 5) * 5)) s" }
        let m = Int((left / 60).rounded())
        return m == 1 ? "1 min" : "\(m) min"
    }

    private func addressBanner(_ c: AddressCheck) -> some View {
        let (symbol, color, title): (String, Color, String) = switch c.verdict {
        case .confirmed: ("checkmark.seal.fill", .green, "Address confirmed")
        case .mismatch: ("exclamationmark.triangle.fill", .orange, "This may not be the right house")
        case .unverified: ("questionmark.circle.fill", .secondary, "Address not verified")
        }
        return HStack(alignment: .top, spacing: 8) {
            Image(systemName: symbol).foregroundStyle(color).font(.title3)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.callout.weight(.semibold))
                Text(c.summary).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(color.opacity(0.1), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private var statusTitle: String {
        switch model.phase {
        case .running: "Capturing \(model.address)"
        case .finished: "Capture complete"
        case .cancelled: "Capture stopped"
        case .failed: "Capture failed"
        case .setup: ""
        }
    }

    private var statusDetail: String {
        switch model.phase {
        case .running: model.message
        case .finished: "\(model.imageCount) images and context.md saved in \(model.folder?.lastPathComponent ?? "the folder")."
        case .cancelled: model.folder == nil ? "Nothing was saved." : "\(model.imageCount) images and a partial context.md were kept."
        case .failed(let msg): msg
        case .setup: ""
        }
    }

    // MARK: Footer

    private var footer: some View {
        HStack {
            switch model.phase {
            case .setup:
                Text("Imagery stays subject to Apple's, Esri's and Google's terms: for your own reference and modeling.")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                Spacer()
                if model.matches.isEmpty || model.address != model.searchedAddress {
                    Button("Start Capture", action: model.start)
                        .disabled(model.selectedMatch == nil || !anySource)
                } else {
                    Button("Start Capture", action: model.start)
                        .keyboardShortcut(.defaultAction)
                        .disabled(model.selectedMatch == nil || !anySource)
                }
            case .running:
                Spacer()
                Button("Cancel", action: model.cancel).keyboardShortcut(.cancelAction)
            case .finished, .cancelled, .failed:
                Button("New Capture", action: model.reset)
                Spacer()
                if model.folder != nil {
                    if model.report?.designFile != nil {
                        Button("Open in Landscape Logics", action: model.openDesign)
                            .help("Opens the design written with the capture: aerial, terrain, house, lot lines, trees and photo views")
                    }
                    Button("Open context.md", action: model.openContext)
                    Button("Show in Finder", action: model.reveal).keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    private var anySource: Bool {
        let o = model.options
        return o.flyover || o.lookAround || o.aerial || o.siteInfo || ((o.streetView || o.google3d) && AccountStore.shared.isSignedIn)
    }
}

/// The Google Maps Platform API key older builds saved in the login keychain; only removed now.
enum GoogleKeyStore {
    static let service = "app.groundwork.native.google-maps-api-key"

    static func forget() {
        SecItemDelete([kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: "default"] as CFDictionary)
    }
}

struct PropertyCaptureCommands: Commands {
    @Environment(\.openWindow) private var openWindow
    /// Settings → Features → Property capture.
    @AppStorage(StudioFeatureFlags.storageKey) private var features = ""

    var body: some Commands {
        CommandGroup(after: .newItem) {
            if StudioFeatureFlags(json: features).isOn(.propertyCapture) {
                Button("Capture Property from Address…") { openWindow(id: PropertyCaptureView.windowID) }
                    .keyboardShortcut("n", modifiers: [.command, .option])
            }
        }
    }
}

extension PropertyCaptureView {
    static let windowID = "property-capture"
}
