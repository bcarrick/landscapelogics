import SwiftUI
import UIKit

struct ProjectStudioView: View {
    @EnvironmentObject private var store: TVStore
    let initialProject: TVProject
    @State private var project: TVProject
    @State private var section: StudioSection = .showcase

    init(project: TVProject) {
        initialProject = project
        _project = State(initialValue: project)
    }

    enum StudioSection: String, CaseIterable, Identifiable {
        case showcase = "Design Showcase", comparison = "Before / After", brief = "Field Brief",
             proposal = "Proposal", sitePlan = "Site Plan", generate = "Design with AI"
        var id: String { rawValue }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 30) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(project.name).font(.largeTitle.weight(.bold))
                    if !store.presentationMode {
                        Text(project.clientName + (project.address.isEmpty ? "" : " · \(project.address)"))
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if store.presentationMode {
                    Label("Client Presentation", systemImage: "sparkles.rectangle.stack")
                        .foregroundStyle(Color.llLime).font(.headline)
                }
                Toggle("Presentation Mode", isOn: Binding(get: { store.presentationMode }, set: store.togglePresentation))
            }
            .padding(.horizontal, 70).padding(.vertical, 28)

            HStack(spacing: 16) {
                ForEach(store.presentationMode ? [StudioSection.showcase, .comparison, .proposal, .sitePlan] : StudioSection.allCases) { item in
                    Button {
                        withAnimation(.spring) { section = item }
                    } label: {
                        Text(item.rawValue)
                            .padding(.horizontal, 24).padding(.vertical, 14)
                            .background(section == item ? Color.llEmerald : Color.white.opacity(0.08), in: Capsule())
                    }
                    .buttonStyle(.plain).hoverEffect(.highlight)
                }
            }
            .padding(.bottom, 22)

            Group {
                switch section {
                case .showcase: DesignGallery(project: project)
                case .comparison: BeforeAfterView(project: project)
                case .brief: FieldBriefView(project: project)
                case .proposal: ProposalView(project: project)
                case .sitePlan: SitePlanView(project: project)
                case .generate: AIDesignView(project: project)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(.easeInOut(duration: 0.25), value: section)
        }
        .task { project = await store.loadDetails(for: initialProject) }
        .background(BotanicalBackground())
    }
}

struct DesignGallery: View {
    @EnvironmentObject private var store: TVStore
    let project: TVProject
    @State private var index = 0
    @State private var scale: CGFloat = 1
    @State private var offset = CGSize.zero
    @State private var fullScreen = true

    private var images: [MediaAsset] { project.media.filter(\.isImage) }

    var body: some View {
        GeometryReader { geometry in
            if images.isEmpty {
                emptyState
            } else {
                ZStack(alignment: .bottom) {
                    RemoteImage(url: images[index].url, token: store.session?.idToken)
                        .scaleEffect(scale)
                        .offset(offset)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .clipShape(RoundedRectangle(cornerRadius: 30))
                        .animation(.spring(response: 0.32), value: index)
                    VStack(alignment: .leading, spacing: 8) {
                        Text(images[index].name).font(.title2.weight(.semibold))
                        Text("\(index + 1) of \(images.count) · Use left and right to scrub · Play/Pause to reset zoom")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(34)
                    .background(LinearGradient(colors: [.clear, .black.opacity(0.8)], startPoint: .top, endPoint: .bottom))
                }
                .frame(width: fullScreen ? geometry.size.width : geometry.size.width - 150,
                       height: fullScreen ? geometry.size.height : geometry.size.height - 80)
                .focusable()
                .onMoveCommand { direction in
                    switch direction {
                    case .left: index = max(0, index - 1)
                    case .right: index = min(images.count - 1, index + 1)
                    case .up: scale = min(3, scale + 0.25)
                    case .down: scale = max(1, scale - 0.25)
                    @unknown default: break
                    }
                    if scale == 1 { offset = .zero }
                }
                .onPlayPauseCommand { withAnimation(.spring) { scale = scale > 1 ? 1 : 1.8 } }
            }
        }
        .padding(.horizontal, 40)
    }

    private var emptyState: some View {
        VStack(spacing: 20) {
            Image(systemName: "photo.on.rectangle.angled").font(.system(size: 100)).foregroundStyle(Color.llEmerald)
            Text("No project imagery has synced yet").font(.title)
            Text("Renders and site photos created on web, Windows, Mac, or Field appear here automatically.")
                .foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 900)
        }
    }
}

