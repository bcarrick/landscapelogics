import CoreLocation
import MapKit
import SwiftUI
import UIKit

struct FieldMapState {
    var position: MapCameraPosition = .automatic
    var isFitted = false
    var offlineCenter: Position?
    var offlinePixelsPerMeter: Double = 5.0
    var offlineIsFitted = false
}

struct FieldMapCanvas: View {
    let visit: Visit
    let pack: JobPack?
    let fix: Fix?
    let selectedZoneId: String?
    let draft: DraftFeature?
    let checkpoint: PerimeterStop?
    let online: Bool
    let palette: FieldPalette
    let mediaURL: (String) throws -> URL
    let onTap: (Position) -> Void

    @Binding var mapState: FieldMapState
    @State private var tileImages: [String: UIImage] = [:]
    @State private var dragStartCenter: Position?
    @State private var pinchStartScale: Double?

    private var hasOfflineImagery: Bool { !(pack?.tiles.isEmpty ?? true) }
    private var usesOfflineImagery: Bool { hasOfflineImagery && !online }

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                if usesOfflineImagery {
                    offlineMap(size: geometry.size)
                } else {
                    onlineMap
                }

                hud(size: geometry.size)
            }
            .onAppear {
                fitIfNeeded(size: geometry.size)
            }
            .onChange(of: geometry.size, initial: false) { _, newSize in
                fitIfNeeded(size: newSize)
            }
            .onChange(of: usesOfflineImagery, initial: false) { _, _ in
                fitIfNeeded(size: geometry.size)
            }
            .onChange(of: visit.id) {
                resetCamera()
                fitIfNeeded(size: geometry.size)
            }
        }
        .frame(height: 320)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .task(id: pack?.tiles.map(\.file)) {
            await loadOfflineTiles()
        }
    }

    private var onlineMap: some View {
        MapReader { proxy in
            Map(position: $mapState.position, interactionModes: [.pan, .zoom]) {
                parcelOverlays
                buildingOverlays
                zoneOverlays
                draftOverlays
                checkpointOverlay
                gpsOverlay
            }
            .mapStyle(.imagery(elevation: .flat))
            .onTapGesture { location in
                guard let coordinate = proxy.convert(location, from: .local) else { return }
                onTap([coordinate.longitude, coordinate.latitude])
            }
        }
    }

    private func offlineMap(size: CGSize) -> some View {
        Canvas { context, canvasSize in
            drawOfflineMap(context: &context, size: canvasSize)
        }
        .gesture(
            DragGesture(minimumDistance: 4)
                .onChanged { value in
                    if dragStartCenter == nil { dragStartCenter = offlineCameraCenter }
                    guard let start = dragStartCenter else { return }
                    mapState.offlineCenter = FieldOfflineMapProjection.pan(
                        center: start,
                        translation: value.translation,
                        pixelsPerMeter: mapState.offlinePixelsPerMeter
                    )
                }
                .onEnded { _ in dragStartCenter = nil }
        )
        .simultaneousGesture(
            MagnificationGesture()
                .onChanged { scale in
                    if pinchStartScale == nil { pinchStartScale = mapState.offlinePixelsPerMeter }
                    guard let start = pinchStartScale else { return }
                    setOfflineScale(start * Double(scale))
                }
                .onEnded { _ in pinchStartScale = nil }
        )
        .onTapGesture { location in
            guard let point = FieldOfflineMapProjection.position(
                at: location,
                center: offlineCameraCenter,
                pixelsPerMeter: mapState.offlinePixelsPerMeter,
                size: size
            ) else { return }
            onTap(point)
        }
        .contentShape(Rectangle())
    }

    private func hud(size: CGSize) -> some View {
        VStack(spacing: 7) {
            HStack(alignment: .top) {
                HStack(spacing: 6) {
                    hudButton("Fit lot") { fitCurrent(size: size) }
                    if let fix, !(visit.practice ?? false) {
                        hudButton("My GPS") { focus(fix.point) }
                    }
                }
                Spacer()
                VStack(spacing: 5) {
                    Text("N")
                        .font(.caption.bold())
                        .frame(width: 28, height: 28)
                        .background(hudBg)
                        .foregroundColor(hudFg)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    if usesOfflineImagery {
                        hudIcon("plus") { setOfflineScale(mapState.offlinePixelsPerMeter * 1.6) }
                        hudIcon("minus") { setOfflineScale(mapState.offlinePixelsPerMeter / 1.6) }
                    }
                }
            }

            if usesOfflineImagery {
                HStack {
                    Label("Offline job-pack imagery", systemImage: "arrow.down.circle.fill")
                        .font(.caption.bold())
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .background(palette.warningBg)
                        .foregroundColor(palette.warningInk)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    Spacer()
                }
            }

            Spacer()

            HStack {
                if usesOfflineImagery {
                    Text("\(Int(niceScaleFeet(72.0 / mapState.offlinePixelsPerMeter * FieldGeo.feetPerMeter))) ft")
                        .font(.caption2.bold())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(hudBg)
                        .foregroundColor(hudFg)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                }
                Spacer()
                Text(creditLabel)
                    .font(.caption2.bold())
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(hudBg)
                    .foregroundColor(hudFg)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            }
        }
        .padding(10)
    }

    private func hudButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .font(.caption.bold())
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(hudBg)
            .foregroundColor(hudFg)
            .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private func hudIcon(_ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.caption.bold())
                .frame(width: 28, height: 28)
        }
        .background(hudBg)
        .foregroundColor(hudFg)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .accessibilityLabel(symbol == "plus" ? "Zoom in" : "Zoom out")
    }

    private var offlineCameraCenter: Position {
        if let center = mapState.offlineCenter { return center }
        let bounds = FieldGeo.packBounds(visit)
        return [(bounds[0] + bounds[2]) / 2.0, (bounds[1] + bounds[3]) / 2.0]
    }

    @MapContentBuilder
    private var parcelOverlays: some MapContent {
        if let parcel = visit.parcel {
            ForEach(Array(parcel.rings.enumerated()), id: \.offset) { _, ring in
                if ring.count >= 3 {
                    MapPolygon(coordinates: ring.map(coordinate))
                        .foregroundStyle(palette.mapParcelFill)
                        .stroke(palette.mapParcelStroke, style: StrokeStyle(lineWidth: 2.5, dash: [8, 4]))
                }
            }
        }
    }

    @MapContentBuilder
    private var buildingOverlays: some MapContent {
        ForEach(Array((pack?.buildings ?? []).enumerated()), id: \.offset) { _, building in
            let points = building.outline.compactMap(latLonCoordinate)
            if points.count >= 3 {
                MapPolygon(coordinates: points)
                    .foregroundStyle(palette.mapBuildingFill)
                    .stroke(palette.mapBuildingStroke.opacity(0.88), lineWidth: 1.5)
            }
        }
    }

    @MapContentBuilder
    private var zoneOverlays: some MapContent {
        ForEach(visit.zones) { zone in
            let points = zone.points.map(coordinate)
            let selected = zone.id == selectedZoneId
            let zoneColor = palette.zoneColor(zone.kind)
            switch zone.kind.shape {
            case .polygon:
                if points.count >= 3 {
                    MapPolygon(coordinates: points)
                        .foregroundStyle(zoneColor.opacity(selected ? 0.48 : 0.30))
                        .stroke(selected ? palette.mapSelection : zoneColor, lineWidth: selected ? 3 : 2)
                    if let center = center(of: zone.points) {
                        Annotation(zone.name, coordinate: coordinate(center)) {
                            mapLabel(zone.name)
                        }
                    }
                }
            case .line:
                if points.count >= 2 {
                    MapPolyline(coordinates: points)
                        .stroke(selected ? palette.mapSelection : zoneColor, lineWidth: selected ? 4 : 2.8)
                }
            case .point:
                if let point = zone.points.first {
                    Annotation(zone.name, coordinate: coordinate(point), anchor: .center) {
                        Circle()
                            .fill(zoneColor)
                            .frame(width: selected ? 18 : 14, height: selected ? 18 : 14)
                            .overlay(Circle().stroke(
                                selected ? palette.mapSelection : palette.mapHudBg.opacity(0.85),
                                lineWidth: 2
                            ))
                    }
                }
            }
        }
    }

    @MapContentBuilder
    private var draftOverlays: some MapContent {
        if let draft, !draft.points.isEmpty {
            let points = draft.points.map(coordinate)
            let draftColor = palette.mapDraft
            if draft.kind.shape == .polygon, points.count >= 3 {
                MapPolygon(coordinates: points)
                    .foregroundStyle(draftColor.opacity(0.25))
                    .stroke(draftColor, lineWidth: 3)
            } else if points.count >= 2 {
                MapPolyline(coordinates: points)
                    .stroke(draftColor, lineWidth: 3)
            }
            ForEach(Array(draft.points.enumerated()), id: \.offset) { _, point in
                Annotation("", coordinate: coordinate(point)) {
                    Circle().fill(draftColor).frame(width: 10, height: 10)
                }
            }
        }
    }

    @MapContentBuilder
    private var checkpointOverlay: some MapContent {
        if let checkpoint {
            Annotation(checkpoint.title, coordinate: coordinate(checkpoint.point), anchor: .center) {
                Circle()
                    .fill(palette.mapCheckpoint.opacity(0.32))
                    .frame(width: 32, height: 32)
                    .overlay(Circle().fill(palette.mapCheckpoint).frame(width: 14, height: 14))
            }
        }
    }

    @MapContentBuilder
    private var gpsOverlay: some MapContent {
        if let fix, !(visit.practice ?? false) {
            Annotation("My location", coordinate: coordinate(fix.point), anchor: .center) {
                Circle()
                    .fill(palette.mapGPS.opacity(0.25))
                    .frame(width: 28, height: 28)
                    .overlay(
                        Circle()
                            .fill(palette.mapGPS)
                            .frame(width: 12, height: 12)
                            .overlay(Circle().stroke(palette.mapSelection, lineWidth: 2))
                    )
            }
        }
    }

    private func drawOfflineMap(context: inout GraphicsContext, size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        let center = offlineCameraCenter
        let pixelsPerMeter = max(0.05, mapState.offlinePixelsPerMeter)
        context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(palette.paper))

        if let tiles = pack?.tiles {
            for tile in tiles where FieldOfflineMapProjection.isVisible(
                tile.bounds,
                center: center,
                pixelsPerMeter: pixelsPerMeter,
                size: size
            ) {
                guard let image = tileImages[tile.id],
                      let rect = FieldOfflineMapProjection.screenRect(
                        for: tile.bounds,
                        center: center,
                        pixelsPerMeter: pixelsPerMeter,
                        size: size
                      ) else { continue }
                context.draw(Image(uiImage: image), in: rect)
            }
        }

        drawOfflineOverlays(context: &context, size: size, center: center, pixelsPerMeter: pixelsPerMeter)
    }

    private func drawOfflineOverlays(
        context: inout GraphicsContext,
        size: CGSize,
        center: Position,
        pixelsPerMeter: Double
    ) {
        func screen(_ point: Position) -> CGPoint? {
            FieldOfflineMapProjection.screenPoint(
                point,
                center: center,
                pixelsPerMeter: pixelsPerMeter,
                size: size
            )
        }

        func path(for points: [Position], closed: Bool) -> Path? {
            let projected = points.compactMap(screen)
            guard projected.count >= (closed ? 3 : 2) else { return nil }
            var path = Path()
            path.move(to: projected[0])
            for point in projected.dropFirst() { path.addLine(to: point) }
            if closed { path.closeSubpath() }
            return path
        }

        if let parcel = visit.parcel {
            for ring in parcel.rings {
                guard let path = path(for: ring, closed: true) else { continue }
                context.fill(path, with: .color(palette.mapParcelFill))
                context.stroke(
                    path,
                    with: .color(palette.mapParcelStroke),
                    style: StrokeStyle(lineWidth: 2.5, dash: [8, 4])
                )
            }
        }

        for building in pack?.buildings ?? [] {
            let points = building.outline.compactMap { $0.count >= 2 ? [$0[1], $0[0]] : nil }
            guard let path = path(for: points, closed: true) else { continue }
            context.fill(path, with: .color(palette.mapBuildingFill))
            context.stroke(path, with: .color(palette.mapBuildingStroke), lineWidth: 1.5)
        }

        for zone in visit.zones where !zone.points.isEmpty {
            let selected = zone.id == selectedZoneId
            let zoneColor = palette.zoneColor(zone.kind)
            switch zone.kind.shape {
            case .polygon:
                guard let path = path(for: zone.points, closed: true) else { continue }
                context.fill(path, with: .color(zoneColor.opacity(selected ? 0.48 : 0.30)))
                context.stroke(
                    path,
                    with: .color(selected ? palette.mapSelection : zoneColor),
                    lineWidth: selected ? 3 : 2
                )
                if let center = self.center(of: zone.points), let position = screen(center) {
                    drawLabel(context: &context, text: zone.name, at: position)
                }
            case .line:
                guard let path = path(for: zone.points, closed: false) else { continue }
                context.stroke(
                    path,
                    with: .color(selected ? palette.mapSelection : zoneColor),
                    lineWidth: selected ? 4 : 2.8
                )
            case .point:
                guard let position = screen(zone.points[0]) else { continue }
                drawCircle(
                    context: &context,
                    at: position,
                    radius: selected ? 9 : 7,
                    fill: zoneColor,
                    stroke: selected ? palette.mapSelection : palette.mapHudBg.opacity(0.9)
                )
                drawLabel(context: &context, text: zone.name, at: position.applying(.init(translationX: 0, y: -15)))
            }
        }

        if let draft, !draft.points.isEmpty {
            if draft.kind.shape == .polygon, let path = path(for: draft.points, closed: true) {
                context.fill(path, with: .color(palette.mapDraft.opacity(0.25)))
                context.stroke(path, with: .color(palette.mapDraft), lineWidth: 3)
            } else if let path = path(for: draft.points, closed: false) {
                context.stroke(path, with: .color(palette.mapDraft), lineWidth: 3)
            }
            for point in draft.points {
                guard let position = screen(point) else { continue }
                drawCircle(context: &context, at: position, radius: 5, fill: palette.mapDraft)
            }
        }

        if let checkpoint, let position = screen(checkpoint.point) {
            drawCircle(
                context: &context,
                at: position,
                radius: 16,
                fill: palette.mapCheckpoint.opacity(0.32)
            )
            drawCircle(context: &context, at: position, radius: 7, fill: palette.mapCheckpoint)
        }

        if let fix, !(visit.practice ?? false), let position = screen(fix.point) {
            let accuracyRadius = min(120.0, max(8.0, fix.accuracy * pixelsPerMeter))
            drawCircle(
                context: &context,
                at: position,
                radius: accuracyRadius,
                fill: palette.mapGPS.opacity(0.22)
            )
            drawCircle(
                context: &context,
                at: position,
                radius: 6,
                fill: palette.mapGPS,
                stroke: palette.mapSelection,
                lineWidth: 2
            )
        }
    }

    private func drawCircle(
        context: inout GraphicsContext,
        at point: CGPoint,
        radius: CGFloat,
        fill: Color,
        stroke: Color? = nil,
        lineWidth: CGFloat = 2
    ) {
        let path = Path(ellipseIn: CGRect(
            x: point.x - radius,
            y: point.y - radius,
            width: radius * 2,
            height: radius * 2
        ))
        context.fill(path, with: .color(fill))
        if let stroke { context.stroke(path, with: .color(stroke), lineWidth: lineWidth) }
    }

    private func drawLabel(context: inout GraphicsContext, text: String, at point: CGPoint) {
        guard !text.isEmpty else { return }
        let resolved = context.resolve(Text(text).font(.caption2.bold()).foregroundColor(hudFg))
        let measured = resolved.measure(in: CGSize(width: 220, height: 28))
        let background = CGRect(
            x: point.x - measured.width / 2 - 6,
            y: point.y - measured.height / 2 - 3,
            width: measured.width + 12,
            height: measured.height + 6
        )
        context.fill(Path(roundedRect: background, cornerRadius: 5), with: .color(hudBg))
        context.draw(resolved, at: point, anchor: .center)
    }

    private func loadOfflineTiles() async {
        guard let tiles = pack?.tiles, !tiles.isEmpty else {
            tileImages = [:]
            return
        }
        let files = tiles.compactMap { tile -> (String, String)? in
            guard FieldArchivePath.isSafeMediaPath(tile.file),
                  let url = try? mediaURL(tile.file) else { return nil }
            return (tile.id, url.path)
        }
        let images = await Task.detached(priority: .userInitiated) {
            files.compactMap { id, path -> (String, UIImage)? in
                FieldOfflineTileCache.image(id: id, path: path).map { (id, $0) }
            }
        }.value
        guard !Task.isCancelled else { return }
        var uniqueImages: [String: UIImage] = [:]
        for (id, image) in images { uniqueImages[id] = image }
        tileImages = uniqueImages
    }

    private func fitIfNeeded(size: CGSize) {
        if usesOfflineImagery {
            if !mapState.offlineIsFitted { fitOfflineToVisit(size: size) }
        } else if !mapState.isFitted {
            fitToVisit()
        }
    }

    private func fitCurrent(size: CGSize) {
        if usesOfflineImagery {
            fitOfflineToVisit(size: size)
        } else {
            fitToVisit()
        }
    }

    private func focus(_ point: Position) {
        if usesOfflineImagery {
            mapState.offlineCenter = point
            setOfflineScale(max(mapState.offlinePixelsPerMeter, 4.0))
            mapState.offlineIsFitted = true
        } else {
            mapState.position = .camera(MapCamera(
                centerCoordinate: coordinate(point),
                distance: 180,
                heading: 0,
                pitch: 0
            ))
            mapState.isFitted = true
        }
    }

    private func resetCamera() {
        mapState.isFitted = false
        mapState.offlineIsFitted = false
    }

    private func fitOfflineToVisit(size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        let bounds = FieldGeo.packBounds(visit)
        mapState.offlineCenter = [(bounds[0] + bounds[2]) / 2.0, (bounds[1] + bounds[3]) / 2.0]
        guard let widthSpan = FieldOfflineMapProjection.worldPoint([bounds[0], bounds[1]]),
              let eastSpan = FieldOfflineMapProjection.worldPoint([bounds[2], bounds[1]]),
              let northSpan = FieldOfflineMapProjection.worldPoint([bounds[0], bounds[3]]) else { return }
        let widthM = max(15.0, abs(eastSpan.x - widthSpan.x))
        let heightM = max(15.0, abs(northSpan.y - widthSpan.y))
        setOfflineScale(min(Double(size.width) / widthM, Double(size.height) / heightM) * 0.88)
        mapState.offlineIsFitted = true
    }

    private func setOfflineScale(_ scale: Double) {
        guard scale.isFinite else { return }
        mapState.offlinePixelsPerMeter = max(0.05, min(160.0, scale))
    }

    private func fitToVisit() {
        let bounds = FieldGeo.packBounds(visit)
        let latitudeSpan = max(0.00008, (bounds[3] - bounds[1]) * 1.28)
        let longitudeSpan = max(0.00008, (bounds[2] - bounds[0]) * 1.28)
        mapState.position = .region(MKCoordinateRegion(
            center: CLLocationCoordinate2D(
                latitude: (bounds[1] + bounds[3]) / 2,
                longitude: (bounds[0] + bounds[2]) / 2
            ),
            span: MKCoordinateSpan(latitudeDelta: latitudeSpan, longitudeDelta: longitudeSpan)
        ))
        mapState.isFitted = true
    }

    private var creditLabel: String {
        if usesOfflineImagery {
            return pack?.imagery.isEmpty == false ? pack!.imagery : "NYS 2023 orthoimagery"
        }
        if visit.practice ?? false { return "Practice plan · Apple satellite" }
        return online ? "Apple satellite" : "Apple satellite · edits stay local"
    }

    private var hudBg: Color { palette.mapHudBg }
    private var hudFg: Color { palette.mapHudFg }

    private func coordinate(_ point: Position) -> CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: point[1], longitude: point[0])
    }

    private func latLonCoordinate(_ point: [Double]) -> CLLocationCoordinate2D? {
        guard point.count >= 2 else { return nil }
        return CLLocationCoordinate2D(latitude: point[0], longitude: point[1])
    }

    private func center(of points: [Position]) -> Position? {
        guard !points.isEmpty else { return nil }
        return [
            points.reduce(0) { $0 + $1[0] } / Double(points.count),
            points.reduce(0) { $0 + $1[1] } / Double(points.count)
        ]
    }

    private func mapLabel(_ text: String) -> some View {
        Text(text)
            .font(.caption2.bold())
            .foregroundStyle(hudFg)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(hudBg, in: RoundedRectangle(cornerRadius: 5))
    }

    private func niceScaleFeet(_ feet: Double) -> Double {
        let steps: [Double] = [5, 10, 20, 25, 50, 100, 200, 500, 1000]
        return steps.first(where: { feet <= $0 * 1.4 }) ?? 1000
    }
}

