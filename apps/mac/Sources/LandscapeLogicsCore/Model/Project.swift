// The project document. Mirrors the web app's Project type (format "groundwork", version 1).

import Foundation

public enum PlanAppearance: String, CaseIterable, Codable, Identifiable, Sendable {
    case color, drafting, colorWash
    public var id: Self { self }
    public var label: String {
        switch self {
        case .color: "Full Color"
        case .drafting: "CAD Linework"
        case .colorWash: "Color Wash"
        }
    }
}

public enum Units: String, Codable, Sendable { case imperial, metric }

public struct ProjectInfo: Codable, Equatable, Sendable {
    public var client = ""
    public var clientPhone = ""
    public var clientEmail = ""
    public var address = ""
    public var designer = ""
    public var company = ""
    public var notes = ""
    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        client = try c.decodeIfPresent(String.self, forKey: .client) ?? ""
        clientPhone = try c.decodeIfPresent(String.self, forKey: .clientPhone) ?? ""
        clientEmail = try c.decodeIfPresent(String.self, forKey: .clientEmail) ?? ""
        address = try c.decodeIfPresent(String.self, forKey: .address) ?? ""
        designer = try c.decodeIfPresent(String.self, forKey: .designer) ?? ""
        company = try c.decodeIfPresent(String.self, forKey: .company) ?? ""
        notes = try c.decodeIfPresent(String.self, forKey: .notes) ?? ""
    }
}

public struct Site: Codable, Equatable, Sendable {
    /// Site rectangle in plan coordinates (x, y = lower-left corner).
    public var x: Double
    public var y: Double
    public var width: Double
    public var depth: Double
    /// Angle of true north clockwise from plan +y, degrees.
    public var north: Double
    public var lat: Double?
    public var lon: Double?
    public var address: String
    public var zone: Double?
}

public struct SlopePoint: Codable, Equatable, Sendable {
    public var d: Double
    public var h: Double
    public init(d: Double, h: Double) { self.d = d; self.h = h }
}

public struct TerrainSlope: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var angle: Double
    public var points: [SlopePoint]
    public init(enabled: Bool, angle: Double, points: [SlopePoint]) { self.enabled = enabled; self.angle = angle; self.points = points }
}

public struct GridData: Codable, Equatable, Sendable {
    public var nx: Int
    public var ny: Int
    /// Base64 Float32 values, row-major.
    public var data: String
}

public struct PaintStroke: Codable, Equatable, Sendable {
    public var material: String
    public var radius: Double
    public var points: [[Double]]
    public var strength: Double
}

public struct TerrainData: Codable, Equatable, Sendable {
    public var base: Double
    public var slope: TerrainSlope
    public var resolution: Double
    public var sculpt: GridData?
    public var paint: [PaintStroke]
    public var material: MatRef
    public var detail: Double
    public var gis: GridData?
}

public struct BackgroundImage: Codable, Equatable, Sendable {
    /// Data URL.
    public var image: String
    public var x: Double
    public var y: Double
    /// Meters per image pixel.
    public var scale: Double
    public var rotation: Double
    public var opacity: Double
    public var visible: Bool
    public var show3d: Bool
    public var locked: Bool
    public var source: String?
}

public struct ProjectEnvironment: Codable, Equatable, Sendable {
    /// Hour of day, 0 to 24.
    public var time: Double
    public var date: String
    public var realSun: Bool
    public var sky: String
    public var surroundings: String
    public var season: String
    public var lightsAuto: Bool
    public var lightsOn: Bool
    public var fireOn: Bool
    public var fog: Double
    public var exposure: Double
    public var plantGrowthYears: Double?
    public var groundVariation: Bool?
    public var snowCover: Double?
    public var fallingSnow: Double?
    public var wildlife: String?
    public var importedSky: ImportedSky?
}

extension ProjectEnvironment {
    /// Live-view fog per meter for a site whose longer side is `siteSpanM`. The 3D camera stands back
    /// in proportion to the site, so a fixed density would wash out a large lot (a 115 m capture is
    /// framed from about 250 m) while barely touching a backyard. Up to the default 80 × 120 ft site
    /// it is unchanged; larger sites get proportionally less, so a setting looks alike at the
    /// framing distance.
    public func fogDensity(siteSpanM: Double) -> Double {
        let reference = 37.0
        return max(0, min(1, fog)) * 0.012 * reference / max(reference, siteSpanM)
    }
}

