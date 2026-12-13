import CoreLocation
import Foundation
import MapKit
import SwiftUI

struct StudioPlanPoint: Equatable {
    let x: Double
    let y: Double
}

struct StudioDesignPath: Identifiable, Equatable {
    let id: String
    let type: String
    let name: String
    let kind: String
    let points: [StudioPlanPoint]
    let closed: Bool
}

struct StudioDesignMarker: Identifiable, Equatable {
    let id: String
    let type: String
    let name: String
    let point: StudioPlanPoint
}

struct StudioProjectPreview: Identifiable {
    let summary: StudioProjectSummary
    let paths: [StudioDesignPath]
    let markers: [StudioDesignMarker]
    let latitude: Double?
    let longitude: Double?
    let north: Double
    let siteX: Double
    let siteY: Double
    let siteWidth: Double
    let siteDepth: Double

    var id: String { summary.id }
    var isGeoreferenced: Bool { latitude != nil && longitude != nil }

    func coordinate(for point: StudioPlanPoint) -> CLLocationCoordinate2D? {
        guard let latitude, let longitude else { return nil }
        let offset = StudioProjectMapTransform.eastNorth(
            point: point,
            siteX: siteX,
            siteY: siteY,
            siteWidth: siteWidth,
            siteDepth: siteDepth,
            north: north
        )
        return CLLocationCoordinate2D(
            latitude: latitude + offset.north / FieldGeo.metersPerDegLat,
            longitude: longitude + offset.east / FieldGeo.lonScale(latitude)
        )
    }

    func coordinates(for path: StudioDesignPath) -> [CLLocationCoordinate2D] {
        path.points.compactMap(coordinate)
    }
}

enum StudioProjectMapTransform {
    static func eastNorth(
        point: StudioPlanPoint,
        siteX: Double,
        siteY: Double,
        siteWidth: Double,
        siteDepth: Double,
        north: Double
    ) -> (east: Double, north: Double) {
        let dx = point.x - (siteX + siteWidth / 2)
        let dy = point.y - (siteY + siteDepth / 2)
        let radians = north * .pi / 180
        return (
            east: dx * cos(radians) - dy * sin(radians),
            north: dx * sin(radians) + dy * cos(radians)
        )
    }

    #if DEBUG
    static func assertTransformCases() {
        let shiftedCenter = eastNorth(
            point: StudioPlanPoint(x: 25, y: 40),
            siteX: 10,
            siteY: 20,
            siteWidth: 30,
            siteDepth: 40,
            north: 0
        )
        assert(abs(shiftedCenter.east) < 0.000_001)
        assert(abs(shiftedCenter.north) < 0.000_001)

        let rotated = eastNorth(
            point: StudioPlanPoint(x: 35, y: 40),
            siteX: 10,
            siteY: 20,
            siteWidth: 30,
            siteDepth: 40,
            north: 90
        )
        assert(abs(rotated.east) < 0.000_001)
        assert(abs(rotated.north - 10) < 0.000_001)
    }
    #endif
}

enum StudioProjectDesign {
    static func preview(summary: StudioProjectSummary, json: Data) -> StudioProjectPreview? {
        #if DEBUG
        StudioProjectMapTransform.assertTransformCases()
        #endif
        guard let root = try? JSONSerialization.jsonObject(with: json) as? [String: Any] else { return nil }
        let site = root["site"] as? [String: Any] ?? [:]
        var paths: [StudioDesignPath] = []
        var markers: [StudioDesignMarker] = []
        for (index, raw) in (root["objects"] as? [Any] ?? []).enumerated() {
            guard let object = raw as? [String: Any], object["hidden"] as? Bool != true else { continue }
            let type = object["type"] as? String ?? "object"
            let id = object["id"] as? String ?? "object-\(index)"
            let name = object["name"] as? String ?? ""
            let kind = object["kind"] as? String ?? ""
            if let points = object["points"] as? [Any] {
                let planPoints = points.compactMap(planPoint)
                if planPoints.count >= 2 {
                    let closed = object["closed"] as? Bool ?? closedByDefault(type)
                    paths.append(StudioDesignPath(id: id, type: type, name: name, kind: kind,
                                                 points: planPoints, closed: closed))
                }
                continue
            }
            if let point = planPoint(object) {
                markers.append(StudioDesignMarker(id: id, type: type, name: name.isEmpty ? type : name, point: point))
                continue
            }
            if let a = planPoint(object["a"]), let b = planPoint(object["b"]) {
                paths.append(StudioDesignPath(id: id, type: type, name: name, kind: kind,
                                             points: [a, b], closed: false))
            }
        }
        return StudioProjectPreview(
            summary: summary,
            paths: paths,
            markers: markers,
            latitude: number(site["lat"]),
            longitude: number(site["lon"]),
            north: number(site["north"]) ?? 0,
            siteX: number(site["x"]) ?? 0,
            siteY: number(site["y"]) ?? 0,
            siteWidth: number(site["width"]) ?? 0,
            siteDepth: number(site["depth"]) ?? 0
        )
    }

