// Live Budget Gauge, Impervious Surface Coverage & Property-Line Setback Compliance Engine.
// Calculates real-time budget utilization against a target client budget, municipal impervious
// surface coverage %, and structure/hardscape setback encroachments against lot boundaries.

import Foundation

public enum SetbackEdge: String, CaseIterable, Codable, Identifiable, Sendable {
    case north, south, east, west
    public var id: Self { self }
    public var label: String {
        switch self {
        case .north: "Top (North)"
        case .south: "Bottom (South)"
        case .east: "Right (East)"
        case .west: "Left (West)"
        }
    }
}

public struct SitePlanningSettings: Codable, Equatable, Sendable {
    /// Target client budget in USD (nil = gauge shows live estimate without cap).
    public var targetBudget: Double?
    /// Municipal impervious surface coverage cap (percentage 1...100, typically 35%–55%).
    public var maxImperviousPercent: Double
    /// Whether spaced wood decks count as impervious (municipality dependent).
    public var countDecksAsImpervious: Bool
    /// Front, rear, and side yard setbacks in meters.
    public var frontSetback: Double
    public var rearSetback: Double
    public var sideSetback: Double
    /// Which side of the lot faces the street (receives frontSetback; opposite receives rearSetback).
    public var frontEdge: SetbackEdge

    public init(
        targetBudget: Double? = nil,
        maxImperviousPercent: Double = 45,
        countDecksAsImpervious: Bool = false,
        frontSetback: Double = 25 * FT,
        rearSetback: Double = 20 * FT,
        sideSetback: Double = 10 * FT,
        frontEdge: SetbackEdge = .north
    ) {
        self.targetBudget = targetBudget
        self.maxImperviousPercent = maxImperviousPercent
        self.countDecksAsImpervious = countDecksAsImpervious
        self.frontSetback = frontSetback
        self.rearSetback = rearSetback
        self.sideSetback = sideSetback
        self.frontEdge = frontEdge
    }
}

public enum BudgetStatus: Equatable, Sendable {
    case unset
    case under
    case nearLimit
    case over
}

public struct BudgetCategorySlice: Identifiable, Equatable, Sendable {
    public var id: String { category }
    public var category: String
    public var total: Double
}

public struct BudgetSummary: Equatable, Sendable {
    public var baseEstimate: Double
    public var includedAddOns: Double
    public var grandTotal: Double
    public var targetBudget: Double?
    public var utilization: Double
    public var remaining: Double
    public var status: BudgetStatus
    public var categories: [BudgetCategorySlice]
}

public struct ImperviousSummary: Equatable, Sendable {
    public var lotAreaM2: Double
    public var houseAreaM2: Double
    public var pavedAreaM2: Double
    public var deckAreaM2: Double
    public var waterAreaM2: Double
    public var structuresAreaM2: Double
    public var totalImperviousM2: Double
    public var perviousAreaM2: Double
    public var imperviousPercent: Double
    public var maxPercent: Double
    public var isOverLimit: Bool
    public var overageM2: Double
    public var usesPropertyLine: Bool
}

public struct SetbackViolation: Identifiable, Equatable, Sendable {
    public var id: String { objectID }
    public var objectID: String
    public var objectName: String
    public var objectType: String
    public var edges: [String]
    public var maxEncroachmentM: Double
    public var worstPoint: Vec2
}

public struct SetbackEnvelope: Equatable, Sendable {
    public var lotBounds: Rect2
    public var lotPolygon: [Vec2]
    public var buildableRect: Rect2
    public var buildablePolygon: [Vec2]
    public var violations: [SetbackViolation]
}

public struct SiteComplianceReport: Equatable, Sendable {
    public var settings: SitePlanningSettings
    public var budget: BudgetSummary
    public var impervious: ImperviousSummary
    public var setbacks: SetbackEnvelope

    public var issueCount: Int {
        (impervious.isOverLimit ? 1 : 0) + setbacks.violations.count
    }
}

public enum SiteCompliance {
    /// Analyzes budget utilization, impervious surface coverage %, and setback compliance.
    public static func analyze(_ project: Project, site: SiteModel) -> SiteComplianceReport {
        let settings = project.planning ?? SitePlanningSettings()
        let budget = computeBudget(project, site: site, settings: settings)
        let (lotPolygon, lotBounds, lotArea, usesPropLine) = lotGeometry(project)
        let impervious = computeImpervious(project, site: site, lotArea: lotArea, usesPropLine: usesPropLine, settings: settings)
        let setbacks = computeSetbacks(project, lotPolygon: lotPolygon, lotBounds: lotBounds, settings: settings)
        return SiteComplianceReport(settings: settings, budget: budget, impervious: impervious, setbacks: setbacks)
    }

    // MARK: - Budget

