// The property itself: takeoff, layers and zones, with the plan, the live 3D model and the satellite map full screen.

import GroundworkCore
import MapKit
import SceneKit
import ShowroomKit
import ShowroomScene
import SwiftUI

struct PropertySection: View {
    let session: PropertySession
    @Binding var viewer: StudioViewer?
    @Environment(AppModel.self) private var app
    @State private var takeoff: [DataCategory] = []

    var body: some View {
        HStack(alignment: .top, spacing: 56) {
            VStack(alignment: .leading, spacing: 34) {
                if session.designs.count > 1 {
                    ScrollView(.horizontal) {
                        HStack(spacing: 18) { ForEach(session.designs, id: \.id) { d in Button(session.optionName(d.id)) { session.selectedID = d.id }.buttonStyle(PillStyle(selected: session.selected?.id == d.id)) } }.padding(10)
                    }.scrollClipDisabled().shelfFocus()
                }
                if let p = session.selected {
                    door("Explore in 3D", "Orbit, zoom and walk the property", "cube.transparent", .view(project: p.id, .overview), height: 380) { viewer = .scene }
                    HStack(spacing: 34) {
                        door("Site Plan", "Zoom and pan", "ruler", .plan(project: p.id), height: 270) { viewer = .plan }
                        if app.features.isOn(.propertyCapture) {
                            Button { viewer = .map } label: { MapDoor(project: p, address: session.card.address) }.buttonStyle(.borderless).accessibilityIdentifier("door-map")
                        }
                    }
                }
            }
            .frame(width: 1000).shelfFocus()
            VStack(alignment: .leading, spacing: 18) {
                Text("Takeoff").font(.shelf)
                ScrollView {
                    LazyVStack(spacing: 18) { ForEach(takeoff) { TakeoffPanel(category: $0, units: session.selected?.units ?? .imperial) } }.padding(14).padding(.bottom, 60)
                }
                .scrollClipDisabled()
                if takeoff.isEmpty { Text("Nothing has been drawn on this property yet.").font(.read).foregroundStyle(.white.opacity(0.7)) }
            }
            .frame(maxWidth: .infinity, alignment: .leading).shelfFocus()
        }
        .padding(.horizontal, Brand.edge).padding(.top, 10)
        .task(id: "\(session.selected?.id ?? "")|\(session.selected?.modified ?? 0)") {
            guard let p = session.selected else { return }
            takeoff = await Task.detached { SmartData.compute(p, site: SiteModel(p)).filter { !$0.rows.isEmpty } }.value
        }
    }

    private func door(_ title: String, _ detail: String, _ symbol: String, _ source: PictureSource, height: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            ProjectPicture(session: session, source: source, maxPixels: 1920).frame(maxWidth: .infinity).frame(height: height).overlay(alignment: .bottomLeading) { DoorLabel(title: title, detail: detail, symbol: symbol) }
                .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous)).modifier(FocusRing(radius: 26)).hoverEffect(.highlight)
        }
        .buttonStyle(.borderless).accessibilityLabel(title).accessibilityIdentifier("door-\(title)")
    }
}

struct DoorLabel: View {
    let title: String, detail: String, symbol: String
    var body: some View {
        VStack(alignment: .leading, spacing: 4) { Label(title, systemImage: symbol).font(.cardTitle); Text(detail).font(.small).foregroundStyle(.white.opacity(0.85)) }
            .lineLimit(1).padding(24).padding(.top, 44).frame(maxWidth: .infinity, alignment: .leading)
            .background(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black.opacity(0.72), location: 0.42), .init(color: .black.opacity(0.88), location: 1)], startPoint: .top, endPoint: .bottom))
    }
}

/// Marks the property on the satellite map.
struct HomePin: View {
    var body: some View {
        VStack(spacing: -4) {
            Image(systemName: "leaf.fill").font(.system(size: 32, weight: .bold)).foregroundStyle(Brand.ink).frame(width: 68, height: 68).background(Brand.lime, in: Circle()).overlay(Circle().strokeBorder(.white, lineWidth: 4))
            Image(systemName: "arrowtriangle.down.fill").font(.system(size: 24)).foregroundStyle(.white)
        }.shadow(color: .black.opacity(0.5), radius: 10, y: 4)
    }
}