    static func number(_ value: Any?) -> Double? {
        guard let number = value as? NSNumber else { return nil }
        let result = number.doubleValue
        return result.isFinite ? result : nil
    }

    private static func planPoint(_ value: Any?) -> StudioPlanPoint? {
        guard let point = value as? [String: Any],
              let x = number(point["x"]), let y = number(point["y"]) else { return nil }
        return StudioPlanPoint(x: x, y: y)
    }

    private static func closedByDefault(_ type: String) -> Bool {
        ["house", "hardscape", "deck", "planter", "custom", "pergola", "propertyLine"].contains(type)
    }
}

struct StudioProjectPreviewView: View {
    @Environment(\.dismiss) private var dismiss
    let preview: StudioProjectPreview
    let isRefreshing: Bool
    let palette: FieldPalette
    @State private var showSatellite = true

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("STUDIO DESIGN · READ ONLY")
                            .font(.caption2.bold())
                            .foregroundStyle(palette.accentDot)
                        Text(preview.summary.name)
                            .font(.title2.bold())
                            .foregroundStyle(palette.ink)
                        if !preview.summary.address.isEmpty {
                            Text(preview.summary.address)
                                .font(.subheadline)
                                .foregroundStyle(palette.muted)
                        }
                        Text("\(preview.summary.objectCount) objects · Modified \(modifiedText)")
                            .font(.caption)
                            .foregroundStyle(palette.muted)
                        if isRefreshing {
                            HStack(spacing: 6) {
                                ProgressView()
                                Text("Checking Studio for a newer version…")
                            }
                            .font(.caption)
                            .foregroundStyle(palette.muted)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    Picker("Preview", selection: $showSatellite) {
                        Text("Plan").tag(false)
                        Text("Satellite").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .disabled(!preview.isGeoreferenced)

                    if showSatellite, preview.isGeoreferenced {
                        StudioSatellitePreview(preview: preview, palette: palette)
                            .frame(height: 360)
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                        Text("Apple satellite imagery · the design is view-only")
                            .font(.caption2)
                            .foregroundStyle(palette.muted)
                    } else {
                        StudioPlanPreview(preview: preview, palette: palette)
                            .frame(height: 360)
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                        if !preview.isGeoreferenced {
                            Text("This design has no location yet. The local plan preview is still available offline.")
                                .font(.caption2)
                                .foregroundStyle(palette.muted)
                        }
                    }

                    Text("The complete Studio project JSON is cached on this device. Field can inspect it, but Studio remains the source of truth.")
                        .font(.caption)
                        .foregroundStyle(palette.muted)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(palette.well)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }
                .padding(16)
            }
            .background(palette.bg)
            .navigationTitle("Studio project")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .toolbarBackground(palette.paper, for: .navigationBar)
            .toolbarColorScheme(palette.colorScheme, for: .navigationBar)
            .preferredColorScheme(palette.colorScheme)
            .tint(palette.accentDot)
        }
    }

    private var modifiedText: String {
        Date(timeIntervalSince1970: preview.summary.modified / 1000)
            .formatted(date: .abbreviated, time: .shortened)
    }
}

private struct StudioSatellitePreview: View {
    let preview: StudioProjectPreview
    let palette: FieldPalette
    @State private var position: MapCameraPosition = .automatic

    var body: some View {
        Map(position: $position) {
            ForEach(preview.paths) { path in
                let coordinates = preview.coordinates(for: path)
                if coordinates.count >= 3, path.closed {
                    MapPolygon(coordinates: coordinates)
                        .foregroundStyle(color(for: path.type, kind: path.kind, palette: palette).opacity(0.24))
                        .stroke(color(for: path.type, kind: path.kind, palette: palette), lineWidth: path.type == "propertyLine" ? 2.5 : 1.8)
                } else if coordinates.count >= 2 {
                    MapPolyline(coordinates: coordinates)
                        .stroke(color(for: path.type, kind: path.kind, palette: palette), lineWidth: path.type == "propertyLine" ? 2.5 : 2)
                }
            }
            ForEach(preview.markers) { marker in
                if let coordinate = preview.coordinate(for: marker.point) {
                    Annotation(marker.name, coordinate: coordinate, anchor: .bottom) {
                        Image(systemName: symbol(for: marker.type))
                            .font(.caption.bold())
                            .padding(6)
                            .background(palette.mapHudBg, in: Circle())
                            .foregroundStyle(color(for: marker.type, kind: "", palette: palette))
                    }
                }
            }
        }
        .mapStyle(.imagery(elevation: .flat))
        .onAppear { position = fittedPosition }
    }

