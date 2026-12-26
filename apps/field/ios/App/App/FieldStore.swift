import Combine
import Foundation
import SwiftUI
import UIKit

enum FieldPage {
    case visits, setup, workspace, settings, privacy, inbox, capture
}

enum WorkspaceTab: String, CaseIterable, Identifiable {
    case map, photos, notes, pack
    var id: String { rawValue }
    var label: String {
        switch self {
        case .map: return "Site map"
        case .photos: return "Photos"
        case .notes: return "Notes"
        case .pack: return "Job pack"
        }
    }
}

struct DraftFeature {
    var kind: ZoneKind = .bed
    var name: String = ""
    var points: [Position] = []
    var gps: Bool = false
    var accuracy: Double? = nil
}

private struct PersistedIndex: Codable {
    var selected: String?
    var appearance: AppearanceMode?
    var serverUrl: String
    var teamKey: String
    // Older builds saved a Google Maps key here as "googleKey". Decoding skips it now, so the next save drops it.
    var visits: [Visit]

    init(selected: String?, appearance: AppearanceMode?, serverUrl: String, teamKey: String, visits: [Visit]) {
        self.selected = selected
        self.appearance = appearance
        self.serverUrl = serverUrl
        self.teamKey = teamKey
        self.visits = visits
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        selected = try container.decodeIfPresent(String.self, forKey: .selected)
        appearance = try container.decodeIfPresent(AppearanceMode.self, forKey: .appearance)
        serverUrl = try container.decodeIfPresent(String.self, forKey: .serverUrl) ?? ""
        teamKey = try container.decodeIfPresent(String.self, forKey: .teamKey) ?? ""
        visits = try container.decodeIfPresent([Visit].self, forKey: .visits) ?? []
    }
}

private struct PersistedAccountState: Codable {
    var schemaVersion: Int = 2
    var lastVerifiedCloudUserID: String?
    var ownerlessVisitMigrationVersion: Int
    var legacyThemeMigrationUID: String?
    var legacyTheme: FieldThemePreference
    var themes: [String: FieldThemePreference]

    init() {
        ownerlessVisitMigrationVersion = 0
        legacyTheme = FieldThemePreference(studioTheme: .dark, modified: 0, needsCloudSync: false)
        themes = [:]
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        lastVerifiedCloudUserID = try container.decodeIfPresent(String.self, forKey: .lastVerifiedCloudUserID)
        ownerlessVisitMigrationVersion = max(
            0,
            try container.decodeIfPresent(Int.self, forKey: .ownerlessVisitMigrationVersion) ?? 0
        )
        legacyThemeMigrationUID = try container.decodeIfPresent(String.self, forKey: .legacyThemeMigrationUID)
        legacyTheme = try container.decodeIfPresent(FieldThemePreference.self, forKey: .legacyTheme)
            ?? FieldThemePreference(studioTheme: .dark, modified: 0, needsCloudSync: false)
        themes = try container.decodeIfPresent([String: FieldThemePreference].self, forKey: .themes) ?? [:]
    }
}

@MainActor
final class FieldStore: ObservableObject {
    @Published var page: FieldPage = .visits
    @Published var tab: WorkspaceTab = .map
    @Published var visits: [Visit] = []
    @Published var activeId: String?
    @Published var activePack: JobPack?
    @Published var selectedZoneId: String?
    @Published var draft: DraftFeature?
    @Published var walkPerimeter = false

    @Published var appearance: AppearanceMode = .dark
    @Published var serverUrl: String = ""
    @Published var teamKey: String = ""
    /// The 3D views capture in progress: its source, status, latest view and the Google page running it.
    @Published var views3DSource: String?
    @Published var views3DStatus = ""
    @Published var views3DPreview: UIImage?
    @Published var google3D: Google3DCapture?
    @Published var views3DKeyPending = false
    private var views3DCancelled = false

    @Published var candidates: [ParcelCandidate] = []
    /// The address page is picking a property to capture rather than to visit.
    @Published var setupForCapture = false
    /// Property Captures on this phone (FieldPropertyCapture.swift).
    let captures: FieldCaptures
    @Published private(set) var addressResults: [AddressCandidate] = []
    @Published private(set) var addressSuggestions: [FieldGis.AddressSuggestion] = []
    @Published private(set) var addressStatus = ""
    private var addressTask: Task<Void, Never>?
    @Published var inboxEntries: [InboxEntry] = []
    @Published private(set) var cloudProjects: [StudioProjectSummary] = []
    @Published var studioProjectPreview: StudioProjectPreview?
    @Published private(set) var cloudProjectsLoading = false
    @Published private(set) var studioProjectRefreshing = false
    @Published private(set) var cloudProjectsStatus = ""

    @Published var bannerText: String = ""
    @Published var bannerWarning: Bool = false
    @Published var busyText: String = ""
    @Published var shareURL: URL?

    let location = FieldLocationManager()
    let network = FieldNetworkMonitor()
    let audio = FieldAudioRecorder()

    private let rootDir: URL
    private var cancellables = Set<AnyCancellable>()
    private var autoLookupDone = false
    private var lastGpsTraceTime: Double = 0
    private var activeMemoId: String?
    private var activeMemoZoneId: String?
    /// Walk and talk in progress: its id, the stretch being recorded now, and one waiting for its photo.
    @Published private(set) var walkId: String?
    @Published private(set) var walkPhotos = 0
    private var walkStretch: (id: String, zoneId: String?, started: Date)?
    private var walkPending: (id: String, zoneId: String?)?
    private var walkTranscriptions: Task<Void, Never>?
    var isWalking: Bool { walkId != nil }
    private var cloudSyncRunning = false
    private var cloudSyncRequested = false
    private var observingCloudAccount = false
    private var lastVerifiedCloudUserID: String?
    private var ownerlessVisitMigrationVersion = 0
    private var legacyThemeMigrationUID: String?
    private var legacyTheme = FieldThemePreference(studioTheme: .dark, modified: 0, needsCloudSync: false)
    private var accountThemes: [String: FieldThemePreference] = [:]
    private var stopStudioThemeObservation: (() -> Void)?
    private var observedCloudUserID: String?
    @Published var cloudAccount: String?

    private var currentVerifiedCloudUserID: String? { FieldCrm.cloudUserID }
    private var themeAccountUserID: String? { FieldCrm.cloudUserID ?? lastVerifiedCloudUserID }

    var visibleVisits: [Visit] {
        let verifiedUserID = currentVerifiedCloudUserID
        return visits.filter {
            FieldVisitAccessPolicy.isVisible($0, verifiedUserID: verifiedUserID)
        }
    }

    var localLegacyVisits: [Visit] {
        let verifiedUserID = currentVerifiedCloudUserID
        return visits.filter {
            FieldVisitAccessPolicy.isLocallyLegacyVisible($0, verifiedUserID: verifiedUserID)
        }
    }

    var legacyClaimableVisitCount: Int {
        visits.lazy.filter(FieldOwnerlessVisitMigrationPolicy.isClaimable).count
    }

    private var openableVisits: [Visit] { visibleVisits + localLegacyVisits }

    var activeVisit: Visit? {
        guard let activeId else { return nil }
        return openableVisits.first(where: { $0.id == activeId })
    }

    var pendingSyncCount: Int {
        let account = currentVerifiedCloudUserID
        let hasTeamServer = !teamKey.isEmpty && !serverUrl.isEmpty
        return visibleVisits.filter { visit in
            guard visit.practice != true else { return false }
            if let owner = visit.cloudSyncOwner {
                let hasStalePackages = visit.cloudStalePackages?.contains {
                    $0.ownerID == owner
                } == true
                return owner == account && (
                    FieldSyncPolicy.needsCloudUpload(
                        localRevision: visit.revision,
                        syncedRevision: visit.cloudSyncedRevision ?? 0,
                        remoteRevision: visit.cloudRemoteRevision ?? 0
                    ) || hasStalePackages
                )
            }
            guard FieldVisitAccessPolicy.canAutoSync(visit, verifiedUserID: account) else {
                return false
            }
            return hasTeamServer && (visit.syncedRevision ?? 0) < visit.revision
        }.count
    }

