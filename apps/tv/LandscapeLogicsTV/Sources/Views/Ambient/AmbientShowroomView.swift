import LLTVCore
import SwiftUI
import UIKit

/// Dedicated Full-Screen 4K Ken Burns Showroom / Screensaver Mode
/// cycling smoothly through favorite/completed AI landscape renders and active projects.
struct AmbientShowroomView: View {
    @Environment(TVAppStore.self) private var store

    @State private var currentIndex: Int = 0
    @State private var isPlaying: Bool = true
    @State private var kenBurnsExpanded: Bool = false
    @State private var showHUD: Bool = true

    private struct AmbientSlide: Identifiable {
        let id: String
        let project: CloudProjectRecord
        let title: String
        let location: String
        let stageLabel: String
        let thumbDataURL: String?
    }

    private var slides: [AmbientSlide] {
        let preferred = store.projects.filter {
            $0.meta.stage == .approved || $0.meta.stage == .completed || $0.meta.thumb != nil
        }
        let source = preferred.isEmpty ? store.projects : preferred
        return source.map { record in
            AmbientSlide(
                id: record.id,
                project: record,
                title: record.meta.name,
                location: record.meta.displayAddress.isEmpty ? record.meta.displayClient : record.meta.displayAddress,
                stageLabel: record.meta.stage.label,
                thumbDataURL: record.meta.thumb
            )
        }
    }

    var body: some View {
        ZStack {
            BotanicalTheme.ambientBackdrop.ignoresSafeArea()

            if slides.isEmpty {
                emptyAmbientState
            } else {
                let safeIdx = currentIndex % slides.count
                let slide = slides[safeIdx]

                // Full-bleed Ken Burns layer
                CachedProjectImageView(
                    dataURL: slide.thumbDataURL,
                    remoteURL: nil,
                    rawData: nil,
                    authHeader: nil,
                    cacheKey: "ambient-\(slide.id)",
                    maxPixelSize: 3840,
                    fallbackTitle: slide.title
                )
                .id(slide.id)
                .scaleEffect(kenBurnsExpanded ? 1.12 : 1.0)
                .offset(x: kenBurnsExpanded ? -24 : 18, y: kenBurnsExpanded ? -14 : 10)
                .animation(.easeInOut(duration: store.presentationPrefs.ambientSlideSeconds + 1.5), value: kenBurnsExpanded)
                .transition(.opacity.animation(.easeInOut(duration: 1.2)))
                .ignoresSafeArea()

                // Cinematic vignette scrim
                LinearGradient(
                    stops: [
                        .init(color: .black.opacity(0.28), location: 0.0),
                        .init(color: .clear, location: 0.35),
                        .init(color: .black.opacity(0.78), location: 1.0),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea()

                // Floating subtle showroom branding & project caption
                if store.presentationPrefs.ambientShowCaptions {
                    VStack {
                        HStack {
                            HStack(spacing: 14) {
                                BrandMarkView(size: 46)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("LANDSCAPE LOGICS")
                                        .font(.system(size: 16, weight: .bold))
                                        .tracking(2.2)
                                        .foregroundStyle(.white.opacity(0.92))
                                    Text("4K SHOWROOM")
                                        .font(.system(size: 13, weight: .semibold))
                                        .tracking(1.6)
                                        .foregroundStyle(BotanicalTheme.lime)
                                }
                            }
                            .padding(.horizontal, 22)
                            .padding(.vertical, 14)
                            .botanicalGlass(cornerRadius: 20, tint: .black)

                            Spacer()

                            if showHUD {
                                HStack(spacing: 14) {
                                    Button(isPlaying ? "Pause" : "Resume") { isPlaying.toggle() }
                                        .buttonStyle(.bordered)
                                    Button("Open Project") {
                                        store.activeStudioProject = slide.project
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .tint(BotanicalTheme.emerald)
                                }
                            }
                        }

                        Spacer()

                        HStack(alignment: .bottom) {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(slide.stageLabel.uppercased())
                                    .font(.system(size: 15, weight: .bold))
                                    .tracking(1.8)
                                    .foregroundStyle(BotanicalTheme.lime)
                                Text(slide.title)
                                    .font(.system(size: 48, weight: .bold))
                                    .foregroundStyle(.white)
                                Text(slide.location)
                                    .font(.system(size: 23, weight: .medium))
                                    .foregroundStyle(BotanicalTheme.textSecondary)
                            }
                            Spacer()
                            Text("\(safeIdx + 1) / \(slides.count)")
                                .font(.system(size: 20, weight: .semibold, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.75))
                        }
                        .padding(32)
                        .botanicalGlass(cornerRadius: 28, tint: .black)
                    }
                    .padding(.horizontal, BotanicalTheme.tvHorizontalPadding)
                    .padding(.vertical, BotanicalTheme.tvVerticalPadding)
                }
            }
        }
        .focusable()
        .onPlayPauseCommand {
            isPlaying.toggle()
        }
        .onMoveCommand { dir in
            guard !slides.isEmpty else { return }
            switch dir {
            case .right:
                advance(by: 1)
            case .left:
                advance(by: -1)
            default:
                showHUD.toggle()
            }
        }
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            kenBurnsExpanded = true
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
        }
        .task(id: "\(isPlaying)|\(slides.count)|\(store.presentationPrefs.ambientSlideSeconds)") {
            guard isPlaying, slides.count > 1 else { return }
            while !Task.isCancelled && isPlaying {
                try? await Task.sleep(for: .seconds(max(4, store.presentationPrefs.ambientSlideSeconds)))
                if Task.isCancelled || !isPlaying { break }
                advance(by: 1)
            }
        }
    }

    private func advance(by delta: Int) {
        guard !slides.isEmpty else { return }
        withAnimation(.easeInOut(duration: 1.0)) {
            currentIndex = (currentIndex + delta + slides.count) % slides.count
        }
        kenBurnsExpanded = false
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(80))
            kenBurnsExpanded = true
        }
    }

    private var emptyAmbientState: some View {
        VStack(spacing: 24) {
            BrandMarkView(size: 112)
            Text("Ambient 4K Showroom")
                .font(.system(size: 48, weight: .bold))
                .foregroundStyle(.white)
            Text("Completed projects and AI landscape renders synced to your Landscape Logics account will cycle smoothly here.")
                .font(.system(size: 24))
                .foregroundStyle(BotanicalTheme.textSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 820)
        }
        .padding(60)
    }
}