private enum FieldOfflineTileCache {
    private static let images = NSCache<NSString, UIImage>()

    static func image(id: String, path: String) -> UIImage? {
        let key = "\(id):\(path)" as NSString
        if let cached = images.object(forKey: key) { return cached }
        guard let image = UIImage(contentsOfFile: path) else { return nil }
        images.setObject(image, forKey: key)
        return image
    }
}

enum FieldOfflineMapProjection {
    private static let earthRadius: Double = 6_378_137.0
    private static let maximumLatitude = 85.05112878

    static func worldPoint(_ point: Position) -> CGPoint? {
        guard point.count >= 2,
              point[0].isFinite, point[1].isFinite,
              (-180...180).contains(point[0]),
              (-90...90).contains(point[1]) else { return nil }
        let latitude = max(-maximumLatitude, min(maximumLatitude, point[1]))
        let longitudeRadians = point[0] * .pi / 180.0
        let latitudeRadians = latitude * .pi / 180.0
        let y = earthRadius * log(tan(.pi / 4.0 + latitudeRadians / 2.0))
        return CGPoint(x: earthRadius * longitudeRadians, y: y)
    }

    static func worldPosition(_ point: CGPoint) -> Position? {
        guard point.x.isFinite, point.y.isFinite else { return nil }
        let longitude = point.x / earthRadius * 180.0 / .pi
        let latitude = atan(sinh(point.y / earthRadius)) * 180.0 / .pi
        guard (-180...180).contains(longitude), (-90...90).contains(latitude) else { return nil }
        return [longitude, latitude]
    }

