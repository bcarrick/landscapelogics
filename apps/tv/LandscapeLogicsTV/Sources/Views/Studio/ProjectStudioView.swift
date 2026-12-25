import LLTVCore
import SwiftUI

/// Flagship 10-foot Project Studio & Client Showroom container.
struct ProjectStudioView: View {
    @Environment(TVAppStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    let project: CloudProjectRecord
    @State private var mode: StudioMode = .showcase
    @State private var isLoadingDetails = true

    enum StudioMode: String, CaseIterable, Identifiable {
        case showcase = "AI Showcase"
        case sitePlan = "Site Plan & Map"
        case fieldBrief = "Field Briefs"
        case proposal = "Proposals & QR"
        case designAI = "Design with AI"

        var id: String { rawValue }
        var icon: String {
            switch self {
            case .showcase: "photo.stack.fill"
            case .sitePlan: "map.fill"
            case .fieldBrief: "list.bullet.rectangle.portrait.fill"
            case .proposal: "dollarsign.square.fill"
            case .designAI: "sparkles"
            }
        }
    }

    private var visibleMeta: ProjectMeta {
        store.presentationFilter.visibleProjectMeta(project.meta)
    }

    private var availableModes: [StudioMode] {
        var modes: [StudioMode] = [.showcase, .sitePlan, .fieldBrief, .proposal]
        if store.featureFlags.isOn(.assistants) && !store.isClientPresentationMode {
            modes.append(.designAI)
        } else if store.featureFlags.isOn(.assistants) {
            modes.append(.designAI)
        }
        return modes
    }

    var body: some View {
        VStack(spacing: 0) {
            studioTopBar

            ZStack {
                BotanicalTheme.background.ignoresSafeArea()

                switch mode {
                case .showcase:
                    DesignShowcaseView(project: project)
                case .sitePlan:
                    SitePlanViewerView(project: project)
                case .fieldBrief:
                    FieldBriefSplitView(project: project)
                case .proposal:
                    ProposalShowroomView(project: project)
                case .designAI:
                    TVDesignWithAIView(project: project) {
                        mode = .showcase
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(BotanicalTheme.background.ignoresSafeArea())
        .task(id: project.id) {
            isLoadingDetails = true
            await store.loadProjectDetails(project)
            isLoadingDetails = false
        }
        .onPlayPauseCommand {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                store.isClientPresentationMode.toggle()
            }
        }
    }

    private var studioTopBar: some View {
        VStack(spacing: 14) {
            HStack(spacing: 22) {
                Button {
                    store.activeStudioProject = nil
                    dismiss()
                } label: {
                    Label("Home", systemImage: "chevron.left")
                        .font(.system(size: 20, weight: .semibold))
                }
                .buttonStyle(.bordered)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 14) {
                        Text(visibleMeta.name)
                            .font(.system(size: 32, weight: .bold))
                            .foregroundStyle(BotanicalTheme.textPrimary)
                            .lineLimit(1)
                        if store.presentationFilter.showsLeadPipelineChrome {
                            StagePill(stage: visibleMeta.stage)
                        }
                        if isLoadingDetails {
                            ProgressView()
                                .scaleEffect(0.75)
                        }
                    }
                    Text([visibleMeta.displayClient, visibleMeta.displayAddress].filter { !$0.isEmpty }.joined(separator: "  ·  "))
                        .font(.system(size: 19))
                        .foregroundStyle(BotanicalTheme.textSecondary)
                        .lineLimit(1)
                }

                Spacer()

                // One-Click Client Presentation Mode toggle
                Button {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                        store.isClientPresentationMode.toggle()
                    }
                } label: {
                    Label(
                        store.isClientPresentationMode ? "Client Presentation: ON" : "Client Presentation",
                        systemImage: store.isClientPresentationMode ? "sparkles.tv.fill" : "tv"
                    )
                    .font(.system(size: 20, weight: .bold))
                    .padding(.horizontal, 22)
                    .padding(.vertical, 12)
                }
                .buttonStyle(.borderedProminent)
                .tint(store.isClientPresentationMode ? BotanicalTheme.emerald : BotanicalTheme.surfaceRaised)
            }

            HStack(spacing: 14) {
                ForEach(availableModes) { item in
                    let active = mode == item
                    Button {
                        withAnimation(.easeInOut(duration: 0.22)) {
                            mode = item
                        }
                    } label: {
                        Label(item.rawValue, systemImage: item.icon)
                            .font(.system(size: 20, weight: active ? .bold : .medium))
                            .foregroundStyle(active ? BotanicalTheme.botanicalInk : BotanicalTheme.textPrimary)
                            .padding(.horizontal, 24)
                            .padding(.vertical, 12)
                            .background(
                                Capsule().fill(active ? BotanicalTheme.lime : BotanicalTheme.surfaceRaised.opacity(0.8))
                            )
                    }
                    .buttonStyle(.plain)
                    .hoverEffect(.highlight)
                }
                Spacer()
                if store.isClientPresentationMode {
                    HStack(spacing: 8) {
                        Circle().fill(BotanicalTheme.approvalMint).frame(width: 10, height: 10)
                        Text("Internal margins & private notes hidden")
                            .font(.system(size: 17, weight: .medium))
                            .foregroundStyle(BotanicalTheme.approvalMint)
                    }
                }
            }
        }
        .padding(.horizontal, BotanicalTheme.tvHorizontalPadding)
        .padding(.vertical, 24)
        .background(BotanicalTheme.canvas)
        .overlay(alignment: .bottom) {
            Rectangle().fill(BotanicalTheme.border).frame(height: 1)
        }
    }
}
