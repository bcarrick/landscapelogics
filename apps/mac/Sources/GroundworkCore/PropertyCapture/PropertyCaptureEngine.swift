#if os(macOS)
// Property capture on the Mac: address search, and the sources only the Mac has. The capture itself is the
// shared engine every Landscape Logics app runs (packages/studio src/gis/propertyCapture.ts), hosted in a hidden
// web view by SharedCapture.swift: building and parcel lookup, terrain, lidar, aerials, Street View with
// close-ups, wall rulers and tree photos, Google 3D views, the plant aerial, zone boards, context.md, the
// capture prompt and the starting design. This file plugs in Apple's sources, rendered by MapKit:
// - the Apple satellite and map views (the satellite is usually sharper, so the plants are numbered on it),
// - the 3D Flyover orbit, and
// - Look Around street-level views.
// Everything goes through official interfaces; nothing is scraped.

import AppKit
import CoreGraphics
import Foundation
import ImageIO
import MapKit
import UniformTypeIdentifiers

public struct AddressMatch: Sendable, Identifiable, Hashable {
    public var id: String { "\(source):\(lat),\(lon)" }
    public var lat: Double
    public var lon: Double
    public var label: String
    public var source: String
    public init(lat: Double, lon: Double, label: String, source: String) { self.lat = lat; self.lon = lon; self.label = label; self.source = source }
}

public struct CaptureEvent: Sendable {
    public var done: Int
    public var total: Int
    public var message: String
    /// A file just written, for a live preview.
    public var image: URL?
    /// What the lidar analysis, which runs alongside the images, is doing; nil when it isn't running.
    public var background: String?
    public var fraction: Double { total > 0 ? min(1, Double(done) / Double(total)) : 0 }
}

@MainActor
public final class PropertyCaptureEngine {
    // MARK: Address search

    /// Apple's address search first (better with house numbers), then OpenStreetMap's, without near-duplicates.
    public static func search(_ query: String) async -> [AddressMatch] {
        async let apple = appleSearch(query)
        async let osm = (try? await GIS.geocode(query)) ?? []
        var out = await apple
        for r in await osm {
            let m = AddressMatch(lat: r.lat, lon: r.lon, label: r.label, source: "OpenStreetMap")
            if !out.contains(where: { distance($0.lat, $0.lon, m.lat, m.lon) < 25 }) { out.append(m) }
        }
        return out
    }