public struct Project: Codable, Equatable, Sendable {
    public var format: String
    public var version: Int
    public var id: String
    public var name: String
    public var created: Double
    public var modified: Double
    public var units: Units
    public var info: ProjectInfo
    public var site: Site
    public var terrain: TerrainData
    public var background: BackgroundImage?
    public var objects: [DesignObject]
    // Not modeled natively yet; kept verbatim.
    public var layers: JSONValue
    public var cameras: JSONValue
    public var storyboard: JSONValue
    public var pages: JSONValue
    public var env: ProjectEnvironment
    public var customMaterials: JSONValue
    public var prices: [String: Double]
    public var plantZoneFilter: Bool
    public var photoDesign: PhotoDesign?
    public var planAppearance: PlanAppearance?
    public var importedModels: [String: ImportedModel]?
    public var initialCameraID: String?
    public var customEstimateItems: [CustomEstimateItem]?
    public var importedMaterials: [String: ImportedMaterial]?
    public var designLibraries: [String: DesignLibrary]?
    public var propertyEvidenceSources: [String]?
    public var crm: ProjectCRM?
    public var planning: SitePlanningSettings?
    /// Set when this design was imported from a Landscape Logics Field visit (the web app's field of the same name).
    public var fieldVisit: FieldVisitOrigin?

    public func object(id: String) -> DesignObject? { objects.first { $0.id == id } }
    public func index(of id: String) -> Int? { objects.firstIndex { $0.id == id } }
}

public enum ProjectError: LocalizedError {
    case notLandscapeLogics
    case unsupportedVersion(Int)
    public var errorDescription: String? {
        switch self {
        case .notLandscapeLogics: "This file isn't a Landscape Logics project."
        case .unsupportedVersion(let v): "This project uses format version \(v), which this version of Landscape Logics can't open."
        }
    }
}

extension Project {
    /// Decodes a .landscapelogics.json / .landscapelogics file, or the slimmer design Landscape Logics Field saves (see FieldDesign).
    public static func decode(_ data: Data) throws -> Project {
        let p: Project
        do {
            p = try JSONDecoder().decode(Project.self, from: data)
        } catch {
            guard let raw = try? JSONSerialization.jsonObject(with: data) as? [String: Any], FieldDesign.isFieldDesign(raw) else { throw error }
            p = try JSONDecoder().decode(Project.self, from: FieldDesign.completed(raw))
        }
        guard p.format == "groundwork" else { throw ProjectError.notLandscapeLogics }
        guard p.version == 1 else { throw ProjectError.unsupportedVersion(p.version) }
        return p
    }

    /// Encodes as .landscapelogics.json.
    public func encoded(pretty: Bool = false) throws -> Data {
        let e = JSONEncoder()
        e.outputFormatting = pretty ? [.prettyPrinted, .sortedKeys] : [.sortedKeys]
        return try e.encode(self)
    }
}

/// Where an imported Field visit design came from. One project per visit (FieldVisits.fieldProjectID); later revisions
/// update it (FieldVisits.projectWithRevision), as in the web app.
public struct FieldVisitOrigin: Codable, Equatable, Sendable {
    public var visitId: String
    /// The newest revision that has reached this project.
    public var revision: Int
    public var packageId: String
    /// Stable photo ids retained by the deterministic Field package import.
    public var photoIds: [String]?
    /// Every photo, memo, 3D view and map in the package (written by the web app; kept as it is here).
    public var assetIds: [String]?
    /// The CRM project the visit was linked to on the phone ("" if none).
    public var linkedProjectId: String
    /// Milliseconds since 1970.
    public var importedAt: Double
    /// The project's `modified` when the phone's design was last put in it. Later than this means the designer changed
    /// the project, so a newer revision only adds its photos and keeps the design. nil on older imports.
    public var appliedModified: Double?

    public init(visitId: String, revision: Int, packageId: String, photoIds: [String]? = nil, assetIds: [String]? = nil,
                linkedProjectId: String, importedAt: Double, appliedModified: Double? = nil) {
        self.visitId = visitId
        self.revision = revision
        self.packageId = packageId
        self.photoIds = photoIds
        self.assetIds = assetIds
        self.linkedProjectId = linkedProjectId
        self.importedAt = importedAt
        self.appliedModified = appliedModified
    }
}
