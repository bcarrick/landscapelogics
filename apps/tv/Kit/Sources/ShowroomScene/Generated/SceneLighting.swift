// Copied from apps/mac/Sources/GroundworkApp/SceneLighting.swift by apps/tv/scripts/sync-scene.mjs. Don't edit it here.

// Time of day: sun position and color, sky, night lighting (fixtures, fire, glowing windows).

import UIKit
import GroundworkCore

/// Lighting derived from the project's environment settings.
struct LightingState {
    /// Unit vector pointing from the scene toward the sun (3D coordinates).
    var sunDirection = SIMD3<Float>(-0.45, 0.75, 0.48)
    var sunElevationDeg = 45.0
    /// 0 = full day, 1 = full night.
    var night = 0.0
    /// 0 at midday, 1 at sunrise/sunset (warm light).
    var golden = 0.0
    var lightsOn = false
    var fireOn = true
    var interiorLights = true
    var timeKey = 15.0
    var skyStyle = "clear"
    var importedSky: ImportedSky?

    init() {}

    init(_ p: Project) {
        let env = p.env
        timeKey = (env.time * 2).rounded() / 2
        skyStyle = env.sky
        importedSky = env.sky == "custom" ? env.importedSky : nil
        let (elev, azim) = LightingState.sunPosition(p)
        sunElevationDeg = elev
        // Azimuth is measured clockwise from true north; plan +y is north rotated by site.north.
        let planAngle = (azim - p.site.north) * .pi / 180
        let e = max(elev, -10) * .pi / 180
        let dirPlan = Vec2(sin(planAngle), cos(planAngle))
        sunDirection = simd_normalize(SIMD3(Float(dirPlan.x * cos(e)), Float(sin(e)), Float(-dirPlan.y * cos(e))))
        night = 1 - smooth((elev + 6) / 12)
        golden = max(0, 1 - max(0, elev) / 18) * (1 - night)
        lightsOn = env.lightsAuto ? night > 0.35 : env.lightsOn
        fireOn = env.fireOn
        interiorLights = p.objects.contains { if case .house(let h) = $0 { return h.interiorLights }; return false }
    }

    private func smooth(_ t: Double) -> Double { let t = max(0, min(1, t)); return t * t * (3 - 2 * t) }

    /// Sun elevation and azimuth (degrees). Uses the real date and location when realSun is on,
    /// otherwise a typical mid-latitude summer day.
    static func sunPosition(_ p: Project) -> (Double, Double) {
        let lat = (p.env.realSun ? p.site.lat : nil) ?? 40
        let hour = p.env.time
        var dayOfYear = 172.0
        if p.env.realSun {
            let f = DateFormatter()
            f.dateFormat = "yyyy-MM-dd"
            if let d = f.date(from: p.env.date) { dayOfYear = Double(Calendar(identifier: .gregorian).ordinality(of: .day, in: .year, for: d) ?? 172) }
        }
        let decl = 23.44 * sin((360.0 / 365.0 * (dayOfYear - 81)) * .pi / 180) * .pi / 180
        let latR = lat * .pi / 180
        let ha = (hour - 12) * 15 * .pi / 180
        let sinEl = sin(latR) * sin(decl) + cos(latR) * cos(decl) * cos(ha)
        let el = asin(max(-1, min(1, sinEl)))
        var az = atan2(sin(ha), cos(ha) * sin(latR) - tan(decl) * cos(latR)) * 180 / .pi + 180
        az = az.truncatingRemainder(dividingBy: 360)
        return (el * 180 / .pi, az)
    }

    var sunColor: NSColor {
        if night > 0.5 { return NSColor(srgbRed: 0.58, green: 0.68, blue: 0.96, alpha: 1) }
        return NSColor(srgbRed: 1.0, green: 0.955 - 0.25 * golden, blue: 0.87 - 0.50 * golden, alpha: 1)
    }

    /// Lux-ish intensity for RealityKit's directional light.
    var sunIntensity: Float {
        night > 0.5
            ? 1400
            : Float(3850 * (1 - night) * (0.58 + 0.42 * (1 - golden)) * (skyStyle == "overcast" ? 0.36 : 1))
    }
    /// Image-based light exponent (sky fill). Richer shadows in bright sun, cool fill at dusk.
    var skyExposure: Float {
        Float(0.28 + 0.14 * (skyStyle == "overcast" ? 1 : 0) - 0.95 * night)
    }

    /// Sky gradient colors: zenith, horizon, ground.
    var skyColors: (NSColor, NSColor, NSColor) {
        let day = (NSColor(srgbRed: 0.36, green: 0.60, blue: 0.89, alpha: 1), NSColor(srgbRed: 0.82, green: 0.90, blue: 0.96, alpha: 1))
        let dusk = (NSColor(srgbRed: 0.22, green: 0.31, blue: 0.58, alpha: 1), NSColor(srgbRed: 0.98, green: 0.61, blue: 0.36, alpha: 1))
        let nightC = (NSColor(srgbRed: 0.04, green: 0.07, blue: 0.15, alpha: 1), NSColor(srgbRed: 0.12, green: 0.17, blue: 0.29, alpha: 1))
        var top = day.0.mixed(with: dusk.0, CGFloat(golden)), hor = day.1.mixed(with: dusk.1, CGFloat(golden))
        top = top.mixed(with: nightC.0, CGFloat(night)); hor = hor.mixed(with: nightC.1, CGFloat(night))
        let ground = NSColor(srgbRed: 0.38, green: 0.45, blue: 0.32, alpha: 1).mixed(with: .black, CGFloat(0.65 * night))
        return (top, hor, ground)
    }
}