    init() {
        captures = FieldCaptures()
        #if DEBUG
        AppearanceMode.assertStudioThemeCases()
        FieldCrm.assertStudioThemeCases()
        FieldSyncPolicy.assertPackageCleanupCases()
        FieldSyncPolicy.assertRevisionConflictCases()
        FieldVisitAccessPolicy.assertAccessCases()
        FieldOwnerlessVisitMigrationPolicy.assertMigrationCases()
        FieldThemePreferencePolicy.assertPreferenceCases()
        FieldOfflineMapProjection.assertProjectionCases()
        FieldExport.assertArchiveCases()
        #endif
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        rootDir = base.appendingPathComponent("native-field", isDirectory: true)
        try? FileManager.default.createDirectory(at: rootDir, withIntermediateDirectories: true)
        loadAccountState()
        loadIndex()
        applyTheme(for: themeAccountUserID)

        location.$fix
            .receive(on: RunLoop.main)
            .sink { [weak self] fix in
                guard let self, let fix else { return }
                self.handleFix(fix)
            }
            .store(in: &cancellables)

        network.$isOnline
            .receive(on: RunLoop.main)
            .sink { [weak self] online in
                if online {
                    self?.captures.saveWaiting()
                    self?.triggerAutoSync()
                    self?.refreshCloudProjects()
                }
            }
            .store(in: &cancellables)

        audio.objectWillChange
            .sink { [weak self] in self?.objectWillChange.send() }
            .store(in: &cancellables)

        location.start()
    }

    private var indexURL: URL { rootDir.appendingPathComponent("visits.json") }
    private var accountStateURL: URL { rootDir.appendingPathComponent("account-state.json") }

    private func loadAccountState() {
        guard let data = try? Data(contentsOf: accountStateURL),
              let state = try? JSONDecoder().decode(PersistedAccountState.self, from: data) else { return }
        lastVerifiedCloudUserID = validAccountID(state.lastVerifiedCloudUserID)
        ownerlessVisitMigrationVersion = state.ownerlessVisitMigrationVersion
        legacyThemeMigrationUID = validAccountID(state.legacyThemeMigrationUID)
        legacyTheme = state.legacyTheme
        accountThemes = state.themes.filter { validAccountID($0.key) != nil }
    }

    private func loadIndex() {
        guard let data = try? Data(contentsOf: indexURL),
              let doc = try? JSONDecoder().decode(PersistedIndex.self, from: data) else { return }
        let migration = FieldOwnerlessVisitMigrationPolicy.migrate(
            doc.visits,
            completedVersion: ownerlessVisitMigrationVersion
        )
        var syncStateChanged = false
        visits = migration.0.map { visit in
            let state = FieldSyncPolicy.normalizeLegacyAcknowledgement(
                localRevision: visit.revision,
                syncedRevision: visit.cloudSyncedRevision ?? 0,
                remoteRevision: visit.cloudRemoteRevision ?? 0
            )
            guard state.changed else { return visit }
            syncStateChanged = true
            var normalized = visit
            normalized.cloudSyncedRevision = state.syncedRevision
            normalized.cloudRemoteRevision = state.remoteRevision
            return normalized
        }
        if migration.2 {
            ownerlessVisitMigrationVersion = migration.1
        }
        if let oldAppearance = doc.appearance, accountThemes.isEmpty, legacyTheme.modified == 0 {
            legacyTheme = FieldThemePreference(
                studioTheme: oldAppearance,
                modified: 0,
                needsCloudSync: legacyTheme.needsCloudSync
            )
        }
        applyTheme(for: themeAccountUserID)
        serverUrl = doc.serverUrl
        teamKey = doc.teamKey
        if let sel = doc.selected, openableVisits.contains(where: { $0.id == sel }) {
            activeId = sel
            activePack = loadPack(visitId: sel)
            page = .workspace
        }
        if migration.2 || syncStateChanged {
            saveIndex()
            saveAccountState()
        }
    }

    func saveIndex() {
        let doc = PersistedIndex(
            selected: activeId,
            appearance: lastVerifiedCloudUserID == nil ? legacyTheme.studioTheme : nil,
            serverUrl: serverUrl,
            teamKey: teamKey,
            visits: visits
        )
        if let data = try? JSONEncoder().encode(doc) {
            try? data.write(to: indexURL, options: .atomic)
        }
    }

    private func updateCloudStalePackages(
        visitID: String,
        owner: String,
        packages: [FieldCloudStalePackage]
    ) {
        guard let index = visits.firstIndex(where: {
            $0.id == visitID && $0.cloudSyncOwner == owner
        }) else { return }
        visits[index].cloudStalePackages = packages.isEmpty ? nil : packages
        saveIndex()
    }

    private func recordCloudUploadResult(
        visitID: String,
        owner: String,
        result: FieldVisitUploadResult
    ) -> Bool {
        guard let index = visits.firstIndex(where: {
            $0.id == visitID && $0.cloudSyncOwner == owner
        }) else { return false }
        let state = FieldSyncPolicy.apply(
            result,
            syncedRevision: visits[index].cloudSyncedRevision ?? 0,
            remoteRevision: visits[index].cloudRemoteRevision ?? 0
        )
        visits[index].cloudSyncedRevision = state.syncedRevision
        visits[index].cloudRemoteRevision = state.remoteRevision
        saveIndex()
        if case .staleRemoteRevision = result {
            return true
        }
        return false
    }

    private func saveAccountState() {
        var state = PersistedAccountState()
        state.lastVerifiedCloudUserID = lastVerifiedCloudUserID
        state.ownerlessVisitMigrationVersion = ownerlessVisitMigrationVersion
        state.legacyThemeMigrationUID = legacyThemeMigrationUID
        state.legacyTheme = legacyTheme
        state.themes = accountThemes
        guard let data = try? JSONEncoder().encode(state) else { return }
        try? data.write(to: accountStateURL, options: .atomic)
    }