    static func appleSearch(_ query: String) async -> [AddressMatch] {
        let req = MKLocalSearch.Request()
        req.naturalLanguageQuery = query
        req.resultTypes = .address
        guard let resp = try? await MKLocalSearch(request: req).start() else { return [] }
        return resp.mapItems.prefix(5).map { item in
            if #available(macOS 26, *) {
                let c = item.location.coordinate
                return AddressMatch(lat: c.latitude, lon: c.longitude, label: item.address?.fullAddress ?? item.name ?? query, source: "Apple Maps")
            } else {
                let c = item.placemark.coordinate
                return AddressMatch(lat: c.latitude, lon: c.longitude, label: item.placemark.title ?? item.name ?? query, source: "Apple Maps")
            }
        }
    }

    public nonisolated static func distance(_ lat1: Double, _ lon1: Double, _ lat2: Double, _ lon2: Double) -> Double {
        let v = GIS.toLocal(lat1, lon1, lat2, lon2)
        return hypot(v.x, v.y)
    }

    // MARK: Capture

    /// How many images a capture takes, roughly, before any are skipped for missing coverage.
    public static func estimatedImages(_ o: CaptureOptions) -> Int {
        var n = 0
        if o.aerial { n += 4 }
        if o.flyover { n += PropertyCapture.orbitPlan(o.coverage).count }
        if o.google3d { n += google3DCount(o.coverage) }
        if o.lookAround { n += PropertyCapture.ringPoints(o.coverage).count }
        if o.streetView { n += streetViewPanoLimit(o.coverage) * (o.closeups ? 1 : 4) + (o.closeups ? 15 : 0) }
        if o.streetView && o.treePhotos && o.lidar { n += treePhotoLimit(o.coverage) * 2 }
        return n
    }

    nonisolated static func streetViewPanoLimit(_ c: CaptureOptions.Coverage) -> Int {
        switch c { case .quick: 3; case .standard: 6; case .detailed: 10 }
    }

    /// Google 3D views planned for a coverage level (the shared engine's orbit3DPlan).
    public nonisolated static func google3DCount(_ c: CaptureOptions.Coverage) -> Int {
        switch c { case .quick: 16; case .standard: 28; case .detailed: 44 }
    }

    /// Trees that get their own Street View photos (the shared engine's treePhotoLimit).
    public nonisolated static func treePhotoLimit(_ c: CaptureOptions.Coverage) -> Int {
        switch c { case .quick: 4; case .standard: 8; case .detailed: 12 }
    }

    /// Runs a capture into a new `<address>.groundwork` folder inside `baseFolder` with the shared engine,
    /// and returns that folder.
    public static func run(match: AddressMatch, address: String, options: CaptureOptions, googleKey: String?, baseFolder: URL,
                           onEvent: @escaping (CaptureEvent) -> Void) async throws -> URL {
        try await SharedCapture.run(match: match, address: address, options: options, googleKey: googleKey, baseFolder: baseFolder, onEvent: onEvent)
    }

    // MARK: Apple sources

    /// The Apple sources the shared engine asks for, by id, with when they run and about how many steps they take.
    public static func appleSources(_ o: CaptureOptions) -> [(id: String, stage: String, planned: Int)] {
        var out: [(id: String, stage: String, planned: Int)] = []
        if o.aerial { out.append(("appleAerial", "aerial", 2)) }
        if o.lookAround { out.append(("lookAround", "streetLevel", PropertyCapture.ringPoints(o.coverage).count)) }
        if o.flyover { out.append(("flyover", "views3d", PropertyCapture.orbitPlan(o.coverage).count)) }
        return out
    }

    let coverage: CaptureOptions.Coverage
    let folder: URL
    /// The site so far (position, outlines), and what this source adds: its images, notes and sources.
    var report: PropertyReport
    var hashes: [UInt64] = []
    /// Longest side of the main building, for framing.
    var buildingSize: Double?
    /// Renders the Apple Maps snapshots out of process.
    let snapshots = SnapshotHelper()
    /// Views skipped because the map renderer failed on them.
    var skippedViews = 0
    /// A sharper north-up aerial and its meters per pixel, for the plant aerial and zone boards.
    var plantBase: (file: String, mpp: Double)?
    let onStatus: (String) -> Void
    let onStep: (String, String?) -> Void

    init(site: PropertyReport, coverage: CaptureOptions.Coverage, buildingSize: Double?, folder: URL,
         onStatus: @escaping (String) -> Void, onStep: @escaping (String, String?) -> Void) {
        report = site
        self.coverage = coverage
        self.buildingSize = buildingSize
        self.folder = folder
        self.onStatus = onStatus
        self.onStep = onStep
    }

    /// Runs one Apple source and returns what it found, as the shared engine's CaptureSourceResult.
    public static func runSource(_ id: String, site: PropertyReport, coverage: CaptureOptions.Coverage, buildingSize: Double?, folder: URL,
                                 onStatus: @escaping (String) -> Void, onStep: @escaping (String, String?) -> Void) async throws -> [String: Any] {
        let source = PropertyCaptureEngine(site: site, coverage: coverage, buildingSize: buildingSize, folder: folder, onStatus: onStatus, onStep: onStep)
        defer { source.snapshots.stop() }
        switch id {
        case "appleAerial": try await source.appleAerial()
        case "flyover": try await source.orbit()
        case "lookAround": try await source.lookAround()
        default: throw ToolError("Unknown capture source \(id).")
        }
        source.noteRendererTrouble()
        let enc = JSONEncoder()
        let images = (try? JSONSerialization.jsonObject(with: enc.encode(source.report.images))) ?? []
        var result: [String: Any] = ["images": images, "notes": source.report.notes, "sources": source.report.sources]
        if let b = source.plantBase { result["plantBase"] = ["file": b.file, "mpp": b.mpp, "source": "Apple Maps"] }
        return result
    }


    func noteRendererTrouble() {
        guard snapshots.restarts > 0 || skippedViews > 0 else { return }
        var n = "The Apple Maps renderer stopped \(snapshots.restarts) time\(snapshots.restarts == 1 ? "" : "s") and was restarted"
        n += skippedViews > 0 ? "; \(skippedViews) view\(skippedViews == 1 ? " was" : "s were") skipped." : "; no views were lost."
        report.notes.append(n)
    }

    /// Renders an Apple Maps snapshot through the helper, into `relative` when given.
    func mapSnapshot(_ r: SnapshotRequest, to relative: String? = nil) async -> SnapshotResult {
        var r = r
        r.out = relative.map { folder.appendingPathComponent($0).path }
        let res = await snapshots.render(r)
        if !res.ok, !res.noScene, res.error?.contains("map renderer") == true { skippedViews += 1 }
        return res
    }


    // MARK: Progress

    /// Reports progress; an empty message keeps the previous one.
    func emit(_ message: String, image: URL? = nil) {
        if !message.isEmpty { onStatus(message) }
    }

    /// Marks one unit of work done, with the file it saved.
    func step(_ message: String, image: URL? = nil) {
        onStep(message, image.map { String($0.path.dropFirst(folder.path.count + 1)) })
    }

    // MARK: Apple satellite and map

    func appleAerial() async throws {
        let span = max(80, (buildingSize ?? 18) * 4)
        emit("Taking Apple satellite view…")
        var sat = SnapshotRequest(kind: .region, lat: report.lat, lon: report.lon, width: 1200, height: 1200)
        sat.spanM = span
        sat.style = "satellite"
        // MapKit won't zoom in past its limit for the image size, so the view usually covers far more
        // than asked. Two probe points 20 m apart measure the real scale; the image is then cropped to
        // the asked-for span at full resolution and gets an annotated copy with a true scale bar.
        let east = PropertyCapture.offset(lat: report.lat, lon: report.lon, bearing: 90, meters: 20)
        sat.probes = [[report.lat, report.lon], [east.lat, east.lon]]
        let satRes = await mapSnapshot(sat, to: "aerial/apple_satellite_top_down.jpg")
        let f = "aerial/apple_satellite_top_down.jpg"
        if satRes.ok, let img = HouseNumberReader.image(at: folder.appendingPathComponent(f)) {
            var desc = String(format: "Apple satellite view, north up, about %.0f m square", span)
            if satRes.points.count == 2, abs(satRes.points[1][0] - satRes.points[0][0]) > 1 {
                let pxPerPt = Double(img.width) / sat.width
                let mpp = 20 / (abs(satRes.points[1][0] - satRes.points[0][0]) * pxPerPt)
                let cx = satRes.points[0][0] * pxPerPt, cy = satRes.points[0][1] * pxPerPt
                let side = min(Double(img.width), span / mpp)
                let rect = CGRect(x: max(0, cx - side / 2), y: max(0, cy - side / 2), width: side, height: side).integral
                if side < Double(img.width) * 0.95, let crop = img.cropping(to: rect) {
                    try save(crop, f)
                    // Apple's satellite is usually sharper than Esri's: number the plants on it.
                    plantBase = (f, mpp)
                    desc = String(format: "Apple satellite view, north up, %.0f m square, %.3f m per pixel (cropped from a %.0f m view MapKit returned)",
                                  Double(crop.width) * mpp, mpp, Double(img.width) * mpp)
                    if let annotated = annotate(crop, mpp: mpp) {
                        let af = try save(annotated, "aerial/apple_satellite_annotated.jpg")
                        add(CapturedImage(file: af, source: "Apple Maps", kind: "aerial", description: "Apple satellite with the outlines, lot lines, a scale bar and a north arrow (sharper than the Esri photo)", lookDownDeg: 90))
                    }
                } else {
                    desc = String(format: "Apple satellite view, north up, %.0f m square, %.3f m per pixel", Double(img.width) * mpp, mpp)
                }
            }
            add(CapturedImage(file: f, source: "Apple Maps", kind: "aerial", description: desc, lookDownDeg: 90))
            step("Apple satellite saved", image: folder.appendingPathComponent(f))
        } else { step("Apple satellite unavailable") }

        emit("Taking Apple map view…")
        var map = SnapshotRequest(kind: .region, lat: report.lat, lon: report.lon, width: 1200, height: 1200)
        map.spanM = 300
        map.style = "map"
        if await mapSnapshot(map, to: "maps/apple_map_300m.jpg").ok {
            let f = "maps/apple_map_300m.jpg"
            add(CapturedImage(file: f, source: "Apple Maps", kind: "map", description: "Street map, north up, 300 m square, centered on the building"))
            step("Map saved", image: folder.appendingPathComponent(f))
        } else { step("Map unavailable") }
        report.sources.append("Satellite, map, 3D Flyover and Look Around imagery: Apple Maps (MapKit) and its data providers")
    }

    /// Draws the footprint outline, a scale bar and a north arrow on a north-up aerial.

    func annotate(_ img: CGImage, mpp: Double) -> CGImage? {
        let w = img.width, h = img.height
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        let cx = Double(w) / 2, cy = Double(h) / 2
        let s = Double(w) / 1000
        // Neighbors thin white, the lot dashed yellow, the house red on top.
        ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.7))
        ctx.setLineWidth(max(1, 1.5 * s))
        for n in report.neighbors where n.outline.count > 2 {
            ctx.addLines(between: n.outline.map { CGPoint(x: cx + $0[0] / mpp, y: cy + $0[1] / mpp) })
            ctx.closePath()
            ctx.strokePath()
        }
        if let lot = report.parcelOutline, lot.count > 2 {
            ctx.setStrokeColor(CGColor(srgbRed: 1, green: 0.85, blue: 0.1, alpha: 1))
            ctx.setLineWidth(max(2, 2.5 * s))
            ctx.setLineDash(phase: 0, lengths: [10 * s, 6 * s])
            ctx.addLines(between: lot.map { CGPoint(x: cx + $0[0] / mpp, y: cy + $0[1] / mpp) })
            ctx.closePath()
            ctx.strokePath()
            ctx.setLineDash(phase: 0, lengths: [])
        }
        if let fp = report.footprint, fp.count > 2 {
            ctx.setStrokeColor(CGColor(srgbRed: 1, green: 0.15, blue: 0.1, alpha: 1))
            ctx.setLineWidth(max(2, 3 * s))
            ctx.addLines(between: fp.map { CGPoint(x: cx + $0[0] / mpp, y: cy + $0[1] / mpp) })
            ctx.closePath()
            ctx.strokePath()
        }
        // Scale bar: 10 m (or 20 m on wide views), bottom left.
        let meters = Double(w) * mpp > 150 ? 20.0 : 10.0
        let len = meters / mpp, x0 = 24 * s, y0 = 28 * s
        ctx.setFillColor(CGColor(gray: 1, alpha: 0.85))
        ctx.fill(CGRect(x: x0 - 8 * s, y: y0 - 10 * s, width: len + 16 * s, height: 46 * s))
        ctx.setFillColor(CGColor(gray: 0, alpha: 1))
        ctx.fill(CGRect(x: x0, y: y0, width: len, height: 6 * s))
        drawText("\(Int(meters)) m", in: ctx, at: CGPoint(x: x0, y: y0 + 10 * s), size: 18 * s)
        // North arrow, top right.
        let ax = Double(w) - 40 * s, ay = Double(h) - 30 * s
        ctx.setFillColor(CGColor(gray: 1, alpha: 0.85))
        ctx.fillEllipse(in: CGRect(x: ax - 26 * s, y: ay - 70 * s, width: 52 * s, height: 66 * s))
        ctx.setFillColor(CGColor(gray: 0, alpha: 1))
        ctx.move(to: CGPoint(x: ax, y: ay - 8 * s))
        ctx.addLine(to: CGPoint(x: ax - 10 * s, y: ay - 36 * s))
        ctx.addLine(to: CGPoint(x: ax + 10 * s, y: ay - 36 * s))
        ctx.fillPath()
        drawText("N", in: ctx, at: CGPoint(x: ax - 7 * s, y: ay - 62 * s), size: 20 * s)
        return ctx.makeImage()
    }

    func drawText(_ text: String, in ctx: CGContext, at p: CGPoint, size: Double, color: NSColor = .black) {
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        (text as NSString).draw(at: p, withAttributes: [.font: NSFont.boldSystemFont(ofSize: size), .foregroundColor: color])
        NSGraphicsContext.restoreGraphicsState()
    }

    // MARK: Apple 3D Flyover orbit

    static let orbitSize = CGSize(width: 1024, height: 768)

    func orbitRequest(distance: Double, pitch: Double, heading: Double) -> SnapshotRequest {
        var r = SnapshotRequest(kind: .camera, lat: report.lat, lon: report.lon, width: Self.orbitSize.width, height: Self.orbitSize.height)
        r.distance = distance
        r.pitch = pitch
        r.heading = heading
        r.style = "realistic"
        return r
    }

    /// The closest camera distance MapKit honors for a pitch. Closer than its zoom limit (which grows
    /// with the snapshot size) it raises the camera but keeps its ground position and tilt, so the
    /// view overshoots past the target. Checks where the target lands and backs off until it is centered.
    func honoredDistance(pitch: Double, from desired: Double) async -> Double {
        var d = desired
        for _ in 0..<8 {
            var r = orbitRequest(distance: d, pitch: pitch, heading: 0)
            let n = PropertyCapture.offset(lat: report.lat, lon: report.lon, bearing: 0, meters: 10)
            r.probes = [[report.lat, report.lon], [n.lat, n.lon]]
            let res = await mapSnapshot(r)
            guard res.ok, res.points.count == 2 else { return d }
            let ty = res.points[0][1], ny = res.points[1][1]
            guard abs(ny - ty) > 0.5 else { return d }
            // Meters between the image center and the target along the view direction.
            let overshoot = 10 * (Self.orbitSize.height / 2 - ty) / (ny - ty)
            if abs(overshoot) < 2 { return d }
            d *= 1.2
        }
        return d
    }

    func orbit() async throws {
        let base = PropertyCapture.orbitDistance(buildingSize: buildingSize)
        let plan = PropertyCapture.orbitPlan(coverage)
        let pitches = Array(Set(plan.filter { $0.distance == 1 }.map(\.pitch))).sorted()
        let keyPitch = pitches.min { abs($0 - 55) < abs($1 - 55) }
        var honored: [String: Double] = [:]
        var failed = false
        for (i, shot) in plan.enumerated() {
            try Task.checkCancellation()
            let ringKey = "\(shot.pitch)/\(shot.distance)"
            if honored[ringKey] == nil {
                emit(String(format: "Framing the 3D views looking %.0f° down…", 90 - shot.pitch))
                honored[ringKey] = await honoredDistance(pitch: shot.pitch, from: base * shot.distance)
            }
            let dist = honored[ringKey]!
            emit(String(format: "3D view %d of %d: from the %@, looking %.0f° down", i + 1, plan.count, PropertyCapture.compass(shot.heading + 180), 90 - shot.pitch))
            let f = String(format: "3d-orbit/orbit_d%03.0f_tilt%02.0f_h%03.0f.jpg", dist, 90 - shot.pitch, shot.heading)
            let res = await mapSnapshot(orbitRequest(distance: dist, pitch: shot.pitch, heading: shot.heading), to: f)
            if res.ok {
                let isKey = shot.distance == 1 && shot.pitch == keyPitch && Int(shot.heading) % 90 == 0
                let from = PropertyCapture.compass(shot.heading + 180)
                add(CapturedImage(file: f, source: "Apple Maps 3D Flyover", kind: "orbit",
                                  description: shot.distance > 1.5 ? "Wide view with the neighborhood, from the \(from)" : "Building seen from the \(from)",
                                  headingDeg: shot.heading, lookDownDeg: 90 - shot.pitch, distanceM: dist.rounded(),
                                  camera: PropertyCapture.orbitCamera(heading: shot.heading, pitch: shot.pitch, distance: dist), key: isKey))
                step("3D view saved", image: folder.appendingPathComponent(f))
            } else {
                if !failed { report.notes.append("Some 3D views failed: \(res.error ?? "unknown error")"); failed = true }
                step("3D view failed")
            }
        }
        report.notes.append("3D Flyover views show Apple's photogrammetry where it has 3D coverage; elsewhere they are satellite imagery draped on terrain, so buildings look flat. Check one orbit image to see which you got. Every orbit view is centered on the building; Apple Maps limits how close the camera can get, so the house fills only part of each frame.")
    }


    // MARK: Apple Look Around

    func lookAround() async throws {
        let points = PropertyCapture.ringPoints(coverage)
        var kept = 0
        for (i, pt) in points.enumerated() {
            try Task.checkCancellation()
            emit("Look Around \(i + 1) of \(points.count)…")
            let c = PropertyCapture.offset(lat: report.lat, lon: report.lon, bearing: pt.bearing, meters: pt.meters)
            let f = String(format: "street-level/lookaround_%02d.jpg", kept + 1)
            let res = await mapSnapshot(SnapshotRequest(kind: .lookAround, lat: c.lat, lon: c.lon, width: 1440, height: 960), to: f)
            if res.noScene { step("No Look Around here"); continue }
            let url = folder.appendingPathComponent(f)
            guard res.ok, let src = CGImageSourceCreateWithURL(url as CFURL, nil), let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
                step("Look Around unavailable"); continue
            }
            // Nearby points often resolve to the same panorama and view: keep one copy.
            guard isNew(img) else { try? FileManager.default.removeItem(at: url); step("Duplicate view skipped"); continue }
            kept += 1
            let what = pt.meters == 0 ? "Street-level view toward the building"
                : String(format: "Street-level view toward a point %.0f m %@ of the building", pt.meters, PropertyCapture.compass(pt.bearing))
            add(CapturedImage(file: f, source: "Apple Look Around", kind: "street", description: what, lookDownDeg: 0, key: kept <= 3))
            step("Look Around view saved", image: folder.appendingPathComponent(f))
        }
        if kept == 0 { report.notes.append("Apple Look Around has no street-level imagery near this address.") }
    }


    // MARK: Files

    func add(_ image: CapturedImage) { report.images.append(image) }


    /// Writes a JPEG and returns its path relative to the capture folder.
    @discardableResult
    func save(_ img: CGImage, _ relative: String) throws -> String {
        let url = folder.appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { throw ToolError("Couldn't write \(relative).") }
        CGImageDestinationAddImage(dest, img, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw ToolError("Couldn't write \(relative).") }
        return relative
    }

    /// False when the image is nearly the same as one already kept (difference hash).
    func isNew(_ img: CGImage) -> Bool {
        let h = Self.dHash(img)
        // Look Around views of one panorama from nearby points differ by a small shift: ~20% of bits.
        if hashes.contains(where: { ($0 ^ h).nonzeroBitCount <= 14 }) { return false }
        hashes.append(h)
        return true
    }

    nonisolated static func dHash(_ img: CGImage) -> UInt64 {
        var px = [UInt8](repeating: 0, count: 9 * 8)
        guard let ctx = CGContext(data: &px, width: 9, height: 8, bitsPerComponent: 8, bytesPerRow: 9, space: CGColorSpaceCreateDeviceGray(),
                                  bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return 0 }
        ctx.interpolationQuality = .medium
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: 9, height: 8))
        var h: UInt64 = 0
        for y in 0..<8 { for x in 0..<8 { h = h << 1 | (px[y * 9 + x] > px[y * 9 + x + 1] ? 1 : 0) } }
        return h
    }

}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
#endif
