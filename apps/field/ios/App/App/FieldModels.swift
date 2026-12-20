import Foundation
import SwiftUI

typealias Position = [Double] // [lon, lat]
typealias Bounds = [Double]   // [west, south, east, north]

enum AppearanceMode: String, CaseIterable, Identifiable {
    case dark, light, blueprint, terracotta, dusk, signal
    var id: String { rawValue }
    var name: String {
        switch self {
        case .dark: return "Landscape Logics"
        case .light: return "Daylight"
        case .blueprint: return "Blueprint"
        case .terracotta: return "Terracotta"
        case .dusk: return "Dusk"
        case .signal: return "Signal"
        }
    }
    var description: String {
        switch self {
        case .dark: return "Forest & charcoal"
        case .light: return "White & cobalt"
        case .blueprint: return "Navy & cyan"
        case .terracotta: return "Parchment & clay"
        case .dusk: return "Plum & orchid"
        case .signal: return "High contrast"
        }
    }
    var label: String { name }
    var colorScheme: ColorScheme { self == .light || self == .terracotta ? .light : .dark }
}

extension AppearanceMode: Codable {
    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        // "system" was the old automatic setting. Exact Studio themes have no
        // system option, so migrate it to the original dark Studio palette.
        self = AppearanceMode(rawValue: raw) ?? .dark
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    #if DEBUG
    static func assertStudioThemeCases() {
        assert(allCases.map(\.id) == ["dark", "light", "blueprint", "terracotta", "dusk", "signal"])
        assert(allCases.map(\.name) == [
            "Landscape Logics", "Daylight", "Blueprint", "Terracotta", "Dusk", "Signal",
        ])
        assert(allCases.map(\.description) == [
            "Forest & charcoal", "White & cobalt", "Navy & cyan", "Parchment & clay",
            "Plum & orchid", "High contrast",
        ])
        assert((try? JSONDecoder().decode(AppearanceMode.self, from: Data(#""system""#.utf8))) == .dark)
        assert(AppearanceMode(rawValue: "not-a-theme") == nil)
    }
    #endif
}

enum ZoneShape: String {
    case polygon, line, point
}

enum ZoneKind: String, Codable, CaseIterable, Identifiable {
    case bed, lawn, hardscape, edge, tree, spigot, utility, slope
    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .bed: return "Planting bed"
        case .lawn: return "Lawn"
        case .hardscape: return "Hardscape"
        case .edge: return "Measured edge"
        case .tree: return "Tree"
        case .spigot: return "Spigot"
        case .utility: return "Utility"
        case .slope: return "Slope"
        }
    }
    var shape: ZoneShape {
        switch self {
        case .bed, .lawn, .hardscape: return .polygon
        case .edge: return .line
        case .tree, .spigot, .utility, .slope: return .point
        }
    }
    var color: Color {
        switch self {
        case .bed: return Color(hex: 0xC69154)
        case .lawn: return Color(hex: 0x95CE73)
        case .hardscape: return Color(hex: 0xE2BF81)
        case .edge: return Color(hex: 0x7EDCEA)
        case .tree: return Color(hex: 0x75CE92)
        case .spigot: return Color(hex: 0x83CCFF)
        case .utility: return Color(hex: 0xFFC77D)
        case .slope: return Color(hex: 0xDDAAFF)
        }
    }
}

let proposalTags: [String] = [
    "Drainage issue",
    "Remove tree",
    "Client wants patio",
    "Sun/shade"
]

struct Fix: Codable, Equatable {
    var point: Position
    var accuracy: Double
    var altitude: Double?
    var time: Double
}

struct OrientationPose: Codable, Equatable {
    var heading: Double?
    var lookDown: Double?
    var reference: String? // "true" | "magnetic"
}

struct ParcelRecord: Codable, Equatable {
    var address: String?
    var outline: [[Double]] // [lat, lon]
    var acres: Double?
    var yearBuilt: Int?
    var stories: Double?
    var parcelID: String?
    var source: String
    var serviceURL: String
}

struct Parcel: Codable, Equatable {
    var id: String
    var record: ParcelRecord
    var rings: [[Position]]
}

struct Zone: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var kind: ZoneKind
    var points: [Position]
    var method: String // "map" | "gps"
    var tapeFeet: Double?
    var tapeSqFt: Double?
    var traceAccuracyM: Double?
}

struct FieldPhoto: Codable, Identifiable, Equatable {
    var id: String
    var file: String
    var created: Double
    var fix: Fix?
    var zoneId: String?
    var parcelId: String?
    var checkpointId: String?
    var parcelMatch: String? // "gps" | "visit"
    var heading: Double?
    var lookDown: Double?
    var reference: String?
    var fovDeg: Double?
}

struct FieldNote: Codable, Identifiable, Equatable {
    var id: String
    var zoneId: String?
    var created: Double
    var text: String
    var file: String?
    var transcription: String? // "recorded" | "transcribed"
    /// Walk and talk: the walk this stretch of talk belongs to, and the photo taken right after it (what was said goes
    /// with that photo). Both nil on ordinary notes and memos. See walk.ts and docs/field-visit-package.md.
    var walkId: String? = nil
    var photoId: String? = nil
}

struct FieldTask: Codable, Equatable, Identifiable {
    var zoneId: String?
    var tag: String
    var done: Bool
    var id: String { "\(zoneId ?? "site")-\(tag)" }
}

struct TerrainPatch: Codable, Equatable {
    var bounds: Bounds
    var size: Int
    var values: [Double]
}

struct RasterTile: Codable, Identifiable, Equatable {
    var id: String
    var file: String
    var bounds: Bounds
}

struct BuildingRecord: Codable, Equatable {
    var address: String?
    var lat: Double
    var lon: Double
    var outline: [[Double]] // [lat, lon]
    var areaM2: Double?
    var heightM: Double?
    var source: String
}

struct JobPack: Codable, Equatable {
    var bounds: Bounds
    var tiles: [RasterTile]
    var imagery: String
    var buildings: [BuildingRecord]?
    var terrain: TerrainPatch?
    var savedAt: Double?

