import LLTVCore
import SwiftUI
import UIKit

/// Visual slide item aggregating project media, PhotoDesign renders, Property Capture shots,
/// saved cameras, Field visit photos, and newly generated TV AI concepts.
struct StudioGallerySlide: Identifiable, Hashable {
    let id: String
    let title: String
    let subtitle: String
    let badge: String
    let isBeforeSitePhoto: Bool
    let dataURL: String?
    let remoteURL: URL?
    let rawData: Data?
    let authHeader: String?
    let concept: GeneratedAIDesignConcept?

    func hash(into hasher: inout Hasher) { hasher.combine(id) }
    static func == (lhs: StudioGallerySlide, rhs: StudioGallerySlide) -> Bool { lhs.id == rhs.id }
}

/// Full-screen 4K AI Design Gallery, Interactive Before/After Wipe Comparator,
/// Side-by-Side Option A vs Option B Comparison, and 4K Zoom/Pan Inspector.
struct DesignShowcaseView: View {
    @Environment(TVAppStore.self) private var store
    let project: CloudProjectRecord

    @State private var viewMode: ShowcaseMode = .gallery
    @State private var selectedSlideIndex: Int = 0
    @State private var splitPosition: CGFloat = 0.5
    @State private var autoSweep: Bool = false
    @State private var zoomScale: CGFloat = 1.0
    @State private var panOffset: CGSize = .zero
    @State private var leftOptionIdx: Int = 0
    @State private var rightOptionIdx: Int = 1

    enum ShowcaseMode: String, CaseIterable {
        case gallery = "4K Gallery"
        case beforeAfter = "Before / After"
        case sideBySide = "Option A vs B"
        case inspect = "Zoom & Pan"
    }

    private var slides: [StudioGallerySlide] {
        var out: [StudioGallerySlide] = []
        let doc = store.loadedDocuments[project.id]
        let authHeader = store.session.map { "Firebase \($0.idToken)" }

        // 1. Newly generated On-TV AI concepts
        for concept in store.generatedConceptsByProject[project.id] ?? [] {
            out.append(StudioGallerySlide(
                id: "ai-\(concept.id)",
                title: concept.title,
                subtitle: "\(concept.styleName)  ·  \(concept.tier.label) Tier  ·  \(SmartDataCalculator.formatCurrency(concept.estimatedBudget))",
                badge: "AI DESIGN (\(concept.routeUsed.uppercased()))",
                isBeforeSitePhoto: false,
                dataURL: project.meta.thumb,
                remoteURL: nil,
                rawData: doc?.photoDesignImageData,
                authHeader: nil,
                concept: concept
            ))
        }

        // 2. Project Media from Firebase Storage (`users/{uid}/media/{projectId}`)
        if let uid = store.session?.uid {
            for item in (store.loadedMedia[project.id] ?? []).filter(\.isVisual) {
                let path = "users/\(uid)/media/\(project.id)/\(item.id)"
                let lower = item.name.lowercased()
                let isBefore = lower.contains("before") || lower.contains("site") || lower.contains("existing") || item.kind == .photo
                out.append(StudioGallerySlide(
                    id: "media-\(item.id)",
                    title: item.name,
                    subtitle: isBefore ? "Existing Site Photo" : "Landscape Render",
                    badge: isBefore ? "BEFORE" : "AI / 3D RENDER",
                    isBeforeSitePhoto: isBefore,
                    dataURL: nil,
                    remoteURL: StorageREST.objectURL(path, media: true),
                    rawData: nil,
                    authHeader: authHeader,
                    concept: nil
                ))
            }
        }

        // 3. PhotoDesign overlay base image
        if let photoData = doc?.photoDesignImageData {
            out.append(StudioGallerySlide(
                id: "photodesign-\(project.id)",
                title: doc?.photoDesignName ?? "Photo Design Render",
                subtitle: "Layered Photo Design",
                badge: "PHOTO DESIGN",
                isBeforeSitePhoto: false,
                dataURL: nil,
                remoteURL: nil,
                rawData: photoData,
                authHeader: nil,
                concept: nil
            ))
        }

        // 4. Saved camera views with thumbnails
        for cam in doc?.cameras ?? [] where cam.thumb != nil {
            out.append(StudioGallerySlide(
                id: "cam-\(cam.id)",
                title: cam.name,
                subtitle: "Saved Camera Perspective",
                badge: "3D VIEW",
                isBeforeSitePhoto: false,
                dataURL: cam.thumb,
                remoteURL: nil,
                rawData: nil,
                authHeader: nil,
                concept: nil
            ))
        }

        // 5. Project hero thumbnail
        if let thumb = project.meta.thumb, !thumb.isEmpty {
            out.append(StudioGallerySlide(
                id: "thumb-\(project.id)",
                title: project.meta.name,
                subtitle: project.meta.displayAddress.isEmpty ? "Design Preview" : project.meta.displayAddress,
                badge: "PROJECT RENDER",
                isBeforeSitePhoto: false,
                dataURL: thumb,
                remoteURL: nil,
                rawData: nil,
                authHeader: nil,
                concept: nil
            ))
        }

        // 6. Field Visit numbered site photos (great for Before comparator)
        for photo in store.loadedFieldPhotos[project.id] ?? [] {
            out.append(StudioGallerySlide(
                id: "fieldphoto-\(photo.id)",
                title: "Site Photo #\(photo.number)",
                subtitle: "Captured during Field Walk & Talk",
                badge: "BEFORE · FIELD",
                isBeforeSitePhoto: true,
                dataURL: nil,
                remoteURL: nil,
                rawData: photo.data,
                authHeader: nil,
                concept: nil
            ))
        }

        // 7. Property Capture cover aerial
        if let uid = store.session?.uid,
           let cap = store.captures.first(where: { $0.propertyIds.contains(project.id) || $0.propertyId == project.id }),
           !cap.coverFile.isEmpty,
           let path = StorageREST.captureFilePath(uid: uid, capture: cap, storageName: cap.coverFile) {
            out.append(StudioGallerySlide(
                id: "capture-\(cap.id)",
                title: "Property Capture Aerial",
                subtitle: cap.address,
                badge: "BEFORE · AERIAL",
                isBeforeSitePhoto: true,
                dataURL: nil,
                remoteURL: StorageREST.objectURL(path, media: true),
                rawData: nil,
                authHeader: authHeader,
                concept: nil
            ))
        }

        return out
    }