    private var fittedPosition: MapCameraPosition {
        let coordinates = preview.paths.flatMap(preview.coordinates) + preview.markers.compactMap {
            preview.coordinate(for: $0.point)
        }
        guard !coordinates.isEmpty else { return .automatic }
        let lats = coordinates.map(\.latitude)
        let lons = coordinates.map(\.longitude)
        let center = CLLocationCoordinate2D(latitude: (lats.min()! + lats.max()!) / 2,
                                            longitude: (lons.min()! + lons.max()!) / 2)
        let span = MKCoordinateSpan(
            latitudeDelta: max(0.00008, (lats.max()! - lats.min()!) * 1.35),
            longitudeDelta: max(0.00008, (lons.max()! - lons.min()!) * 1.35)
        )
        return .region(MKCoordinateRegion(center: center, span: span))
    }

    private func symbol(for type: String) -> String {
        switch type {
        case "plant": return "leaf.fill"
        case "item": return "cube.fill"
        case "label": return "mappin"
        default: return "circle.fill"
        }
    }
}

private struct StudioPlanPreview: View {
    let preview: StudioProjectPreview
    let palette: FieldPalette

    var body: some View {
        Canvas { context, size in
            guard let bounds = allBounds else {
                context.draw(
                    Text("No drawable design objects").foregroundStyle(palette.muted),
                    at: CGPoint(x: size.width / 2, y: size.height / 2)
                )
                return
            }
            let padding: Double = 20
            let width = max(1, bounds.maxX - bounds.minX)
            let height = max(1, bounds.maxY - bounds.minY)
            let scale = min((Double(size.width) - padding * 2) / width,
                            (Double(size.height) - padding * 2) / height)
            let offsetX = (Double(size.width) - width * scale) / 2
            let offsetY = (Double(size.height) - height * scale) / 2
            func point(_ p: StudioPlanPoint) -> CGPoint {
                CGPoint(
                    x: offsetX + (p.x - bounds.minX) * scale,
                    y: offsetY + (bounds.maxY - p.y) * scale
                )
            }
            for path in preview.paths {
                var shape = Path()
                for (index, p) in path.points.enumerated() {
                    if index == 0 { shape.move(to: point(p)) } else { shape.addLine(to: point(p)) }
                }
                let stroke = color(for: path.type, kind: path.kind, palette: palette)
                if path.closed && path.points.count >= 3 {
                    shape.closeSubpath()
                    context.fill(shape, with: .color(stroke.opacity(path.type == "propertyLine" ? 0.08 : 0.28)))
                }
                context.stroke(shape, with: .color(stroke),
                               style: path.type == "propertyLine"
                                   ? StrokeStyle(lineWidth: 2.5, dash: [7, 4])
                                   : StrokeStyle(lineWidth: 2))
            }
            for marker in preview.markers {
                let p = point(marker.point)
                let circle = Path(ellipseIn: CGRect(x: p.x - 4, y: p.y - 4, width: 8, height: 8))
                context.fill(circle, with: .color(color(for: marker.type, kind: "", palette: palette)))
            }
        }
        .background(palette.well)
    }

    private var allBounds: CGRect? {
        let points = preview.paths.flatMap(\.points) + preview.markers.map(\.point)
        guard let minX = points.map(\.x).min(), let maxX = points.map(\.x).max(),
              let minY = points.map(\.y).min(), let maxY = points.map(\.y).max() else { return nil }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }
}

private func color(for type: String, kind: String, palette: FieldPalette) -> Color {
    switch type {
    case "propertyLine": return palette.mapParcelStroke
    case "house": return palette.mapBuildingStroke
    case "hardscape":
        switch kind {
        case "lawn": return palette.zoneColor(.lawn)
        case "bed": return palette.zoneColor(.bed)
        case "pool", "spa", "pond", "stream": return palette.mapGPS
        default: return palette.zoneColor(.hardscape)
        }
    case "plant": return palette.zoneColor(.tree)
    case "wall": return palette.zoneColor(.bed)
    case "deck", "pergola", "planter": return palette.zoneColor(.hardscape)
    default: return palette.accentDot
    }
}
