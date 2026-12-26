// Site Engineering Analysis:
// 1) Terrain Drainage Flow Arrows, slope steepness classification, ponding basin detection,
//    and foundation-slope drainage warnings.
// 2) Astronomical Sun-Hours Shade Map casting 3D solar rays against houses, pergolas,
//    fences/walls, and mature tree canopies across the day.

import Foundation

// MARK: - Drainage Flow Analysis

public enum FlowSeverity: String, Sendable {
    case flat       // < 1% (slow / pooling risk)
    case ideal      // 1% – 5% (positive landscape drainage)
    case brisk      // 5% – 10% (fast runoff)
    case steep      // > 10% (erosion / washout risk)
}

public struct DrainageArrow: Sendable, Equatable {
    public var position: Vec2
    /// Normalized downhill unit vector in plan coordinates (x, y).
    public var direction: Vec2
    /// Slope gradient percentage (rise / run * 100).
    public var slopePercent: Double
    public var elevationM: Double
    public var severity: FlowSeverity
}

public struct PondingZone: Identifiable, Sendable, Equatable {
    public var id: String
    public var center: Vec2
    public var radiusM: Double
    public var depthM: Double
}

public struct FoundationDrainageWarning: Identifiable, Sendable, Equatable {
    public var id: String
    public var houseID: String
    public var houseName: String
    public var point: Vec2
    public var slopePercent: Double
}

public struct DrainageAnalysis: Sendable, Equatable {
    public var arrows: [DrainageArrow]
    public var pondingZones: [PondingZone]
    public var foundationWarnings: [FoundationDrainageWarning]
    public var minElevationM: Double
    public var maxElevationM: Double
    public var averageSlopePercent: Double
    public var maxSlopePercent: Double

    public var elevationReliefM: Double { max(0, maxElevationM - minElevationM) }
}

// MARK: - Sun-Hours Shade Map

public enum SunSeason: String, CaseIterable, Identifiable, Sendable {
    case summer = "Summer (Jun 21)"
    case equinox = "Spring / Fall (Equinox)"
    case winter = "Winter (Dec 21)"

    public var id: Self { self }

    /// Approximate solar declination in degrees.
    public var declinationDeg: Double {
        switch self {
        case .summer: 23.44
        case .equinox: 0.0
        case .winter: -23.44
        }
    }
}

public enum SunExposureBand: String, CaseIterable, Identifiable, Sendable {
    case fullSun = "Full Sun (6+ hrs)"
    case partSun = "Part Sun (4–6 hrs)"
    case partShade = "Part Shade (2–4 hrs)"
    case deepShade = "Deep Shade (< 2 hrs)"

    public var id: Self { self }

    public var shortLabel: String {
        switch self {
        case .fullSun: "Full Sun"
        case .partSun: "Part Sun"
        case .partShade: "Part Shade"
        case .deepShade: "Deep Shade"
        }
    }

    public static func from(hours: Double) -> SunExposureBand {
        if hours >= 6.0 { return .fullSun }
        if hours >= 4.0 { return .partSun }
        if hours >= 2.0 { return .partShade }
        return .deepShade
    }
}

public struct SunHoursMap: Sendable, Equatable {
    public var season: SunSeason
    public var bounds: Rect2
    public var nx: Int
    public var ny: Int
    /// Row-major (iy * nx + ix) direct sunlight hours per day.
    public var hours: [Double]
    public var maxPossibleHours: Double
    public var averageHours: Double
    public var fullSunPercent: Double
    public var shadePercent: Double