struct MapDoor: View {
    let project: Project
    let address: String
    @State private var place: CLLocationCoordinate2D?
    var body: some View {
        ZStack {
            if let place { Map(initialPosition: .camera(MapCamera(centerCoordinate: place, distance: 420)), interactionModes: []).mapStyle(.imagery).disabled(true) }
            else { LinearGradient(colors: [Brand.teal.opacity(0.5), Brand.ink], startPoint: .top, endPoint: .bottom).overlay { Image(systemName: "globe.americas").font(.system(size: 80, weight: .light)).opacity(0.5) } }
        }
        .frame(maxWidth: .infinity).frame(height: 270)
        .overlay(alignment: .bottomLeading) { DoorLabel(title: "Satellite Map", detail: "The property from above", symbol: "globe.americas") }
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous)).modifier(FocusRing(radius: 26)).hoverEffect(.highlight)
        .task(id: project.id) { place = await PropertyMap.find(project, orAddress: address) }
        .accessibilityElement(children: .ignore).accessibilityLabel("Satellite map")
    }
}

/// A takeoff category as a legend: what it is, a swatch, and how much of it.
struct TakeoffPanel: View {
    let category: DataCategory
    let units: Units
    var body: some View {
        Button {} label: {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text(category.label).font(.cardTitle)
                    Spacer()
                    if let t = category.columns.lazy.compactMap({ category.totals[$0.key] }).first { Text(t.formatted(units)).font(.cardTitle).foregroundStyle(Brand.lime) }
                    else { Text("\(category.rows.count)").font(.cardTitle).foregroundStyle(Brand.lime) }
                }
                ForEach(category.rows.prefix(7)) { row in
                    HStack(spacing: 18) {
                        swatch(row)
                        Text(row.label).lineLimit(1)
                        Spacer(minLength: 14)
                        Text(value(row)).foregroundStyle(.white.opacity(0.75)).lineLimit(1).fixedSize()
                    }.font(.small)
                }
                if category.rows.count > 7 { Text("and \(category.rows.count - 7) more").font(.small).foregroundStyle(.white.opacity(0.6)) }
            }
            .padding(28).frame(maxWidth: .infinity, alignment: .leading)
        }.buttonStyle(PanelStyle())
    }
    private func value(_ row: DataRow) -> String {
        // The column the heading totals, so the rows add up to it.
        if let c = category.columns.first(where: { category.totals[$0.key] != nil }), let v = row.values[c.key] { return v.formatted(units) }
        let list = category.columns.compactMap { c -> String? in
            guard let v = row.values[c.key] else { return nil }
            if case .text = v { return nil }
            return v.formatted(units)
        }
        return list.first ?? ""
    }
    @ViewBuilder private func swatch(_ row: DataRow) -> some View {
        let c = Catalog.shared
        if let ref = row.ref, let p = c.plant(ref) { Circle().fill(Color(hex: p.flower ?? p.foliage)).overlay(Circle().strokeBorder(Color(hex: p.foliage), lineWidth: 5)).frame(width: 30, height: 30) }
        else if let ref = row.ref, let m = c.material(ref) { RoundedRectangle(cornerRadius: 7).fill(Color(hex: m.color)).frame(width: 30, height: 30) }
        else { RoundedRectangle(cornerRadius: 7).fill(Brand.emerald.opacity(0.7)).frame(width: 30, height: 30) }
    }
}

// MARK: - Plan

struct PlanViewer: View {
    let session: PropertySession
    @Environment(AppModel.self) private var app
    @State private var picture: Picture?
    @State private var zoom: CGFloat = 1
    @State private var offset = CGSize.zero
    @State private var layer = 0
    @State private var wake = 0
    private static let layers: [(name: String, options: PlanOptions)] = {
        var labels = PlanOptions(); labels.showLabels = true
        var dims = PlanOptions(); dims.showDimensions = true
        var tags = PlanOptions(); tags.showPlantTags = true
        var paving = PlanOptions(); paving.hiddenTypes = ["plant"]; paving.showLabels = true
        var clean = PlanOptions(); clean.showAerial = false
        return [("Labels", labels), ("Dimensions", dims), ("Plant tags", tags), ("Hardscape only", paving), ("Without the aerial", clean)]
    }()
    private var shown: [(name: String, options: PlanOptions)] { Self.layers.enumerated().filter { i, l in i == 0 || (l.name == "Dimensions" ? app.features.isOn(.construction) : app.features.isOn(.precision)) }.map(\.element) }