    /// This pack with its bounds widened to its tiles. Unchanged when they already contain every tile (idempotent).
    func withTileBounds() -> JobPack {
        guard FieldPackBounds.valid(bounds) else { return self }
        var pack = self
        pack.bounds = FieldPackBounds.withTiles(bounds, tiles: tiles)
        return pack
    }
}

/// Job pack bounds, as apps/field src/field/model.ts (packBoundsWithTiles, withTileBounds, reusableTiles) and
/// Field for Android (FieldPackBounds.java) have them. The NYS imagery service returns each tile's extent stretched
/// north and south (square in degrees, not on the ground), so tiles stick out past the box the pack asked for.
/// A pack's bounds are the union of that box and every tile, so the shared package writer and Studio's checker find
/// every tile inside them. Bounds are [west, south, east, north].
enum FieldPackBounds {
    /// How far (degrees, about 0.1 m) saved tiles may fall short of the visit's bounds and still cover them.
    static let coverTolerance = 1e-6

    /// Finite, inside the globe, west < east and south < north.
    static func valid(_ b: Bounds) -> Bool {
        b.count == 4 && b.allSatisfy(\.isFinite) && b[0] >= -180 && b[2] <= 180 && b[1] >= -90 && b[3] <= 90
            && b[0] < b[2] && b[1] < b[3]
    }

    static func contains(_ outer: Bounds, _ inner: Bounds, tolerance: Double = 0) -> Bool {
        inner[0] >= outer[0] - tolerance && inner[1] >= outer[1] - tolerance
            && inner[2] <= outer[2] + tolerance && inner[3] <= outer[3] + tolerance
    }

    /// True when the two boxes share more than an edge.
    static func overlaps(_ a: Bounds, _ b: Bounds) -> Bool {
        a[0] < b[2] && b[0] < a[2] && a[1] < b[3] && b[1] < a[3]
    }

    static func union(_ a: Bounds, _ b: Bounds) -> Bounds {
        [min(a[0], b[0]), min(a[1], b[1]), max(a[2], b[2]), max(a[3], b[3])]
    }

    /// The bounds widened to every tile with valid bounds.
    static func withTiles(_ bounds: Bounds, tiles: [RasterTile]) -> Bounds {
        tiles.reduce(bounds) { out, tile in
            valid(tile.bounds) && !contains(out, tile.bounds) ? union(out, tile.bounds) : out
        }
    }

    /// The saved tiles that still overlap the visit's bounds (the parcel may have changed since), and whether all
    /// of them do and together cover those bounds, so a new download can keep them and skip the imagery.
    static func reusable(_ tiles: [RasterTile], bounds: Bounds) -> (tiles: [RasterTile], covers: Bool) {
        let kept = tiles.filter { valid($0.bounds) && overlaps($0.bounds, bounds) }
        guard let first = kept.first else { return ([], false) }
        let covered = kept.dropFirst().reduce(first.bounds) { union($0, $1.bounds) }
        return (kept, kept.count == tiles.count && contains(covered, bounds, tolerance: coverTolerance))
    }
}

struct Visit: Codable, Identifiable, Equatable {
    var id: String
    var created: Double
    var updated: Double
    var revision: Int
    var syncedRevision: Int?
    var cloudProjectOwner: String? = nil
    var cloudSyncOwner: String? = nil
    var cloudSyncedRevision: Int? = nil
    var cloudRemoteRevision: Int? = nil
    var cloudStalePackages: [FieldCloudStalePackage]? = nil
    var ownerlessLegacy: Bool? = nil
    var explicitlyUnowned: Bool? = nil
    var title: String
    var target: Position
    var parcel: Parcel?
    var zones: [Zone]
    var photos: [FieldPhoto]
    var notes: [FieldNote]
    var tasks: [FieldTask]
    var practice: Bool?
    var projectId: String?
    var projectName: String?
    /// Google and Apple 3D views of the property (Field3DViews.swift), one set per source.
    var views3d: [Views3DSet]? = nil
}

struct PerimeterStop: Identifiable, Equatable {
    var id: String
    var title: String
    var point: Position
}

struct AddressCandidate: Identifiable, Equatable {
    var id: String { "\(label)-\(point.first ?? 0)-\(point.last ?? 0)" }
    var label: String
    var point: Position
}

struct ParcelCandidate: Identifiable, Equatable {
    var id: String { parcel?.id ?? "\(label)-\(point.first ?? 0)" }
    var label: String
    var point: Position
    var parcel: Parcel?
    var gps: Double?
}

struct InboxEntry: Codable, Identifiable, Equatable {
    var id: String
    var revision: Int
    var updated: Double
    var bytes: Int
    var title: String? = nil
    var packageID: String? = nil
    var ownerID: String? = nil
}

struct FieldCloudStalePackage: Codable, Equatable {
    let ownerID: String
    let packageID: String
}

struct StudioProjectSummary: Codable, Identifiable, Equatable {
    let id: String
    let ownerID: String
    let name: String
    let address: String
    let option: String
    let modified: Double
    let version: Int64
    let chunks: Int
    let objectCount: Int
}

enum FieldVisitUploadResult: Equatable {
    case acceptedLocalRevision(Int)
    case staleRemoteRevision(Int)
}

enum FieldSyncPolicy {
    static let maxStalePackages = 32

