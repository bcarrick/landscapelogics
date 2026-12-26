// Picking the house to capture on a satellite map, among the recorded building outlines.

import LandscapeLogicsCore
import MapKit
import SwiftUI

extension PropertyCaptureModel {
    /// Loads the building outlines around the selected match and pre-selects the likely house.
    func loadBuildings() {
        guard let m = selectedMatch else {
            buildings = []
            picked = nil
            parcel = nil
            loadingBuildings = false
            loadingParcel = false
            return
        }
        loadingBuildings = true
        loadingParcel = true
        userPicked = false
        parcel = nil
        let typed = address
        Task {
            let found = (try? await USAStructures.near(lat: m.lat, lon: m.lon, radiusM: 110)) ?? []
            guard selectedMatch?.id == m.id else { return }
            buildings = found
            let want = ParsedAddress(typed)
            picked = found.first { $0.address.map { ParsedAddress($0).same(want) } ?? false }
                ?? found.first { Self.contains($0, lat: m.lat, lon: m.lon) }
                ?? found.min { PropertyCaptureEngine.distance($0.lat, $0.lon, m.lat, m.lon) < PropertyCaptureEngine.distance($1.lat, $1.lon, m.lat, m.lon) }
            loadingBuildings = false
            let county = picked?.county ?? found.compactMap(\.county).first
            let state = picked?.state ?? found.compactMap(\.state).first
            let foundParcel = await Parcels.at(lat: m.lat, lon: m.lon, county: county, state: state)
            guard selectedMatch?.id == m.id else { return }
            parcel = foundParcel
            loadingParcel = false
        }
    }

    func pick(_ c: CLLocationCoordinate2D) {
        guard let b = buildings.first(where: { Self.contains($0, lat: c.latitude, lon: c.longitude) }) else { return }
        picked = b
        userPicked = true
    }

    static func contains(_ b: BuildingRecord, lat: Double, lon: Double) -> Bool {
        let pts = b.outline.map { GIS.toLocal(lat, lon, $0[0], $0[1]) }
        return Polygon.contains(pts, Vec2(0, 0))
    }

    var pickNote: String {
        if loadingBuildings { return "Loading building outlines…" }
        if buildings.isEmpty { return "No recorded building outlines here (outside the US?). The capture aims at the address point or the nearest OpenStreetMap building." }
        guard let p = picked else { return "Click the house to capture." }
        let name = p.address ?? "the highlighted building"
        if userPicked { return "Capturing \(name), picked on the map. Click another building to change it." }
        let want = ParsedAddress(address)
        if p.address.map({ ParsedAddress($0).same(want) }) == true { return "\(name) matches the address. Click another building if this isn't the house." }
        return "No building here is recorded as \(address.split(separator: ",").first ?? ""). Highlighted: \(name), nearest to the address point. Click the right house."
    }
}

struct BuildingPickMap: View {
    @ObservedObject var model: PropertyCaptureModel
    @State private var position: MapCameraPosition = .automatic

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            MapReader { proxy in
                Map(position: $position) {
                    if let parcel = model.parcel {
                        MapPolygon(coordinates: parcel.outline.map { CLLocationCoordinate2D(latitude: $0[0], longitude: $0[1]) })
                            .foregroundStyle(LandscapeLogicsStyle.accent.opacity(0.14))
                            .stroke(LandscapeLogicsStyle.accent, style: StrokeStyle(lineWidth: 2, dash: [5, 3]))
                    }
                    ForEach(Array(model.buildings.enumerated()), id: \.offset) { _, b in
                        let on = b == model.picked
                        MapPolygon(coordinates: b.outline.map { CLLocationCoordinate2D(latitude: $0[0], longitude: $0[1]) })
                            .foregroundStyle((on ? LandscapeLogicsStyle.accent : Color.white).opacity(on ? 0.4 : 0.12))
                            .stroke(on ? LandscapeLogicsStyle.accent : Color.white.opacity(0.8), lineWidth: on ? 2.5 : 1)
                        if let a = b.address, let n = ParsedAddress(a).number {
                            Annotation("", coordinate: CLLocationCoordinate2D(latitude: b.lat, longitude: b.lon), anchor: .center) {
                                Text(n).font(.caption2.weight(.bold)).foregroundStyle(.white)
                                    .padding(.horizontal, 3).background(.black.opacity(0.55), in: Capsule())
                                    .allowsHitTesting(false)
                            }
                        }
                    }
                    if let m = model.selectedMatch {
                        Annotation("Address point", coordinate: CLLocationCoordinate2D(latitude: m.lat, longitude: m.lon)) {
                            Circle().fill(LandscapeLogicsStyle.accentFill).frame(width: 9, height: 9)
                                .overlay(Circle().stroke(LandscapeLogicsStyle.onAccent, lineWidth: 1.5))
                                .allowsHitTesting(false)
                        }
                    }
                }
                .mapStyle(.imagery)
                .onTapGesture { p in if let c = proxy.convert(p, from: .local) { model.pick(c) } }
            }
            .frame(height: 260)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            if model.loadingParcel {
                Label("Looking for the parcel outline…", systemImage: "map")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Text(model.pickNote).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .onAppear(perform: recenter)
        .onChange(of: model.selection) { recenter() }
        .onChange(of: model.buildings) { recenter() }
        .onChange(of: model.parcel) { recenter() }
    }

    private func recenter() {
        guard let m = model.selectedMatch else { return }
        var points = model.buildings.flatMap { $0.outline }.map {
            SiteMapCoordinate(latitude: $0[0], longitude: $0[1])
        }
        if let parcel = model.parcel {
            points += parcel.outline.map { SiteMapCoordinate(latitude: $0[0], longitude: $0[1]) }
        }
        points.append(SiteMapCoordinate(latitude: m.lat, longitude: m.lon))
        if let bounds = SiteMapCoordinates.bounds(for: points, padding: 0.15, minimumSpan: 0.0015) {
            position = .region(MKCoordinateRegion(
                center: CLLocationCoordinate2D(latitude: bounds.center.latitude, longitude: bounds.center.longitude),
                span: MKCoordinateSpan(latitudeDelta: bounds.latitudeSpan, longitudeDelta: bounds.longitudeSpan)
            ))
        } else {
            position = .camera(MapCamera(centerCoordinate: CLLocationCoordinate2D(latitude: m.lat, longitude: m.lon), distance: 260))
        }
    }
}