    var body: some View {
        let now = shown[layer % shown.count]
        ZStack {
            Color(red: 0.95, green: 0.96, blue: 0.94).ignoresSafeArea()
            if let picture { Fill(picture: picture, fits: true).scaleEffect(zoom).offset(offset).ignoresSafeArea() } else { ProgressView().controlSize(.large).tint(Brand.ink) }
            RemoteSurface(label: "Site plan, \(now.name)", onSwipe: { d in pan(d.width * 1.4, d.height * 1.4, .interactiveSpring(duration: 0.18)) }, onMove: { m in
                switch m { case .left: pan(240, 0, .easeOut(duration: 0.2)); case .right: pan(-240, 0, .easeOut(duration: 0.2)); case .up: pan(0, 170, .easeOut(duration: 0.2)); case .down: pan(0, -170, .easeOut(duration: 0.2)) }
            }, onSelect: { wake += 1; withAnimation(Brand.spring) { zoom = zoom >= 6 ? 1 : zoom * 1.8; offset = zoom == 1 ? .zero : CGSize(width: offset.width * 1.8, height: offset.height * 1.8) } },
               onHold: { wake += 1; withAnimation(Brand.spring) { zoom = 1; offset = .zero } }, onPlayPause: { wake += 1; layer += 1 }).ignoresSafeArea()
            ViewerChrome(hints: [("hand.draw", "Swipe to look around"), ("plus.magnifyingglass", "Press to zoom")] + (shown.count > 1 ? [("playpause", "Next layer")] : []), wake: wake) {
                ViewerCaption(eyebrow: "Site plan", title: session.selected.map { session.optionName($0.id) } ?? "", detail: now.name)
            }.ignoresSafeArea()
        }
        .task(id: layer) {
            guard let p = session.selected else { return }
            let o = now.options
            // Laid out small and drawn at three times the screen: labels read from the couch, and zooming in stays sharp.
            let made = await Task.detached { PropertyImages.plan(p, size: CGSize(width: 960, height: 540), options: o, sharpness: 6).map(Picture.init) }.value
            if !Task.isCancelled { withAnimation(.easeInOut(duration: 0.25)) { picture = made } }
        }
    }
    private func pan(_ dx: CGFloat, _ dy: CGFloat, _ a: Animation) {
        let mx = 1920 * (zoom - 1) / 2, my = 1080 * (zoom - 1) / 2
        withAnimation(a) { offset = CGSize(width: min(mx, max(-mx, offset.width + dx)), height: min(my, max(-my, offset.height + dy))) }
    }
}

// MARK: - 3D

/// Moves the camera with a little weight, once per frame.
@MainActor @Observable
final class SceneDriver: NSObject {
    enum Mode { case orbit, walk }
    private(set) var mode = Mode.orbit
    private(set) var ready = false
    private(set) var evening = false
    var touring = false
    @ObservationIgnored let stage = PropertyStage()
    @ObservationIgnored private var project: Project?
    @ObservationIgnored private var yaw: Float = -0.574
    @ObservationIgnored private var pitch: Float = 0.55
    @ObservationIgnored private var reach: Float = 1.18
    @ObservationIgnored private var toYaw: Float = -0.574
    @ObservationIgnored private var toPitch: Float = 0.55
    @ObservationIgnored private var toReach: Float = 1.18
    @ObservationIgnored private var spot = SIMD2<Float>(0, 0)
    @ObservationIgnored private var toSpot = SIMD2<Float>(0, 0)
    @ObservationIgnored private var look: Float = 0
    @ObservationIgnored private var toLook: Float = 0
    @ObservationIgnored private var tilt: Float = -0.05
    @ObservationIgnored private var toTilt: Float = -0.05
    @ObservationIgnored private var link: CADisplayLink?
    @ObservationIgnored private var started = CACurrentMediaTime()

