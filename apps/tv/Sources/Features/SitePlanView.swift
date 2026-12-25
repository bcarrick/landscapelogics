import SwiftUI
import UIKit

struct SitePlanView: View {
    @EnvironmentObject private var model: AppModel
    var project: LoadedProject
    @State private var satellite: UIImage?
    @State private var mapError: String?
    @State private var showMap = false
    @State private var zoom: CGFloat = 1

    var body: some View {
        HStack(alignment: .top, spacing: 28) {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Button(showMap ? "Show site plan" : "Aerial / satellite") { showMap.toggle() }
                    Button("Zoom in") { zoom = min(3, zoom + 0.2) }
                    Button("Zoom out") { zoom = max(0.6, zoom - 0.2) }
                }
                if showMap {
                    satellitePane
                } else {
                    SitePlanCanvas(project: project.json)
                        .scaleEffect(zoom)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color(hex: "#dfe8d8"), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                }
            }
            legend
                .frame(width: 420)
        }
        .task { await loadSatellite() }
    }

    private var satellitePane: some View {
        Group {
            if let satellite {
                Image(uiImage: satellite).resizable().scaledToFit()
            } else if let mapError {
                Text(mapError).foregroundStyle(.orange)
            } else {
                ProgressView("Loading satellite view…")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private var legend: some View {
        let objects = project.json["objects"] as? [[String: Any]] ?? []
        let plants = objects.filter { ($0["type"] as? String) == "plant" }
        let hardscape = objects.filter { ["hardscape", "deck", "path"].contains($0["type"] as? String ?? "") }
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Takeoff legend").font(.title2.weight(.bold))
                Text("\(plants.count) plants  ·  \(hardscape.count) hardscape areas")
                    .foregroundStyle(BrandTheme.mist)
                ForEach(Array(plants.prefix(18).enumerated()), id: \.offset) { _, plant in
                    let def = Catalog.shared.plant(plant["species"] as? String ?? plant["plantId"] as? String ?? "")
                    Text("• \(def?.common ?? (plant["name"] as? String ?? "Plant"))")
                }
                Divider()
                Text("Zones").font(.title3.weight(.semibold))
                ForEach(Array(hardscape.prefix(12).enumerated()), id: \.offset) { i, area in
                    Text("Zone \(i + 1): \(area["name"] as? String ?? area["kind"] as? String ?? "Hardscape")")
                }
            }
            .padding(20)
        }
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private func loadSatellite() async {
        guard let session = model.session else { return }
        let site = project.json["site"] as? [String: Any]
        guard let lat = site?["lat"] as? Double, let lon = site?["lon"] as? Double else {
            mapError = "This project has no map coordinates yet."
            return
        }
        do {
            let key = try await CloudFunctions.mapsKey(idToken: session.idToken, http: model.http)
            guard let url = model.satelliteURL(lat: lat, lon: lon, key: key) else { return }
            let (data, _) = try await URLSession.shared.data(from: url)
            satellite = downsample(data, maxPixel: 2560)
        } catch {
            mapError = error.localizedDescription
        }
    }
}

struct SitePlanCanvas: View {
    var project: [String: Any]

    var body: some View {
        Canvas { context, size in
            let site = project["site"] as? [String: Any] ?? [:]
            let width = CGFloat(site["width"] as? Double ?? 40)
            let depth = CGFloat(site["depth"] as? Double ?? 30)
            let sx = size.width / max(width, 1)
            let sy = size.height / max(depth, 1)
            let scale = min(sx, sy) * 0.9
            func pt(_ x: Double, _ y: Double) -> CGPoint {
                CGPoint(x: size.width / 2 + CGFloat(x) * scale, y: size.height / 2 - CGFloat(y) * scale)
            }
            let objects = project["objects"] as? [[String: Any]] ?? []
            for o in objects {
                let type = o["type"] as? String ?? ""
                if type == "plant" {
                    let x = o["x"] as? Double ?? 0
                    let y = o["y"] as? Double ?? 0
                    let p = pt(x, y)
                    let r: CGFloat = 8
                    context.fill(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)), with: .color(BrandTheme.emerald))
                } else if let points = o["points"] as? [[Double]], points.count >= 2 {
                    var path = Path()
                    path.move(to: pt(points[0][0], points[0][1]))
                    for p in points.dropFirst() where p.count >= 2 { path.addLine(to: pt(p[0], p[1])) }
                    if type == "propertyLine" { path.closeSubpath() }
                    context.stroke(path, with: .color(type == "propertyLine" ? BrandTheme.ink : BrandTheme.teal), lineWidth: 3)
                } else if let x = o["x"] as? Double, let y = o["y"] as? Double, let w = o["width"] as? Double, let d = o["depth"] as? Double {
                    let origin = pt(x - w / 2, y + d / 2)
                    let rect = CGRect(x: origin.x, y: origin.y, width: CGFloat(w) * scale, height: CGFloat(d) * scale)
                    context.fill(Path(rect), with: .color(BrandTheme.teal.opacity(0.35)))
                    context.stroke(Path(rect), with: .color(BrandTheme.ink), lineWidth: 2)
                }
            }
        }
        .padding(20)
    }
}
