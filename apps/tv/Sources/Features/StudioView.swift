import SwiftUI

struct StudioView: View {
    @EnvironmentObject private var model: AppModel
    var project: LoadedProject
    @State private var pane: Pane = .gallery

    enum Pane: String, CaseIterable, Identifiable {
        case gallery, compare, plan, brief, proposals, designAI
        var id: String { rawValue }
        var title: String {
            switch self {
            case .gallery: "Showcase"
            case .compare: "Before / After"
            case .plan: "Site Plan"
            case .brief: "Field Brief"
            case .proposals: "Proposal"
            case .designAI: "Design with AI"
            }
        }
    }

    var chrome: PresentationFilter.StudioChrome {
        PresentationFilter.chrome(presentationMode: model.presentationMode)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            header
            paneBar
            Group {
                switch pane {
                case .gallery: GalleryView(project: project)
                case .compare: BeforeAfterView(project: project)
                case .plan: SitePlanView(project: project)
                case .brief: FieldBriefView(project: project)
                case .proposals: ProposalsView(project: project)
                case .designAI: DesignWithAIView(project: project)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(.horizontal, 70)
        .padding(.vertical, 36)
        .onExitCommand { model.selectedProject = nil }
    }

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 6) {
                Text(project.record.meta.name).font(.largeTitle.weight(.bold))
                if chrome.showPipeline {
                    Text("\(project.record.meta.status.label)  ·  \(project.client?.name ?? project.record.meta.client ?? "")")
                        .foregroundStyle(BrandTheme.mist)
                } else {
                    Text(project.client?.name ?? project.record.meta.client ?? "Client presentation")
                        .foregroundStyle(BrandTheme.mist)
                }
            }
            Spacer()
            Toggle("Client Presentation Mode", isOn: $model.presentationMode)
                .toggleStyle(.button)
            Button("Home") { model.selectedProject = nil }
        }
    }

    private var paneBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 14) {
                ForEach(visiblePanes) { item in
                    Button(item.title) { pane = item }
                        .padding(.horizontal, 18)
                        .padding(.vertical, 10)
                        .background(pane == item ? BrandTheme.lime : Color.white.opacity(0.08), in: Capsule())
                        .foregroundStyle(pane == item ? BrandTheme.ink : .white)
                        .buttonStyle(FocusCardButtonStyle())
                }
            }
        }
    }

    private var visiblePanes: [Pane] {
        var items: [Pane] = [.gallery, .compare, .plan, .brief, .proposals]
        if !model.presentationMode { items.append(.designAI) }
        return items
    }
}