    private var beforeSlide: StudioGallerySlide? {
        slides.first(where: \.isBeforeSitePhoto) ?? slides.last
    }

    private var afterSlide: StudioGallerySlide? {
        slides.first(where: { !$0.isBeforeSitePhoto }) ?? slides.first
    }

    var body: some View {
        VStack(spacing: 24) {
            // Mode selector strip
            HStack(spacing: 16) {
                ForEach(ShowcaseMode.allCases, id: \.self) { m in
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            viewMode = m
                            zoomScale = 1.0
                            panOffset = .zero
                        }
                    } label: {
                        Text(m.rawValue)
                            .font(.system(size: 19, weight: viewMode == m ? .bold : .medium))
                            .foregroundStyle(viewMode == m ? BotanicalTheme.botanicalInk : BotanicalTheme.textPrimary)
                            .padding(.horizontal, 22)
                            .padding(.vertical, 10)
                            .background(Capsule().fill(viewMode == m ? BotanicalTheme.emerald : BotanicalTheme.surfaceRaised))
                    }
                    .buttonStyle(.plain)
                    .hoverEffect(.highlight)
                }

                Spacer()

                if viewMode == .beforeAfter {
                    HStack(spacing: 12) {
                        Button("◀ Scrub Left") { withAnimation(.spring()) { splitPosition = max(0.05, splitPosition - 0.12) } }
                            .buttonStyle(.bordered)
                        Button(autoSweep ? "Stop Sweep" : "Auto-Sweep") { autoSweep.toggle() }
                            .buttonStyle(.borderedProminent)
                            .tint(BotanicalTheme.emerald)
                        Button("Scrub Right ▶") { withAnimation(.spring()) { splitPosition = min(0.95, splitPosition + 0.12) } }
                            .buttonStyle(.bordered)
                    }
                } else if viewMode == .inspect {
                    HStack(spacing: 12) {
                        ForEach([1.0, 1.5, 2.0, 3.0], id: \.self) { level in
                            Button("\(String(format: "%.1f", level))×") {
                                withAnimation(.spring()) {
                                    zoomScale = level
                                    if level == 1.0 { panOffset = .zero }
                                }
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(zoomScale == level ? BotanicalTheme.lime : BotanicalTheme.surfaceRaised)
                        }
                    }
                }
            }
            .padding(.horizontal, BotanicalTheme.tvHorizontalPadding)
            .padding(.top, 20)

            switch viewMode {
            case .gallery:
                galleryContent
            case .beforeAfter:
                beforeAfterContent
            case .sideBySide:
                sideBySideContent
            case .inspect:
                zoomPanContent
            }
        }
        .task(id: autoSweep) {
            guard autoSweep else { return }
            var forward = true
            while !Task.isCancelled && autoSweep {
                withAnimation(.easeInOut(duration: 2.8)) {
                    splitPosition = forward ? 0.88 : 0.12
                }
                forward.toggle()
                try? await Task.sleep(for: .seconds(3.0))
            }
        }
    }

    // MARK: - 1. Full-Screen 4K Gallery

    private var galleryContent: some View {
        VStack(spacing: 22) {
            if slides.isEmpty {
                emptyGalleryState
            } else {
                let safeIdx = min(selectedSlideIndex, max(0, slides.count - 1))
                let current = slides[safeIdx]

                ZStack(alignment: .bottomLeading) {
                    slideVisual(current, maxPixel: 2560)
                        .frame(maxWidth: .infinity, maxHeight: 560)
                        .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 30, style: .continuous)
                                .strokeBorder(BotanicalTheme.border, lineWidth: 1.5)
                        )

                    // Subtle bottom caption bar
                    HStack(alignment: .bottom) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(current.badge)
                                .font(.system(size: 15, weight: .bold))
                                .tracking(1.6)
                                .foregroundStyle(BotanicalTheme.lime)
                            Text(current.title)
                                .font(.system(size: 34, weight: .bold))
                                .foregroundStyle(.white)
                            Text(current.subtitle)
                                .font(.system(size: 20))
                                .foregroundStyle(BotanicalTheme.textSecondary)
                        }
                        Spacer()
                        Text("\(safeIdx + 1) / \(slides.count)")
                            .font(.system(size: 20, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.85))
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                            .background(.black.opacity(0.55), in: Capsule())
                    }
                    .padding(32)
                    .background(
                        LinearGradient(colors: [.clear, .black.opacity(0.82)], startPoint: .top, endPoint: .bottom)
                            .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
                    )
                }
                .padding(.horizontal, BotanicalTheme.tvHorizontalPadding)

                // Filmstrip focus shelf
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 22) {
                        ForEach(Array(slides.enumerated()), id: \.element.id) { idx, slide in
                            Button {
                                withAnimation(.spring(response: 0.3)) {
                                    selectedSlideIndex = idx
                                }
                            } label: {
                                ZStack(alignment: .bottomLeading) {
                                    slideVisual(slide, maxPixel: 480)
                                        .frame(width: 260, height: 146)
                                        .clipped()
                                    Text(slide.title)
                                        .font(.system(size: 16, weight: .semibold))
                                        .foregroundStyle(.white)
                                        .lineLimit(1)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 6)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .background(.black.opacity(0.62))
                                }
                                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                                        .strokeBorder(idx == safeIdx ? BotanicalTheme.lime : .clear, lineWidth: 3)
                                )
                            }
                            .buttonStyle(.card)
                        }
                    }
                    .padding(.horizontal, BotanicalTheme.tvHorizontalPadding)
                    .padding(.vertical, 12)
                }
            }
        }
    }

    // MARK: - 2. Before / After Interactive Wipe Comparator

    private var beforeAfterContent: some View {
        VStack(spacing: 18) {
            GeometryReader { geo in
                ZStack {
                    if let after = afterSlide {
                        slideVisual(after, maxPixel: 2560)
                            .frame(width: geo.size.width, height: geo.size.height)
                            .clipped()
                    }
                    if let before = beforeSlide {
                        slideVisual(before, maxPixel: 2560)
                            .frame(width: geo.size.width, height: geo.size.height)
                            .clipped()
                            .mask(alignment: .leading) {
                                Rectangle().frame(width: geo.size.width * splitPosition)
                            }
                    }

                    // Divider handle
                    Rectangle()
                        .fill(BotanicalTheme.lime)
                        .frame(width: 4, height: geo.size.height)
                        .position(x: geo.size.width * splitPosition, y: geo.size.height * 0.5)
                        .shadow(color: .black.opacity(0.7), radius: 8)

                    Circle()
                        .fill(BotanicalTheme.lime)
                        .frame(width: 52, height: 52)
                        .overlay(
                            Image(systemName: "arrow.left.and.right")
                                .font(.system(size: 22, weight: .bold))
                                .foregroundStyle(BotanicalTheme.botanicalInk)
                        )
                        .position(x: geo.size.width * splitPosition, y: geo.size.height * 0.5)
                        .shadow(color: .black.opacity(0.55), radius: 12)

                    // Corner labels
                    HStack {
                        Text("EXISTING SITE")
                            .font(.system(size: 18, weight: .bold))
                            .tracking(1.5)
                            .foregroundStyle(.white)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 9)
                            .background(.black.opacity(0.65), in: Capsule())
                        Spacer()
                        Text("AI LANDSCAPE DESIGN")
                            .font(.system(size: 18, weight: .bold))
                            .tracking(1.5)
                            .foregroundStyle(BotanicalTheme.botanicalInk)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 9)
                            .background(BotanicalTheme.lime, in: Capsule())
                    }
                    .padding(28)
                    .frame(maxHeight: .infinity, alignment: .top)
                }
                .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 30, style: .continuous).strokeBorder(BotanicalTheme.border, lineWidth: 1.5))
            }
            .frame(maxHeight: 620)
            .padding(.horizontal, BotanicalTheme.tvHorizontalPadding)
            .focusable()
            .onMoveCommand { direction in
                withAnimation(.spring(response: 0.25)) {
                    switch direction {
                    case .left: splitPosition = max(0.05, splitPosition - 0.08)
                    case .right: splitPosition = min(0.95, splitPosition + 0.08)
                    default: break
                    }
                }
            }

            Text("Use Siri Remote Left / Right to wipe between Existing Site and AI Landscape Design")
                .font(.system(size: 19))
                .foregroundStyle(BotanicalTheme.textSecondary)
        }
    }

    // MARK: - 3. Side-by-Side Option A vs Option B Comparison

    private var sideBySideContent: some View {
        let options = store.siblingOptions(for: project)
        let leftRec = options.indices.contains(leftOptionIdx) ? options[leftOptionIdx] : project
        let rightRec = options.indices.contains(rightOptionIdx) ? options[rightOptionIdx] : (options.last ?? project)

        return VStack(spacing: 24) {
            HStack(spacing: 32) {
                optionCompareCard(title: "OPTION A", record: leftRec, onCycle: {
                    if !options.isEmpty { leftOptionIdx = (leftOptionIdx + 1) % options.count }
                })
                optionCompareCard(title: "OPTION B", record: rightRec, onCycle: {
                    if !options.isEmpty { rightOptionIdx = (rightOptionIdx + 1) % options.count }
                })
            }
            .padding(.horizontal, BotanicalTheme.tvHorizontalPadding)
            .padding(.bottom, 30)
        }
    }

    private func optionCompareCard(title: String, record: CloudProjectRecord, onCycle: @escaping () -> Void) -> some View {
        let meta = store.presentationFilter.visibleProjectMeta(record.meta)
        return VStack(alignment: .leading, spacing: 18) {
            HStack {
                Text(title)
                    .font(.system(size: 16, weight: .bold))
                    .tracking(1.6)
                    .foregroundStyle(BotanicalTheme.lime)
                if let tier = meta.tierLabel {
                    Text(tier.uppercased())
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(BotanicalTheme.leafGold)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(BotanicalTheme.leafGold.opacity(0.18), in: Capsule())
                }
                Spacer()
                Button("Switch Option", action: onCycle)
                    .buttonStyle(.bordered)
            }

            CachedProjectImageView(
                dataURL: meta.thumb,
                remoteURL: nil,
                rawData: nil,
                authHeader: nil,
                cacheKey: "cmp-\(record.id)-\(Int(record.modified))",
                maxPixelSize: 1200,
                fallbackTitle: meta.name
            )
            .frame(height: 360)
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))

            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(meta.name)
                        .font(.system(size: 28, weight: .bold))
                        .foregroundStyle(BotanicalTheme.textPrimary)
                        .lineLimit(1)
                    Text("\(meta.objects) design elements")
                        .font(.system(size: 19))
                        .foregroundStyle(BotanicalTheme.textSecondary)
                }
                Spacer()
                if let total = meta.estimateTotal, total > 0, store.presentationFilter.showsClientFacingTotals {
                    Text(SmartDataCalculator.formatCurrency(total))
                        .font(.system(size: 32, weight: .heavy))
                        .foregroundStyle(BotanicalTheme.lime)
                }
            }
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .botanicalGlass(cornerRadius: 28)
    }

    // MARK: - 4. Zoom & Pan 4K Inspector

    private var zoomPanContent: some View {
        let safeIdx = min(selectedSlideIndex, max(0, slides.count - 1))
        return VStack(spacing: 16) {
            if let current = slides.indices.contains(safeIdx) ? slides[safeIdx] : nil {
                slideVisual(current, maxPixel: 3840)
                    .scaleEffect(zoomScale)
                    .offset(panOffset)
                    .frame(maxWidth: .infinity, maxHeight: 610)
                    .clipped()
                    .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(BotanicalTheme.border, lineWidth: 1.5))
                    .padding(.horizontal, BotanicalTheme.tvHorizontalPadding)
                    .focusable()
                    .onMoveCommand { dir in
                        let step: CGFloat = 110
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
                Text("Select zoom level above, then use Siri Remote directional pad to pan across 4K render details")
                    .font(.system(size: 19))
                    .foregroundStyle(BotanicalTheme.textSecondary)
            } else {
                emptyGalleryState
            }
        }
    }

    @ViewBuilder
    private func slideVisual(_ slide: StudioGallerySlide, maxPixel: CGFloat) -> some View {
        if let concept = slide.concept {
            ZStack(alignment: .bottomLeading) {
                CachedProjectImageView(
                    dataURL: slide.dataURL,
                    remoteURL: slide.remoteURL,
                    rawData: slide.rawData,
                    authHeader: slide.authHeader,
                    cacheKey: slide.id,
                    maxPixelSize: maxPixel,
                    fallbackTitle: concept.title
                )
                LinearGradient(colors: [BotanicalTheme.botanicalInk.opacity(0.88), .clear], startPoint: .leading, endPoint: .trailing)
                VStack(alignment: .leading, spacing: 14) {
                    Text("\(concept.styleName.uppercased())  ·  \(concept.tier.label.uppercased()) TIER")
                        .font(.system(size: 16, weight: .bold))
                        .tracking(1.6)
                        .foregroundStyle(BotanicalTheme.lime)
                    Text(concept.title)
                        .font(.system(size: 38, weight: .bold))
                        .foregroundStyle(.white)
                    Text(concept.summary)
                        .font(.system(size: 21))
                        .foregroundStyle(BotanicalTheme.textPrimary.opacity(0.92))
                        .frame(maxWidth: 820, alignment: .leading)
                    HStack(spacing: 14) {
                        ForEach(concept.keyPlants.prefix(4), id: \.self) { plant in
                            Label(plant, systemImage: "leaf.fill")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(BotanicalTheme.lime)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(BotanicalTheme.botanicalInk.opacity(0.85), in: Capsule())
                        }
                    }
                    HStack(spacing: 14) {
                        ForEach(concept.scope.prefix(3), id: \.self) { item in
                            Label(item, systemImage: "checkmark.circle.fill")
                                .font(.system(size: 18))
                                .foregroundStyle(.white)
                        }
                    }
                }
                .padding(42)
            }
        } else {
            CachedProjectImageView(
                dataURL: slide.dataURL,
                remoteURL: slide.remoteURL,
                rawData: slide.rawData,
                authHeader: slide.authHeader,
                cacheKey: slide.id,
                maxPixelSize: maxPixel,
                fallbackTitle: slide.title
            )
        }
    }

    private var emptyGalleryState: some View {
        VStack(spacing: 20) {
            Image(systemName: "photo.on.rectangle.angled")
                .font(.system(size: 64))
                .foregroundStyle(BotanicalTheme.sageAccent)
            Text("No renders uploaded for this project yet")
                .font(.system(size: 30, weight: .bold))
                .foregroundStyle(BotanicalTheme.textPrimary)
            Text("Switch to Design with AI to generate a live landscape concept straight from this Apple TV, or upload renders from Studio.")
                .font(.system(size: 22))
                .foregroundStyle(BotanicalTheme.textSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 840)
        }
        .padding(60)
        .botanicalGlass(cornerRadius: 28)
    }
}

