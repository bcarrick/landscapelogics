import LLTVCore
import SwiftUI

/// Interactive 2D Architectural Site Plan, 2.5D Isometric 3D Property Viewer,
/// and Aerial / Satellite Property Map (powered by `mapsKey` Cloud Function with Esri fallback)
/// paired with real SmartData Takeoff Legend & Zone Breakdown.
struct SitePlanViewerView: View {
    @Environment(TVAppStore.self) private var store
    let project: CloudProjectRecord

    @State private var viewerMode: ViewerMode = .plan2D
    @State private var zoomScale: CGFloat = 1.0
    @State private var panOffset: CGSize = .zero
    @State private var aerialZoom: Int = 19
    @State private var mapsKey: String?
    @State private var showLabels: Bool = true

    enum ViewerMode: String, CaseIterable {
        case plan2D = "2D Site Plan"
        case isometric3D = "3D Property View"
        case aerialMap = "Aerial Satellite"
    }

    private var doc: ProjectDocument? {
        store.loadedDocuments[project.id]
    }

    var body: some View {
        HStack(spacing: 32) {
            // Left: Interactive Canvas / Aerial Viewport
            VStack(spacing: 18) {
                HStack(spacing: 14) {
                    ForEach(ViewerMode.allCases, id: \.self) { m in
                        Button {
                            withAnimation(.spring(response: 0.35)) {
                                viewerMode = m
                                zoomScale = 1.0
                                panOffset = .zero
                            }
                        } label: {
                            Text(m.rawValue)
                                .font(.system(size: 19, weight: viewerMode == m ? .bold : .medium))
                                .foregroundStyle(viewerMode == m ? BotanicalTheme.botanicalInk : BotanicalTheme.textPrimary)
                                .padding(.horizontal, 22)
                                .padding(.vertical, 10)
                                .background(Capsule().fill(viewerMode == m ? BotanicalTheme.emerald : BotanicalTheme.surfaceRaised))
                        }
                        .buttonStyle(.plain)
                        .hoverEffect(.highlight)
                    }

                    Spacer()

                    if viewerMode == .aerialMap {
                        Button("Zoom Out") { aerialZoom = max(16, aerialZoom - 1) }
                            .buttonStyle(.bordered)
                        Button("Zoom In") { aerialZoom = min(21, aerialZoom + 1) }
                            .buttonStyle(.bordered)
                    } else {
                        Button(showLabels ? "Labels: ON" : "Labels: OFF") { showLabels.toggle() }
                            .buttonStyle(.bordered)
                        Button("−") { withAnimation(.spring()) { zoomScale = max(0.75, zoomScale - 0.25) } }
                            .buttonStyle(.bordered)
                        Button("Reset") {
                            withAnimation(.spring()) {
                                zoomScale = 1.0
                                panOffset = .zero
                            }
                        }
                        .buttonStyle(.bordered)
                        Button("+") { withAnimation(.spring()) { zoomScale = min(3.0, zoomScale + 0.25) } }
                            .buttonStyle(.bordered)
                    }
                }

                ZStack {
                    switch viewerMode {
                    case .plan2D:
                        if let doc {
                            SitePlanCanvasView(project: doc, catalog: store.catalog, isometric: false, showLabels: showLabels)
                                .scaleEffect(zoomScale)
                                .offset(panOffset)
                        } else {
                            loadingViewport
                        }
                    case .isometric3D:
                        if let doc {
                            SitePlanCanvasView(project: doc, catalog: store.catalog, isometric: true, showLabels: showLabels)
                                .scaleEffect(zoomScale)
                                .offset(panOffset)
                        } else {
                            loadingViewport
                        }
                    case .aerialMap:
                        aerialViewport
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(hex: "#16211A"))
                .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(BotanicalTheme.border, lineWidth: 1.5))
                .focusable()
                .onMoveCommand { dir in
                    let step: CGFloat = 90
                    withAnimation(.spring(response: 0.25)) {
                        switch dir {
                        case .left: panOffset.width += step
                        case .right: panOffset.width -= step
                        case .up: panOffset.height += step
                        case .down: panOffset.height -= step
                        @unknown default: break
                        }
                    }
                }
            }

            // Right: Takeoff Legend & Zone Breakdown
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    if let doc {
                        let takeoff = SmartDataCalculator.zoneTakeoff(doc, catalog: store.catalog)
                        let plants = SmartDataCalculator.plantSchedule(doc, catalog: store.catalog)

                        VStack(alignment: .leading, spacing: 14) {
                            Text("ZONE BREAKDOWN")
                                .font(.system(size: 16, weight: .bold))
                                .tracking(1.6)
                                .foregroundStyle(BotanicalTheme.lime)

                            takeoffRow("Lot Area", value: formatArea(takeoff.lotAreaSqFt), swatch: Color(hex: "#52794A"))
                            if takeoff.houseAreaSqFt > 0 {
                                takeoffRow("House Footprint", value: formatArea(takeoff.houseAreaSqFt), swatch: Color(hex: "#9BA7A2"))
                            }
                            if takeoff.hardscapeAreaSqFt > 0 {
                                takeoffRow("Patios & Hardscape", value: formatArea(takeoff.hardscapeAreaSqFt), swatch: Color(hex: "#C5A880"))
                            }
                            if takeoff.deckAreaSqFt > 0 {
                                takeoffRow("Wood Decks", value: formatArea(takeoff.deckAreaSqFt), swatch: Color(hex: "#9A704D"))
                            }
                            if takeoff.waterAreaSqFt > 0 {
                                takeoffRow("Pool & Water", value: formatArea(takeoff.waterAreaSqFt), swatch: Color(hex: "#33B5E5"))
                            }
                            if takeoff.plantingBedAreaSqFt > 0 {
                                takeoffRow("Planting Beds", value: formatArea(takeoff.plantingBedAreaSqFt), swatch: Color(hex: "#6B4E34"))
                            }
                            if takeoff.wallLinearFeet > 0 {
                                takeoffRow("Walls & Retaining", value: "\(Int(takeoff.wallLinearFeet.rounded())) LF", swatch: Color(hex: "#B5AFA6"))
                            }
                            if takeoff.fenceLinearFeet > 0 {
                                takeoffRow("Fencing", value: "\(Int(takeoff.fenceLinearFeet.rounded())) LF", swatch: Color(hex: "#D6B07A"))
                            }
                            takeoffRow("Plants & Trees", value: "\(takeoff.plantCount) specimens", swatch: BotanicalTheme.emerald)
                            if takeoff.lightFixtureCount > 0 {
                                takeoffRow("Landscape Lighting", value: "\(takeoff.lightFixtureCount) fixtures", swatch: BotanicalTheme.leafGold)
                            }
                        }
                        .padding(24)
                        .botanicalGlass(cornerRadius: 24)

                        if !plants.isEmpty {
                            VStack(alignment: .leading, spacing: 14) {
                                Text("PLANT TAKEOFF LEGEND")
                                    .font(.system(size: 16, weight: .bold))
                                    .tracking(1.6)
                                    .foregroundStyle(BotanicalTheme.sageAccent)
                                ForEach(plants.prefix(12)) { entry in
                                    HStack(spacing: 12) {
                                        Circle()
                                            .fill(Color(hex: entry.foliageHex))
                                            .frame(width: 20, height: 20)
                                            .overlay(Circle().strokeBorder(.white.opacity(0.45), lineWidth: 1))
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(entry.commonName)
                                                .font(.system(size: 19, weight: .semibold))
                                                .foregroundStyle(BotanicalTheme.textPrimary)
                                                .lineLimit(1)
                                            Text("\(entry.container)  ·  \(entry.sunLabel)")
                                                .font(.system(size: 16))
                                                .foregroundStyle(BotanicalTheme.textMuted)
                                        }
                                        Spacer()
                                        Text("×\(entry.count)")
                                            .font(.system(size: 20, weight: .bold, design: .monospaced))
                                            .foregroundStyle(BotanicalTheme.lime)
                                    }
                                }
                            }
                            .padding(24)
                            .botanicalGlass(cornerRadius: 24)
                        }
                    } else {
                        ProgressView("Downloading design chunks…")
                            .padding(32)
                            .botanicalGlass(cornerRadius: 24)
                    }
                }
            }
            .frame(width: 470)
        }
        .padding(.horizontal, BotanicalTheme.tvHorizontalPadding)
        .padding(.vertical, 24)
        .task(id: viewerMode) {
            if viewerMode == .aerialMap && mapsKey == nil {
                mapsKey = await store.fetchMapsKeyIfNeeded()
            }
        }
    }

    private var aerialViewport: some View {
        Group {
            if let lat = doc?.site.lat, let lon = doc?.site.lon,
               let url = CloudFunctionsClient.aerialSatelliteURL(lat: lat, lon: lon, zoom: aerialZoom, mapsKey: mapsKey) {
                ZStack(alignment: .bottomLeading) {
                    CachedProjectImageView(
                        dataURL: nil,
                        remoteURL: url,
                        rawData: nil,
                        authHeader: nil,
                        cacheKey: "aerial-\(project.id)-\(aerialZoom)-\(mapsKey != nil)",
                        maxPixelSize: 2560,
                        fallbackTitle: project.meta.displayAddress
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    HStack(spacing: 16) {
                        Label(
                            mapsKey != nil ? "Google Satellite (mapsKey)" : "Esri World Imagery Aerial",
                            systemImage: "globe.americas.fill"
                        )
                        Text(String(format: "%.5f, %.5f  ·  Zoom %d", lat, lon, aerialZoom))
                    }
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
                    .background(.black.opacity(0.68), in: Capsule())
                    .padding(24)
                }
            } else if let bg = doc?.background, !bg.image.isEmpty {
                CachedProjectImageView(
                    dataURL: bg.image,
                    remoteURL: nil,
                    rawData: nil,
                    authHeader: nil,
                    cacheKey: "bg-\(project.id)",
                    maxPixelSize: 2560,
                    fallbackTitle: project.meta.displayAddress
                )
            } else {
                VStack(spacing: 16) {
                    Image(systemName: "map.circle.fill")
                        .font(.system(size: 56))
                        .foregroundStyle(BotanicalTheme.sageAccent)
                    Text("No GPS Coordinates on This Property Yet")
                        .font(.system(size: 26, weight: .bold))
                        .foregroundStyle(BotanicalTheme.textPrimary)
                    Text("Run Property Capture on Web, Windows, or Mac to attach satellite imagery and parcel coordinates.")
                        .font(.system(size: 20))
                        .foregroundStyle(BotanicalTheme.textSecondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 640)
                }
            }
        }
    }

    private var loadingViewport: some View {
        VStack(spacing: 16) {
            ProgressView()
            Text("Loading site geometry from Firestore…")
                .font(.system(size: 22))
                .foregroundStyle(BotanicalTheme.textSecondary)
        }
    }

    private func takeoffRow(_ title: String, value: String, swatch: Color) -> some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 4)
                .fill(swatch)
                .frame(width: 16, height: 16)
            Text(title)
                .font(.system(size: 19))
                .foregroundStyle(BotanicalTheme.textSecondary)
            Spacer()
            Text(value)
                .font(.system(size: 20, weight: .bold, design: .monospaced))
                .foregroundStyle(BotanicalTheme.textPrimary)
        }
    }

    private func formatArea(_ sqFt: Double) -> String {
        if store.presentationPrefs.units == .metric {
            let m2 = sqFt * SmartDataCalculator.sqMetersPerSqFoot
            return String(format: "%.1f m²", m2)
        }
        return "\(Int(sqFt.rounded()).formatted()) sq ft"
    }
}