    private static func computeBudget(_ project: Project, site: SiteModel, settings: SitePlanningSettings) -> BudgetSummary {
        let lines = SmartData.estimate(project, site: site)
        let base = lines.reduce(0) { $0 + $1.total }
        let inc = (project.crm?.proposal?.addOns ?? []).filter(\.included).reduce(0) { $0 + $1.price }
        let grand = base + inc

        var byCat: [String: Double] = [:]
        for l in lines where l.total > 0 {
            byCat[l.category.capitalized, default: 0] += l.total
        }
        if inc > 0 { byCat["Add-Ons", default: 0] += inc }
        let slices = byCat.map { BudgetCategorySlice(category: $0.key, total: $0.value) }
            .sorted { $0.total > $1.total }

        guard let target = settings.targetBudget, target > 0 else {
            return BudgetSummary(baseEstimate: base, includedAddOns: inc, grandTotal: grand, targetBudget: nil, utilization: 0, remaining: 0, status: .unset, categories: slices)
        }
        let util = grand / target
        let rem = target - grand
        let status: BudgetStatus = util > 1.0 ? .over : util >= 0.88 ? .nearLimit : .under
        return BudgetSummary(baseEstimate: base, includedAddOns: inc, grandTotal: grand, targetBudget: target, utilization: util, remaining: rem, status: status, categories: slices)
    }

    // MARK: - Lot Geometry

    private static func lotGeometry(_ project: Project) -> (polygon: [Vec2], bounds: Rect2, area: Double, usesPropLine: Bool) {
        // Use the largest closed property line if drawn; otherwise fall back to site rectangle.
        var bestPoly: [Vec2]?
        var bestArea = 0.0
        for case .propertyLine(let pl) in project.objects where pl.hidden != true && pl.closed && pl.points.count >= 3 {
            let pts = PathMath.tessellate(pl.points, closed: true)
            let a = Polygon.area(pts)
            if a > bestArea {
                bestArea = a
                bestPoly = pts
            }
        }
        if let poly = bestPoly, let b = Rect2(poly), bestArea > 1 {
            return (poly, b, bestArea, true)
        }
        let s = project.site
        let b = Rect2(minX: s.x, minY: s.y, maxX: s.x + s.width, maxY: s.y + s.depth)
        let rectPoly = [
            Vec2(b.minX, b.minY),
            Vec2(b.maxX, b.minY),
            Vec2(b.maxX, b.maxY),
            Vec2(b.minX, b.maxY),
        ]
        return (rectPoly, b, max(1, s.width * s.depth), false)
    }

    // MARK: - Impervious Surface Coverage

    private static func computeImpervious(
        _ project: Project,
        site: SiteModel,
        lotArea: Double,
        usesPropLine: Bool,
        settings: SitePlanningSettings
    ) -> ImperviousSummary {
        var houseArea = 0.0
        var pavedArea = 0.0
        var deckArea = 0.0
        var waterArea = 0.0
        var structArea = 0.0

        for obj in project.objects where !obj.isHidden {
            switch obj {
            case .house(let h):
                houseArea += PathOps.area(h.points)
            case .hardscape(let h):
                let area = PathOps.area(h.points, holes: h.holes)
                if h.water != nil {
                    waterArea += area
                } else {
                    // Pervious hardscape kinds (lawn, mulch bed, gravel) and permeable surfaces are excluded.
                    let isPermeableMat = h.surface.id.localizedCaseInsensitiveContains("permeab")
                        || h.surface.id.localizedCaseInsensitiveContains("gravel")
                        || h.surface.id.localizedCaseInsensitiveContains("mulch")
                        || h.surface.id.localizedCaseInsensitiveContains("grass")
                        || h.surface.id.localizedCaseInsensitiveContains("turf")
                        || h.surface.id.localizedCaseInsensitiveContains("dirt")
                    switch h.kind {
                    case .patio, .walkway, .driveway, .step, .kitchen, .other:
                        if !isPermeableMat { pavedArea += area }
                    case .lawn, .bed, .gravel:
                        break
                    }
                }
            case .deck(let d):
                deckArea += PathOps.area(d.points, holes: d.holes)
            case .kitchen(let k):
                if let fp = site.kitchenFootprint(k) { structArea += Polygon.area(fp) }
            case .planter(let p):
                structArea += PathOps.area(p.points, holes: p.holes)
            case .custom(let c) where c.decal == nil:
                structArea += PathOps.area(c.points, holes: c.holes)
            case .stairs(let st):
                structArea += st.width * Double(st.steps) * st.tread
            default:
                break
            }
        }

        let countedDeck = settings.countDecksAsImpervious ? deckArea : 0
        let totalImpervious = min(lotArea, houseArea + pavedArea + countedDeck + waterArea + structArea)
        let pct = (totalImpervious / max(1, lotArea)) * 100.0
        let maxPct = max(1, min(100, settings.maxImperviousPercent))
        let maxArea = lotArea * maxPct / 100.0
        let overage = max(0, totalImpervious - maxArea)

        return ImperviousSummary(
            lotAreaM2: lotArea,
            houseAreaM2: houseArea,
            pavedAreaM2: pavedArea,
            deckAreaM2: deckArea,
            waterAreaM2: waterArea,
            structuresAreaM2: structArea,
            totalImperviousM2: totalImpervious,
            perviousAreaM2: max(0, lotArea - totalImpervious),
            imperviousPercent: pct,
            maxPercent: maxPct,
            isOverLimit: pct > maxPct + 0.05,
            overageM2: overage,
            usesPropertyLine: usesPropLine
        )
    }