    static func screenPoint(
        _ point: Position,
        center: Position,
        pixelsPerMeter: Double,
        size: CGSize
    ) -> CGPoint? {
        guard let world = worldPoint(point), let centerWorld = worldPoint(center),
              pixelsPerMeter.isFinite, pixelsPerMeter > 0,
              size.width.isFinite, size.height.isFinite else { return nil }
        return CGPoint(
            x: Double(size.width) / 2.0 + (world.x - centerWorld.x) * pixelsPerMeter,
            y: Double(size.height) / 2.0 - (world.y - centerWorld.y) * pixelsPerMeter
        )
    }

    static func position(
        at screen: CGPoint,
        center: Position,
        pixelsPerMeter: Double,
        size: CGSize
    ) -> Position? {
        guard let centerWorld = worldPoint(center), pixelsPerMeter.isFinite, pixelsPerMeter > 0 else { return nil }
        let world = CGPoint(
            x: centerWorld.x + (screen.x - size.width / 2.0) / pixelsPerMeter,
            y: centerWorld.y - (screen.y - size.height / 2.0) / pixelsPerMeter
        )
        return worldPosition(world)
    }

    static func pan(center: Position, translation: CGSize, pixelsPerMeter: Double) -> Position? {
        guard let centerWorld = worldPoint(center), pixelsPerMeter.isFinite, pixelsPerMeter > 0 else { return nil }
        return worldPosition(CGPoint(
            x: centerWorld.x - translation.width / pixelsPerMeter,
            y: centerWorld.y + translation.height / pixelsPerMeter
        ))
    }