    /// Bilinear interpolation of direct sun hours at any plan point.
    public func hoursAt(_ p: Vec2) -> Double {
        guard nx >= 2, ny >= 2, hours.count == nx * ny else { return maxPossibleHours }
        let u = max(0, min(1, (p.x - bounds.minX) / max(1e-6, bounds.width))) * Double(nx - 1)
        let v = max(0, min(1, (p.y - bounds.minY) / max(1e-6, bounds.height))) * Double(ny - 1)
        let x0 = min(nx - 2, Int(floor(u))), y0 = min(ny - 2, Int(floor(v)))
        let fx = u - Double(x0), fy = v - Double(y0)
        let h00 = hours[y0 * nx + x0]
        let h10 = hours[y0 * nx + x0 + 1]
        let h01 = hours[(y0 + 1) * nx + x0]
        let h11 = hours[(y0 + 1) * nx + x0 + 1]
        let a = h00 * (1 - fx) + h10 * fx
        let b = h01 * (1 - fx) + h11 * fx
        return a * (1 - fy) + b * fy
    }

    public func exposureAt(_ p: Vec2) -> SunExposureBand {
        .from(hours: hoursAt(p))
    }
}

// MARK: - Site Analysis Engine

public enum SiteAnalysis {

    // MARK: Drainage Computation

