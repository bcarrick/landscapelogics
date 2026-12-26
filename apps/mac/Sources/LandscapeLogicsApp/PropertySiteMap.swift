// Satellite context for the property's real location and closed property lines.

import LandscapeLogicsCore
import MapKit
import SwiftUI

struct PropertySiteMap: View {
    let project: Project
    @State private var position: MapCameraPosition = .automatic

    private var anchor: SiteMapCoordinate? {
        guard let lat = project.site.lat, let lon = project.site.lon else { return nil }
        return SiteMapCoordinate(latitude: lat, longitude: lon)
    }

    private var outlines: [[SiteMapCoordinate]] {
        SiteMapCoordinates.propertyOutlines(in: project)
    }

    private var address: String {
        let address = project.info.address.isEmpty ? project.site.address : project.info.address
        return address.isEmpty ? "Property address" : address
    }

    var body: some View {
        Map(position: $position) {
            ForEach(Array(outlines.enumerated()), id: \.offset) { _, outline in
                MapPolygon(coordinates: outline.map(clLocation))
                    .foregroundStyle(LandscapeLogicsStyle.accent.opacity(0.18))
                    .stroke(LandscapeLogicsStyle.accent, lineWidth: 2)
            }
            if let anchor {
                Annotation(address, coordinate: clLocation(anchor), anchor: .bottom) {
                    VStack(spacing: 3) {
                        Text("Property").font(.caption2.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5).padding(.vertical, 2)
                            .background(LandscapeLogicsStyle.accentFill.opacity(0.94), in: Capsule())
                            .lineLimit(1)
                        Image(systemName: "mappin.circle.fill")
                            .font(.title2)
                            .foregroundStyle(LandscapeLogicsStyle.accent, LandscapeLogicsStyle.onAccent)
                    }
                    .shadow(radius: 2)
                    .allowsHitTesting(false)
                }
            }
        }
        .mapStyle(.imagery)
        .mapControlVisibility(.visible)
        .frame(height: 230)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .accessibilityLabel("Satellite map of \(address)")
        .onAppear(perform: fit)
        .onChange(of: project) { fit() }
    }

    private func fit() {
        var points = outlines.flatMap { $0 }
        if let anchor { points.append(anchor) }
        guard let bounds = SiteMapCoordinates.bounds(for: points) else {
            position = .automatic
            return
        }
        position = .region(MKCoordinateRegion(
            center: clLocation(bounds.center),
            span: MKCoordinateSpan(latitudeDelta: bounds.latitudeSpan, longitudeDelta: bounds.longitudeSpan)
        ))
    }

    private func clLocation(_ point: SiteMapCoordinate) -> CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: point.latitude, longitude: point.longitude)
    }
}