    static func screenRect(
        for bounds: Bounds,
        center: Position,
        pixelsPerMeter: Double,
        size: CGSize
    ) -> CGRect? {
        guard bounds.count == 4,
              let topLeft = screenPoint([bounds[0], bounds[3]], center: center, pixelsPerMeter: pixelsPerMeter, size: size),
              let bottomRight = screenPoint([bounds[2], bounds[1]], center: center, pixelsPerMeter: pixelsPerMeter, size: size)
        else { return nil }
        let rect = CGRect(
            x: min(topLeft.x, bottomRight.x),
            y: min(topLeft.y, bottomRight.y),
            width: abs(bottomRight.x - topLeft.x),
            height: abs(bottomRight.y - topLeft.y)
        )
        return rect.width > 0 && rect.height > 0 ? rect : nil
    }

    static func isVisible(
        _ bounds: Bounds,
        center: Position,
        pixelsPerMeter: Double,
        size: CGSize
    ) -> Bool {
        guard let rect = screenRect(for: bounds, center: center, pixelsPerMeter: pixelsPerMeter, size: size) else {
            return false
        }
        return rect.intersects(CGRect(origin: .zero, size: size))
    }

    #if DEBUG
    static func assertProjectionCases() {
        let center: Position = [-77.61, 43.15]
        let size = CGSize(width: 320, height: 320)
        guard let centerWorld = worldPoint(center),
              let roundTrip = worldPosition(centerWorld),
              let projected = screenPoint(center, center: center, pixelsPerMeter: 5, size: size),
              let inverse = position(at: projected, center: center, pixelsPerMeter: 5, size: size),
              let north = screenPoint([-77.61, 43.151], center: center, pixelsPerMeter: 5, size: size),
              let south = screenPoint([-77.61, 43.149], center: center, pixelsPerMeter: 5, size: size) else {
            assertionFailure("Offline map projection rejected valid coordinates.")
            return
        }
        assert(abs(projected.x - 160) < 0.001 && abs(projected.y - 160) < 0.001)
        assert(abs(roundTrip[0] - center[0]) < 0.000001 && abs(roundTrip[1] - center[1]) < 0.000001)
        assert(abs(inverse[0] - center[0]) < 0.000001 && abs(inverse[1] - center[1]) < 0.000001)
        assert(north.y < south.y)
        let localBounds: Bounds = [-77.612, 43.148, -77.608, 43.152]
        let distantBounds: Bounds = [-80.0, 40.0, -79.99, 40.01]
        assert(isVisible(localBounds, center: center, pixelsPerMeter: 5, size: size))
        assert(!isVisible(distantBounds, center: center, pixelsPerMeter: 5, size: size))
        assert(!isVisible(localBounds, center: center, pixelsPerMeter: 0, size: size))
    }
    #endif
}