    public static func computeDrainage(_ project: Project, site: SiteModel, gridResolution: Int = 18) -> DrainageAnalysis {
        let s = project.site
        let aspect = max(0.3, min(3.0, s.width / max(1, s.depth)))
        let nx = max(8, min(28, Int((Double(gridResolution) * sqrt(aspect)).rounded())))
        let ny = max(8, min(28, Int((Double(gridResolution) / sqrt(aspect)).rounded())))
        let dx = s.width / Double(nx)
        let dy = s.depth / Double(ny)
        let eps = max(0.25, min(dx, dy) * 0.35)

        // Exclude inside house footprints from drainage arrows.
        let housePolys: [(id: String, name: String, poly: [Vec2], bounds: Rect2)] = project.objects.compactMap { obj in
            guard case .house(let h) = obj, h.hidden != true else { return nil }
            let poly = PathMath.tessellate(h.points, closed: true)
            guard poly.count >= 3, let b = Rect2(poly) else { return nil }
            return (h.id, h.name ?? "House", poly, b)
        }

        func insideHouse(_ p: Vec2) -> Bool {
            for h in housePolys {
                if p.x >= h.bounds.minX, p.x <= h.bounds.maxX, p.y >= h.bounds.minY, p.y <= h.bounds.maxY,
                   Polygon.contains(h.poly, p) { return true }
            }
            return false
        }

        var heights = Array(repeating: 0.0, count: nx * ny)
        var arrows: [DrainageArrow] = []
        var minH = Double.infinity
        var maxH = -Double.infinity
        var slopeSum = 0.0
        var slopeCount = 0
        var maxSlope = 0.0

        for iy in 0..<ny {
            let y = s.y + (Double(iy) + 0.5) * dy
            for ix in 0..<nx {
                let x = s.x + (Double(ix) + 0.5) * dx
                let h = site.terrain.heightAt(x, y)
                heights[iy * nx + ix] = h
                minH = min(minH, h)
                maxH = max(maxH, h)

                let pt = Vec2(x, y)
                guard !insideHouse(pt) else { continue }

                let gx = (site.terrain.heightAt(x + eps, y) - site.terrain.heightAt(x - eps, y)) / (2 * eps)
                let gy = (site.terrain.heightAt(x, y + eps) - site.terrain.heightAt(x, y - eps)) / (2 * eps)
                let gradMag = hypot(gx, gy)
                let slopePct = gradMag * 100.0
                slopeSum += slopePct
                slopeCount += 1
                maxSlope = max(maxSlope, slopePct)

                let severity: FlowSeverity
                if slopePct < 1.0 { severity = .flat }
                else if slopePct <= 5.0 { severity = .ideal }
                else if slopePct <= 10.0 { severity = .brisk }
                else { severity = .steep }

                let dir = gradMag > 1e-5 ? Vec2(-gx / gradMag, -gy / gradMag) : Vec2(0, 0)
                arrows.append(DrainageArrow(
                    position: pt,
                    direction: dir,
                    slopePercent: slopePct,
                    elevationM: h,
                    severity: severity
                ))
            }
        }

        // Detect ponding basins (local elevation minima surrounded by higher ground).
        var ponding: [PondingZone] = []
        let cellR = max(dx, dy) * 0.75
        for iy in 1..<(ny - 1) {
            for ix in 1..<(nx - 1) {
                let x = s.x + (Double(ix) + 0.5) * dx
                let y = s.y + (Double(iy) + 0.5) * dy
                let pt = Vec2(x, y)
                guard !insideHouse(pt) else { continue }
                let h = heights[iy * nx + ix]
                var minNeighbor = Double.infinity
                var higherCount = 0
                for oy in -1...1 {
                    for ox in -1...1 where !(ox == 0 && oy == 0) {
                        let nh = heights[(iy + oy) * nx + (ix + ox)]
                        minNeighbor = min(minNeighbor, nh)
                        if nh > h + 0.015 { higherCount += 1 }
                    }
                }
                let depth = minNeighbor - h
                if higherCount >= 7 && depth > 0.025 {
                    // Merge with nearby ponding marker if within 2 cells
                    if let existingIdx = ponding.firstIndex(where: { hypot($0.center.x - pt.x, $0.center.y - pt.y) < cellR * 2.2 }) {
                        if depth > ponding[existingIdx].depthM {
                            ponding[existingIdx].center = pt
                            ponding[existingIdx].depthM = depth
                        }
                        ponding[existingIdx].radiusM = max(ponding[existingIdx].radiusM, cellR * 1.15)
                    } else {
                        ponding.append(PondingZone(id: "pond_\(ix)_\(iy)", center: pt, radiusM: cellR, depthM: depth))
                    }
                }
            }
        }

        // Detect foundation drainage warnings (terrain sloping INTO a house perimeter wall).
        var warnings: [FoundationDrainageWarning] = []
        for h in housePolys {
            var worstSlope = 0.0
            var worstPt: Vec2?
            for i in h.poly.indices {
                let a = h.poly[i]
                let b = h.poly[(i + 1) % h.poly.count]
                let ex = b.x - a.x, ey = b.y - a.y
                let len = hypot(ex, ey)
                guard len > 0.5 else { continue }
                // Candidate outward normal (test which side is outside house polygon)
                let n1 = Vec2(ey / len, -ex / len)
                let mid = Vec2((a.x + b.x) * 0.5, (a.y + b.y) * 0.5)
                let probe1 = Vec2(mid.x + n1.x * 0.8, mid.y + n1.y * 0.8)
                let outNormal = Polygon.contains(h.poly, probe1) ? Vec2(-n1.x, -n1.y) : n1

                let samples = max(1, Int((len / 3.0).rounded()))
                for k in 0..<samples {
                    let t = (Double(k) + 0.5) / Double(samples)
                    let wallPt = Vec2(a.x + ex * t, a.y + ey * t)
                    let samplePt = Vec2(wallPt.x + outNormal.x * 1.1, wallPt.y + outNormal.y * 1.1)
                    let gx = (site.terrain.heightAt(samplePt.x + 0.35, samplePt.y) - site.terrain.heightAt(samplePt.x - 0.35, samplePt.y)) / 0.7
                    let gy = (site.terrain.heightAt(samplePt.x, samplePt.y + 0.35) - site.terrain.heightAt(samplePt.x, samplePt.y - 0.35)) / 0.7
                    let mag = hypot(gx, gy)
                    let slopePct = mag * 100.0
                    guard slopePct > 1.8 else { continue }
                    // Downhill direction (-gx, -gy) dotted with inward normal (-outNormal)
                    let towardHouse = ((-gx / mag) * (-outNormal.x)) + ((-gy / mag) * (-outNormal.y))
                    if towardHouse > 0.45 && slopePct > worstSlope {
                        worstSlope = slopePct
                        worstPt = samplePt
                    }
                }
            }
            if let wp = worstPt {
                warnings.append(FoundationDrainageWarning(
                    id: "fdn_\(h.id)",
                    houseID: h.id,
                    houseName: h.name,
                    point: wp,
                    slopePercent: worstSlope
                ))
            }
        }

        if !minH.isFinite { minH = 0; maxH = 0 }
        return DrainageAnalysis(
            arrows: arrows,
            pondingZones: ponding,
            foundationWarnings: warnings,
            minElevationM: minH,
            maxElevationM: maxH,
            averageSlopePercent: slopeCount > 0 ? slopeSum / Double(slopeCount) : 0,
            maxSlopePercent: maxSlope
        )
    }