struct BeforeAfterView: View {
    @EnvironmentObject private var store: TVStore
    let project: TVProject
    @State private var wipe: CGFloat = 0.5
    @State private var playing = false
    private var before: MediaAsset? { project.media.first(where: \.isBefore) ?? project.media.filter(\.isImage).last }
    private var after: MediaAsset? { project.media.first(where: \.isRender) ?? project.media.filter(\.isImage).first }

    var body: some View {
        Group {
            if let before, let after {
                GeometryReader { geometry in
                    ZStack {
                        RemoteImage(url: before.url, token: store.session?.idToken)
                        RemoteImage(url: after.url, token: store.session?.idToken)
                            .mask(alignment: .leading) { Rectangle().frame(width: geometry.size.width * wipe) }
                        Rectangle().fill(.white).frame(width: 4).offset(x: (wipe - 0.5) * geometry.size.width)
                        Circle().fill(.white).frame(width: 54, height: 54)
                            .overlay(Image(systemName: "arrow.left.and.right").foregroundStyle(Color.llInk))
                            .offset(x: (wipe - 0.5) * geometry.size.width)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 30))
                    .overlay(alignment: .topLeading) { comparisonLabel("BEFORE", at: 34) }
                    .overlay(alignment: .topTrailing) { comparisonLabel("AI DESIGN", at: -34) }
                    .focusable()
                    .onMoveCommand { direction in
                        let delta: CGFloat = direction == .left ? -0.04 : direction == .right ? 0.04 : 0
                        withAnimation(.spring) { wipe = min(1, max(0, wipe + delta)) }
                    }
                    .onPlayPauseCommand {
                        playing.toggle()
                    }
                }
                .padding(.horizontal, 60)
                .task(id: playing) {
                    while playing && !Task.isCancelled {
                        try? await Task.sleep(for: .milliseconds(40))
                        wipe = wipe >= 0.98 ? 0.02 : wipe + 0.006
                    }
                }
            } else {
                VStack(spacing: 16) {
                    Image(systemName: "rectangle.split.2x1.fill").font(.system(size: 90)).foregroundStyle(Color.llEmerald)
                    Text("Add before and after imagery in the project media library").font(.title)
                }
            }
        }
    }

    private func comparisonLabel(_ text: String, at x: CGFloat) -> some View {
        Text(text).font(.headline.weight(.bold)).padding(.horizontal, 18).padding(.vertical, 10)
            .background(.black.opacity(0.65), in: Capsule()).padding(.horizontal, abs(x))
    }
}