    private func validAccountID(_ raw: String?) -> String? {
        guard let raw, !raw.isEmpty, raw.count <= 256,
              raw.range(of: #"^[A-Za-z0-9_-]+$"#, options: .regularExpression) != nil else { return nil }
        return raw
    }

    func setAppearance(_ theme: AppearanceMode) {
        let themeOwner = themeAccountUserID
        let previous = themeOwner.flatMap { accountThemes[$0]?.modified } ?? legacyTheme.modified
        let modified = FieldThemePreferencePolicy.nextModified(after: previous)
        appearance = theme
        let preference = FieldThemePreference(studioTheme: theme, modified: modified, needsCloudSync: true)
        if let owner = themeOwner {
            accountThemes[owner] = preference
        } else {
            legacyTheme = preference
        }
        saveAccountState()
        saveIndex()
        if let owner = FieldCrm.cloudUserID, owner == themeOwner {
            writeStudioTheme(preference, userID: owner)
        }
    }

    private func applyTheme(for userID: String?) {
        if let userID, let preference = accountThemes[userID] {
            appearance = preference.studioTheme
        } else {
            appearance = legacyTheme.studioTheme
        }
    }

    func mediaURL(visitId: String, relative: String) throws -> URL {
        guard visitId.range(of: #"^[a-fA-F0-9-]{36}$"#, options: .regularExpression) != nil,
              FieldArchivePath.isSafeMediaPath(relative) else {
            throw NSError(domain: "FieldStore", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid visit media path."])
        }
        let visitDir = rootDir.appendingPathComponent(visitId, isDirectory: true).standardizedFileURL
        let url = visitDir.appendingPathComponent(relative).standardizedFileURL
        guard url.path.hasPrefix(visitDir.path + "/") else {
            throw NSError(domain: "FieldStore", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid visit media path."])
        }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        return url
    }

    func loadPack(visitId: String) -> JobPack? {
        let url = rootDir.appendingPathComponent(visitId, isDirectory: true).appendingPathComponent("pack.json")
        guard let data = try? Data(contentsOf: url),
              let saved = try? JSONDecoder().decode(JobPack.self, from: data) else { return nil }
        // Packs saved before 0.2.2 kept the requested box as their bounds while their NYS tiles stick out past it,
        // which the package writer rejects. Widen them to their tiles and keep the corrected bounds.
        let pack = saved.withTileBounds()
        if pack != saved { savePack(visitId: visitId, pack: pack) }
        return pack
    }

    func savePack(visitId: String, pack: JobPack) {
        let dir = rootDir.appendingPathComponent(visitId, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(pack) {
            try? data.write(to: dir.appendingPathComponent("pack.json"), options: .atomic)
        }
    }

    func updateActiveVisit(_ mutate: (inout Visit) -> Void) {
        guard activeVisit != nil,
              let activeId,
              let idx = visits.firstIndex(where: { $0.id == activeId }) else { return }
        mutate(&visits[idx])
        visits[idx].revision = FieldSyncPolicy.nextRevisionAfterEdit(
            current: visits[idx].revision,
            remoteRevision: visits[idx].cloudRemoteRevision ?? 0
        )
        visits[idx].updated = Date().timeIntervalSince1970 * 1000.0
        saveIndex()
        if visits[idx].cloudSyncOwner != nil { triggerCloudSync() }
    }

    func setBanner(_ msg: String, warning: Bool = false) {
        bannerText = msg
        bannerWarning = warning
    }

    func syncLabel(for visit: Visit) -> String {
        if visit.practice ?? false { return "Training only" }
        if visit.ownerlessLegacy == true { return "Local legacy · not synced" }
        if visit.explicitlyUnowned == true { return "Saved on this device" }
        if visit.cloudSyncOwner != nil {
            let localRevision = visit.revision
            let syncedRevision = visit.cloudSyncedRevision ?? 0
            let remoteRevision = visit.cloudRemoteRevision ?? 0
            if FieldSyncPolicy.hasCloudRevisionConflict(
                localRevision: localRevision, remoteRevision: remoteRevision
            ) {
                return "Updated elsewhere; local changes need sync"
            }
            return FieldSyncPolicy.needsCloudUpload(
                localRevision: localRevision,
                syncedRevision: syncedRevision,
                remoteRevision: remoteRevision
            ) ? "Queued for cloud sync" : "Synced to Studio"
        }
        if teamKey.isEmpty || serverUrl.isEmpty { return "Saved on device" }
        if (visit.syncedRevision ?? 0) >= visit.revision { return "Synced" }
        return network.isOnline ? "Queued for sync" : "Offline · queued"
    }

    func go(_ next: FieldPage) {
        if page == .setup && next != .setup { resetAddressLookup() }
        if next == .setup { candidates = [] }
        if next == .visits {
            page = .visits
            clearActiveVisit()
            saveIndex()
        } else if next == .workspace, activeVisit == nil {
            page = .visits
            clearActiveVisit()
            saveIndex()
            return
        } else {
            page = next
        }
        bannerText = ""
    }

    func openVisit(_ visit: Visit) {
        guard let visible = openableVisits.first(where: { $0.id == visit.id }) else {
            clearActiveVisit()
            page = .visits
            setBanner("This visit belongs to a different Landscape Logics account.", warning: true)
            saveIndex()
            return
        }
        if page == .setup { resetAddressLookup() }
        activeId = visible.id
        activePack = loadPack(visitId: visible.id)
        selectedZoneId = nil
        draft = nil
        walkPerimeter = false
        tab = .map
        page = .workspace
        bannerText = ""
        saveIndex()
    }

    func openPracticeVisit() {
        if let existing = visibleVisits.first(where: { $0.practice ?? false }) {
            openVisit(existing)
            return
        }
        let (visit, pack) = FieldGeo.makePracticeVisit()
        visits.append(visit)
        savePack(visitId: visit.id, pack: pack)
        openVisit(visit)
    }

    private func clearActiveVisit() {
        if walkId != nil { endWalk() }
        activeId = nil
        activePack = nil
        selectedZoneId = nil
        draft = nil
        walkPerimeter = false
        activeMemoId = nil
        activeMemoZoneId = nil
    }

    func observeCloudAccount() {
        guard !observingCloudAccount else { return }
        observingCloudAccount = true
        FieldCrm.observeCloudAccountChanges { [weak self] in
            self?.refreshCloudAccount()
            self?.refreshCloudProjects()
            self?.triggerCloudSync()
        }
    }

    // MARK: - Location & Auto-Lookup / GPS Trace

    private func handleFix(_ fix: Fix) {
        if page == .workspace, let visit = activeVisit, !(visit.practice ?? false),
           var d = draft, d.gps {
            if fix.time > lastGpsTraceTime && fix.accuracy <= 12.0 && FieldGeo.distance(visit.target, fix.point) <= 500.0 && d.points.count < 400 {
                let minStep = max(1.2, min(4.0, fix.accuracy * 0.4))
                if d.points.last == nil || FieldGeo.distance(d.points.last!, fix.point) >= minStep {
                    lastGpsTraceTime = fix.time
                    d.points.append(fix.point)
                    d.accuracy = max(d.accuracy ?? 0, fix.accuracy)
                    draft = d
                }
            }
            return
        }
        if page == .visits && !autoLookupDone && fix.accuracy <= 30.0 {
            if let existing = visibleVisits.first(where: { !($0.practice ?? false) && $0.parcel != nil && FieldGeo.inParcel($0.parcel!, fix.point) }) {
                autoLookupDone = true
                openVisit(existing)
                return
            }
            if network.isOnline {
                autoLookupDone = true
                Task {
                    if let matches = try? await FieldGis.parcelsAt(lon: fix.point[0], lat: fix.point[1]), !matches.isEmpty, page == .visits {
                        candidates = matches.map {
                            ParcelCandidate(label: $0.record.address ?? "Current parcel", point: fix.point, parcel: $0, gps: fix.accuracy)
                        }
                    }
                }
            }
        }
    }

    private func resetAddressLookup() {
        addressTask?.cancel()
        addressTask = nil
        addressResults = []
        addressSuggestions = []
        addressStatus = ""
        candidates = []
    }

    func lookupByGPS() {
        guard let fix = location.fix else {
            resetAddressLookup()
            location.start()
            addressStatus = "Waiting for GPS signal. Try again or enter an address."
            return
        }
        selectAddress(AddressCandidate(label: "Current location", point: fix.point), accuracy: fix.accuracy)
    }

    func suggestAddresses(_ query: String) {
        resetAddressLookup()
        bannerText = ""
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard FieldGis.canSuggestAddresses(text), network.isOnline else { return }
        addressTask = Task {
            do {
                try await Task.sleep(for: .milliseconds(350))
                let suggestions = try await FieldGis.addressSuggestions(text)
                guard !Task.isCancelled else { return }
                addressSuggestions = suggestions
            } catch {
                // A completed search can show connection errors without interrupting typing.
            }
        }
    }

    func lookupAddress(_ query: String, magicKey: String? = nil) {
        resetAddressLookup()
        bannerText = ""
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)

        do {
            if magicKey == nil, let coordinates = try FieldGis.coordinates(in: text) {
                selectAddress(coordinates)
                return
            }
        } catch {
            addressStatus = error.localizedDescription
            return
        }

        guard text.count >= 4 else {
            addressStatus = "Enter a street address or coordinates."
            return
        }
        guard network.isOnline else {
            addressStatus = "Address search needs an internet connection. You can still use GPS or coordinates."
            return
        }
        addressStatus = "Searching addresses…"
        addressTask = Task {
            do {
                let results = try await FieldGis.addressSearch(text, magicKey: magicKey)
                guard !Task.isCancelled else { return }
                if magicKey != nil, let match = results.first {
                    await lookupParcel(match, accuracy: nil)
                } else if !results.isEmpty {
                    addressStatus = ""
                    addressResults = results
                } else {
                    let suggestions = magicKey == nil ? try await FieldGis.addressSuggestions(text) : []
                    guard !Task.isCancelled else { return }
                    addressSuggestions = suggestions
                    addressStatus = suggestions.isEmpty
                        ? "No matching New York address. Check the street number and add a city or ZIP code."
                        : ""
                }
            } catch {
                guard !Task.isCancelled else { return }
                addressStatus = "Address search is unavailable. Check your connection and try again."
            }
        }
    }

    func selectAddress(_ match: AddressCandidate, accuracy: Double? = nil) {
        resetAddressLookup()
        bannerText = ""
        addressTask = Task { await lookupParcel(match, accuracy: accuracy) }
    }

    private func lookupParcel(_ match: AddressCandidate, accuracy: Double?) async {
        guard !Task.isCancelled else { return }
        addressStatus = "Loading Monroe County parcels…"
        do {
            let matches = network.isOnline ? try await FieldGis.parcelsAt(lon: match.point[0], lat: match.point[1]) : []
            guard !Task.isCancelled else { return }
            addressStatus = ""
            if matches.isEmpty {
                candidates = [ParcelCandidate(label: match.label, point: match.point, parcel: nil, gps: accuracy)]
            } else {
                candidates = matches.map {
                    ParcelCandidate(label: $0.record.address ?? match.label, point: match.point, parcel: $0, gps: accuracy)
                }
            }
        } catch {
            guard !Task.isCancelled else { return }
            candidates = [ParcelCandidate(label: match.label, point: match.point, parcel: nil, gps: accuracy)]
            addressStatus = "Parcel lookup is unavailable. You can continue with the selected location."
        }
    }

    func startVisit(from candidate: ParcelCandidate) {
        let now = Date().timeIntervalSince1970 * 1000.0
        let cloudOwner = currentVerifiedCloudUserID
        let visit = Visit(
            id: UUID().uuidString.lowercased(),
            created: now,
            updated: now,
            revision: 1,
            syncedRevision: nil,
            cloudSyncOwner: cloudOwner,
            explicitlyUnowned: cloudOwner == nil ? true : nil,
            title: candidate.label,
            target: candidate.point,
            parcel: candidate.parcel,
            zones: [],
            photos: [],
            notes: [],
            tasks: [],
            practice: nil
        )
        visits.append(visit)
        saveIndex()
        openVisit(visit)
        if cloudOwner != nil { triggerCloudSync() }
    }

    // MARK: - Map & Zones

    func handleMapTap(point: Position) {
        guard let visit = activeVisit else { return }
        if var d = draft {
            if d.gps { return }
            if d.kind.shape == .point {
                d.points = [point]
            } else {
                if let last = d.points.last, FieldGeo.distance(last, point) < 0.15 { return }
                if d.points.count < 400 { d.points.append(point) }
            }
            draft = d
            return
        }
        selectedZoneId = FieldGeo.zoneAt(visit.zones, point, radius: 2.2)?.id
    }

    func placeDraftPinAtGPS() {
        guard var d = draft, d.kind.shape == .point, let visit = activeVisit else { return }
        guard let fix = location.fix else {
            setBanner("GPS unavailable. Tap the map to place the pin.", warning: true)
            return
        }
        guard FieldGeo.distance(visit.target, fix.point) <= 500.0 else {
            setBanner("Your GPS position is outside this job. Tap the map to place the pin.", warning: true)
            return
        }
        d.points = [fix.point]
        d.accuracy = fix.accuracy
        draft = d
        setBanner("Pin placed with GPS (±\(Int(fix.accuracy.rounded())) m).")
    }

    func finishDraftZone() {
        guard let d = draft else { return }
        let pts = FieldGeo.openRing(d.points)
        if d.kind.shape == .polygon && (pts.count < 3 || FieldGeo.selfIntersects(pts) || FieldGeo.dimensions(pts, closed: true).sqFt < 0.5) {
            setBanner("Draw a closed area with at least three corners and no crossing sides.", warning: true)
            return
        }
        if d.kind.shape == .line && pts.count < 2 {
            setBanner("Add at least two points to the edge.", warning: true)
            return
        }
        if pts.isEmpty {
            setBanner("Tap the map to place this pin.", warning: true)
            return
        }
        let zone = Zone(
            id: UUID().uuidString.lowercased(),
            name: d.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? d.kind.displayName : d.name.trimmingCharacters(in: .whitespacesAndNewlines),
            kind: d.kind,
            points: pts,
            method: d.gps ? "gps" : "map",
            tapeFeet: nil,
            tapeSqFt: nil,
            traceAccuracyM: d.accuracy
        )
        updateActiveVisit { $0.zones.append(zone) }
        selectedZoneId = zone.id
        draft = nil
        setBanner("\(zone.name) saved on this device.")
    }

    func saveTape(zoneId: String, feetText: String, sqFtText: String) {
        let fTrim = feetText.trimmingCharacters(in: .whitespacesAndNewlines)
        let sTrim = sqFtText.trimmingCharacters(in: .whitespacesAndNewlines)
        let fVal = fTrim.isEmpty ? nil : Double(fTrim)
        let sVal = sTrim.isEmpty ? nil : Double(sTrim)
        if (!fTrim.isEmpty && (fVal == nil || fVal! <= 0)) || (!sTrim.isEmpty && (sVal == nil || sVal! <= 0)) {
            setBanner("Enter positive tape measurements.", warning: true)
            return
        }
        updateActiveVisit { v in
            if let idx = v.zones.firstIndex(where: { $0.id == zoneId }) {
                v.zones[idx].tapeFeet = fVal
                v.zones[idx].tapeSqFt = sVal
            }
        }
        setBanner("Tape measurements saved.")
    }

    func removeZone(zoneId: String) {
        updateActiveVisit { v in
            v.zones.removeAll { $0.id == zoneId }
            for i in v.notes.indices where v.notes[i].zoneId == zoneId { v.notes[i].zoneId = nil }
            for i in v.photos.indices where v.photos[i].zoneId == zoneId { v.photos[i].zoneId = nil }
        }
        if selectedZoneId == zoneId { selectedZoneId = nil }
        setBanner("Zone removed. Its photos and notes are under Whole property.")
    }

    // MARK: - Photos & Perimeter

    func nextPerimeterStop(for visit: Visit) -> PerimeterStop? {
        let stops = FieldGeo.perimeterStops(visit.parcel)
        let done = Set(visit.photos.compactMap { $0.checkpointId })
        return stops.first { !done.contains($0.id) }
    }

    @discardableResult
    func savePhoto(jpegData: Data, fix: Fix?, pose: OrientationPose, checkpointId: String?) -> FieldPhoto? {
        guard let visit = activeVisit else { return nil }
        let photoId = UUID().uuidString.lowercased()
        let rel = "photos/\(photoId).jpg"
        do {
            let dest = try mediaURL(visitId: visit.id, relative: rel)
            try jpegData.write(to: dest, options: .atomic)
            let gpsReliable = fix != nil && fix!.accuracy <= 25.0
            let gpsInParcel = gpsReliable && visit.parcel != nil && FieldGeo.inParcel(visit.parcel!, fix!.point)
            let foundZone = gpsReliable ? FieldGeo.zoneAt(visit.zones, fix!.point)?.id : selectedZoneId
            let photo = FieldPhoto(
                id: photoId,
                file: rel,
                created: Date().timeIntervalSince1970 * 1000.0,
                fix: fix,
                zoneId: foundZone,
                parcelId: visit.parcel?.id,
                checkpointId: checkpointId,
                parcelMatch: gpsInParcel ? "gps" : (visit.parcel != nil ? "visit" : nil),
                heading: pose.heading,
                lookDown: pose.lookDown,
                reference: pose.reference,
                fovDeg: nil
            )
            updateActiveVisit { $0.photos.append(photo) }
            setBanner("Photo saved to visit.")
            return photo
        } catch {
            setBanner("Could not save photo: \(error.localizedDescription)", warning: true)
            return nil
        }
    }

    // MARK: - Walk and talk (same rules as the web app's walk.ts)
    // The crew talks while walking the yard. The talk is recorded in stretches that end at each photo, so what was
    // said goes with the photo taken right after it. Each stretch is a voice memo note with walkId and photoId,
    // transcribed offline in the background.

    /// A stretch shorter than this is dropped (walk.ts WALK_MIN_SEGMENT_MS).
    static let walkMinStretch: TimeInterval = 1.5

    func startWalk() {
        guard activeVisit != nil, walkId == nil, !audio.isRecording else { return }
        walkId = UUID().uuidString.lowercased()
        walkPhotos = 0
        walkPending = nil
        startWalkStretch()
        if walkStretch != nil {
            setBanner(FieldSpeechTranscriber.supportsOnDevice
                ? "Walk and talk started. Talk about what you see, then take the photo."
                : "Walk and talk started. Turn on Dictation in iOS Settings to get transcripts.")
        }
    }

    private func startWalkStretch() {
        guard let visit = activeVisit, walkId != nil, walkStretch == nil else { return }
        let id = UUID().uuidString.lowercased()
        do {
            try audio.startRecording(to: mediaURL(visitId: visit.id, relative: "memos/\(id).m4a"))
            walkStretch = (id: id, zoneId: selectedZoneId, started: Date())
        } catch {
            setBanner("Microphone error: \(error.localizedDescription)", warning: true)
            walkId = nil
        }
    }

    /// Stops the stretch being recorded; nil when it was too short to keep (its file is removed).
    private func stopWalkStretch() -> (id: String, zoneId: String?)? {
        guard let stretch = walkStretch else { return nil }
        walkStretch = nil
        audio.stopRecording()
        guard let visit = activeVisit else { return nil }
        if Date().timeIntervalSince(stretch.started) < Self.walkMinStretch {
            if let url = try? mediaURL(visitId: visit.id, relative: "memos/\(stretch.id).m4a") { try? FileManager.default.removeItem(at: url) }
            return nil
        }
        return (stretch.id, stretch.zoneId)
    }

    private func saveWalkNote(id: String, zoneId: String?, photoId: String?) {
        guard let walk = walkId ?? lastWalkId else { return }
        let rel = "memos/\(id).m4a"
        updateActiveVisit { $0.notes.append(FieldNote(
            id: id, zoneId: zoneId, created: Date().timeIntervalSince1970 * 1000.0, text: "", file: rel,
            transcription: "recorded", walkId: walk, photoId: photoId)) }
        queueWalkTranscription(noteId: id, rel: rel)
    }
    private var lastWalkId: String?

    /// Transcribes walk notes one after another, quietly, while the walk goes on.
    private func queueWalkTranscription(noteId: String, rel: String) {
        guard let visitId = activeVisit?.id, let url = try? mediaURL(visitId: visitId, relative: rel) else { return }
        let previous = walkTranscriptions
        walkTranscriptions = Task { [weak self] in
            await previous?.value
            guard let text = try? await FieldSpeechTranscriber.transcribeOffline(audioURL: url), !text.isEmpty else { return }
            await MainActor.run {
                guard let self, self.activeVisit?.id == visitId else { return }
                self.updateActiveVisit { v in
                    if let idx = v.notes.firstIndex(where: { $0.id == noteId }), v.notes[idx].text.isEmpty {
                        v.notes[idx].text = text
                        v.notes[idx].transcription = "transcribed"
                    }
                }
            }
        }
    }

    /// Take photo during a walk: ends the stretch; the camera then saves the photo and the stretch goes with it.
    func walkWillTakePhoto() {
        guard walkId != nil else { return }
        walkPending = stopWalkStretch()
    }

    /// The camera saved a photo during a walk.
    func walkSavedPhoto(_ photo: FieldPhoto) {
        guard walkId != nil else { return }
        walkPhotos += 1
        if let pending = walkPending {
            walkPending = nil
            saveWalkNote(id: pending.id, zoneId: photo.zoneId ?? pending.zoneId, photoId: photo.id)
        }
    }

    /// The camera closed during a walk (with or without a photo): keep what was said, then keep listening.
    func walkCameraClosed() {
        guard walkId != nil else { return }
        if let pending = walkPending {
            walkPending = nil
            saveWalkNote(id: pending.id, zoneId: pending.zoneId, photoId: nil)
        }
        startWalkStretch()
    }

    func endWalk() {
        guard walkId != nil else { return }
        lastWalkId = walkId
        if let pending = walkPending { walkPending = nil; saveWalkNote(id: pending.id, zoneId: pending.zoneId, photoId: nil) }
        if let last = stopWalkStretch() { saveWalkNote(id: last.id, zoneId: last.zoneId, photoId: nil) }
        walkId = nil
        lastWalkId = nil
        setBanner("Walk saved to Notes. Transcripts finish on the phone.")
    }

    // MARK: - Notes & Offline Voice Transcription

    func saveNote(text: String, editingId: String?) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        updateActiveVisit { v in
            if let editingId, let idx = v.notes.firstIndex(where: { $0.id == editingId }) {
                v.notes[idx].text = trimmed
            } else {
                v.notes.append(FieldNote(
                    id: UUID().uuidString.lowercased(),
                    zoneId: selectedZoneId,
                    created: Date().timeIntervalSince1970 * 1000.0,
                    text: trimmed,
                    file: nil,
                    transcription: nil
                ))
            }
        }
        setBanner("Note saved.")
    }

    func toggleRecording() {
        guard let visit = activeVisit, walkId == nil else { return }
        if audio.isRecording {
            audio.stopRecording()
            guard let memoId = activeMemoId else { return }
            let rel = "memos/\(memoId).m4a"
            let note = FieldNote(
                id: memoId,
                zoneId: activeMemoZoneId,
                created: Date().timeIntervalSince1970 * 1000.0,
                text: "",
                file: rel,
                transcription: "recorded"
            )
            updateActiveVisit { $0.notes.append(note) }
            activeMemoId = nil
            transcribe(noteId: memoId, rel: rel)
        } else {
            let memoId = UUID().uuidString.lowercased()
            let rel = "memos/\(memoId).m4a"
            do {
                let url = try mediaURL(visitId: visit.id, relative: rel)
                try audio.startRecording(to: url)
                activeMemoId = memoId
                activeMemoZoneId = selectedZoneId
            } catch {
                setBanner("Microphone error: \(error.localizedDescription)", warning: true)
            }
        }
    }

    func transcribe(noteId: String, rel: String) {
        guard let visit = activeVisit else { return }
        busyText = "Transcribing offline on device…"
        Task {
            defer { busyText = "" }
            do {
                let url = try mediaURL(visitId: visit.id, relative: rel)
                let text = try await FieldSpeechTranscriber.transcribeOffline(audioURL: url)
                if text.isEmpty {
                    setBanner("No speech detected. The recording is saved and you can add a transcript.")
                } else {
                    updateActiveVisit { v in
                        if let idx = v.notes.firstIndex(where: { $0.id == noteId }), v.notes[idx].text.isEmpty {
                            v.notes[idx].text = text
                            v.notes[idx].transcription = "transcribed"
                        }
                    }
                    setBanner("English transcript saved.")
                }
            } catch {
                setBanner(error.localizedDescription, warning: true)
            }
        }
    }

    func toggleTag(_ tag: String) {
        updateActiveVisit { v in
            if let idx = v.tasks.firstIndex(where: { $0.zoneId == selectedZoneId && $0.tag == tag }) {
                v.tasks.remove(at: idx)
            } else {
                v.tasks.append(FieldTask(zoneId: selectedZoneId, tag: tag, done: false))
            }
        }
    }

    func toggleTaskDone(_ task: FieldTask) {
        updateActiveVisit { v in
            if let idx = v.tasks.firstIndex(where: { $0.id == task.id }) {
                v.tasks[idx].done.toggle()
            }
        }
    }

    // MARK: - Job Pack, Export & Sync

    func downloadJobPack() {
        guard let visit = activeVisit, busyText.isEmpty else { return }
        busyText = "Preparing offline job pack…"
        Task {
            defer { busyText = "" }
            var target = visit
            if target.parcel == nil {
                if let matches = try? await FieldGis.parcelsAt(lon: target.target[0], lat: target.target[1]), matches.count == 1 {
                    updateActiveVisit { v in
                        v.parcel = matches[0]
                        if let addr = matches[0].record.address, !addr.isEmpty { v.title = addr }
                    }
                    target = activeVisit ?? target
                }
            }
            let saved = await FieldGis.downloadPack(
                visit: target,
                previous: activePack,
                mediaURL: { rel in try self.mediaURL(visitId: target.id, relative: rel) },
                progress: { msg in Task { @MainActor in self.busyText = msg } }
            )
            savePack(visitId: target.id, pack: saved)
            activePack = saved
            updateActiveVisit { _ in }
            setBanner(saved.savedAt != nil
                      ? "The job pack is ready for offline use."
                      : "Part of the pack was saved. Retry when connected for missing layers.")
        }
    }

    func exportActiveVisitZIP() {
        guard let visit = activeVisit else { return }
        busyText = "Building Landscape Logics visit ZIP…"
        Task {
            defer { busyText = "" }
            do {
                let outURL = FileManager.default.temporaryDirectory
                    .appendingPathComponent("\(FieldExport.captureFolderName(visit.title)).landscapelogics.zip")
                let zipURL = try await FieldExport.exportVisitZip(
                    visit: visit,
                    pack: activePack,
                    mediaURL: { rel in try self.mediaURL(visitId: visit.id, relative: rel) },
                    outURL: outURL
                )
                guard activeId == visit.id, activeVisit?.id == visit.id else {
                    try? FileManager.default.removeItem(at: outURL)
                    return
                }
                shareURL = zipURL
                setBanner("Visit export created.")
            } catch {
                setBanner("Export failed: \(error.localizedDescription)", warning: true)
            }
        }
    }

    // MARK: - 3D views (Field3DViews.swift)

    var canTakeViews3D: Bool {
        views3DSource == nil && !views3DKeyPending && busyText.isEmpty && network.isOnline && activeVisit?.practice != true
    }

    func cancelViews3D() {
        views3DCancelled = true
        google3D?.cancel()
        views3DStatus = "Stopping…"
    }

    /// Takes Google's 3D views of the active visit's property and saves them in the visit.
    func takeGoogle3DViews() {
        guard let visit = activeVisit, canTakeViews3D else { return }
        guard FieldNoteSummary.isSignedIn else {
            setBanner("Sign in with Google under Settings > Landscape Logics cloud sync to take Google 3D views.", warning: true)
            return
        }
        // Landscape Logics hands out the Google Maps key for this one capture after checking the sign-in; it is kept in
        // memory only.
        views3DKeyPending = true
        views3DStatus = "Getting Google access…"
        Task {
            defer { views3DKeyPending = false }
            do {
                let key = try await FieldFunctions.mapsKey()
                views3DStatus = ""
                startGoogle3DViews(visit: visit, mapsKey: key)
            } catch {
                views3DStatus = ""
                setBanner(FieldFunctions.message(for: error, feature: "Google 3D views",
                                                 fallback: "Couldn’t get Google access. Check your connection and try again."),
                          warning: true)
            }
        }
    }

    private func startGoogle3DViews(visit: Visit, mapsKey: String) {
        guard views3DSource == nil else { return }
        let frame = Field3D.framing(visit: visit, pack: activePack)
        var request: [String: Any] = ["apiKey": mapsKey, "lat": frame.origin[1], "lon": frame.origin[0], "coverage": "quick"]
        if let fp = frame.footprint { request["footprint"] = fp }
        if let pl = frame.parcel { request["parcelOutline"] = pl }
        let capture = Google3DCapture()
        startViews3D(Field3D.googleSource)
        google3D = capture
        Task {
            var views: [View3D] = []
            var files: [(String, Data)] = []
            let done = await capture.run(request: request, onStatus: { self.views3DStatus = $0 }, onShot: { m in
                guard let file = m["file"] as? String, let b64 = m["jpegBase64"] as? String, let data = Data(base64Encoded: b64) else { return }
                let num = { (k: String) in (m[k] as? NSNumber)?.doubleValue ?? 0 }
                views.append(View3D(file: file, ring: m["ring"] as? String ?? "yard", description: m["description"] as? String ?? "Google 3D view",
                                    headingDeg: num("headingDeg"), lookDownDeg: num("lookDownDeg"), fovDeg: num("fovDeg"),
                                    distanceM: num("distanceM"), camera: (m["camera"] as? [NSNumber])?.map(\.doubleValue) ?? [],
                                    key: (m["key"] as? NSNumber)?.boolValue ?? false, attribution: m["attribution"] as? String))
                files.append((file, data))
            })
            google3D = nil
            let error = done["error"] as? String
            finishViews3D(visitId: visit.id, source: Field3D.googleSource, views: views, files: files,
                          sources: done["sources"] as? [String] ?? [], notes: done["notes"] as? [String] ?? [],
                          error: (done["cancelled"] as? NSNumber)?.boolValue == true ? nil : error)
        }
    }

    /// Takes Apple's 3D Flyover views of the active visit's property and saves them in the visit.
    func takeAppleFlyoverViews() {
        guard let visit = activeVisit, canTakeViews3D else { return }
        let frame = Field3D.framing(visit: visit, pack: activePack)
        startViews3D(Field3D.appleSource)
        Task {
            var views: [View3D] = []
            var files: [(String, Data)] = []
            let error = await AppleFlyover.capture(
                origin: frame.origin, footprint: frame.footprint, parcel: frame.parcel,
                isCancelled: { self.views3DCancelled },
                onStatus: { self.views3DStatus = $0 },
                onShot: { view, jpeg, image in
                    views.append(view)
                    files.append((view.file, jpeg))
                    self.views3DPreview = image
                })
            finishViews3D(visitId: visit.id, source: Field3D.appleSource, views: views, files: files,
                          sources: AppleFlyover.sources, notes: AppleFlyover.notes, error: error)
        }
    }

    private func startViews3D(_ source: String) {
        // A capture takes a few minutes; keep the screen on so the phone doesn't pause it.
        UIApplication.shared.isIdleTimerDisabled = true
        views3DCancelled = false
        views3DSource = source
        views3DPreview = nil
        views3DStatus = "Starting…"
    }

    /// Saves a finished capture: writes its JPEGs, replaces the source's previous views, and drops their
    /// files. A cancelled or failed capture keeps the previous views.
    private func finishViews3D(visitId: String, source: String, views: [View3D], files: [(String, Data)],
                               sources: [String], notes: [String], error: String?) {
        defer {
            UIApplication.shared.isIdleTimerDisabled = false
            views3DSource = nil
            views3DStatus = ""
            views3DPreview = nil
        }
        if views3DCancelled { setBanner("3D views stopped; nothing was changed."); return }
        guard error == nil || !views.isEmpty, !views.isEmpty else {
            setBanner(error ?? "No 3D views were taken.", warning: true)
            return
        }
        guard activeId == visitId, let old = activeVisit else { return }
        do {
            for (file, data) in files { try data.write(to: try mediaURL(visitId: visitId, relative: file), options: .atomic) }
        } catch {
            setBanner("Could not save the 3D views: \(error.localizedDescription)", warning: true)
            return
        }
        let kept = Set(views.map(\.file))
        for stale in (old.views3d ?? []).filter({ $0.source == source }).flatMap(\.views) where !kept.contains(stale.file) {
            if let url = try? mediaURL(visitId: visitId, relative: stale.file) { try? FileManager.default.removeItem(at: url) }
        }
        var allNotes = notes
        if let error { allNotes.append(error) }
        let set = Views3DSet(source: source, captured: Date().timeIntervalSince1970 * 1000.0, views: views, sources: sources, notes: allNotes)
        updateActiveVisit { v in
            var sets = (v.views3d ?? []).filter { $0.source != source }
            sets.append(set)
            v.views3d = sets.sorted { $0.source < $1.source }
        }
        setBanner("\(views.count) \(source == Field3D.googleSource ? "Google" : "Apple") 3D views saved to the visit.")
    }

    func saveTeamSettings(url: String, key: String) {
        let trimmedKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedKey.isEmpty && trimmedKey.count < 24 {
            setBanner("Enter the team key (at least 24 characters).", warning: true)
            return
        }
        busyText = "Connecting to Landscape Logics…"
        Task {
            defer { busyText = "" }
            do {
                let validServer = trimmedKey.isEmpty ? "" : try FieldExport.validateServer(url)
                if !trimmedKey.isEmpty {
                    guard network.isOnline else {
                        throw NSError(domain: "FieldSync", code: 1, userInfo: [NSLocalizedDescriptionKey: "Connect to the internet before pairing."])
                    }
                    inboxEntries = try await FieldExport.readInbox(server: validServer, key: trimmedKey)
                }
                serverUrl = validServer
                teamKey = trimmedKey
                saveIndex()
                setBanner(trimmedKey.isEmpty ? "Sync disconnected." : "Landscape Logics connected. Visits will sync automatically.")
                if !trimmedKey.isEmpty { triggerAutoSync() }
            } catch {
                setBanner(error.localizedDescription, warning: true)
            }
        }
    }

    func triggerAutoSync() {
        triggerCloudSync()
        guard network.isOnline, !teamKey.isEmpty, !serverUrl.isEmpty else { return }
        let server = serverUrl, key = teamKey
        Task {
            for visit in visibleVisits where !(visit.practice ?? false) && (visit.syncedRevision ?? 0) < visit.revision {
                guard FieldVisitAccessPolicy.isVisible(
                    visit,
                    verifiedUserID: currentVerifiedCloudUserID
                ),
                    FieldVisitAccessPolicy.canAutoSync(
                        visit,
                        verifiedUserID: currentVerifiedCloudUserID
                    ) else { continue }
                let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("sync-\(visit.id)-\(visit.revision).zip")
                defer { try? FileManager.default.removeItem(at: tmp) }
                do {
                    _ = try await FieldExport.exportVisitZip(
                        visit: visit,
                        pack: loadPack(visitId: visit.id),
                        mediaURL: { rel in try self.mediaURL(visitId: visit.id, relative: rel) },
                        outURL: tmp
                    )
                    guard FieldVisitAccessPolicy.isVisible(
                        visit,
                        verifiedUserID: currentVerifiedCloudUserID
                    ) else {
                        continue
                    }
                    let ack = try await FieldExport.uploadVisitZip(server: server, key: key, visitId: visit.id, revision: visit.revision, zipURL: tmp)
                    if ack >= visit.revision, let idx = visits.firstIndex(where: { $0.id == visit.id }) {
                        visits[idx].syncedRevision = ack
                        saveIndex()
                    }
                } catch {}
            }
        }
    }

    func refreshCloudAccount() {
        let owner = FieldCrm.cloudUserID
        let previousVerifiedOwner = lastVerifiedCloudUserID
        let accountChanged = observedCloudUserID != owner
        var accountStateChanged = false

        if let owner {
            if accountChanged { captures.saveWaiting() }
            if legacyThemeMigrationUID == nil {
                let migrationOwner = previousVerifiedOwner ?? owner
                legacyThemeMigrationUID = migrationOwner
                if accountThemes[migrationOwner] == nil {
                    accountThemes[migrationOwner] = legacyTheme
                }
                accountStateChanged = true
            }
            if lastVerifiedCloudUserID != owner {
                lastVerifiedCloudUserID = owner
                accountStateChanged = true
            }
        }
        if accountStateChanged { saveAccountState() }

        cloudAccount = owner == nil ? nil : FieldCrm.account
        inboxEntries.removeAll { $0.ownerID != nil && $0.ownerID != owner }
        if accountChanged {
            stopStudioThemeObservation?()
            stopStudioThemeObservation = nil
            observedCloudUserID = owner
            shareURL = nil
            applyTheme(for: themeAccountUserID)
            saveIndex()
        }
        if let activeId,
           activeVisit?.id != activeId {
            clearActiveVisit()
            page = .visits
            saveIndex()
        }
        if let preview = studioProjectPreview, preview.summary.ownerID != owner {
            studioProjectPreview = nil
        }
        if owner == nil {
            cloudProjects = []
            studioProjectPreview = nil
        } else {
            cloudProjects = loadCachedProjectSummaries(owner: owner!)
            if stopStudioThemeObservation == nil {
                startStudioThemeObservation(userID: owner!)
            }
        }
    }

    private func startStudioThemeObservation(userID: String) {
        stopStudioThemeObservation = FieldCrm.observeStudioTheme(userID: userID) { [weak self] snapshot in
            self?.handleStudioThemeSnapshot(snapshot, userID: userID)
        }
        if accountThemes[userID] == nil {
            accountThemes[userID] = FieldThemePreference(
                studioTheme: .dark,
                modified: 0,
                needsCloudSync: true
            )
            saveAccountState()
            applyTheme(for: userID)
        }
    }

    private func handleStudioThemeSnapshot(_ snapshot: FieldCrm.StudioThemeSnapshot, userID: String) {
        guard FieldCrm.cloudUserID == userID else { return }
        let local = accountThemes[userID] ?? FieldThemePreference(
            studioTheme: .dark,
            modified: 0,
            needsCloudSync: true
        )
        if let remote = snapshot.preference {
            if remote.modified > local.modified {
                accountThemes[userID] = remote
                appearance = remote.studioTheme
                saveAccountState()
            } else if remote.modified >= local.modified && remote.studioTheme == local.studioTheme,
                      local.needsCloudSync {
                accountThemes[userID] = FieldThemePreference(
                    studioTheme: remote.studioTheme,
                    modified: remote.modified,
                    needsCloudSync: false
                )
                saveAccountState()
            } else if snapshot.authoritative && FieldThemePreferencePolicy.needsWrite(local: local, remote: remote) {
                writeStudioTheme(local, userID: userID)
            }
        } else if snapshot.authoritative, !snapshot.exists {
            writeStudioTheme(local, userID: userID)
        }
    }

    private func writeStudioTheme(_ preference: FieldThemePreference, userID: String) {
        var pending = preference
        pending.needsCloudSync = true
        accountThemes[userID] = pending
        saveAccountState()
        Task {
            do {
                try await FieldCrm.saveStudioTheme(pending, userID: userID)
            } catch {
                guard FieldCrm.cloudUserID == userID else { return }
                setBanner("Theme will sync when you’re back online.", warning: true)
            }
        }
    }

    func signInForCloud() {
        Task {
            do {
                try await FieldCrm.signIn()
                refreshCloudAccount()
                triggerCloudSync()
                refreshCloudProjects()
            } catch { setBanner(error.localizedDescription, warning: true) }
        }
    }

    func claimLegacyVisits() {
        guard let owner = FieldCrm.cloudUserID else {
            setBanner("Sign in before claiming legacy visits.", warning: true)
            return
        }
        let claim = FieldOwnerlessVisitMigrationPolicy.claim(visits, owner: owner)
        guard claim.1 > 0 else { return }
        visits = claim.0
        ownerlessVisitMigrationVersion = max(
            ownerlessVisitMigrationVersion,
            FieldOwnerlessVisitMigrationPolicy.currentVersion
        )
        saveIndex()
        saveAccountState()
        setBanner("Claimed \(claim.1) legacy visit\(claim.1 == 1 ? "" : "s") for \(FieldCrm.account ?? owner).")
        triggerCloudSync()
    }

    func refreshCloudProjects() {
        refreshCloudAccount()
        guard let owner = FieldCrm.cloudUserID else {
            cloudProjectsStatus = ""
            return
        }
        guard network.isOnline else {
            cloudProjectsStatus = cloudProjects.isEmpty
                ? "Studio projects are unavailable offline until downloaded once."
                : "Showing Studio projects cached on this device."
            return
        }
        guard !cloudProjectsLoading else { return }
        cloudProjectsLoading = true
        cloudProjectsStatus = "Checking Studio…"
        Task {
            defer { cloudProjectsLoading = false }
            do {
                let projects = try await FieldCrm.projects()
                guard FieldCrm.cloudUserID == owner else { return }
                cloudProjects = projects
                cacheProjectSummaries(projects, owner: owner)
                cloudProjectsStatus = projects.isEmpty ? "No synced Studio projects." : ""
            } catch {
                guard FieldCrm.cloudUserID == owner else { return }
                cloudProjectsStatus = cloudProjects.isEmpty
                    ? "Couldn’t load Studio projects. Check the connection and account."
                    : "Showing Studio projects cached on this device."
            }
        }
    }

    func openCloudProject(_ summary: StudioProjectSummary) {
        guard summary.ownerID == FieldCrm.cloudUserID else {
            setBanner("This project belongs to a different Landscape Logics account.", warning: true)
            return
        }
        if studioProjectPreview?.id != summary.id
            || studioProjectPreview?.summary.ownerID != summary.ownerID {
            studioProjectPreview = nil
        }
        if let cached = loadCachedProject(summary),
           let preview = StudioProjectDesign.preview(summary: cached.summary, json: cached.json) {
            studioProjectPreview = preview
        }
        let cachedWasShown = studioProjectPreview?.id == summary.id
            && studioProjectPreview?.summary.ownerID == summary.ownerID
        guard network.isOnline else {
            if studioProjectPreview == nil {
                setBanner("This design has not been downloaded yet. Open it once while connected.", warning: true)
            }
            return
        }
        studioProjectRefreshing = true
        Task {
            defer { studioProjectRefreshing = false }
            do {
                let payload = try await FieldCrm.openProject(summary)
                guard FieldCrm.cloudUserID == payload.summary.ownerID else { return }
                cacheProject(payload)
                if let preview = StudioProjectDesign.preview(summary: payload.summary, json: payload.json) {
                    if !cachedWasShown
                        || (studioProjectPreview?.id == summary.id
                            && studioProjectPreview?.summary.ownerID == summary.ownerID) {
                        studioProjectPreview = preview
                    }
                } else {
                    throw FieldCrm.LoadError.changed
                }
                if let index = cloudProjects.firstIndex(where: { $0.id == payload.summary.id }) {
                    cloudProjects[index] = payload.summary
                } else {
                    cloudProjects.append(payload.summary)
                    cloudProjects.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
                }
                cacheProjectSummaries(cloudProjects, owner: payload.summary.ownerID)
                setBanner("Studio design loaded in read-only mode.")
            } catch {
                if studioProjectPreview == nil {
                    setBanner("Couldn’t open the Studio design. \(error.localizedDescription)", warning: true)
                } else {
                    setBanner("Using the Studio design cached on this device.", warning: true)
                }
            }
        }
    }

    private func cloudProjectCacheDir(owner: String) -> URL? {
        guard !owner.isEmpty, owner.count <= 256,
              owner.range(of: #"^[A-Za-z0-9_-]+$"#, options: .regularExpression) != nil else { return nil }
        return rootDir.appendingPathComponent("studio-projects", isDirectory: true)
            .appendingPathComponent(owner, isDirectory: true)
    }

    private func projectCacheURL(_ project: StudioProjectSummary) -> URL? {
        guard project.id.range(of: #"^[A-Za-z0-9_-]+$"#, options: .regularExpression) != nil,
              let dir = cloudProjectCacheDir(owner: project.ownerID) else { return nil }
        return dir.appendingPathComponent("\(project.id).json")
    }

    private func loadCachedProjectSummaries(owner: String) -> [StudioProjectSummary] {
        guard let dir = cloudProjectCacheDir(owner: owner),
              let data = try? Data(contentsOf: dir.appendingPathComponent("projects.json")) else { return [] }
        return (try? JSONDecoder().decode([StudioProjectSummary].self, from: data).filter {
            $0.ownerID == owner
        }) ?? []
    }

    private func cacheProjectSummaries(_ projects: [StudioProjectSummary], owner: String) {
        guard let dir = cloudProjectCacheDir(owner: owner),
              let data = try? JSONEncoder().encode(projects.filter { $0.ownerID == owner }) else { return }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? data.write(to: dir.appendingPathComponent("projects.json"), options: .atomic)
    }

    private func loadCachedProject(_ project: StudioProjectSummary) -> FieldCrm.ProjectPayload? {
        guard project.ownerID == FieldCrm.cloudUserID,
              let url = projectCacheURL(project),
              let data = try? Data(contentsOf: url),
              let metadata = try? Data(contentsOf: url.appendingPathExtension("meta")),
              let summary = try? JSONDecoder().decode(StudioProjectSummary.self, from: metadata),
              summary.id == project.id, summary.ownerID == project.ownerID else { return nil }
        return FieldCrm.ProjectPayload(summary: summary, json: data)
    }

    private func cacheProject(_ payload: FieldCrm.ProjectPayload) {
        guard payload.summary.ownerID == FieldCrm.cloudUserID,
              let url = projectCacheURL(payload.summary) else { return }
        try? FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try? payload.json.write(to: url, options: .atomic)
        if let metadata = try? JSONEncoder().encode(payload.summary) {
            try? metadata.write(to: url.appendingPathExtension("meta"), options: .atomic)
        }
    }

    func linkCloudProject(_ project: FieldCrm.Context, visitID: String) {
        guard let owner = FieldCrm.cloudUserID,
              project.ownerID == owner,
              activeId == visitID,
              let visit = activeVisit,
              FieldVisitAccessPolicy.canQueue(visit, verifiedUserID: owner) else { return }
        updateActiveVisit {
            $0.cloudSyncOwner = owner
            $0.cloudProjectOwner = project.ownerID
            $0.projectId = project.projectID
            $0.projectName = project.projectName
        }
        setBanner("Visit linked and queued for cloud sync.")
    }

    func queueCloudVisit(_ visitID: String) {
        guard let owner = FieldCrm.cloudUserID else {
            signInForCloud()
            return
        }
        guard let idx = visits.firstIndex(where: { $0.id == visitID }), visits[idx].practice != true,
              FieldVisitAccessPolicy.canQueue(visits[idx], verifiedUserID: owner),
              FieldVisitAccessPolicy.isVisible(visits[idx], verifiedUserID: owner) else {
            setBanner("This visit belongs to a different Landscape Logics account.", warning: true)
            return
        }
        visits[idx].cloudSyncOwner = owner
        if visits[idx].projectId != nil {
            visits[idx].cloudProjectOwner = owner
        }
        if visits[idx].cloudRemoteRevision == nil {
            visits[idx].cloudRemoteRevision = 0
        }
        saveIndex()
        setBanner("Visit queued for cloud sync.")
        triggerCloudSync()
    }

    func finishVisit(_ visit: Visit) {
        guard activeId == visit.id, activeVisit != nil else {
            clearActiveVisit()
            page = .visits
            saveIndex()
            return
        }
        if visit.practice != true, FieldCrm.cloudUserID != nil {
            queueCloudVisit(visit.id)
            go(.visits)
        } else {
            go(.visits)
            triggerAutoSync()
            setBanner("Visit saved to My visits.")
        }
    }

    func triggerCloudSync() {
        refreshCloudAccount()
        guard network.isOnline, let owner = FieldCrm.cloudUserID else { return }
        if cloudSyncRunning {
            cloudSyncRequested = true
            return
        }
        cloudSyncRunning = true
        Task {
            defer {
                cloudSyncRunning = false
                if cloudSyncRequested {
                    cloudSyncRequested = false
                    triggerCloudSync()
                }
            }
            let queued = visits.filter {
                $0.practice != true
                    && FieldVisitAccessPolicy.isVisible($0, verifiedUserID: owner)
                    && $0.cloudSyncOwner == owner
                    && (
                        FieldSyncPolicy.needsCloudUpload(
                            localRevision: $0.revision,
                            syncedRevision: $0.cloudSyncedRevision ?? 0,
                            remoteRevision: $0.cloudRemoteRevision ?? 0
                        )
                        || $0.cloudStalePackages?.contains(where: { $0.ownerID == owner }) == true
                    )
            }
            var didSync = false
            var hasConflict = false
            var failureMessage: String?
            for queuedVisit in queued {
                guard FieldCrm.cloudUserID == owner, network.isOnline else { break }
                var visit = queuedVisit
                if let packages = visit.cloudStalePackages,
                   packages.contains(where: { $0.ownerID == owner }),
                   let remaining = await FieldCrm.retryStalePackages(
                       visitID: visit.id, owner: owner, packages: packages
                   ) {
                    visit.cloudStalePackages = remaining.isEmpty ? nil : remaining
                    updateCloudStalePackages(visitID: visit.id, owner: owner, packages: remaining)
                }
                if FieldSyncPolicy.hasCloudRevisionConflict(
                    localRevision: visit.revision,
                    remoteRevision: visit.cloudRemoteRevision ?? 0
                ) {
                    hasConflict = true
                }
                guard FieldSyncPolicy.canUploadCloudRevision(
                    localRevision: visit.revision,
                    syncedRevision: visit.cloudSyncedRevision ?? 0,
                    remoteRevision: visit.cloudRemoteRevision ?? 0
                ) else { continue }
                let zip = FileManager.default.temporaryDirectory.appendingPathComponent("cloud-\(UUID()).zip")
                defer { try? FileManager.default.removeItem(at: zip) }
                do {
                    _ = try await FieldExport.exportVisitZip(
                        visit: visit, pack: loadPack(visitId: visit.id),
                        mediaURL: { try self.mediaURL(visitId: visit.id, relative: $0) }, outURL: zip
                    )
                    let result = try await FieldCrm.uploadVisit(
                        visit, zip: zip, owner: owner
                    ) { packages in
                        self.updateCloudStalePackages(
                            visitID: visit.id, owner: owner, packages: packages
                        )
                    }
                    if recordCloudUploadResult(
                        visitID: visit.id, owner: owner, result: result
                    ) {
                        hasConflict = true
                    } else {
                        didSync = true
                    }
                } catch {
                    failureMessage = error.localizedDescription
                }
            }
            if let failureMessage {
                setBanner("Cloud sync: " + failureMessage, warning: true)
            } else if hasConflict {
                setBanner("Updated elsewhere; local changes need sync.", warning: true)
            } else if didSync {
                setBanner("Visit synced to Studio.")
            }
        }
    }

    func refreshInbox() {
        refreshCloudAccount()
        let useCloud = FieldCrm.cloudUserID != nil
        guard network.isOnline, useCloud || (!teamKey.isEmpty && !serverUrl.isEmpty) else { return }
        busyText = "Loading sync inbox…"
        Task {
            defer { busyText = "" }
            do {
                if useCloud {
                    inboxEntries = try await FieldCrm.cloudInbox()
                } else {
                    inboxEntries = try await FieldExport.readInbox(server: serverUrl, key: teamKey)
                }
            } catch {
                setBanner(error.localizedDescription, warning: true)
            }
        }
    }

    func downloadInboxEntry(_ entry: InboxEntry) {
        busyText = "Downloading visit package…"
        Task {
            defer { busyText = "" }
            do {
                let dest = FileManager.default.temporaryDirectory
                    .appendingPathComponent("visit-\(entry.id)-r\(entry.revision).landscapelogics.zip")
                if entry.ownerID != nil {
                    shareURL = try await FieldCrm.downloadCloudVisit(entry, to: dest)
                } else {
                    shareURL = try await FieldExport.downloadInboxZip(server: serverUrl, key: teamKey, entry: entry, dest: dest)
                }
            } catch {
                setBanner(error.localizedDescription, warning: true)
            }
        }
    }
}