    static func acceptsUpload(incoming: Int, remote: Int) -> Bool {
        incoming > remote
    }

    static func uploadResult(incoming: Int, remote: Int) -> FieldVisitUploadResult {
        acceptsUpload(incoming: incoming, remote: remote)
            ? .acceptedLocalRevision(incoming)
            : .staleRemoteRevision(remote)
    }

    static func apply(
        _ result: FieldVisitUploadResult,
        syncedRevision: Int,
        remoteRevision: Int
    ) -> (syncedRevision: Int, remoteRevision: Int) {
        switch result {
        case .acceptedLocalRevision(let revision):
            return (revision, remoteRevision)
        case .staleRemoteRevision(let revision):
            return (syncedRevision, max(remoteRevision, revision))
        }
    }

    static func normalizeLegacyAcknowledgement(
        localRevision: Int,
        syncedRevision: Int,
        remoteRevision: Int
    ) -> (syncedRevision: Int, remoteRevision: Int, changed: Bool) {
        guard syncedRevision > localRevision else {
            return (syncedRevision, remoteRevision, false)
        }
        return (
            min(syncedRevision, localRevision),
            max(remoteRevision, syncedRevision),
            true
        )
    }

    static func nextRevisionAfterEdit(current: Int, remoteRevision: Int) -> Int {
        max(current, remoteRevision) + 1
    }

    static func hasCloudRevisionConflict(localRevision: Int, remoteRevision: Int) -> Bool {
        remoteRevision >= localRevision
    }

    static func needsCloudUpload(
        localRevision: Int,
        syncedRevision: Int,
        remoteRevision: Int
    ) -> Bool {
        syncedRevision < localRevision
            || hasCloudRevisionConflict(localRevision: localRevision, remoteRevision: remoteRevision)
    }

    static func canUploadCloudRevision(
        localRevision: Int,
        syncedRevision: Int,
        remoteRevision: Int
    ) -> Bool {
        syncedRevision < localRevision && remoteRevision < localRevision
    }

    static func isSafeAccountID(_ raw: String) -> Bool {
        (1...256).contains(raw.utf8.count)
            && raw.utf8.allSatisfy {
                (48...57).contains($0) || (65...90).contains($0)
                    || (97...122).contains($0) || $0 == 45 || $0 == 95
            }
    }

    static func isSafePathID(_ raw: String) -> Bool {
        raw != "." && raw != ".." && (1...200).contains(raw.utf8.count)
            && raw.utf8.allSatisfy {
                (48...57).contains($0) || (65...90).contains($0)
                    || (97...122).contains($0) || $0 == 45 || $0 == 46 || $0 == 95
            }
    }

    static func packagePath(ownerID: String, visitID: String, packageID: String) -> String? {
        guard isSafeAccountID(ownerID), isSafePathID(visitID), isSafePathID(packageID) else { return nil }
        return "users/\(ownerID)/fieldVisits/\(visitID)/\(packageID)"
    }

    static func cleanupCandidates(
        pointerSucceeded: Bool,
        priorPackageID: String?,
        uploadedPackageID: String
    ) -> [String] {
        var candidates = pointerSucceeded ? [priorPackageID].compactMap { $0 } : []
        candidates.append(uploadedPackageID)
        return Array(Set(candidates)).filter(isSafePathID).sorted()
    }

    static func packagesToDelete(candidates: [String], currentPackageID: String?) -> [String] {
        Array(Set(candidates))
            .filter { isSafePathID($0) && $0 != currentPackageID }
            .sorted()
    }

    static func enqueueStalePackages(
        _ existing: [FieldCloudStalePackage],
        ownerID: String,
        packageIDs: [String]
    ) -> [FieldCloudStalePackage] {
        var result: [FieldCloudStalePackage] = []
        var seen = Set<String>()
        let additions = packageIDs.filter(isSafePathID).map {
            FieldCloudStalePackage(ownerID: ownerID, packageID: $0)
        }
        for package in existing + additions {
            guard isSafeAccountID(package.ownerID), isSafePathID(package.packageID) else { continue }
            let key = "\(package.ownerID)\u{0}\(package.packageID)"
            if seen.insert(key).inserted { result.append(package) }
        }
        return Array(result.suffix(maxStalePackages))
    }