    func open(_ p: Project) async {
        ready = false; project = p
        stage.camera = .orbit(p, yaw: yaw, pitch: pitch, reach: reach)
        await stage.show(p)
        if Task.isCancelled { return }
        ready = true
        started = CACurrentMediaTime()
        let l = CADisplayLink(target: self, selector: #selector(tick))
        l.preferredFrameRateRange = .init(minimum: 30, maximum: 60, preferred: 60)
        l.add(to: .main, forMode: .common)
        link = l
    }
    func stop() { link?.invalidate(); link = nil }

    func drag(_ d: CGSize) {
        touring = false
        if mode == .orbit { toYaw -= Float(d.width) * 0.0022; toPitch = min(1.45, max(0.08, toPitch + Float(d.height) * 0.0016)) }
        else { toLook -= Float(d.width) * 0.0018; toTilt = min(0.5, max(-0.6, toTilt - Float(d.height) * 0.0012)) }
    }
    func press(_ m: RemoteMove) {
        touring = false
        if mode == .orbit { switch m { case .left: toYaw += 0.14; case .right: toYaw -= 0.14; case .up: toReach = max(0.28, toReach * 0.86); case .down: toReach = min(2.2, toReach / 0.86) }; return }
        let ahead = SIMD2<Float>(-sin(toLook), -cos(toLook))
        switch m { case .left: toLook += 0.16; case .right: toLook -= 0.16; case .up: walk(ahead * 0.9); case .down: walk(ahead * -0.9) }
    }
    /// Steps stay on the lot and stop at tall things like the house.
    private func walk(_ by: SIMD2<Float>) {
        guard let p = project else { return }
        let next = toSpot + by, here = stage.ground(at: [toSpot.x, 0, toSpot.y]), there = stage.ground(at: [next.x, 0, next.y])
        let x = Double(next.x), y = Double(-next.y)
        guard x > p.site.x - 6, x < p.site.x + p.site.width + 6, y > p.site.y - 6, y < p.site.y + p.site.depth + 6, there - here < 0.9, !Self.isInsideHouse(p, Vec2(x, y)) else { return }
        toSpot = next
    }
    private static func isInsideHouse(_ p: Project, _ at: Vec2) -> Bool {
        p.objects.contains { if case .house(let h) = $0 { return Polygon.contains(h.points.map { Vec2($0.x, $0.y) }, at) } else { return false } }
    }
    func toggleWalk() {
        guard let p = project else { return }
        touring = false
        if mode == .walk { mode = .orbit; return }
        // Start at the edge of the lot nearest the camera and look toward the middle.
        let c = StageCamera.orbit(p, yaw: yaw, pitch: 0.2, reach: 0.62)
        spot = [c.eye.x, c.eye.z]
        spot.x = min(Float(p.site.x + p.site.width), max(Float(p.site.x), spot.x)); spot.y = min(Float(-p.site.y), max(Float(-(p.site.y + p.site.depth)), spot.y))
        toSpot = spot
        let d = SIMD2<Float>(c.target.x, c.target.z) - spot
        look = atan2(-d.x, -d.y); toLook = look; tilt = -0.05; toTilt = tilt
        mode = .walk
    }
    func toggleEvening() async {
        evening.toggle()
        guard let p = project else { return }
        await stage.show(evening ? PropertyStage.evening(p) : p)
    }

    @objc private func tick(_ l: CADisplayLink) {
        guard let p = project else { return }
        let k = Float(1 - exp(-9 * (l.targetTimestamp - l.timestamp)))
        if touring { toYaw += Float(l.targetTimestamp - l.timestamp) * 0.16 }
        if mode == .orbit {
            yaw += (toYaw - yaw) * k; pitch += (toPitch - pitch) * k; reach += (toReach - reach) * k
            stage.camera = .orbit(p, yaw: yaw, pitch: pitch, reach: reach)
        } else {
            spot += (toSpot - spot) * k; look += (toLook - look) * k; tilt += (toTilt - tilt) * k
            let eye = SIMD3<Float>(spot.x, stage.ground(at: [spot.x, 0, spot.y]) + 1.65, spot.y)
            stage.camera = StageCamera(eye: eye, target: eye + [-sin(look) * cos(tilt), sin(tilt), -cos(look) * cos(tilt)], fov: 62)
        }
        stage.animate(seconds: CACurrentMediaTime() - started)
    }
}

struct StageView: UIViewRepresentable {
    let stage: PropertyStage
    func makeUIView(context: Context) -> SCNView {
        let v = SCNView(frame: .zero, options: [SCNView.Option.preferredRenderingAPI.rawValue: SCNRenderingAPI.metal.rawValue])
        v.scene = stage.scene
        v.pointOfView = stage.cameraNode
        v.antialiasingMode = .multisampling2X
        v.preferredFramesPerSecond = 60
        v.rendersContinuously = true
        v.isPlaying = true
        v.backgroundColor = .black
        v.isUserInteractionEnabled = false
        return v
    }
    func updateUIView(_ v: SCNView, context: Context) {}
}

struct SceneViewer: View {
    let session: PropertySession
    @Environment(AppModel.self) private var app
    @State private var driver = SceneDriver()
    @State private var wake = 0
    var body: some View {
        ZStack {
            if let p = session.selected {
                ProjectPicture(session: session, source: .view(project: p.id, .overview), maxPixels: 1920).ignoresSafeArea()
                if driver.ready { StageView(stage: driver.stage).ignoresSafeArea().transition(.opacity) }
                else { HStack(spacing: 20) { ProgressView(); Text("Building the property").font(.read) }.padding(.horizontal, 40).padding(.vertical, 26).glass(40, tint: 0.7) }
            }
            RemoteSurface(label: driver.mode == .walk ? "Walking the property" : "3D model of the property", onSwipe: { driver.drag($0) }, onMove: { driver.press($0) },
                          onSelect: { wake += 1; if app.features.isOn(.camera) { withAnimation { driver.toggleWalk() } } },
                          onHold: { guard app.features.isOn(.analysis) else { return }; wake += 1; Task { await driver.toggleEvening() } }, onPlayPause: { wake += 1; driver.touring.toggle() }).ignoresSafeArea()
            ViewerChrome(hints: hints, wake: wake) {
                ViewerCaption(eyebrow: driver.mode == .walk ? "Walking" : "3D property", title: session.selected.map { session.optionName($0.id) } ?? "")
            }.ignoresSafeArea()
        }
        .animation(.easeInOut(duration: 0.5), value: driver.ready)
        .task { if let p = session.selected { await driver.open(p) } }
        .onDisappear { driver.stop() }
    }
    private var hints: [(String, String)] {
        var h = driver.mode == .walk ? [("hand.draw", "Swipe to look"), ("arrow.up.arrow.down", "Walk"), ("cube", "Press to orbit")]
            : [("hand.draw", "Swipe to orbit"), ("arrow.up.arrow.down", "Closer or back")] + (app.features.isOn(.camera) ? [("figure.walk", "Press to walk")] : [])
        if app.features.isOn(.analysis) { h.append((driver.evening ? "sun.max" : "moon.stars", driver.evening ? "Hold for daylight" : "Hold for evening")) }
        if driver.mode == .orbit { h.append(("playpause", driver.touring ? "Stop" : "Slow tour")) }
        return h
    }
}

// MARK: - Map

struct MapViewer: View {
    let session: PropertySession
    @Environment(AppModel.self) private var app
    @State private var home: CLLocationCoordinate2D?
    @State private var center = CLLocationCoordinate2D()
    @State private var distance = 380.0
    @State private var heading = 0.0
    @State private var position = MapCameraPosition.automatic
    @State private var looking = true
    /// Where the property is on screen. A map that takes no touches leaves its own markers out.
    @State private var pin: CGPoint?
    @State private var google: Picture?
    @State private var showsGoogle = false
    @State private var googleProblem: String?
    @State private var wake = 0