// MARK: - On-TV "Design with AI" Trigger (invokes live `designGenerate` Cloud Function)

struct TVDesignWithAIView: View {
    @Environment(TVAppStore.self) private var store
    let project: CloudProjectRecord
    let onGenerated: () -> Void

    @State private var selectedStyle: TVDesignStylePreset = TVDesignStylePreset.all[0]
    @State private var selectedTier: AITier = .better
    @State private var selectedPhotoIndex: Int = 0
    @State private var customBrief: String = ""
    @State private var isGenerating: Bool = false
    @State private var progressStage: Int = 0
    @State private var errorMessage: String?

    private let progressStages = [
        "Preparing site photo & Field walk-and-talk brief…",
        "Checking AI Routing (Gemini vs Local AI endpoint)…",
        "Invoking designGenerate Cloud Function on landscape-logics…",
        "Structuring planting palette, hardscape takeoff & gallery concept…",
    ]

    private var sitePhotos: [(label: String, data: Data)] {
        var list: [(String, Data)] = []
        for p in store.loadedFieldPhotos[project.id] ?? [] {
            list.append(("Field Site Photo #\(p.number)", p.data))
        }
        if let thumb = project.meta.thumb, let data = ProjectDocument.decodeDataURLOrBase64(thumb) {
            list.append(("Project Aerial / Preview", data))
        }
        return list
    }