    #if DEBUG
    static func assertPackageCleanupCases() {
        let old = "old.zip"
        let current = "current.zip"
        let loser = "loser.zip"
        assert(
            packagesToDelete(
                candidates: cleanupCandidates(
                    pointerSucceeded: true, priorPackageID: old, uploadedPackageID: current
                ),
                currentPackageID: current
            ) == [old]
        )
        assert(
            packagesToDelete(
                candidates: cleanupCandidates(
                    pointerSucceeded: false, priorPackageID: old, uploadedPackageID: loser
                ),
                currentPackageID: old
            ) == [loser]
        )
        assert(
            packagesToDelete(
                candidates: cleanupCandidates(
                    pointerSucceeded: true, priorPackageID: old, uploadedPackageID: current
                ),
                currentPackageID: "newer.zip"
            ) == [current, old]
        )
        assert(!isSafeAccountID("../account"))
        assert(!isSafeAccountID("account\n"))
        assert(!isSafePathID("../package.zip"))
        assert(!isSafePathID("package.zip\n"))
        assert(packagePath(ownerID: "owner", visitID: "visit", packageID: old)
            == "users/owner/fieldVisits/visit/\(old)")
        let queued = enqueueStalePackages(
            [],
            ownerID: "owner",
            packageIDs: (0...maxStalePackages).map { "package-\($0).zip" }
        )
        assert(queued.count == maxStalePackages)
    }

    static func assertRevisionConflictCases() {
        let legacy = normalizeLegacyAcknowledgement(
            localRevision: 5, syncedRevision: 10, remoteRevision: 0
        )
        assert(legacy.syncedRevision == 5)
        assert(legacy.remoteRevision == 10)
        assert(legacy.changed)

        let localRevision = 5
        let syncedBeforeRejection = 4
        let stale = uploadResult(incoming: localRevision, remote: 10)
        assert(stale == .staleRemoteRevision(10))
        let rejected = apply(
            stale, syncedRevision: syncedBeforeRejection, remoteRevision: 0
        )
        assert(rejected.syncedRevision == syncedBeforeRejection)
        assert(
            needsCloudUpload(
                localRevision: localRevision,
                syncedRevision: rejected.syncedRevision,
                remoteRevision: rejected.remoteRevision
            )
        )
        let editedRevision = nextRevisionAfterEdit(
            current: localRevision, remoteRevision: rejected.remoteRevision
        )
        assert(editedRevision == 11)
        let accepted = uploadResult(incoming: editedRevision, remote: rejected.remoteRevision)
        assert(accepted == .acceptedLocalRevision(11))
        let uploaded = apply(
            accepted,
            syncedRevision: rejected.syncedRevision,
            remoteRevision: rejected.remoteRevision
        )
        assert(uploaded.syncedRevision == 11)
        assert(
            !needsCloudUpload(
                localRevision: editedRevision,
                syncedRevision: uploaded.syncedRevision,
                remoteRevision: uploaded.remoteRevision
            )
        )
    }
    #endif
}

struct FieldThemePreference: Codable, Equatable {
    var studioTheme: AppearanceMode
    var modified: Double
    var needsCloudSync: Bool

    init(studioTheme: AppearanceMode, modified: Double, needsCloudSync: Bool = true) {
        self.studioTheme = studioTheme
        self.modified = modified
        self.needsCloudSync = needsCloudSync
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        studioTheme = try container.decodeIfPresent(AppearanceMode.self, forKey: .studioTheme) ?? .dark
        modified = try container.decodeIfPresent(Double.self, forKey: .modified) ?? 0
        needsCloudSync = try container.decodeIfPresent(Bool.self, forKey: .needsCloudSync) ?? false
    }
}

enum FieldThemePreferencePolicy {
    static let maxModified: Double = 8_640_000_000_000_000

    static func validModified(_ modified: Double) -> Bool {
        modified.isFinite && modified.rounded() == modified
            && modified >= 0 && modified <= maxModified
    }

    static func nextModified(after previous: Double) -> Double {
        let now = (Date().timeIntervalSince1970 * 1000).rounded(.down)
        guard validModified(previous) else { return now }
        return min(maxModified, max(now, previous + 1))
    }

    static func newest(local: FieldThemePreference, remote: FieldThemePreference) -> FieldThemePreference {
        remote.modified > local.modified ? remote : local
    }

    static func needsWrite(local: FieldThemePreference, remote: FieldThemePreference?) -> Bool {
        guard let remote else { return true }
        return local.modified > remote.modified
            || (local.needsCloudSync && remote.studioTheme != local.studioTheme)
    }