    // MARK: - Setback Compliance

    private static func computeSetbacks(
        _ project: Project,
        lotPolygon: [Vec2],
        lotBounds b: Rect2,
        settings: SitePlanningSettings
    ) -> SetbackEnvelope {
        let northInset: Double
        let southInset: Double
        let eastInset: Double
        let westInset: Double
        switch settings.frontEdge {
        case .north:
            northInset = settings.frontSetback; southInset = settings.rearSetback
            eastInset = settings.sideSetback; westInset = settings.sideSetback
        case .south:
            southInset = settings.frontSetback; northInset = settings.rearSetback
            eastInset = settings.sideSetback; westInset = settings.sideSetback
        case .east:
            eastInset = settings.frontSetback; westInset = settings.rearSetback
            northInset = settings.sideSetback; southInset = settings.sideSetback
        case .west:
            westInset = settings.frontSetback; eastInset = settings.rearSetback
            northInset = settings.sideSetback; southInset = settings.sideSetback
        }

        let minX = min(b.minX + westInset, b.center.x)
        let maxX = max(b.maxX - eastInset, b.center.x)
        let minY = min(b.minY + southInset, b.center.y)
        let maxY = max(b.maxY - northInset, b.center.y)
        let buildable = Rect2(minX: minX, minY: minY, maxX: maxX, maxY: maxY)
        let buildablePoly = [
            Vec2(buildable.minX, buildable.minY),
            Vec2(buildable.maxX, buildable.minY),
            Vec2(buildable.maxX, buildable.maxY),
            Vec2(buildable.minX, buildable.maxY),
        ]

        // Structures regulated by setbacks: houses, decks, pergolas, pools/spas, kitchens, custom structures, retaining walls.
        // Driveways, walkways, fences, plants, and mulch beds are normally permitted within setbacks.
        var violations: [SetbackViolation] = []
        let tolerance = 0.03 // 3cm tolerance to avoid false positives on exact setback-aligned edges

        for obj in project.objects where !obj.isHidden {
            let pts: [Vec2]
            switch obj {
            case .house(let h):
                pts = PathMath.tessellate(h.points, closed: true)
            case .deck(let d):
                pts = PathMath.tessellate(d.points, closed: true)
            case .pergola(let p):
                pts = PathMath.tessellate(p.points, closed: true)
            case .hardscape(let h) where h.water != nil:
                pts = PathMath.tessellate(h.points, closed: true)
            case .kitchen(let k):
                pts = PathMath.tessellate(k.points, closed: false)
            case .custom(let c) where c.decal == nil:
                pts = PathMath.tessellate(c.points, closed: true)
            default:
                continue
            }
            guard !pts.isEmpty else { continue }

            var hitEdges: Set<String> = []
            var maxEnc = 0.0
            var worstPt = pts[0]

            for pt in pts {
                let checks: [(Double, String)] = [
                    (buildable.maxY - pt.y < -tolerance ? pt.y - buildable.maxY : 0, settings.frontEdge == .north ? "Front" : settings.frontEdge == .south ? "Rear" : "North Side"),
                    (pt.y - buildable.minY < -tolerance ? buildable.minY - pt.y : 0, settings.frontEdge == .south ? "Front" : settings.frontEdge == .north ? "Rear" : "South Side"),
                    (buildable.maxX - pt.x < -tolerance ? pt.x - buildable.maxX : 0, settings.frontEdge == .east ? "Front" : settings.frontEdge == .west ? "Rear" : "East Side"),
                    (pt.x - buildable.minX < -tolerance ? buildable.minX - pt.x : 0, settings.frontEdge == .west ? "Front" : settings.frontEdge == .east ? "Rear" : "West Side"),
                ]
                for (enc, label) in checks where enc > tolerance {
                    hitEdges.insert(label)
                    if enc > maxEnc {
                        maxEnc = enc
                        worstPt = pt
                    }
                }
            }

            if !hitEdges.isEmpty {
                let rawName = obj.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                violations.append(SetbackViolation(
                    objectID: obj.id,
                    objectName: rawName.isEmpty ? obj.typeLabel : rawName,
                    objectType: obj.typeLabel,
                    edges: hitEdges.sorted(),
                    maxEncroachmentM: maxEnc,
                    worstPoint: worstPt
                ))
            }
        }

        return SetbackEnvelope(
            lotBounds: b,
            lotPolygon: lotPolygon,
            buildableRect: buildable,
            buildablePolygon: buildablePoly,
            violations: violations.sorted { $0.maxEncroachmentM > $1.maxEncroachmentM }
        )
    }
}