    var body: some View {
        ZStack {
            if let home {
                MapReader { map in
                    Map(position: $position, interactionModes: [])
                        .mapStyle(.imagery(elevation: .realistic)).disabled(true)
                        .onMapCameraChange(frequency: .continuous) { _ in pin = map.convert(home, to: .local) }
                        .overlay { if let pin { HomePin().position(x: pin.x, y: pin.y - 44) } }
                }.ignoresSafeArea()
                if showsGoogle {
                    if let google { Fill(picture: google).ignoresSafeArea().transition(.opacity) }
                    else { VStack(spacing: 20) { if let googleProblem { Text(googleProblem).font(.read).multilineTextAlignment(.center) } else { ProgressView(); Text("Getting the aerial").font(.read) } }.padding(50).frame(maxWidth: 1000).glass(tint: 0.75) }
                }
                RemoteSurface(label: "Satellite map of \(session.card.name)", onSwipe: { move(east: -$0.width, north: $0.height, .interactiveSpring(duration: 0.2)) }, onMove: { m in
                    switch m { case .left: move(east: -260, north: 0, .easeOut(duration: 0.25)); case .right: move(east: 260, north: 0, .easeOut(duration: 0.25)); case .up: move(east: 0, north: 190, .easeOut(duration: 0.25)); case .down: move(east: 0, north: -190, .easeOut(duration: 0.25)) }
                }, onSelect: { wake += 1; distance = distance <= 130 ? 1500 : distance / 1.8; apply(.easeInOut(duration: 0.6)) },
                   onHold: { wake += 1; if let h = self.home { center = h; distance = 380; apply(.easeInOut(duration: 0.6)) } }, onPlayPause: { wake += 1; withAnimation { showsGoogle.toggle() } }).ignoresSafeArea()
                ViewerChrome(hints: [("hand.draw", "Swipe to move"), ("plus.magnifyingglass", "Press for closer"), ("playpause", showsGoogle ? "Apple map" : "Google aerial")], wake: wake) {
                    ViewerCaption(eyebrow: showsGoogle ? "Google aerial" : "Satellite map", title: session.selected.map(PropertyMap.address).flatMap { $0.isEmpty ? nil : $0 } ?? session.card.name)
                }.ignoresSafeArea()
            } else {
                BotanicalBackground()
                if looking { ProgressView().controlSize(.large) }
                else { Notice(symbol: "mappin.slash", title: "No location for this property", message: "Give the project an address, or start it from Property Capture on the web or Mac. The map follows it here.") }
                RemoteSurface(label: "Satellite map").ignoresSafeArea()
            }
        }
        .task { await find() }
        .task(id: "\(showsGoogle)|\(zoomLevel)|\(center.latitude)|\(center.longitude)") {
            guard showsGoogle, home != nil else { return }
            googleProblem = nil
            try? await Task.sleep(for: .milliseconds(350))
            if Task.isCancelled { return }
            do { google = try await PropertyMap.aerial(lat: rounded(center.latitude), lon: rounded(center.longitude), zoom: zoomLevel, accounts: app.accounts) }
            catch { if !Task.isCancelled { google = nil; googleProblem = error.localizedDescription } }
        }
    }
    private var zoomLevel: Int { distance < 160 ? 21 : distance < 300 ? 20 : distance < 600 ? 19 : distance < 1100 ? 18 : 17 }
    private func rounded(_ v: Double) -> Double { (v * 100_000).rounded() / 100_000 }
    private func find() async {
        defer { looking = false }
        guard let p = session.selected ?? session.root else { return }
        guard let at = await PropertyMap.find(p, orAddress: session.card.address) else { return }
        home = at; center = at
        apply(nil)
    }
    private func apply(_ a: Animation?) { withAnimation(a) { position = .camera(MapCamera(centerCoordinate: center, distance: distance, heading: heading)) } }
    private func move(east: CGFloat, north: CGFloat, _ a: Animation) {
        let metres = distance / 1900
        center.latitude += Double(north) * metres / 111_320
        center.longitude += Double(east) * metres / (111_320 * max(0.1, cos(center.latitude * .pi / 180)))
        apply(a)
    }
}

extension PropertyMap {
    /// Where the project is: its own coordinates, or else its address looked up.
    @MainActor static func find(_ p: Project, orAddress other: String) async -> CLLocationCoordinate2D? {
        if let at = location(p) { return .init(latitude: at.lat, longitude: at.lon) }
        guard let text = [address(p), other].first(where: { !$0.isEmpty }) else { return nil }
        return try? await CLGeocoder().geocodeAddressString(text).first?.location?.coordinate
    }
}