    #if DEBUG
    static func assertPreferenceCases() {
        let local = FieldThemePreference(studioTheme: .light, modified: 20)
        let old = FieldThemePreference(studioTheme: .dark, modified: 10, needsCloudSync: false)
        let new = FieldThemePreference(studioTheme: .blueprint, modified: 30, needsCloudSync: false)
        assert(newest(local: local, remote: old) == local)
        assert(newest(local: local, remote: new) == new)
        assert(validModified(1_796_572_123))
        assert(!validModified(1.5))
        assert(!validModified(.infinity))
        assert(!validModified(-1))
        assert(nextModified(after: 1) > 1)
        assert(needsWrite(local: local, remote: old))
        assert(!needsWrite(local: FieldThemePreference(studioTheme: .light, modified: 20, needsCloudSync: false),
                          remote: FieldThemePreference(studioTheme: .light, modified: 20, needsCloudSync: false)))
    }
    #endif
}

enum FieldVisitAccessPolicy {
    static func isVisible(
        syncOwner: String?,
        projectOwner: String?,
        verifiedUserID: String?,
        practice: Bool = false,
        explicitlyUnowned: Bool = false,
        ownerlessLegacy: Bool = false
    ) -> Bool {
        if practice { return true }
        if ownerlessLegacy { return false }
        if let syncOwner, let projectOwner, syncOwner != projectOwner {
            return false
        }
        guard let owner = syncOwner ?? projectOwner else {
            return verifiedUserID == nil && explicitlyUnowned
        }
        return owner == verifiedUserID
    }

    static func isVisible(_ visit: Visit, verifiedUserID: String?) -> Bool {
        isVisible(
            syncOwner: visit.cloudSyncOwner,
            projectOwner: visit.cloudProjectOwner,
            verifiedUserID: verifiedUserID,
            practice: visit.practice == true,
            explicitlyUnowned: visit.explicitlyUnowned == true,
            ownerlessLegacy: visit.ownerlessLegacy == true
        )
    }

    static func isLocallyLegacyVisible(_ visit: Visit, verifiedUserID: String?) -> Bool {
        verifiedUserID == nil
            && visit.practice != true
            && visit.cloudSyncOwner == nil
            && visit.cloudProjectOwner == nil
            && visit.ownerlessLegacy == true
    }

    static func canQueue(_ visit: Visit, verifiedUserID: String?) -> Bool {
        guard visit.practice != true, let verifiedUserID else { return false }
        guard visit.ownerlessLegacy != true, visit.explicitlyUnowned != true else { return false }
        if let syncOwner = visit.cloudSyncOwner, syncOwner != verifiedUserID { return false }
        if let projectOwner = visit.cloudProjectOwner, projectOwner != verifiedUserID { return false }
        return true
    }

    static func canAutoSync(_ visit: Visit, verifiedUserID: String?) -> Bool {
        guard visit.practice != true,
              visit.ownerlessLegacy != true,
              visit.explicitlyUnowned != true,
              verifiedUserID != nil,
              isVisible(visit, verifiedUserID: verifiedUserID) else { return false }
        return visit.cloudSyncOwner != nil || visit.cloudProjectOwner != nil
    }

    #if DEBUG
    static func assertAccessCases() {
        assert(!isVisible(syncOwner: nil, projectOwner: nil, verifiedUserID: nil))
        assert(isVisible(
            syncOwner: nil, projectOwner: nil, verifiedUserID: nil, explicitlyUnowned: true
        ))
        assert(!isVisible(
            syncOwner: nil, projectOwner: nil, verifiedUserID: "A", explicitlyUnowned: true
        ))
        assert(isVisible(syncOwner: nil, projectOwner: nil, verifiedUserID: "A", practice: true))
        assert(!isVisible(syncOwner: "A", projectOwner: nil, verifiedUserID: nil))
        assert(isVisible(syncOwner: "A", projectOwner: nil, verifiedUserID: "A"))
        assert(!isVisible(syncOwner: "A", projectOwner: nil, verifiedUserID: "B"))
        assert(isVisible(syncOwner: nil, projectOwner: "A", verifiedUserID: "A"))
        assert(isVisible(syncOwner: "A", projectOwner: "A", verifiedUserID: "A"))
        assert(!isVisible(syncOwner: "A", projectOwner: "B", verifiedUserID: "A"))
        assert(!isVisible(syncOwner: "A", projectOwner: "B", verifiedUserID: "B"))
        assert(isVisible(syncOwner: "A", projectOwner: "A", verifiedUserID: "B", practice: true))
        assert(isVisible(syncOwner: "A", projectOwner: "B", verifiedUserID: "A", practice: true))
        assert(!isVisible(
            syncOwner: nil,
            projectOwner: nil,
            verifiedUserID: nil,
            explicitlyUnowned: true,
            ownerlessLegacy: true
        ))
        assert(!isVisible(
            syncOwner: nil, projectOwner: nil, verifiedUserID: "A", ownerlessLegacy: true
        ))
        var legacy = FieldOwnerlessVisitMigrationPolicy.testVisit(id: "legacy")
        legacy.ownerlessLegacy = true
        assert(isLocallyLegacyVisible(legacy, verifiedUserID: nil))
        assert(!isLocallyLegacyVisible(legacy, verifiedUserID: "A"))
        assert(!canAutoSync(legacy, verifiedUserID: nil))
        assert(!canQueue(legacy, verifiedUserID: "A"))
        var explicitlyUnowned = FieldOwnerlessVisitMigrationPolicy.testVisit(id: "local")
        explicitlyUnowned.explicitlyUnowned = true
        assert(isVisible(explicitlyUnowned, verifiedUserID: nil))
        assert(!canAutoSync(explicitlyUnowned, verifiedUserID: nil))
        var owned = explicitlyUnowned
        owned.explicitlyUnowned = nil
        owned.cloudSyncOwner = "A"
        assert(canAutoSync(owned, verifiedUserID: "A"))
        assert(!canAutoSync(owned, verifiedUserID: "B"))
    }
    #endif
}

enum FieldOwnerlessVisitMigrationPolicy {
    static let currentVersion = 1