struct FieldBriefView: View {
    @EnvironmentObject private var store: TVStore
    let project: TVProject
    @State private var selectedLine = 0
    private var lines: [(heading: String, text: String, photos: [Int])] {
        project.fieldBriefs.flatMap { brief in
            brief.components(separatedBy: .newlines).compactMap { raw -> (String, String, [Int])? in
                let trimmed = raw.trimmingCharacters(in: .whitespaces)
                guard !trimmed.isEmpty else { return nil }
                if trimmed.hasSuffix(":") || trimmed.hasPrefix("#") {
                    return (trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "#: ")), "", [])
                }
                return ("", trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "-•* ")),
                        TVParsers.visitBriefPhotoNumbers(trimmed))
            }
        }
    }

    var body: some View {
        HStack(spacing: 28) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 16) {
                        if !project.requirements.isEmpty {
                            GlassPanel {
                                VStack(alignment: .leading, spacing: 10) {
                                    Text("Client Requirements").font(.title3.weight(.semibold)).foregroundStyle(Color.llLime)
                                    Text(project.requirements).font(.body)
                                }.frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                            Button {
                                selectedLine = index
                            } label: {
                                if line.heading.isEmpty == false {
                                    Text(line.heading).font(.title2.weight(.semibold)).foregroundStyle(Color.llEmerald)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                } else {
                                    HStack(alignment: .top, spacing: 16) {
                                        Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.llEmerald)
                                        Text(line.text).font(.title3)
                                        Spacer()
                                        if !line.photos.isEmpty {
                                            Text(line.photos.map { "#\($0)" }.joined(separator: " · "))
                                                .font(.caption.weight(.bold)).foregroundStyle(Color.llLime)
                                        }
                                    }
                                    .padding(22).frame(maxWidth: .infinity, alignment: .leading)
                                    .background(selectedLine == index ? Color.llEmerald.opacity(0.16) : Color.white.opacity(0.05),
                                                in: RoundedRectangle(cornerRadius: 16))
                                }
                            }
                            .buttonStyle(.plain).hoverEffect(.highlight)
                            .id(index)
                        }
                    }
                }
                .frame(width: 920)
                .onChange(of: selectedLine) { _, newValue in withAnimation { proxy.scrollTo(newValue, anchor: .center) } }
                .focusable().onMoveCommand { move in
                    if move == .down { selectedLine = min(lines.count - 1, selectedLine + 1) }
                    if move == .up { selectedLine = max(0, selectedLine - 1) }
                }
            }

            GlassPanel {
                VStack(alignment: .leading, spacing: 18) {
                    Text("Numbered Site Photos").font(.title2.weight(.semibold))
                    let photos = selectedLine < lines.count
                        ? TVParsers.photoMapping(line: lines[selectedLine].text, ids: project.fieldPhotoIDs)
                        : []
                    if photos.isEmpty {
                        VStack { Image(systemName: "photo").font(.system(size: 70)); Text("Select a note linked to a photo") }
                            .foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        ForEach(Array(photos.enumerated()), id: \.element.id) { _, photo in
                            let asset = project.media.first { $0.id == photo.id }
                            VStack(alignment: .leading) {
                                Text(photo.name).font(.headline)
                                RemoteImage(url: asset?.url, token: store.session?.idToken).frame(height: 250).clipShape(RoundedRectangle(cornerRadius: 18))
                            }
                        }
                    }
                }.frame(width: 560, height: 820, alignment: .topLeading)
            }
        }
        .padding(50)
    }
}

struct SitePlanView: View {
    @EnvironmentObject private var store: TVStore
    let project: TVProject
    @State private var mode = 0
    @State private var scale: CGFloat = 1
    @State private var mapURL: URL?

    var body: some View {
        VStack(spacing: 20) {
            Picker("Property View", selection: $mode) {
                Text("Site Plan").tag(0); Text("Aerial / Satellite").tag(1); Text("Takeoff Legend").tag(2)
            }
            .pickerStyle(.segmented).frame(maxWidth: 900)

            if mode == 2 {
                takeoff
            } else {
                let image = planMedia
                ZStack {
                    if mode == 1, let mapURL {
                        RemoteImage(url: mapURL, token: nil).scaleEffect(scale)
                    } else if let image {
                        RemoteImage(url: image.url, token: store.session?.idToken).scaleEffect(scale)
                    } else if let plan = project.sitePlanImage, let uiImage = UIImage(data: plan) {
                        Image(uiImage: uiImage).resizable().scaledToFit().scaleEffect(scale)
                    } else {
                        VStack(spacing: 18) {
                            Image(systemName: mode == 1 ? "map.fill" : "square.grid.3x3")
                                .font(.system(size: 90)).foregroundStyle(Color.llEmerald)
                            Text(mode == 1 ? "Satellite view has not loaded" : "No captured site plan is available yet")
                                .font(.title2.weight(.semibold))
                            Text("Captured project imagery and the project's embedded plan sync here automatically.")
                                .foregroundStyle(.secondary)
                        }
                    }
                    if mode == 1 && project.address.isEmpty == false {
                        VStack {
                            Spacer()
                            Button {
                                // Maps key is fetched server-side and never persisted on the TV.
                            } label: { Label("Aerials are sourced from the project's captured media", systemImage: "map.fill") }
                            .buttonStyle(.borderedProminent).tint(.llEmerald).disabled(image != nil)
                        }.padding(40)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 26))
                .focusable().onMoveCommand { direction in
                    if direction == .up { scale = min(4, scale + 0.2) }
                    if direction == .down { scale = max(1, scale - 0.2) }
                }
                .onPlayPauseCommand { withAnimation(.spring) { scale = scale > 1 ? 1 : 2 } }
                .task(id: mode) {
                    if mode == 1, !project.address.isEmpty { mapURL = await store.mapImageURL(project: project) }
                }
            }
        }
        .padding(50)
    }