    private var prefilledBrief: String {
        let doc = store.loadedDocuments[project.id]
        let client = store.client(for: project)
        let summaries = store.loadedFieldSummaries[project.id] ?? []
        let parts = [
            client?.requirements ?? "",
            doc?.requirementsText ?? "",
            summaries.first?.text ?? "",
        ].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        return parts.joined(separator: "\n\n")
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 34) {
                HStack {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Design with AI on Apple TV")
                            .font(.system(size: 42, weight: .bold))
                            .foregroundStyle(BotanicalTheme.textPrimary)
                        let route = store.aiRoutingPrefs.route(for: .designGenerate)
                        Text("Active route: \(route.route.label)  ·  Model: \(route.route == .gemini ? route.geminiModel : route.localModel)")
                            .font(.system(size: 20, weight: .medium))
                            .foregroundStyle(BotanicalTheme.sageAccent)
                    }
                    Spacer()
                    Button {
                        Task { await runGeneration() }
                    } label: {
                        Label(isGenerating ? "Generating…" : "Generate Landscape Concept", systemImage: "sparkles")
                            .font(.system(size: 24, weight: .bold))
                            .padding(.horizontal, 32)
                            .padding(.vertical, 16)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(BotanicalTheme.emerald)
                    .disabled(isGenerating)
                }

                if isGenerating {
                    VStack(alignment: .leading, spacing: 20) {
                        HStack(spacing: 18) {
                            ProgressView()
                                .scaleEffect(1.3)
                            Text(progressStages[min(progressStage, progressStages.count - 1)])
                                .font(.system(size: 26, weight: .semibold))
                                .foregroundStyle(BotanicalTheme.lime)
                        }
                        ProgressView(value: Double(progressStage + 1), total: Double(progressStages.count))
                            .tint(BotanicalTheme.lime)
                    }
                    .padding(32)
                    .botanicalGlass(cornerRadius: 24, tint: BotanicalTheme.botanicalInk)
                }

                if let errorMessage {
                    HStack(spacing: 14) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(BotanicalTheme.warningAmber)
                        Text(errorMessage)
                            .font(.system(size: 20))
                            .foregroundStyle(BotanicalTheme.warningAmber)
                    }
                    .padding(22)
                    .botanicalGlass(cornerRadius: 20, tint: Color(hex: "#2E2414"))
                }