    static func isClaimable(_ visit: Visit) -> Bool {
        visit.practice != true
            && visit.cloudSyncOwner == nil
            && visit.cloudProjectOwner == nil
            && visit.ownerlessLegacy == true
    }

    static func migrate(_ visits: [Visit], completedVersion: Int) -> ([Visit], Int, Bool) {
        guard completedVersion < currentVersion else {
            return (visits, completedVersion, false)
        }
        let migrated = visits.map { visit -> Visit in
            guard visit.practice != true,
                  visit.cloudSyncOwner == nil,
                  visit.cloudProjectOwner == nil,
                  visit.explicitlyUnowned != true,
                  visit.ownerlessLegacy != true else { return visit }
            var legacy = visit
            legacy.ownerlessLegacy = true
            return legacy
        }
        return (migrated, currentVersion, true)
    }

    static func claim(_ visits: [Visit], owner: String) -> ([Visit], Int) {
        guard FieldSyncPolicy.isSafeAccountID(owner) else { return (visits, 0) }
        var claimed = 0
        let updated = visits.map { visit -> Visit in
            guard isClaimable(visit) else { return visit }
            var visit = visit
            visit.cloudSyncOwner = owner
            visit.cloudProjectOwner = visit.projectId == nil ? nil : owner
            visit.cloudSyncedRevision = nil
            visit.cloudRemoteRevision = nil
            visit.ownerlessLegacy = nil
            visit.explicitlyUnowned = nil
            claimed += 1
            return visit
        }
        return (updated, claimed)
    }

    #if DEBUG
    static func testVisit(id: String, projectID: String? = nil) -> Visit {
        Visit(
            id: id,
            created: 1,
            updated: 1,
            revision: 1,
            syncedRevision: nil,
            title: id,
            target: [0, 0],
            parcel: nil,
            zones: [],
            photos: [],
            notes: [],
            tasks: [],
            practice: nil,
            projectId: projectID
        )
    }

    static func assertMigrationCases() {
        let old = testVisit(id: "old", projectID: "project")
        var explicit = testVisit(id: "explicit")
        explicit.explicitlyUnowned = true
        var owned = testVisit(id: "owned")
        owned.cloudSyncOwner = "A"
        var practice = testVisit(id: "practice")
        practice.practice = true
        let (migrated, version, changed) = migrate(
            [old, explicit, owned, practice],
            completedVersion: 0
        )
        assert(changed && version == currentVersion)
        assert(migrated[0].ownerlessLegacy == true)
        assert(migrated[1].ownerlessLegacy != true && migrated[1].explicitlyUnowned == true)
        assert(migrated[2].ownerlessLegacy != true)
        assert(migrated[3].ownerlessLegacy != true)
        assert(!migrate(migrated, completedVersion: version).2)

        let (claimed, count) = claim(migrated, owner: "A")
        assert(count == 1)
        assert(claimed[0].ownerlessLegacy == nil)
        assert(claimed[0].cloudSyncOwner == "A")
        assert(claimed[0].cloudProjectOwner == "A")
        assert(claimed[0].cloudSyncedRevision == nil)
        assert(claimed[0].cloudRemoteRevision == nil)
        assert(claimed[1].cloudSyncOwner == nil)
        assert(claimed[2].cloudSyncOwner == "A")
        assert(claimed[3].cloudSyncOwner == nil)
        assert(!FieldVisitAccessPolicy.isVisible(claimed[0], verifiedUserID: "B"))
    }
    #endif
}

// MARK: - Geometry Helpers (exact parity with src/field/model.ts)

enum FieldGeo {
    static let earthRadius = 6378137.0
    static let metersPerDegLat = 111319.4908
    static let feetPerMeter = 1.0 / 0.3048

    static func validPosition(_ p: Position) -> Bool {
        p.count == 2 && p[0].isFinite && p[1].isFinite && abs(p[0]) <= 180 && abs(p[1]) < 85
    }

    static func lonScale(_ lat: Double) -> Double {
        metersPerDegLat * cos(lat * .pi / 180.0)
    }

    static func projectPoint(origin: Position, point p: Position) -> (x: Double, y: Double) {
        let x = (p[0] - origin[0]) * .pi / 180.0 * earthRadius * cos(origin[1] * .pi / 180.0)
        let y = (p[1] - origin[1]) * .pi / 180.0 * earthRadius
        return (x, y)
    }

    static func distance(_ a: Position, _ b: Position) -> Double {
        let xy = projectPoint(origin: a, point: b)
        return hypot(xy.x, xy.y)
    }

    static func openRing(_ points: [Position]) -> [Position] {
        guard points.count > 1, let first = points.first, let last = points.last else { return points }
        if distance(first, last) <= 0.001 {
            return Array(points.dropLast())
        }
        return points
    }

    static func closedRing(_ points: [Position]) -> [Position] {
        let opened = openRing(points)
        guard let first = opened.first else { return [] }
        return opened + [first]
    }