    // MARK: - Sun-Hours Shade Map Computation

    private struct ShadowPrism {
        var poly: [Vec2]
        var bounds: Rect2
        var topZ: Double
        var opacity: Double // 1.0 = solid building, 0.55 = pergola slats
    }

    private struct ShadowWall {
        var a: Vec2
        var b: Vec2
        var topZ: Double
        var bounds: Rect2
    }

    private struct ShadowTree {
        var center: Vec2
        var radius: Double
        var baseZ: Double
        var topZ: Double
        var opacity: Double
    }

    /// Computes a 2D direct sun-hours heatmap over the site for the given season.
    public static func computeSunHours(
        _ project: Project,
        site: SiteModel,
        season: SunSeason = .summer,
        resolution: Int = 44
    ) -> SunHoursMap {
        let s = project.site
        let bounds = Rect2(minX: s.x, minY: s.y, maxX: s.x + s.width, maxY: s.y + s.depth)
        let aspect = max(0.35, min(3.0, s.width / max(1, s.depth)))
        let nx = max(16, min(64, Int((Double(resolution) * sqrt(aspect)).rounded())))
        let ny = max(16, min(64, Int((Double(resolution) / sqrt(aspect)).rounded())))

        // 1. Collect all 3D shadow-casting obstacles.
        var prisms: [ShadowPrism] = []
        var walls: [ShadowWall] = []
        var trees: [ShadowTree] = []
        let cat = Catalog.shared

        for obj in project.objects where !obj.isHidden {
            switch obj {
            case .house(let h):
                let poly = PathMath.tessellate(h.points, closed: true)
                if poly.count >= 3, let b = Rect2(poly) {
                    let roofRise = min(4.2, min(b.width, b.height) * 0.25)
                    let top = site.houseFloor(h) + h.wallHeight + roofRise
                    prisms.append(ShadowPrism(poly: poly, bounds: b, topZ: top, opacity: 1.0))
                }
            case .pergola(let p):
                let poly = PathMath.tessellate(p.points, closed: true)
                if poly.count >= 3, let b = Rect2(poly) {
                    let top = site.pergolaBase(p) + p.height
                    prisms.append(ShadowPrism(poly: poly, bounds: b, topZ: top, opacity: 0.55))
                }
            case .custom(let c) where c.decal == nil && c.height > 0.6:
                let poly = PathMath.tessellate(c.points, closed: true)
                if poly.count >= 3, let b = Rect2(poly) {
                    prisms.append(ShadowPrism(poly: poly, bounds: b, topZ: site.customBase(c) + c.height, opacity: 1.0))
                }
            case .wall(let w) where w.height > 0.6:
                let pts = PathMath.tessellate(w.points, closed: w.closed)
                guard pts.count >= 2 else { break }
                let count = w.closed ? pts.count : pts.count - 1
                for i in 0..<count {
                    let a = pts[i], b = pts[(i + 1) % pts.count]
                    let midZ = site.wallBaseAt(w, (a.x + b.x) * 0.5, (a.y + b.y) * 0.5) + w.height
                    let wb = Rect2(minX: min(a.x, b.x), minY: min(a.y, b.y), maxX: max(a.x, b.x), maxY: max(a.y, b.y))
                    walls.append(ShadowWall(a: a, b: b, topZ: midZ, bounds: wb))
                }
            case .plant(let p):
                guard let def = cat.plant(p.species) else { break }
                let growthScale = max(0.45, cat.container(p.container)?.scale ?? 0.7)
                // Use near-mature shade radius (blend installed + mature so designers plan for lasting shade)
                let h = def.height * min(1.0, growthScale + 0.35)
                let r = (def.spread * 0.5) * min(1.0, growthScale + 0.35)
                guard h >= 1.6, r >= 0.45 else { break }
                let baseZ = site.surfaceAt(p.x, p.y)
                let canopyBase = baseZ + (def.category.contains("tree") ? h * 0.32 : h * 0.1)
                trees.append(ShadowTree(
                    center: Vec2(p.x, p.y),
                    radius: r,
                    baseZ: canopyBase,
                    topZ: baseZ + h,
                    opacity: def.evergreen ? 0.85 : 0.72
                ))
            default:
                break
            }
        }

        // 2. Compute daytime sun direction vectors every 30 minutes (0.5 hr step).
        let latRad = (project.site.lat ?? 40.0) * .pi / 180.0
        let decRad = season.declinationDeg * .pi / 180.0
        let northRad = project.site.north * .pi / 180.0
        let dtHours = 0.5

        // Sun vectors in plan coordinates (x = East-ish, y = North-ish rotated by site.north, z = up).
        var sunDirs: [(dx: Double, dy: Double, dz: Double)] = []
        var t = 5.5
        while t <= 20.5 {
            let hourAngle = (t - 12.0) * 15.0 * .pi / 180.0
            let sinAlt = sin(latRad) * sin(decRad) + cos(latRad) * cos(decRad) * cos(hourAngle)
            if sinAlt > 0.105 { // > ~6 deg above horizon (meaningful direct sun)
                let alt = asin(max(-1, min(1, sinAlt)))
                let cosAlt = max(1e-5, cos(alt))
                let cosAz = max(-1, min(1, (sin(decRad) - sin(latRad) * sinAlt) / (cos(latRad) * cosAlt)))
                var az = acos(cosAz) // radians clockwise from True North
                if hourAngle > 0 { az = 2 * .pi - az }
                // Rotate azimuth by site.north (clockwise angle of True North from plan +Y)
                let planAz = az + northRad
                let dx = sin(planAz) * cosAlt
                let dy = cos(planAz) * cosAlt
                let dz = sinAlt
                sunDirs.append((dx, dy, dz))
            }
            t += dtHours
        }

        let maxPossible = Double(sunDirs.count) * dtHours

        // 3. Evaluate sun hours at each grid sample (elevated 0.45m above grade = planting height).
        var grid = Array(repeating: maxPossible, count: nx * ny)
        var sumH = 0.0
        var fullSunCells = 0
        var shadeCells = 0

        for iy in 0..<ny {
            let py = bounds.minY + (Double(iy) + 0.5) / Double(ny) * bounds.height
            for ix in 0..<nx {
                let px = bounds.minX + (Double(ix) + 0.5) / Double(nx) * bounds.width
                let p = Vec2(px, py)
                let groundZ = site.terrain.heightAt(px, py) + 0.45

                // If point is inside a solid house footprint, it gets 0 outdoor sun hours.
                var insideSolid = false
                for pr in prisms where pr.opacity >= 0.99 {
                    if p.x >= pr.bounds.minX, p.x <= pr.bounds.maxX, p.y >= pr.bounds.minY, p.y <= pr.bounds.maxY,
                       Polygon.contains(pr.poly, p) {
                        insideSolid = true
                        break
                    }
                }
                if insideSolid {
                    grid[iy * nx + ix] = 0
                    shadeCells += 1
                    continue
                }

                var directHours = 0.0
                for sun in sunDirs {
                    var lightFactor = 1.0

                    // Check prisms (houses, pergolas, custom structures)
                    for pr in prisms where pr.topZ > groundZ {
                        let maxDist = (pr.topZ - groundZ) / sun.dz
                        // Fast AABB rejection along ray
                        let rayEndX = px + sun.dx * maxDist
                        let rayEndY = py + sun.dy * maxDist
                        if max(px, rayEndX) < pr.bounds.minX || min(px, rayEndX) > pr.bounds.maxX
                            || max(py, rayEndY) < pr.bounds.minY || min(py, rayEndY) > pr.bounds.maxY {
                            continue
                        }
                        if rayIntersectsPolygon(origin: p, dx: sun.dx, dy: sun.dy, maxDist: maxDist, poly: pr.poly) {
                            lightFactor *= (1.0 - pr.opacity)
                            if lightFactor <= 0.05 { break }
                        }
                    }

                    // Check fences / walls
                    if lightFactor > 0.05 {
                        for w in walls where w.topZ > groundZ {
                            let maxDist = (w.topZ - groundZ) / sun.dz
                            let rayEndX = px + sun.dx * maxDist
                            let rayEndY = py + sun.dy * maxDist
                            if max(px, rayEndX) < w.bounds.minX || min(px, rayEndX) > w.bounds.maxX
                                || max(py, rayEndY) < w.bounds.minY || min(py, rayEndY) > w.bounds.maxY {
                                continue
                            }
                            if raySegmentIntersectionDist(origin: p, dx: sun.dx, dy: sun.dy, a: w.a, b: w.b, maxDist: maxDist) != nil {
                                lightFactor = 0
                                break
                            }
                        }
                    }

                    // Check tree canopies (elevated ellipsoids)
                    if lightFactor > 0.05 {
                        for tr in trees where tr.topZ > groundZ {
                            let midZ = (tr.baseZ + tr.topZ) * 0.5
                            let distToMid = max(0, (midZ - groundZ) / sun.dz)
                            let hitX = px + sun.dx * distToMid
                            let hitY = py + sun.dy * distToMid
                            let d2 = (hitX - tr.center.x) * (hitX - tr.center.x) + (hitY - tr.center.y) * (hitY - tr.center.y)
                            if d2 <= tr.radius * tr.radius {
                                lightFactor *= (1.0 - tr.opacity)
                                if lightFactor <= 0.05 { break }
                            }
                        }
                    }

                    directHours += dtHours * lightFactor
                }

                grid[iy * nx + ix] = directHours
                sumH += directHours
                if directHours >= 6.0 { fullSunCells += 1 }
                if directHours < 4.0 { shadeCells += 1 }
            }
        }

        let totalCells = max(1, nx * ny)
        return SunHoursMap(
            season: season,
            bounds: bounds,
            nx: nx,
            ny: ny,
            hours: grid,
            maxPossibleHours: maxPossible,
            averageHours: sumH / Double(totalCells),
            fullSunPercent: Double(fullSunCells) / Double(totalCells) * 100.0,
            shadePercent: Double(shadeCells) / Double(totalCells) * 100.0
        )
    }

    // MARK: - 2D Ray Geometry Helpers

    private static func rayIntersectsPolygon(origin p: Vec2, dx: Double, dy: Double, maxDist: Double, poly: [Vec2]) -> Bool {
        if Polygon.contains(poly, p) { return true }
        for i in poly.indices {
            let a = poly[i]
            let b = poly[(i + 1) % poly.count]
            if raySegmentIntersectionDist(origin: p, dx: dx, dy: dy, a: a, b: b, maxDist: maxDist) != nil {
                return true
            }
        }
        return false
    }

    private static func raySegmentIntersectionDist(origin p: Vec2, dx: Double, dy: Double, a: Vec2, b: Vec2, maxDist: Double) -> Double? {
        let sx = b.x - a.x
        let sy = b.y - a.y
        let denom = dx * sy - dy * sx
        if abs(denom) < 1e-9 { return nil }
        let qpx = a.x - p.x
        let qpy = a.y - p.y
        let t = (qpx * sy - qpy * sx) / denom
        if t < 0 || t > maxDist { return nil }
        let u = (qpx * dy - qpy * dx) / denom
        if u < 0 || u > 1 { return nil }
        return t
    }
}