    private var planMedia: MediaAsset? {
        project.media.first {
            mode == 1 ? $0.name.localizedCaseInsensitiveContains("aerial") || $0.name.localizedCaseInsensitiveContains("satellite")
                      : $0.name.localizedCaseInsensitiveContains("plan")
        }
    }

    private var takeoff: some View {
        GlassPanel {
            VStack(alignment: .leading, spacing: 20) {
                Text("Plant & Hardscape Takeoff").font(.largeTitle.weight(.semibold))
                let categories = Dictionary(grouping: CatalogLoader.load().prefix(36), by: \.category)
                ForEach(categories.keys.sorted(), id: \.self) { category in
                    HStack {
                        Circle().fill(category == "Plant" ? Color.llEmerald : Color.llTeal).frame(width: 22)
                        Text(category).font(.title3)
                        Spacer()
                        Text("\(categories[category]?.count ?? 0) catalog references").foregroundStyle(.secondary)
                    }
                    Divider()
                }
                Spacer()
            }.frame(width: 1200, height: 760, alignment: .topLeading)
        }
    }
}

struct AIDesignView: View {
    @EnvironmentObject private var store: TVStore
    let project: TVProject
    @State private var brief = ""
    @State private var style = "Natural & Layered"
    @State private var selectedPhotoID: String?

    var body: some View {
        HStack(alignment: .top, spacing: 36) {
            GlassPanel {
                VStack(alignment: .leading, spacing: 22) {
                    Text("Design with AI").font(.largeTitle.weight(.bold))
                    Label("Routed through \(store.session == nil ? "Firebase" : store.aiRoute)", systemImage: "sparkles")
                        .foregroundStyle(Color.llLime)
                    TextField("Client requirements and design brief", text: $brief, axis: .vertical)
                        .lineLimit(8...)
                        .padding()
                        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14))
                        .frame(height: 320)
                        .overlay(RoundedRectangle(cornerRadius: 14).stroke(.white.opacity(0.15)))
                    Picker("Style", selection: $style) {
                        ForEach(["Natural & Layered", "Modern Minimal", "Cottage Garden", "Mediterranean", "Low-Water Native"], id: \.self) {
                            Text($0)
                        }
                    }
                    Button {
                        Task { await store.generateDesign(project: project, brief: brief, style: style) }
                    } label: {
                        HStack { Image(systemName: "wand.and.stars"); Text("Generate Landscape Design") }
                            .frame(maxWidth: .infinity).padding()
                    }
                    .buttonStyle(.borderedProminent).tint(.llEmerald)
                    .disabled(brief.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || store.designProgress != nil)
                }.frame(width: 760)
            }

            VStack(alignment: .leading, spacing: 20) {
                Text("Source Photo").font(.title2.weight(.semibold))
                ScrollView {
                    LazyVStack(spacing: 18) {
                        ForEach(project.media.filter(\.isImage)) { image in
                            Button {
                                selectedPhotoID = image.id
                            } label: {
                                RemoteImage(url: image.url, token: store.session?.idToken)
                                    .frame(width: 560, height: 260).clipShape(RoundedRectangle(cornerRadius: 20))
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 20)
                                            .stroke(selectedPhotoID == image.id ? Color.llLime : .clear, lineWidth: 6)
                                    }
                            }
                            .buttonStyle(.plain).hoverEffect(.highlight)
                        }
                    }
                }
            }
        }
        .padding(50)
        .onAppear {
            brief = project.requirements.isEmpty ? project.notes : project.requirements
            selectedPhotoID = project.media.first(where: { $0.isBefore })?.id ?? project.media.first(where: \.isImage)?.id
        }
        .overlay {
            if let progress = store.designProgress {
                VStack(spacing: 24) {
                    ProgressView().scaleEffect(2).tint(.llLime)
                    Text(progress).font(.title2).multilineTextAlignment(.center)
                    Text("The Apple TV stays synced to the same project used on your other devices.")
                        .foregroundStyle(.secondary)
                }
                .padding(70).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 30))
            }
        }
    }
}