    static func dimensions(_ points: [Position], closed: Bool) -> (feet: Double, sqFt: Double) {
        let pts = openRing(points)
        guard let origin = pts.first else { return (0, 0) }
        let local = pts.map { projectPoint(origin: origin, point: $0) }
        var length = 0.0
        var twiceArea = 0.0
        for i in 0..<local.count {
            let a = local[i]
            let b = local[(i + 1) % local.count]
            if closed || i < local.count - 1 {
                length += hypot(b.x - a.x, b.y - a.y)
            }
            if closed {
                twiceArea += a.x * b.y - a.y * b.x
            }
        }
        return (length * feetPerMeter, abs(twiceArea) * feetPerMeter * feetPerMeter / 2.0)
    }

    static func selfIntersects(_ points: [Position]) -> Bool {
        let pts = openRing(points)
        guard pts.count >= 4, let origin = pts.first else { return false }
        let xy = pts.map { projectPoint(origin: origin, point: $0) }
        func turn(_ a: (x: Double, y: Double), _ b: (x: Double, y: Double), _ c: (x: Double, y: Double)) -> Int {
            let cross = (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)
            return abs(cross) < 1e-8 ? 0 : (cross > 0 ? 1 : -1)
        }
        func onSeg(_ a: (x: Double, y: Double), _ b: (x: Double, y: Double), _ c: (x: Double, y: Double)) -> Bool {
            c.x >= min(a.x, b.x) && c.x <= max(a.x, b.x) && c.y >= min(a.y, b.y) && c.y <= max(a.y, b.y)
        }
        let n = xy.count
        for i in 0..<n {
            let a = xy[i], b = xy[(i + 1) % n]
            if i + 2 >= n { continue }
            for j in (i + 2)..<n {
                if i == 0 && j == n - 1 { continue }
                let c = xy[j], d = xy[(j + 1) % n]
                let abc = turn(a, b, c), abd = turn(a, b, d), cda = turn(c, d, a), cdb = turn(c, d, b)
                if (abc * abd < 0 && cda * cdb < 0)
                    || (abc == 0 && onSeg(a, b, c))
                    || (abd == 0 && onSeg(a, b, d))
                    || (cda == 0 && onSeg(c, d, a))
                    || (cdb == 0 && onSeg(c, d, b)) {
                    return true
                }
            }
        }
        return false
    }

    static func contains(_ ring: [Position], _ p: Position) -> Bool {
        guard ring.count >= 3 else { return false }
        var inside = false
        var j = ring.count - 1
        for i in 0..<ring.count {
            let a = ring[i], b = ring[j]
            if (a[1] > p[1]) != (b[1] > p[1]) &&
                p[0] < (b[0] - a[0]) * (p[1] - a[1]) / (b[1] - a[1]) + a[0] {
                inside.toggle()
            }
            j = i
        }
        return inside
    }

    static func inParcel(_ parcel: Parcel, _ p: Position) -> Bool {
        parcel.rings.reduce(false) { inside, ring in
            contains(ring, p) ? !inside : inside
        }
    }

    static func zoneAt(_ zones: [Zone], _ p: Position, radius: Double = 0) -> Zone? {
        let polys = zones.filter { $0.kind.shape == .polygon && contains($0.points, p) }
            .sorted { dimensions($0.points, closed: true).sqFt < dimensions($1.points, closed: true).sqFt }
        if let first = polys.first { return first }
        guard radius > 0 else { return nil }
        for zone in zones.reversed() {
            switch zone.kind.shape {
            case .point:
                if let pt = zone.points.first, distance(pt, p) <= radius { return zone }
            case .line:
                for i in 1..<zone.points.count {
                    let a = projectPoint(origin: p, point: zone.points[i - 1])
                    let b = projectPoint(origin: p, point: zone.points[i])
                    let dx = b.x - a.x, dy = b.y - a.y
                    let t = max(0, min(1, -(a.x * dx + a.y * dy) / max(1e-9, dx * dx + dy * dy)))
                    if hypot(a.x + t * dx, a.y + t * dy) <= radius { return zone }
                }
            case .polygon:
                break
            }
        }
        return nil
    }

    static func perimeterStops(_ parcel: Parcel?) -> [PerimeterStop] {
        guard let parcel else { return [] }
        let rings = parcel.rings.map(openRing).filter { $0.count >= 3 }
        var stops: [PerimeterStop] = []
        for (idx, ring) in rings.enumerated() {
            let nesting = rings.enumerated().filter { $0.offset != idx && contains($0.element, ring[0]) }.count
            if nesting % 2 == 1 { continue }
            let prefix = rings.count > 1 ? "Part \(idx + 1) · " : ""
            for i in 0..<ring.count {
                let pt = ring[i]
                let next = ring[(i + 1) % ring.count]
                stops.append(PerimeterStop(id: "\(idx)-corner-\(i)", title: "\(prefix)Corner \(i + 1)", point: pt))
                stops.append(PerimeterStop(
                    id: "\(idx)-side-\(i)",
                    title: "\(prefix)Side \(i + 1)",
                    point: [(pt[0] + next[0]) / 2.0, (pt[1] + next[1]) / 2.0]
                ))
            }
        }
        return stops
    }