extension SceneBuilder {
    /// The same equirectangular sky drives image-based lighting and the offscreen background.
    func sky(for state: LightingState) async -> EnvironmentResource? {
        let key = state.skyKey
        if let e = skyCache[key] { return e }
        guard let image = state.skyImage(), let env = try? await EnvironmentResource(equirectangular: image) else { return nil }
        if skyCache.count >= 16 { skyCache.removeAll() }
        skyCache[key] = env
        return env
    }

    /// Sun (or moon), plus fixture and fire lights when it's dark.
    func lights(for p: Project) -> Entity {
        let root = Entity()
        root.name = "lights"
        let state = lighting
        let sun = DirectionalLight()
        sun.light.intensity = state.sunIntensity
        sun.light.color = state.sunColor
        sun.shadow = DirectionalLightComponent.Shadow(maximumDistance: Float(max(45, min(140, max(p.site.width, p.site.depth) * 1.65))), depthBias: 1.5)
        let target = SIMD3<Float>(Float(p.site.x + p.site.width / 2), 0, Float(-(p.site.y + p.site.depth / 2)))
        sun.look(at: target, from: target + state.sunDirection * 60, relativeTo: nil)
        root.addChild(sun)
        guard state.night > 0.2 else { return root }

        // Fixtures and fire features, nearest the site center first (RealityKit handles a limited
        // number of dynamic lights well).
        struct Fixture { var pos: SIMD3<Float>; var color: NSColor; var lumens: Float; var spot: (dir: SIMD3<Float>, angle: Float)?; var range: Float }
        var fixtures: [Fixture] = []
        for o in p.objects where !o.isHidden {
            switch o {
            case .item(let i):
                guard let def = Catalog.shared.item(i.item) else { continue }
                let base = SIMD3<Float>(Float(i.x), Float(i.autoElevate ? site.surfaceAt(i.x, i.y, excluding: i.id) : 0) + Float(i.elevation), Float(-i.y))
                let rot = simd_quatf(angle: Float(i.rotation), axis: [0, 1, 0])
                if state.lightsOn, let l = def.light?.objectValue, i.light?.on != false {
                    let pos = l["pos"].flatMap { v -> SIMD3<Float>? in
                        if case .array(let a) = v, a.count == 3 { return SIMD3(a.map { Float(($0.doubleValue ?? 0) * i.scale) }) }
                        return nil
                    } ?? SIMD3(0, 1, 0)
                    let color = NSColor(hex: i.light?.color ?? l["color"]?.stringValue ?? "#ffd8a8")
                    let intensity = Float(i.light?.intensity ?? l["intensity"]?.doubleValue ?? 4)
                    var spot: (SIMD3<Float>, Float)?
                    if l["kind"]?.stringValue == "spot" {
                        var dir = SIMD3<Float>(0, -1, 0)
                        if case .array(let a)? = l["dir"], a.count == 3 { dir = simd_normalize(SIMD3(a.map { Float($0.doubleValue ?? 0) })) }
                        spot = (rot.act(dir), Float(l["angle"]?.doubleValue ?? 0.9))
                    }
                    fixtures.append(Fixture(pos: base + rot.act(pos), color: color, lumens: intensity * 2400, spot: spot, range: Float(l["distance"]?.doubleValue ?? 6)))
                }
                if state.fireOn, let f = def.fire?.objectValue {
                    var pos = SIMD3<Float>(0, 0.3, 0)
                    if case .array(let a)? = f["pos"], a.count == 3 { pos = SIMD3(a.map { Float(($0.doubleValue ?? 0) * i.scale) }) }
                    fixtures.append(Fixture(pos: base + rot.act(pos) + SIMD3(0, 0.4, 0), color: NSColor(srgbRed: 1, green: 0.55, blue: 0.2, alpha: 1), lumens: 9000, spot: nil, range: 8))
                }
            case .custom(let c) where c.fire == true && state.fireOn:
                let pr = PreparedShape(points: c.points, holes: c.holes)
                let y = site.customBase(c) + c.height + 0.4
                fixtures.append(Fixture(pos: SIMD3(Float(pr.centroid.x), Float(y), Float(-pr.centroid.y)), color: NSColor(srgbRed: 1, green: 0.55, blue: 0.2, alpha: 1), lumens: 12000, spot: nil, range: 9))
            default: break
            }
        }
        let center = target
        let chosen = fixtures.sorted { simd_distance($0.pos, center) < simd_distance($1.pos, center) }.prefix(16)
        let k = Float(min(1, (state.night - 0.2) / 0.4))
        for f in chosen {
            if let s = f.spot {
                let l = SpotLight()
                l.light.color = f.color
                l.light.intensity = f.lumens * k
                l.light.attenuationRadius = f.range * 1.5
                l.light.innerAngleInDegrees = s.angle * 180 / .pi * 0.5
                l.light.outerAngleInDegrees = s.angle * 180 / .pi
                l.look(at: f.pos + s.dir, from: f.pos, relativeTo: nil)
                root.addChild(l)
            } else {
                let l = PointLight()
                l.light.color = f.color
                l.light.intensity = f.lumens * k
                l.light.attenuationRadius = f.range * 1.5
                l.position = f.pos
                root.addChild(l)
            }
        }
        return root
    }
}