                // 1. Style Preset Shelf
                VStack(alignment: .leading, spacing: 16) {
                    Text("1. CHOOSE STYLE PRESET")
                        .font(.system(size: 17, weight: .bold))
                        .tracking(1.6)
                        .foregroundStyle(BotanicalTheme.sageAccent)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 22) {
                            ForEach(TVDesignStylePreset.all) { preset in
                                let active = selectedStyle == preset
                                Button {
                                    selectedStyle = preset
                                } label: {
                                    VStack(alignment: .leading, spacing: 10) {
                                        Image(systemName: preset.symbol)
                                            .font(.system(size: 32, weight: .semibold))
                                            .foregroundStyle(Color(hex: preset.accentHex))
                                        Text(preset.name)
                                            .font(.system(size: 23, weight: .bold))
                                            .foregroundStyle(BotanicalTheme.textPrimary)
                                        Text(preset.subtitle)
                                            .font(.system(size: 17))
                                            .foregroundStyle(BotanicalTheme.textSecondary)
                                            .lineLimit(3)
                                    }
                                    .padding(24)
                                    .frame(width: 360, height: 195, alignment: .topLeading)
                                    .background(
                                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                                            .fill(active ? BotanicalTheme.accentFill.opacity(0.6) : BotanicalTheme.surfaceRaised.opacity(0.85))
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                                            .strokeBorder(active ? BotanicalTheme.lime : BotanicalTheme.border, lineWidth: active ? 3 : 1)
                                    )
                                }
                                .buttonStyle(.plain)
                                .hoverEffect(.highlight)
                            }
                        }
                        .padding(.vertical, 8)
                    }
                }

                // 2. Proposal Tier & Site Photo Picker
                HStack(alignment: .top, spacing: 36) {
                    VStack(alignment: .leading, spacing: 16) {
                        Text("2. TARGET PROPOSAL TIER")
                            .font(.system(size: 17, weight: .bold))
                            .tracking(1.6)
                            .foregroundStyle(BotanicalTheme.sageAccent)
                        HStack(spacing: 14) {
                            ForEach(AITier.allCases) { tier in
                                Button(tier.label) { selectedTier = tier }
                                    .buttonStyle(.borderedProminent)
                                    .tint(selectedTier == tier ? BotanicalTheme.lime : BotanicalTheme.surfaceRaised)
                            }
                        }

                        Text("3. SITE VISIT BRIEF & REQUIREMENTS")
                            .font(.system(size: 17, weight: .bold))
                            .tracking(1.6)
                            .foregroundStyle(BotanicalTheme.sageAccent)
                            .padding(.top, 12)

                        TextField("Add optional client direction (Siri Remote dictation supported)…", text: $customBrief)
                            .font(.system(size: 21))

                        if !prefilledBrief.isEmpty {
                            Text(prefilledBrief)
                                .font(.system(size: 18))
                                .foregroundStyle(BotanicalTheme.textSecondary)
                                .lineLimit(6)
                                .padding(20)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .botanicalGlass(cornerRadius: 18)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)

                    VStack(alignment: .leading, spacing: 16) {
                        Text("4. REFERENCE SITE PHOTO")
                            .font(.system(size: 17, weight: .bold))
                            .tracking(1.6)
                            .foregroundStyle(BotanicalTheme.sageAccent)

                        if sitePhotos.isEmpty {
                            Text("Using property context & Field brief (no site photo attached yet).")
                                .font(.system(size: 19))
                                .foregroundStyle(BotanicalTheme.textMuted)
                                .padding(24)
                                .botanicalGlass(cornerRadius: 20)
                        } else {
                            let safeIdx = min(selectedPhotoIndex, sitePhotos.count - 1)
                            if let uiImg = TVImageCache.downsample(data: sitePhotos[safeIdx].data, maxPixelSize: 900) {
                                Image(uiImage: uiImg)
                                    .resizable()
                                    .aspectRatio(contentMode: .fill)
                                    .frame(width: 480, height: 270)
                                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                            }
                            HStack {
                                Text(sitePhotos[safeIdx].label)
                                    .font(.system(size: 19, weight: .semibold))
                                    .foregroundStyle(BotanicalTheme.textPrimary)
                                Spacer()
                                if sitePhotos.count > 1 {
                                    Button("Next Photo") {
                                        selectedPhotoIndex = (selectedPhotoIndex + 1) % sitePhotos.count
                                    }
                                    .buttonStyle(.bordered)
                                }
                            }
                        }
                    }
                    .frame(width: 500, alignment: .topLeading)
                }
            }
            .padding(.horizontal, BotanicalTheme.tvHorizontalPadding)
            .padding(.vertical, 32)
        }
    }

    private func runGeneration() async {
        isGenerating = true
        errorMessage = nil
        progressStage = 0

        let ticker = Task {
            for stage in 1..<progressStages.count {
                try? await Task.sleep(for: .seconds(2.2))
                if !Task.isCancelled {
                    progressStage = stage
                }
            }
        }
        defer {
            ticker.cancel()
            isGenerating = false
        }

        let briefText = [prefilledBrief, customBrief]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n\n")

        let photoData: Data? = sitePhotos.indices.contains(selectedPhotoIndex) ? sitePhotos[selectedPhotoIndex].data : nil

        do {
            _ = try await store.runDesignWithAI(
                project: project,
                brief: briefText,
                style: selectedStyle,
                tier: selectedTier,
                sitePhotoJPEG: photoData
            )
            onGenerated()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