    static func terrainAt(_ terrain: TerrainPatch, _ p: Position) -> Double? {
        guard terrain.bounds.count == 4, terrain.size > 1, terrain.values.count == terrain.size * terrain.size else { return nil }
        let (w, s, e, n) = (terrain.bounds[0], terrain.bounds[1], terrain.bounds[2], terrain.bounds[3])
        if p[0] < w || p[0] > e || p[1] < s || p[1] > n { return nil }
        let last = terrain.size - 1
        let x = (p[0] - w) / (e - w) * Double(last)
        let y = (p[1] - s) / (n - s) * Double(last)
        let i = Int(floor(x)), j = Int(floor(y))
        let dx = x - Double(i), dy = y - Double(j)
        func v(_ col: Int, _ row: Int) -> Double {
            terrain.values[min(last, row) * terrain.size + min(last, col)]
        }
        return (1 - dy) * ((1 - dx) * v(i, j) + dx * v(i + 1, j))
            + dy * ((1 - dx) * v(i, j + 1) + dx * v(i + 1, j + 1))
    }

    static func packBounds(_ visit: Visit) -> Bounds {
        let allPoints = (visit.parcel?.rings.flatMap { $0 } ?? []) + [visit.target]
        let lon = visit.target[0], lat = visit.target[1]
        let dy = 1.0 / 111320.0
        let dx = dy / cos(lat * .pi / 180.0)
        var west = lon - dx * 32, south = lat - dy * 32, east = lon + dx * 32, north = lat + dy * 32
        for p in allPoints {
            west = min(west, p[0] - dx * 12)
            south = min(south, p[1] - dy * 12)
            east = max(east, p[0] + dx * 12)
            north = max(north, p[1] + dy * 12)
        }
        return [west, south, east, north]
    }

    static func buildingsOnSite(_ visit: Visit, _ pack: JobPack?) -> [(record: BuildingRecord, points: [Position])] {
        let list: [(record: BuildingRecord, points: [Position])] = (pack?.buildings ?? []).compactMap { rec in
            let pts = openRing(rec.outline.compactMap { $0.count >= 2 ? [$0[1], $0[0]] : nil })
            guard pts.count >= 3 else { return nil }
            let center: Position = [rec.lon, rec.lat]
            if let parcel = visit.parcel {
                guard inParcel(parcel, center) || pts.contains(where: { inParcel(parcel, $0) }) else { return nil }
            } else {
                guard distance(visit.target, center) < 25.0 else { return nil }
            }
            return (rec, pts)
        }
        return list.sorted { a, b in
            let ca = contains(a.points, visit.target) ? 1 : 0
            let cb = contains(b.points, visit.target) ? 1 : 0
            if cb != ca { return ca > cb }
            return distance([a.record.lon, a.record.lat], visit.target) < distance([b.record.lon, b.record.lat], visit.target)
        }
    }

    static func makePracticeVisit() -> (Visit, JobPack) {
        let center: Position = [-77.64, 43.13]
        func pt(_ x: Double, _ y: Double) -> Position {
            [center[0] + x / 81300.0, center[1] + y / 111320.0]
        }
        let ring = closedRing([pt(-28, -26), pt(25, -26), pt(31, 30), pt(-25, 37)])
        let parcel = Parcel(
            id: "training",
            record: ParcelRecord(
                address: "Practice property",
                outline: ring.map { [$0[1], $0[0]] },
                source: "Fictional training parcel",
                serviceURL: ""
            ),
            rings: [ring]
        )
        let now = Date().timeIntervalSince1970 * 1000.0
        var visit = Visit(
            id: UUID().uuidString.lowercased(),
            created: now,
            updated: now,
            revision: 1,
            syncedRevision: nil,
            title: "Practice property",
            target: center,
            parcel: parcel,
            zones: [
                Zone(id: UUID().uuidString.lowercased(), name: "Back lawn", kind: .lawn,
                     points: [pt(-19, 6), pt(18, 5), pt(18, 26), pt(-17, 30)], method: "map"),
                Zone(id: UUID().uuidString.lowercased(), name: "Entry bed", kind: .bed,
                     points: [pt(-19, -9), pt(-8, -10), pt(-10, -18), pt(-19, -19)], method: "map"),
                Zone(id: UUID().uuidString.lowercased(), name: "Existing tree", kind: .tree,
                     points: [pt(22, 24)], method: "map")
            ],
            photos: [],
            notes: [],
            tasks: [],
            practice: true
        )
        let bounds = packBounds(visit)
        let size = 41
        let values = (0..<(size * size)).map { i in
            125.0 + Double(i / size) * 0.062 + Double(i % size) * 0.08
        }
        let footprint = closedRing([pt(-12, -7), pt(11, -7), pt(11, 3), pt(-12, 3)])
        let pack = JobPack(
            bounds: bounds,
            tiles: [],
            imagery: "Training plan",
            buildings: [
                BuildingRecord(lat: center[1], lon: center[0], outline: footprint.map { [$0[1], $0[0]] }, source: "Fictional training building")
            ],
            terrain: TerrainPatch(bounds: bounds, size: size, values: values),
            savedAt: now
        )
        visit.revision = 1
        return (visit, pack)
    }
}

extension Color {
    init(hex: UInt32, alpha: Double = 1.0) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: alpha)
    }
}