/// Pure SwiftUI high-DPI 2D Architectural Plan & 2.5D Isometric 3D Property Renderer.
struct SitePlanCanvasView: View {
    let project: ProjectDocument
    let catalog: NativeCatalog
    let isometric: Bool
    let showLabels: Bool

    var body: some View {
        Canvas { ctx, size in
            let site = project.site
            let pad: CGFloat = 56
            let availW = max(100, size.width - pad * 2)
            let availH = max(100, size.height - pad * 2)
            let spanW = max(8, site.width)
            let spanD = max(8, site.depth)
            let scale = min(availW / spanW, availH / spanD) * (isometric ? 0.72 : 0.94)
            let centerX = size.width * 0.5
            let centerY = size.height * 0.52
            let siteCenterX = site.x + site.width * 0.5
            let siteCenterY = site.y + site.depth * 0.5

            func projectPoint(_ wx: Double, _ wy: Double, elevation z: Double = 0) -> CGPoint {
                let dx = wx - siteCenterX
                let dy = wy - siteCenterY
                if isometric {
                    let isoX = (dx - dy) * 0.866
                    let isoY = (dx + dy) * 0.48 - z * 0.95
                    return CGPoint(x: centerX + isoX * scale, y: centerY - isoY * scale)
                } else {
                    return CGPoint(x: centerX + dx * scale, y: centerY - dy * scale)
                }
            }

            func polygonPath(_ pts: [PathPoint], elevation z: Double = 0, closed: Bool = true) -> Path {
                var p = Path()
                guard let first = pts.first else { return p }
                p.move(to: projectPoint(first.x, first.y, elevation: z))
                for pt in pts.dropFirst() {
                    p.addLine(to: projectPoint(pt.x, pt.y, elevation: z))
                }
                if closed { p.closeSubpath() }
                return p
            }

            // 1. Site Lawn Ground Plane
            let lotCorners = [
                PathPoint(x: site.x, y: site.y),
                PathPoint(x: site.x + site.width, y: site.y),
                PathPoint(x: site.x + site.width, y: site.y + site.depth),
                PathPoint(x: site.x, y: site.y + site.depth),
            ]
            ctx.fill(polygonPath(lotCorners), with: .color(Color(hex: "#2C422B")))
            ctx.stroke(polygonPath(lotCorners), with: .color(Color.white.opacity(0.22)), lineWidth: 1.5)

            // Subtle architectural grid
            let stepM = 3.048 // 10 ft
            var gx = site.x
            while gx <= site.x + site.width {
                var line = Path()
                line.move(to: projectPoint(gx, site.y))
                line.addLine(to: projectPoint(gx, site.y + site.depth))
                ctx.stroke(line, with: .color(.white.opacity(0.05)), lineWidth: 1)
                gx += stepM
            }

            // 2. Hardscapes, Lawns, Beds & Water Features
            for obj in project.objects where !obj.hidden && obj.type == "hardscape" {
                let path = polygonPath(obj.points)
                let fillColor: Color
                if obj.waterKind != nil {
                    fillColor = Color(hex: "#2598C9")
                } else if obj.kind == "lawn" {
                    fillColor = Color(hex: "#46703B")
                } else if obj.kind == "bed" {
                    fillColor = Color(hex: "#584231")
                } else if let matID = obj.materialID {
                    fillColor = Color(hex: catalog.materialColorHex(id: matID, tint: obj.materialTint))
                } else {
                    fillColor = Color(hex: "#B59C7A")
                }
                ctx.fill(path, with: .color(fillColor.opacity(0.92)))
                ctx.stroke(path, with: .color(.white.opacity(obj.waterKind != nil ? 0.65 : 0.28)), lineWidth: obj.copingEnabled ? 3 : 1.2)
            }

            // 3. Decks & Planters
            for obj in project.objects where !obj.hidden && (obj.type == "deck" || obj.type == "planter") {
                let z = isometric ? max(0.3, obj.height) : 0
                let basePath = polygonPath(obj.points, elevation: 0)
                let topPath = polygonPath(obj.points, elevation: z)
                let color = obj.type == "deck" ? Color(hex: "#9B6D48") : Color(hex: "#7A6A58")
                if isometric {
                    ctx.fill(basePath, with: .color(color.opacity(0.5)))
                }
                ctx.fill(topPath, with: .color(color))
                ctx.stroke(topPath, with: .color(.white.opacity(0.35)), lineWidth: 1.5)
            }

            // 4. Houses (with 2.5D roof extrusion in isometric mode)
            for obj in project.objects where !obj.hidden && obj.type == "house" {
                let h = max(3.0, obj.height)
                let base = polygonPath(obj.points, elevation: 0)
                let roof = polygonPath(obj.points, elevation: isometric ? h : 0)
                if isometric {
                    ctx.fill(base, with: .color(Color(hex: "#454D4A")))
                    // Extruded wall faces
                    for i in obj.points.indices {
                        let a = obj.points[i]
                        let b = obj.points[(i + 1) % obj.points.count]
                        var face = Path()
                        face.move(to: projectPoint(a.x, a.y, elevation: 0))
                        face.addLine(to: projectPoint(b.x, b.y, elevation: 0))
                        face.addLine(to: projectPoint(b.x, b.y, elevation: h))
                        face.addLine(to: projectPoint(a.x, a.y, elevation: h))
                        face.closeSubpath()
                        ctx.fill(face, with: .color(Color(hex: "#78827E").opacity(0.85)))
                        ctx.stroke(face, with: .color(.white.opacity(0.25)), lineWidth: 1)
                    }
                }
                ctx.fill(roof, with: .color(Color(hex: "#98A49F")))
                ctx.stroke(roof, with: .color(.white.opacity(0.65)), lineWidth: 2)
            }

            // 5. Walls, Fences, Pergolas & Outdoor Kitchens
            for obj in project.objects where !obj.hidden && ["wall", "pergola", "kitchen", "propertyLine"].contains(obj.type) {
                switch obj.type {
                case "propertyLine":
                    let path = polygonPath(obj.points, closed: obj.closed)
                    ctx.stroke(path, with: .color(Color(hex: "#E6661F")), style: StrokeStyle(lineWidth: 2.5, dash: [10, 6]))
                case "pergola":
                    let path = polygonPath(obj.points, elevation: isometric ? max(2.6, obj.height) : 0)
                    ctx.fill(path, with: .color(Color(hex: "#8F6642").opacity(0.55)))
                    ctx.stroke(path, with: .color(BotanicalTheme.leafGold.opacity(0.8)), lineWidth: 2)
                case "kitchen":
                    let path = polygonPath(obj.points, elevation: isometric ? 0.9 : 0, closed: false)
                    ctx.stroke(path, with: .color(Color(hex: "#D5CFC6")), lineWidth: 8)
                case "wall":
                    let path = polygonPath(obj.points, elevation: isometric ? max(0.8, obj.height) : 0, closed: obj.closed)
                    let c = obj.kind == "fence" ? Color(hex: "#D2A76E") : Color(hex: "#C5C2BC")
                    ctx.stroke(path, with: .color(c), lineWidth: obj.kind == "fence" ? 3 : 5)
                default:
                    break
                }
            }

            // 6. Plants & Trees (with botanical foliage circles & canopy shadows)
            for obj in project.objects where !obj.hidden && obj.type == "plant" {
                guard let px = obj.x, let py = obj.y else { continue }
                let def = obj.species.flatMap { catalog.plant($0) }
                let spread = (def?.spread ?? 1.8) * obj.scale * (obj.crownScale ?? 1.0)
                let radius = max(5, CGFloat(spread * 0.5) * scale)
                let groundPt = projectPoint(px, py, elevation: 0)
                let canopyPt = projectPoint(px, py, elevation: isometric ? (def?.height ?? 2.0) * 0.45 * obj.scale : 0)

                if isometric {
                    // Ground shadow + trunk line
                    let shadowRect = CGRect(x: groundPt.x - radius * 0.9, y: groundPt.y - radius * 0.5, width: radius * 1.8, height: radius)
                    ctx.fill(Path(ellipseIn: shadowRect), with: .color(.black.opacity(0.32)))
                    var trunk = Path()
                    trunk.move(to: groundPt)
                    trunk.addLine(to: canopyPt)
                    ctx.stroke(trunk, with: .color(Color(hex: "#6E523B")), lineWidth: 3)
                }

                let foliageColor = Color(hex: def?.foliage ?? "#4C7535")
                let canopyRect = CGRect(x: canopyPt.x - radius, y: canopyPt.y - radius, width: radius * 2, height: radius * 2)
                ctx.fill(Path(ellipseIn: canopyRect), with: .color(foliageColor.opacity(0.86)))
                ctx.stroke(Path(ellipseIn: canopyRect), with: .color(BotanicalTheme.lime.opacity(0.5)), lineWidth: 1.5)

                if let flowerHex = def?.flower {
                    let dot = CGRect(x: canopyPt.x - radius * 0.25, y: canopyPt.y - radius * 0.25, width: radius * 0.5, height: radius * 0.5)
                    ctx.fill(Path(ellipseIn: dot), with: .color(Color(hex: flowerHex).opacity(0.85)))
                }
            }

            // 7. Outdoor Living Items & Lighting
            for obj in project.objects where !obj.hidden && obj.type == "item" {
                guard let ix = obj.x, let iy = obj.y else { continue }
                let def = obj.itemID.flatMap { catalog.item($0) }
                let pt = projectPoint(ix, iy, elevation: isometric ? 0.5 : 0)
                let isLight = def?.isLight ?? false
                let r: CGFloat = isLight ? 6 : 8
                let rect = CGRect(x: pt.x - r, y: pt.y - r, width: r * 2, height: r * 2)
                ctx.fill(Path(ellipseIn: rect), with: .color(isLight ? BotanicalTheme.leafGold : Color(hex: def?.primaryColorHex ?? "#D5CFC4")))
            }

            // 8. North Arrow & Scale Indicator
            if showLabels {
                let arrowCenter = CGPoint(x: size.width - 66, y: 66)
                ctx.stroke(Path(ellipseIn: CGRect(x: arrowCenter.x - 24, y: arrowCenter.y - 24, width: 48, height: 48)), with: .color(.white.opacity(0.35)), lineWidth: 1.5)
                ctx.draw(Text("N").font(.system(size: 20, weight: .bold)).foregroundStyle(BotanicalTheme.lime), at: arrowCenter)
            }
        }
    }
}
