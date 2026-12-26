import SwiftUI
import UIKit
import ImageIO

@main
struct LandscapeLogicsFieldApp: App {
    @StateObject private var store: FieldStore
    @Environment(\.scenePhase) private var scenePhase

    init() {
        FieldNoteSummary.configureFirebase()
        _store = StateObject(wrappedValue: FieldStore())
    }

    var body: some Scene {
        WindowGroup {
            RootFieldView()
                .environmentObject(store)
                .preferredColorScheme(store.appearance.colorScheme)
                .tint(FieldPalette(theme: store.appearance).accentDot)
                .onOpenURL { FieldCrm.handleURL($0) }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active { store.triggerCloudSync() }
                }
        }
    }
}

struct RootFieldView: View {
    @EnvironmentObject var store: FieldStore
    var palette: FieldPalette { FieldPalette(theme: store.appearance) }

    var body: some View {
        VStack(spacing: 0) {
            HeaderBar(palette: palette)
                .disabled(store.audio.isRecording || store.isWalking)
            if store.page == .workspace, let visit = store.activeVisit {
                VisitWorkspaceView(visit: visit, palette: palette)
                    .id(visit.id)
            } else if store.page == .capture {
                PropertyCaptureScreen(captures: store.captures, palette: palette)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        FieldStatusView(palette: palette)
                        switch store.page {
                        case .visits: VisitsHomeView(palette: palette)
                        case .setup: NewVisitSetupView(palette: palette)
                        case .settings: FieldSettingsView(palette: palette)
                        case .privacy: PrivacyView(palette: palette)
                        case .inbox: SyncInboxView(palette: palette)
                        case .workspace, .capture: EmptyView()
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.top, 10)
                    .padding(.bottom, 32)
                }
            }
        }
        .modifier(KeyboardDoneBar(palette: palette))
        .background(palette.bg.ignoresSafeArea())
        .preferredColorScheme(palette.colorScheme)
        .tint(palette.accentDot)
        .onAppear { applyFieldSystemAppearance(palette.colorScheme) }
        .onChange(of: store.appearance) { _, _ in applyFieldSystemAppearance(palette.colorScheme) }
        .task {
            store.observeCloudAccount()
            store.refreshCloudAccount()
            store.refreshCloudProjects()
        }
        .sheet(isPresented: Binding(get: { store.shareURL != nil }, set: { if !$0 { store.shareURL = nil } })) {
            if let url = store.shareURL {
                ActivityShareSheet(items: [url])
            }
        }
        .sheet(item: $store.studioProjectPreview) { preview in
            StudioProjectPreviewView(
                preview: preview,
                isRefreshing: store.studioProjectRefreshing,
                palette: palette
            )
        }
    }
}

/// A Done button above the keyboard. The number pads (tape length and area) have no return key, so without it
/// the keyboard can only be put away by dragging the page.
private struct KeyboardDoneBar: ViewModifier {
    let palette: FieldPalette
    @State private var keyboardShown = false

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if keyboardShown {
                    HStack {
                        Spacer()
                        Button("Done") {
                            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                        }
                        .font(.body.bold())
                        .foregroundColor(palette.ink)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .accessibilityLabel("Hide keyboard")
                    }
                    .background(palette.well)
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
                keyboardShown = true
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
                keyboardShown = false
            }
    }
}

private func applyFieldSystemAppearance(_ colorScheme: ColorScheme) {
    let style: UIUserInterfaceStyle = colorScheme == .dark ? .dark : .light
    for scene in UIApplication.shared.connectedScenes {
        guard let windowScene = scene as? UIWindowScene else { continue }
        for window in windowScene.windows {
            window.overrideUserInterfaceStyle = style
        }
    }
}

// MARK: - Header & Shared Components

private struct FieldStatusView: View {
    @EnvironmentObject var store: FieldStore
    let palette: FieldPalette

    var body: some View {
        if !store.bannerText.isEmpty {
            BannerView(text: store.bannerText, warning: store.bannerWarning, palette: palette) {
                store.bannerText = ""
            }
        }
        if !store.busyText.isEmpty {
            HStack(spacing: 8) {
                ProgressView().tint(palette.primaryBg)
                Text(store.busyText).font(.caption).foregroundColor(palette.muted)
            }
        }
    }
}

private struct HeaderBar: View {
    @EnvironmentObject var store: FieldStore
    let palette: FieldPalette

    var body: some View {
        HStack(spacing: 8) {
            Button { store.go(.visits) } label: {
                HStack(spacing: 6) {
                    Image(systemName: "square.3.layers.3d")
                        .font(.subheadline.bold())
                        .foregroundColor(palette.primaryInk)
                        .padding(6)
                        .background(palette.primaryBg)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    Text("Landscape Logics Field")
                        .font(.headline)
                        .foregroundColor(palette.ink)
                }
            }
            Spacer()
            Button {
                store.go(.inbox)
                store.refreshInbox()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: store.network.isOnline ? "icloud" : "icloud.slash")
                    Text(store.network.isOnline ? "Inbox" : "Offline")
                    if store.pendingSyncCount > 0 {
                        Text("\(store.pendingSyncCount)")
                            .font(.caption2.bold())
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(palette.pillBg)
                            .foregroundColor(palette.pillInk)
                            .clipShape(Capsule())
                    }
                }
                .font(.caption.bold())
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(palette.secondaryBg)
                .foregroundColor(palette.secondaryInk)
                .clipShape(RoundedRectangle(cornerRadius: 9))
            }
            Button { store.go(.settings) } label: {
                Image(systemName: "gearshape")
                    .font(.subheadline.bold())
                    .padding(8)
                    .background(palette.secondaryBg)
                    .foregroundColor(palette.secondaryInk)
                    .clipShape(RoundedRectangle(cornerRadius: 9))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(palette.paper)
        .overlay(Divider().background(palette.line), alignment: .bottom)
    }
}

private struct BannerView: View {
    let text: String
    let warning: Bool
    let palette: FieldPalette
    let dismiss: () -> Void

    var body: some View {
        HStack {
            Text(text)
                .font(.caption)
                .foregroundColor(warning ? palette.warningInk : palette.bannerInk)
            Spacer()
            Button("Dismiss", action: dismiss)
                .font(.caption.bold())
                .foregroundColor(warning ? palette.warningInk : palette.bannerInk)
        }
        .padding(12)
        .background(warning ? palette.warningBg : palette.bannerBg)
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }
}

struct FieldCard<Content: View>: View {
    let palette: FieldPalette
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            content
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.paper)
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(palette.line, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }
}

struct PillBadge: View {
    let text: String
    let palette: FieldPalette

    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(palette.accentDot).frame(width: 6, height: 6)
            Text(text).font(.caption2.bold())
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(palette.pillBg)
        .foregroundColor(palette.pillInk)
        .clipShape(Capsule())
    }
}

// MARK: - Home / Visits

private struct VisitsHomeView: View {
    @EnvironmentObject var store: FieldStore
    let palette: FieldPalette

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Hero
            VStack(alignment: .leading, spacing: 8) {
                Text("LANDSCAPE LOGICS STUDIO")
                    .font(.caption2.bold())
                    .foregroundColor(palette.accentDot)
                Text("Field visits")
                    .font(.largeTitle.bold())
                    .foregroundColor(palette.heroInk)
                Text("Walk the property, map the work, and bring your site notes into the design.")
                    .font(.subheadline)
                    .foregroundColor(palette.heroMuted)
                HStack(spacing: 8) {
                    Button {
                        store.candidates = []
                        store.setupForCapture = false
                        store.go(.setup)
                    } label: {
                        Label("New visit", systemImage: "plus")
                            .font(.subheadline.bold())
                            .padding(.horizontal, 16)
                            .padding(.vertical, 11)
                            .background(palette.primaryBg)
                            .foregroundColor(palette.primaryInk)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                    // Start a Property Capture right away, for a property the crew was just called to.
                    Button {
                        store.candidates = []
                        store.setupForCapture = true
                        store.go(.setup)
                    } label: {
                        Label("Capture a property", systemImage: "camera.viewfinder")
                            .font(.subheadline.bold())
                            .padding(.horizontal, 14)
                            .padding(.vertical, 11)
                            .background(palette.secondaryBg)
                            .foregroundColor(palette.secondaryInk)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                }
                .padding(.top, 4)
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.hero)
            .clipShape(RoundedRectangle(cornerRadius: 16))

            PropertyCapturesCard(captures: store.captures, palette: palette)

            FieldCard(palette: palette) {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Studio projects").font(.headline).foregroundColor(palette.ink)
                        Text(store.cloudAccount ?? "Sign in to see the designs from this account.")
                            .font(.caption).foregroundColor(palette.muted)
                    }
                    Spacer()
                    if store.cloudProjectsLoading {
                        ProgressView().tint(palette.primaryBg)
                    } else if store.cloudAccount != nil {
                        Button {
                            store.refreshCloudProjects()
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .foregroundColor(palette.secondaryInk)
                                .padding(8)
                                .background(palette.secondaryBg)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                        }
                    }
                }

                if store.cloudAccount == nil {
                    Text("The same Google account used in Studio gives Field a read-only, offline-cached copy of each design.")
                        .font(.caption).foregroundColor(palette.muted)
                    Button {
                        store.go(.settings)
                    } label: {
                        Text("Open cloud settings")
                            .font(.caption.bold())
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background(palette.secondaryBg)
                            .foregroundColor(palette.secondaryInk)
                            .clipShape(RoundedRectangle(cornerRadius: 9))
                    }
                } else if store.cloudProjects.isEmpty {
                    Text(store.cloudProjectsStatus.isEmpty ? "No Studio projects downloaded yet." : store.cloudProjectsStatus)
                        .font(.caption).foregroundColor(palette.muted)
                } else {
                    ForEach(store.cloudProjects.prefix(5)) { project in
                        Button {
                            store.openCloudProject(project)
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(project.name).font(.subheadline.bold()).foregroundColor(palette.ink)
                                    let detail = [project.address, project.option].filter { !$0.isEmpty }.joined(separator: " · ")
                                    if !detail.isEmpty {
                                        Text(detail).font(.caption2).foregroundColor(palette.muted).lineLimit(1)
                                    }
                                    Text("\(project.objectCount) objects · \(formatDate(project.modified)) · View design")
                                        .font(.caption2).foregroundColor(palette.muted)
                                }
                                Spacer()
                                Image(systemName: "map").foregroundColor(palette.accentDot)
                            }
                            .padding(10)
                            .background(palette.well)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                        }
                        .buttonStyle(.plain)
                    }
                    if !store.cloudProjectsStatus.isEmpty {
                        Text(store.cloudProjectsStatus).font(.caption2).foregroundColor(palette.muted)
                    }
                }
            }

            if !store.candidates.isEmpty {
                FieldCard(palette: palette) {
                    Text("At your location").font(.headline).foregroundColor(palette.ink)
                    Text("Confirm the parcel for this visit.").font(.caption).foregroundColor(palette.muted)
                    ForEach(store.candidates) { c in
                        CandidateRow(candidate: c, palette: palette)
                    }
                }
            }

            if !store.localLegacyVisits.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Local legacy").font(.title3.bold()).foregroundColor(palette.ink)
                        Spacer()
                        Text("Not syncing").font(.caption.bold()).foregroundColor(palette.warningInk)
                    }
                    Text("These visits were created before account ownership was recorded. You can review them while signed out, or claim them in Field settings.")
                        .font(.caption)
                        .foregroundColor(palette.muted)
                }
                .padding(.top, 4)

                ForEach(store.localLegacyVisits.reversed()) { visit in
                    Button { store.openVisit(visit) } label: {
                        FieldCard(palette: palette) {
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(visit.title).font(.headline).foregroundColor(palette.ink)
                                    Text("\(formatDate(visit.updated)) · Stored only on this device")
                                        .font(.caption).foregroundColor(palette.muted)
                                    Text("\(visit.zones.count) zones · \(visit.photos.count) photos · \(visit.notes.count) notes")
                                        .font(.caption).foregroundColor(palette.muted)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").foregroundColor(palette.muted)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
            }

            HStack {
                Text("My visits").font(.title3.bold()).foregroundColor(palette.ink)
                Spacer()
                PillBadge(text: store.network.isOnline ? "Connected" : "Working offline", palette: palette)
            }

            ForEach(store.visibleVisits.reversed()) { v in
                Button { store.openVisit(v) } label: {
                    FieldCard(palette: palette) {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(v.title).font(.headline).foregroundColor(palette.ink)
                                Text("\((v.practice ?? false) ? "Practice visit" : formatDate(v.updated)) · \(store.syncLabel(for: v))")
                                    .font(.caption).foregroundColor(palette.muted)
                                Text("\(v.zones.count) zones · \(v.photos.count) photos · \(v.notes.count) notes")
                                    .font(.caption).foregroundColor(palette.muted)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").foregroundColor(palette.muted)
                        }
                    }
                }
                .buttonStyle(.plain)
            }

            if !store.visibleVisits.contains(where: { $0.practice ?? false }) {
                FieldCard(palette: palette) {
                    Text("Open a practice visit").font(.headline).foregroundColor(palette.ink)
                    Text("Try the map, zones, photos, and offline field tools on a sample Monroe County site.")
                        .font(.caption).foregroundColor(palette.muted)
                    Button { store.openPracticeVisit() } label: {
                        Text("Start practice visit")
                            .font(.subheadline.bold())
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(palette.secondaryBg)
                            .foregroundColor(palette.secondaryInk)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                }
            }
        }
    }
}

// MARK: - New Visit / Setup

private struct NewVisitSetupView: View {
    @EnvironmentObject var store: FieldStore
    let palette: FieldPalette
    @State private var query = ""
    @FocusState private var addressFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button("← My visits") { store.go(.visits) }
                .font(.subheadline.bold())
                .foregroundColor(palette.ink)
            Text(store.setupForCapture ? "Capture a property" : "New visit").font(.title2.bold()).foregroundColor(palette.ink)
            Text(store.setupForCapture
                 ? "Find the property by GPS, street address, or coordinates. Field gathers its aerials, maps and parcel, street views and 3D views, then you can add on-site photos."
                 : "Find the property by GPS, street address, or coordinates.")
                .font(.caption).foregroundColor(palette.muted)

            FieldCard(palette: palette) {
                Button {
                    addressFocused = false
                    store.lookupByGPS()
                } label: {
                    Label("Use my location (Monroe County parcel)", systemImage: "location.fill")
                        .font(.subheadline.bold())
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                        .background(palette.primaryBg)
                        .foregroundColor(palette.primaryInk)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                }

                TextField("Street address or latitude, longitude", text: $query)
                    .padding(10)
                    .background(palette.well)
                    .foregroundColor(palette.ink)
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(palette.line, lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .focused($addressFocused)
                    .textContentType(.fullStreetAddress)
                    .submitLabel(.search)
                    .onChange(of: query) { _, value in store.suggestAddresses(value) }
                    .onSubmit(searchAddress)

                ForEach(store.addressSuggestions) { suggestion in
                    addressRow(suggestion.label) {
                        addressFocused = false
                        store.lookupAddress(suggestion.label, magicKey: suggestion.magicKey)
                    }
                }

                Button(action: searchAddress) {
                    Label("Search address or coordinates", systemImage: "magnifyingglass")
                        .font(.subheadline.bold())
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(palette.secondaryBg)
                        .foregroundColor(palette.secondaryInk)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                }

                if !store.addressStatus.isEmpty {
                    Text(store.addressStatus)
                        .font(.caption)
                        .foregroundColor(palette.muted)
                }

                ForEach(store.addressResults) { result in
                    addressRow(result.label) {
                        addressFocused = false
                        store.selectAddress(result)
                    }
                }

                ForEach(store.candidates) { c in
                    CandidateRow(candidate: c, palette: palette)
                }
            }
        }
    }

    private func searchAddress() {
        addressFocused = false
        store.lookupAddress(query)
    }

    private func addressRow(_ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Image(systemName: "mappin.and.ellipse").foregroundColor(palette.accentDot)
                Text(label).font(.subheadline).foregroundColor(palette.ink)
                Spacer()
                Image(systemName: "chevron.right").foregroundColor(palette.muted)
            }
            .padding(10)
            .background(palette.well)
            .clipShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
    }
}

private struct CandidateRow: View {
    @EnvironmentObject var store: FieldStore
    let candidate: ParcelCandidate
    let palette: FieldPalette

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(candidate.label).font(.subheadline.bold()).foregroundColor(palette.ink)
            let detail = (candidate.parcel.map { "Monroe County parcel \($0.record.parcelID ?? $0.id)" } ?? "Parcel unavailable")
                + (candidate.gps.map { " · GPS ±\(Int($0.rounded())) m" } ?? "")
            Text(detail).font(.caption).foregroundColor(palette.muted)
            Button {
                if store.setupForCapture { store.startPropertyCapture(from: candidate) } else { store.startVisit(from: candidate) }
            } label: {
                Text(store.setupForCapture ? "Start capture" : candidate.parcel != nil ? "Start visit" : "Continue")
                    .font(.caption.bold())
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(palette.primaryBg)
                    .foregroundColor(palette.primaryInk)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.well)
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}

// MARK: - Visit Workspace

private struct VisitWorkspaceView: View {
    @EnvironmentObject var store: FieldStore
    let visit: Visit
    let palette: FieldPalette

    @State private var showCamera = false
    @State private var activeCheckpoint: PerimeterStop?
    @State private var mapState = FieldMapState()
    @State private var noteDrafts: [String?: NoteDraft] = [:]

    var body: some View {
        VStack(spacing: 0) {
            workspaceHeader
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(palette.bg)

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    FieldStatusView(palette: palette)
                    if store.isWalking {
                        WalkTalkBar(palette: palette) {
                            store.walkWillTakePhoto()
                            activeCheckpoint = nil
                            showCamera = true
                        }
                    }
                    tabContent
                }
                .padding(.horizontal, 14)
                .padding(.top, 4)
                .padding(.bottom, 32)
            }
            .id(store.tab)
            .scrollDismissesKeyboard(.interactively)
        }
        .sheet(isPresented: $showCamera, onDismiss: { store.walkCameraClosed() }) {
            CameraCaptureSheet(
                title: activeCheckpoint?.title ?? visit.title,
                fix: (visit.practice ?? false) ? nil : store.location.fix,
                palette: palette
            ) { jpeg, fix, pose in
                let photo = store.savePhoto(jpegData: jpeg, fix: fix, pose: pose, checkpointId: activeCheckpoint?.id)
                if let photo, store.isWalking { store.walkSavedPhoto(photo) }
            }
        }
    }

    private var workspaceHeader: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Button("← My visits") { store.go(.visits) }
                    .font(.subheadline.bold())
                    .foregroundColor(palette.ink)
                    .disabled(store.audio.isRecording || store.isWalking)
                Spacer()
                PillBadge(text: store.syncLabel(for: visit), palette: palette)
            }

            Text(visit.title).font(.title2.bold()).foregroundColor(palette.ink).lineLimit(2)
            let subtitle = (visit.practice ?? false)
                ? "Practice visit · Fictional site · Practice GPS off"
                : "\(visit.parcel.map { "Monroe County parcel \($0.record.parcelID ?? $0.id)" } ?? "Parcel unavailable") · \(store.location.fix.map { "GPS ±\(Int($0.accuracy.rounded())) m" } ?? (store.location.gpsError.isEmpty ? "Locating…" : store.location.gpsError))"
            Text(subtitle).font(.caption).foregroundColor(palette.muted).lineLimit(2)

            // 4-tab bar
            HStack(spacing: 4) {
                ForEach(WorkspaceTab.allCases) { t in
                    let active = store.tab == t
                    let title = t == .photos && !visit.photos.isEmpty ? "Photos (\(visit.photos.count))"
                        : t == .notes && !visit.notes.isEmpty ? "Notes (\(visit.notes.count))"
                        : t.label
                    Button { store.tab = t } label: {
                        Text(title)
                            .font(.caption.bold())
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(active ? palette.paper : Color.clear)
                            .foregroundColor(active ? palette.ink : palette.muted)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(active ? .isSelected : [])
                }
            }
            .padding(4)
            .background(palette.well)
            .clipShape(RoundedRectangle(cornerRadius: 12))
        }
    }

    @ViewBuilder private var tabContent: some View {
        switch store.tab {
        case .map:
            MapTabView(visit: visit, palette: palette, mapState: $mapState) { cp in
                activeCheckpoint = cp
                showCamera = true
            }
        case .photos:
            PhotosTabView(visit: visit, palette: palette) {
                activeCheckpoint = nil
                showCamera = true
            }
        case .notes:
            let scope = store.selectedZoneId
            NotesTabView(visit: visit, palette: palette, draft: Binding(
                get: { noteDrafts[scope] ?? NoteDraft() },
                set: { noteDrafts[scope] = $0 }
            ))
        case .pack:
            PackTabView(visit: visit, palette: palette)
        }
    }
}

private struct MapTabView: View {
    @EnvironmentObject var store: FieldStore
    let visit: Visit
    let palette: FieldPalette
    @Binding var mapState: FieldMapState
    let onCaptureCheckpoint: (PerimeterStop) -> Void

    @State private var tapeFeet = ""
    @State private var tapeSqFt = ""

    var body: some View {
        let stops = FieldGeo.perimeterStops(visit.parcel)
        let nextStop = store.walkPerimeter ? store.nextPerimeterStop(for: visit) : nil

        VStack(alignment: .leading, spacing: 12) {
            FieldCard(palette: palette) {
                if !(visit.practice ?? false) {
                    HStack {
                        let usesOfflineImagery = !store.network.isOnline && !(store.activePack?.tiles.isEmpty ?? true)
                        Label(
                            usesOfflineImagery ? "Offline job-pack imagery" : "Apple satellite imagery",
                            systemImage: usesOfflineImagery ? "arrow.down.circle.fill" : "map"
                        )
                            .font(.caption.bold())
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(usesOfflineImagery ? palette.warningBg : palette.secondaryBg)
                            .foregroundColor(usesOfflineImagery ? palette.warningInk : palette.secondaryInk)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                        Spacer()
                    }
                }

                FieldMapCanvas(
                    visit: visit,
                    pack: store.activePack,
                    fix: (visit.practice ?? false) ? nil : store.location.fix,
                    selectedZoneId: store.selectedZoneId,
                    draft: store.draft,
                    checkpoint: nextStop,
                    online: store.network.isOnline && !(visit.practice ?? false),
                    palette: palette,
                    mediaURL: { relative in
                        try store.mediaURL(visitId: visit.id, relative: relative)
                    },
                    onTap: { pt in store.handleMapTap(point: pt) },
                    mapState: $mapState
                )
                // Names the map for VoiceOver and for the end-to-end tests (e2e/maestro), which tap inside it.
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Site map canvas")

                if store.walkPerimeter {
                    let doneCount = Set(visit.photos.compactMap { $0.checkpointId }).count
                    VStack(alignment: .leading, spacing: 6) {
                        Text(nextStop != nil ? "\(nextStop!.title) · \(doneCount + 1) of \(stops.count)"
                             : "Perimeter complete (\(doneCount) checkpoints)")
                            .font(.subheadline.bold()).foregroundColor(palette.ink)
                        if let cp = nextStop, let fix = store.location.fix {
                            let ft = FieldGeo.distance(fix.point, cp.point) * FieldGeo.feetPerMeter
                            Text("\(Int(ft.rounded())) ft to checkpoint").font(.caption).foregroundColor(palette.muted)
                        }
                        HStack {
                            if let cp = nextStop {
                                Button("Capture checkpoint") { onCaptureCheckpoint(cp) }
                                    .font(.caption.bold())
                                    .padding(.horizontal, 12).padding(.vertical, 8)
                                    .background(palette.primaryBg).foregroundColor(palette.primaryInk)
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                            }
                            Button(nextStop != nil ? "Pause" : "Done") { store.walkPerimeter = false }
                                .font(.caption.bold())
                                .padding(.horizontal, 12).padding(.vertical, 8)
                                .background(palette.secondaryBg).foregroundColor(palette.secondaryInk)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(palette.well)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                }
            }

            if let draft = store.draft {
                DraftEditorCard(draft: draft, palette: palette)
            } else {
                FieldCard(palette: palette) {
                    Text("Zones & pins").font(.headline).foregroundColor(palette.ink)
                    HStack(spacing: 8) {
                        actionButton("Draw zone", palette: palette) { store.draft = DraftFeature(kind: .bed, gps: false) }
                        actionButton("Trace GPS", palette: palette) { store.draft = DraftFeature(kind: .edge, gps: true) }
                    }
                    HStack(spacing: 8) {
                        actionButton("Drop pin", palette: palette) { store.draft = DraftFeature(kind: .utility, gps: false) }
                        if !stops.isEmpty && !store.walkPerimeter {
                            actionButton("Walk perimeter", palette: palette) { store.walkPerimeter = true }
                        }
                    }

                    ForEach(visit.zones) { zone in
                        let dims = FieldGeo.dimensions(zone.points, closed: zone.kind.shape == .polygon)
                        let isSel = store.selectedZoneId == zone.id
                        Button {
                            store.selectedZoneId = isSel ? nil : zone.id
                            syncTapeFields()
                        } label: {
                            HStack {
                                Circle().fill(palette.zoneColor(zone.kind)).frame(width: 10, height: 10)
                                VStack(alignment: .leading) {
                                    Text(zone.name).font(.subheadline.bold()).foregroundColor(palette.ink)
                                    Text(zone.kind.displayName).font(.caption2).foregroundColor(palette.muted)
                                }
                                Spacer()
                                if zone.kind.shape == .polygon {
                                    Text("\(Int(dims.sqFt.rounded())) ft²").font(.caption.bold()).foregroundColor(palette.muted)
                                } else if zone.kind.shape == .line {
                                    Text("\(Int(dims.feet.rounded())) ft").font(.caption.bold()).foregroundColor(palette.muted)
                                }
                            }
                            .padding(10)
                            .background(isSel ? palette.raised : palette.well)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                        }
                        .buttonStyle(.plain)
                    }
                }

                if let sel = visit.zones.first(where: { $0.id == store.selectedZoneId }) {
                    FieldCard(palette: palette) {
                        Text("SELECTED ZONE").font(.caption2.bold()).foregroundColor(palette.muted)
                        Text(sel.name).font(.headline).foregroundColor(palette.ink)
                        if sel.kind.shape != .point {
                            let dims = FieldGeo.dimensions(sel.points, closed: sel.kind.shape == .polygon)
                            Text("\(Int(dims.feet.rounded())) map ft\(sel.kind.shape == .polygon ? " · \(Int(dims.sqFt.rounded())) map sq ft" : "")")
                                .font(.caption).foregroundColor(palette.muted)
                            TextField("Tape length (ft)", text: $tapeFeet)
                                .keyboardType(.decimalPad)
                                .padding(9).background(palette.well).foregroundColor(palette.ink)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                            if sel.kind.shape == .polygon {
                                TextField("Tape area (sq ft)", text: $tapeSqFt)
                                    .keyboardType(.decimalPad)
                                    .padding(9).background(palette.well).foregroundColor(palette.ink)
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                            }
                            Button("Save tape measurements") {
                                store.saveTape(zoneId: sel.id, feetText: tapeFeet, sqFtText: tapeSqFt)
                            }
                            .font(.caption.bold())
                            .padding(.horizontal, 12).padding(.vertical, 8)
                            .background(palette.secondaryBg).foregroundColor(palette.secondaryInk)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                        }
                        HStack {
                            Button("Zone notes") { store.tab = .notes }
                                .font(.caption.bold())
                                .padding(.horizontal, 12).padding(.vertical, 8)
                                .background(palette.primaryBg).foregroundColor(palette.primaryInk)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                            Button("Remove zone") { store.removeZone(zoneId: sel.id) }
                                .font(.caption.bold())
                                .padding(.horizontal, 12).padding(.vertical, 8)
                                .background(palette.dangerBg).foregroundColor(palette.dangerInk)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                        }
                    }
                    .onAppear { syncTapeFields() }
                    .onChange(of: store.selectedZoneId) { _, _ in syncTapeFields() }
                }
            }
        }
    }

    private func syncTapeFields() {
        let sel = visit.zones.first(where: { $0.id == store.selectedZoneId })
        tapeFeet = sel?.tapeFeet.map { String($0) } ?? ""
        tapeSqFt = sel?.tapeSqFt.map { String($0) } ?? ""
    }

    private func actionButton(_ label: String, palette: FieldPalette, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.caption.bold())
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(palette.secondaryBg)
                .foregroundColor(palette.secondaryInk)
                .clipShape(RoundedRectangle(cornerRadius: 9))
        }
    }
}

private struct DraftEditorCard: View {
    @EnvironmentObject var store: FieldStore
    let draft: DraftFeature
    let palette: FieldPalette

    var body: some View {
        let dims = FieldGeo.dimensions(draft.points, closed: draft.kind.shape == .polygon && draft.points.count > 2)
        FieldCard(palette: palette) {
            Text(draft.gps ? "GPS trace" : "New map feature").font(.headline).foregroundColor(palette.ink)
            Text(draft.gps ? "Walk the edge with the screen open." : "Tap the map to add points.")
                .font(.caption).foregroundColor(palette.muted)

            Picker("Type", selection: Binding(
                get: { draft.kind },
                set: { newKind in store.draft = DraftFeature(kind: newKind, name: draft.name, points: [], gps: draft.gps) }
            )) {
                ForEach(ZoneKind.allCases.filter { !draft.gps || $0.shape != .point }) { k in
                    Text(k.displayName).tag(k)
                }
            }
            .pickerStyle(.menu)

            TextField(draft.kind.displayName, text: Binding(
                get: { draft.name },
                set: { store.draft?.name = $0 }
            ))
            .padding(9).background(palette.well).foregroundColor(palette.ink)
            .clipShape(RoundedRectangle(cornerRadius: 8))

            Text("\(draft.points.count) points\(draft.kind.shape != .point ? " · \(Int(dims.feet.rounded())) ft" : "")\(draft.kind.shape == .polygon ? " · \(Int(dims.sqFt.rounded())) sq ft" : "")")
                .font(.subheadline.bold()).foregroundColor(palette.ink)

            if draft.kind.shape == .point {
                Button("Place at my GPS") { store.placeDraftPinAtGPS() }
                    .font(.caption.bold())
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(palette.secondaryBg).foregroundColor(palette.secondaryInk)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }

            HStack(spacing: 8) {
                Button("Cancel") { store.draft = nil }
                    .font(.caption.bold()).padding(.horizontal, 12).padding(.vertical, 9)
                    .background(palette.secondaryBg).foregroundColor(palette.secondaryInk)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                Button("Undo") {
                    if !(store.draft?.points.isEmpty ?? true) { store.draft?.points.removeLast() }
                }
                .disabled(draft.points.isEmpty)
                .font(.caption.bold()).padding(.horizontal, 12).padding(.vertical, 9)
                .background(palette.secondaryBg).foregroundColor(palette.secondaryInk)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                Button("Save feature") { store.finishDraftZone() }
                    .disabled(draft.points.isEmpty)
                    .font(.caption.bold()).padding(.horizontal, 12).padding(.vertical, 9)
                    .background(palette.primaryBg).foregroundColor(palette.primaryInk)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }
        }
    }
}

private struct PhotosTabView: View {
    @EnvironmentObject var store: FieldStore
    let visit: Visit
    let palette: FieldPalette
    let onAddPhoto: () -> Void

    var body: some View {
        let stops = FieldGeo.perimeterStops(visit.parcel)
        let doneCount = Set(visit.photos.compactMap { $0.checkpointId }).count

        LazyVStack(alignment: .leading, spacing: 10) {
            FieldCard(palette: palette) {
                HStack {
                    Text("Field photos").font(.headline).foregroundColor(palette.ink)
                    Spacer()
                    Button("+ Add photo", action: onAddPhoto)
                        .font(.caption.bold())
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .background(palette.primaryBg).foregroundColor(palette.primaryInk)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                }

                if !stops.isEmpty {
                    HStack {
                        Text("\(doneCount) of \(stops.count) perimeter checkpoints")
                            .font(.caption).foregroundColor(palette.ink)
                        Spacer()
                        Button("Walk perimeter") {
                            store.walkPerimeter = true
                            store.tab = .map
                        }
                        .font(.caption.bold())
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(palette.secondaryBg).foregroundColor(palette.secondaryInk)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                    .padding(10)
                    .background(palette.well)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                }

                if visit.photos.isEmpty {
                    Text("No photos captured yet.").font(.caption).foregroundColor(palette.muted)
                }
            }
            ForEach(visit.photos.reversed()) { ph in
                VStack(alignment: .leading, spacing: 6) {
                    FieldPhotoThumbnail {
                        try? store.mediaURL(visitId: visit.id, relative: ph.file)
                    }
                    let scope = visit.zones.first(where: { $0.id == ph.zoneId })?.name ?? "Whole property"
                    Text(scope).font(.subheadline.bold()).foregroundColor(palette.ink)
                    let line1 = (ph.fix.map { "GPS ±\(Int($0.accuracy.rounded())) m" } ?? "GPS unavailable")
                        + (ph.heading.map { " · \(Int($0.rounded()))° \(ph.reference ?? "")" } ?? "")
                        + (ph.lookDown.map { " · \(Int($0.rounded()))° tilt" } ?? "")
                    Text(line1).font(.caption).foregroundColor(palette.muted)
                    let match = ph.parcelMatch == "gps" ? "GPS matched parcel"
                        : ph.parcelMatch == "visit" ? "Tagged to visit parcel" : "Parcel unavailable"
                    Text(match + (ph.checkpointId.map { " · Perimeter \($0)" } ?? ""))
                        .font(.caption2).foregroundColor(palette.muted)
                    let said = visit.notes.filter { $0.walkId != nil && $0.photoId == ph.id }.sorted { $0.created < $1.created }
                    if !said.isEmpty {
                        let words = said.map(\.text).filter { !$0.isEmpty }.joined(separator: " ")
                        Text(words.isEmpty ? "Walk and talk recording · transcript pending" : "“\(words)”")
                            .font(.caption.italic()).foregroundColor(palette.ink)
                    }
                }
                .padding(10)
                .background(palette.well)
                .clipShape(RoundedRectangle(cornerRadius: 10))
            }
        }
    }
}

private struct FieldPhotoThumbnail: View {
    let mediaURL: () -> URL?
    @State private var image: UIImage?

    var body: some View {
        Color.clear.frame(height: 180)
            .overlay {
                GeometryReader { geometry in
                    if let image {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                            .frame(width: geometry.size.width, height: geometry.size.height)
                            .clipped()
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .accessibilityHidden(true)
            .task {
                guard image == nil, let url = mediaURL() else { return }
                let thumbnail = await Task.detached(priority: .userInitiated) {
                    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                          let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                            kCGImageSourceCreateThumbnailFromImageAlways: true,
                            kCGImageSourceCreateThumbnailWithTransform: true,
                            kCGImageSourceThumbnailMaxPixelSize: 1200,
                            kCGImageSourceShouldCacheImmediately: true
                          ] as CFDictionary) else { return nil as UIImage? }
                    return UIImage(cgImage: thumbnail)
                }.value
                guard !Task.isCancelled else { return }
                image = thumbnail
            }
    }
}

private struct NoteDraft {
    var text = ""
    var editingId: String?
}

/// Shown on every tab while a walk and talk is on: keep talking, take photos, end the walk.
private struct WalkTalkBar: View {
    @EnvironmentObject var store: FieldStore
    let palette: FieldPalette
    let onTakePhoto: () -> Void

    var body: some View {
        FieldCard(palette: palette) {
            HStack(spacing: 8) {
                Circle().fill(Color.red).frame(width: 10, height: 10).accessibilityHidden(true)
                Text("Walk and talk").font(.headline).foregroundColor(palette.ink)
            }
            Text("Listening. Talk about what you see, then take the photo: what you said goes with it."
                 + (store.walkPhotos > 0 ? " \(store.walkPhotos) photo\(store.walkPhotos == 1 ? "" : "s") so far." : ""))
                .font(.caption).foregroundColor(palette.muted)
            HStack(spacing: 8) {
                Button(action: onTakePhoto) {
                    Label("Take photo", systemImage: "camera.fill")
                        .font(.caption.bold())
                        .padding(.horizontal, 12).padding(.vertical, 9)
                        .background(palette.primaryBg).foregroundColor(palette.primaryInk)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                Button { store.endWalk() } label: {
                    Label("End walk", systemImage: "stop.fill")
                        .font(.caption.bold())
                        .padding(.horizontal, 12).padding(.vertical, 9)
                        .background(palette.secondaryBg).foregroundColor(palette.secondaryInk)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                }
            }
        }
        .accessibilityElement(children: .contain)
    }
}

private struct NotesTabView: View {
    @EnvironmentObject var store: FieldStore
    let visit: Visit
    let palette: FieldPalette

    @Binding var draft: NoteDraft
    @State private var summaryInput: FieldNoteSummary.Input?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !store.isWalking {
                FieldCard(palette: palette) {
                    Text("Walk and talk").font(.headline).foregroundColor(palette.ink)
                    Text("Walk the yard and talk about what you see: trees, drainage, what the client wants. Take a photo whenever you point something out, and what you said goes with that photo.")
                        .font(.caption).foregroundColor(palette.muted)
                    Button { store.startWalk() } label: {
                        Label("Start walk and talk", systemImage: "mic.fill")
                            .font(.caption.bold())
                            .padding(.horizontal, 12).padding(.vertical, 9)
                            .background(palette.primaryBg).foregroundColor(palette.primaryInk)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                    .disabled(store.audio.isRecording)
                }
            }
            FieldCard(palette: palette) {
                Text("Visit notes & offline voice memos").font(.headline).foregroundColor(palette.ink)

                Picker("Scope", selection: Binding(
                    get: { store.selectedZoneId ?? "" },
                    set: { store.selectedZoneId = $0.isEmpty ? nil : $0 }
                )) {
                    Text("Whole property").tag("")
                    ForEach(visit.zones) { z in Text(z.name).tag(z.id) }
                }
                .pickerStyle(.menu)

                TextEditor(text: $draft.text)
                    .accessibilityLabel("Note text")
                    .frame(minHeight: 80)
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .background(palette.well)
                    .foregroundColor(palette.ink)
                    .clipShape(RoundedRectangle(cornerRadius: 8))

                HStack(spacing: 8) {
                    Button { store.toggleRecording() } label: {
                        Label(store.audio.isRecording ? "Stop recording" : "Record memo",
                              systemImage: store.audio.isRecording ? "stop.fill" : "mic.fill")
                            .font(.caption.bold())
                            .padding(.horizontal, 12).padding(.vertical, 9)
                            .background(store.audio.isRecording ? palette.dangerBg : palette.secondaryBg)
                            .foregroundColor(store.audio.isRecording ? palette.dangerInk : palette.secondaryInk)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                    .disabled(store.isWalking)
                    Button(draft.editingId != nil ? "Update note" : "Save note") {
                        store.saveNote(text: draft.text, editingId: draft.editingId)
                        draft = NoteDraft()
                    }
                    .disabled(draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .font(.caption.bold())
                    .padding(.horizontal, 12).padding(.vertical, 9)
                    .background(palette.primaryBg).foregroundColor(palette.primaryInk)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                }

                let scoped = visit.notes.filter { $0.zoneId == store.selectedZoneId }.reversed()
                if FieldNoteSummary.isAvailable {
                    let input = FieldNoteSummary.Input(visit: visit, scoped: Array(scoped))
                    if !input.text.isEmpty || FieldCrm.isAvailable {
                        Button {
                            summaryInput = input
                        } label: {
                            Label("Summarize notes with AI", systemImage: "sparkles")
                                .font(.caption.bold())
                                .padding(.horizontal, 12).padding(.vertical, 9)
                                .background(palette.secondaryBg)
                                .foregroundColor(palette.secondaryInk)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                        }
                    }
                }
                ForEach(Array(scoped)) { n in
                    VStack(alignment: .leading, spacing: 6) {
                        Text("\(n.walkId != nil ? (n.photoId != nil ? "Walk and talk · with photo" : "Walk and talk") : n.file == nil ? "Observation" : "Voice memo") · \(formatDate(n.created))")
                            .font(.caption2.bold()).foregroundColor(palette.muted)
                        if let pid = n.photoId, let photo = visit.photos.first(where: { $0.id == pid }) {
                            FieldPhotoThumbnail { try? store.mediaURL(visitId: visit.id, relative: photo.file) }
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                                .accessibilityLabel("Photo taken after this")
                        }
                        if !n.text.isEmpty {
                            Text(n.text).font(.subheadline).foregroundColor(palette.ink)
                        }
                        HStack(spacing: 8) {
                            Button(n.text.isEmpty ? "Add transcript" : "Edit text") {
                                draft = NoteDraft(text: n.text, editingId: n.id)
                            }
                            .font(.caption.bold())
                            .foregroundColor(palette.secondaryInk)
                            if let rel = n.file {
                                Button("Play") {
                                    if let url = try? store.mediaURL(visitId: visit.id, relative: rel) {
                                        try? store.audio.play(url: url)
                                    }
                                }
                                .font(.caption.bold())
                                .foregroundColor(palette.secondaryInk)
                                if n.text.isEmpty {
                                    Button("Transcribe offline") { store.transcribe(noteId: n.id, rel: rel) }
                                        .font(.caption.bold())
                                        .foregroundColor(palette.accentDot)
                                }
                            }
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(palette.well)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                }
            }

            FieldCard(palette: palette) {
                Text("Proposal checklist").font(.headline).foregroundColor(palette.ink)
                ForEach(proposalTags, id: \.self) { tag in
                    let active = visit.tasks.contains { $0.zoneId == store.selectedZoneId && $0.tag == tag }
                    Button { store.toggleTag(tag) } label: {
                        HStack {
                            Image(systemName: active ? "checkmark" : "plus")
                            Text(tag)
                        }
                        .font(.caption.bold())
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(active ? palette.primaryBg : palette.secondaryBg)
                        .foregroundColor(active ? palette.primaryInk : palette.secondaryInk)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                }
                ForEach(visit.tasks) { task in
                    let zn = visit.zones.first(where: { $0.id == task.zoneId })?.name ?? "Whole property"
                    Button { store.toggleTaskDone(task) } label: {
                        HStack {
                            Image(systemName: task.done ? "checkmark.square.fill" : "square")
                                .foregroundColor(palette.accentDot)
                            Text("\(task.tag) · \(zn)")
                                .font(.caption)
                                .strikethrough(task.done)
                                .foregroundColor(palette.ink)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .sheet(item: $summaryInput) { input in
            FieldNoteSummarySheet(input: input, visitID: visit.id)
        }
    }
}

private struct PackTabView: View {
    @EnvironmentObject var store: FieldStore
    let visit: Visit
    let palette: FieldPalette
    @State private var showCloudProjects = false

    var body: some View {
        let pack = store.activePack
        let ready = pack?.savedAt != nil

        VStack(alignment: .leading, spacing: 12) {
            FieldCard(palette: palette) {
                Text("Offline job pack").font(.headline).foregroundColor(palette.ink)
                Text(ready ? "Map resources are saved on this device." : "Download map resources before going to the site.")
                    .font(.caption).foregroundColor(palette.muted)

                packRow("Monroe County parcel", visit.parcel != nil ? ((visit.practice ?? false) ? "Practice parcel" : "Ready") : "Missing")
                packRow("NYS 2023 aerial tiles", (pack?.tiles.count ?? 0) > 0 ? "\(pack!.tiles.count) downloaded" : "Waiting")
                packRow("USGS 3DEP elevation patch", pack?.terrain.map { "\($0.size) × \($0.size) samples" } ?? "Waiting")
                packRow("Building footprints", pack?.buildings.map { "\($0.count) outlines" } ?? "Waiting")
                packRow("Offline English transcription", FieldSpeechTranscriber.supportsOnDevice ? "Ready on device" : "Enable Dictation in iOS Settings")

                Button { store.downloadJobPack() } label: {
                    Label(ready ? "Job pack downloaded" : "Download job pack", systemImage: "arrow.down.circle.fill")
                        .font(.subheadline.bold())
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(palette.primaryBg)
                        .foregroundColor(palette.primaryInk)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                }
                .disabled(!store.network.isOnline || (visit.practice ?? false) || !store.busyText.isEmpty || ready)
            }

            Views3DCard(visit: visit, palette: palette)

            FieldCard(palette: palette) {
                Text("Handoff").font(.headline).foregroundColor(palette.ink)
                if FieldCrm.isAvailable && visit.practice != true {
                    if let name = visit.projectName { Text(name).font(.caption).foregroundColor(palette.muted) }
                    if store.cloudAccount != nil {
                        Button("Link CRM project") { showCloudProjects = true }
                    }
                    Button(store.cloudAccount == nil ? "Sign in to Landscape Logics" : "Sync visit to Studio") {
                        store.queueCloudVisit(visit.id)
                    }
                    Text(store.syncLabel(for: visit)).font(.caption).foregroundColor(palette.muted)
                }
                Text("Export the Landscape Logics visit ZIP (metadata, context, zones, saved map tiles, photos, memo audio, 3D captures, terrain, and the .landscapelogics design; 200 MB maximum) or finish to sync.")
                    .font(.caption).foregroundColor(palette.muted)
                HStack(spacing: 8) {
                    Button { store.exportActiveVisitZIP() } label: {
                        Label("Export visit ZIP", systemImage: "square.and.arrow.up")
                            .font(.caption.bold())
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(palette.secondaryBg)
                            .foregroundColor(palette.secondaryInk)
                            .clipShape(RoundedRectangle(cornerRadius: 9))
                    }
                    Button {
                        store.finishVisit(visit)
                    } label: {
                        Label(store.cloudAccount != nil && visit.practice != true ? "Finish & sync" : "Finish visit",
                              systemImage: "checkmark")
                            .font(.caption.bold())
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(palette.primaryBg)
                            .foregroundColor(palette.primaryInk)
                            .clipShape(RoundedRectangle(cornerRadius: 9))
                    }
                    .disabled(store.isWalking)
                }
            }
        }
        .onAppear { store.refreshCloudAccount() }
        .sheet(isPresented: $showCloudProjects) {
            FieldCrmPicker { project in store.linkCloudProject(project, visitID: visit.id) }
        }
    }

    private func packRow(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).font(.caption).foregroundColor(palette.muted)
            Spacer()
            Text(value).font(.caption.bold()).foregroundColor(palette.ink)
        }
    }
}

// MARK: - 3D views

private struct Views3DCard: View {
    @EnvironmentObject var store: FieldStore
    let visit: Visit
    let palette: FieldPalette

    var body: some View {
        FieldCard(palette: palette) {
            Text("3D views").font(.headline).foregroundColor(palette.ink)
            Text("Before you leave, take 3D views of the property for the design: the lot and its trees first, then the yard from above, then the house. They go into the visit ZIP.")
                .font(.caption).foregroundColor(palette.muted)
            row("Google 3D (photorealistic)", Field3D.googleSource)
            row("Apple Maps 3D Flyover", Field3D.appleSource)

            if let running = store.views3DSource {
                if running == Field3D.googleSource, let capture = store.google3D {
                    Google3DWebView(capture: capture)
                        .frame(height: 280)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                } else if let preview = store.views3DPreview {
                    Image(uiImage: preview).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 8))
                }
                HStack {
                    ProgressView()
                    Text(store.views3DStatus).font(.caption).foregroundColor(palette.ink)
                    Spacer()
                    Button("Stop") { store.cancelViews3D() }.font(.caption.bold())
                }
            } else {
                HStack(spacing: 8) {
                    let signedIn = store.cloudAccount != nil || FieldNoteSummary.isSignedIn
                    button(signedIn ? "Take Google 3D views" : "Google 3D: sign in with Google in settings", system: "cube.transparent") {
                        if signedIn { store.takeGoogle3DViews() } else { store.go(.settings) }
                    }
                    .disabled(!store.canTakeViews3D && signedIn)
                    button("Take Apple 3D views", system: "map") { store.takeAppleFlyoverViews() }
                        .disabled(!store.canTakeViews3D)
                }
                if store.views3DKeyPending {
                    Text(store.views3DStatus).font(.caption).foregroundColor(palette.muted)
                } else if !store.network.isOnline {
                    Text("3D views need a connection.").font(.caption).foregroundColor(palette.muted)
                } else if visit.practice == true {
                    Text("Practice visits use a fictional property, so there are no 3D views.").font(.caption).foregroundColor(palette.muted)
                }
            }
        }
    }

    private func row(_ title: String, _ source: String) -> some View {
        let set = visit.views3d?.first { $0.source == source }
        return HStack {
            Text(title).font(.caption).foregroundColor(palette.muted)
            Spacer()
            Text(set.map { "\($0.views.count) views" } ?? "Not taken").font(.caption.bold()).foregroundColor(palette.ink)
        }
    }

    private func button(_ title: String, system: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: system)
                .font(.caption.bold())
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(palette.secondaryBg)
                .foregroundColor(palette.secondaryInk)
                .clipShape(RoundedRectangle(cornerRadius: 9))
        }
    }
}

// MARK: - Settings, Privacy & Sync Inbox

private struct FieldSettingsView: View {
    @EnvironmentObject var store: FieldStore
    let palette: FieldPalette

    @State private var typedUrl = ""
    @State private var typedKey = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button("← Back") { store.go(store.activeVisit != nil ? .workspace : .visits) }
                .font(.subheadline.bold()).foregroundColor(palette.ink)
            Text("Field settings").font(.title2.bold()).foregroundColor(palette.ink)

            FieldCard(palette: palette) {
                Text("Appearance").font(.headline).foregroundColor(palette.ink)
                Text("Choose the same Studio theme for Field, its map overlays, and project previews.")
                    .font(.caption).foregroundColor(palette.muted)
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                    ForEach(AppearanceMode.allCases) { mode in
                        ThemeAppearanceCard(
                            mode: mode,
                            active: store.appearance == mode,
                            enclosingPalette: palette
                        ) {
                            store.setAppearance(mode)
                        }
                    }
                }
            }

            FieldCard(palette: palette) {
                Text("Landscape Logics cloud sync").font(.headline).foregroundColor(palette.ink)
                Text("Open a visit’s Job pack to sync it to Studio with your Landscape Logics account.")
                    .font(.caption).foregroundColor(palette.muted)
                if FieldCrm.isAvailable {
                    Button(store.cloudAccount.map { "Signed in as " + $0 } ?? "Sign in with Google") {
                        if store.cloudAccount == nil { store.signInForCloud() }
                    }
                    .disabled(store.cloudAccount != nil)
                    Button("Retry queued cloud visits") { store.triggerCloudSync() }
                        .disabled(store.cloudAccount == nil || !store.network.isOnline)
                }
            }
            if let account = store.cloudAccount {
                FieldCard(palette: palette) {
                    Text("Legacy visits").font(.headline).foregroundColor(palette.ink)
                    Text("\(store.legacyClaimableVisitCount) legacy visit\(store.legacyClaimableVisitCount == 1 ? "" : "s") on this device can be assigned to this account. This is explicit and never happens on sign-in.")
                        .font(.caption).foregroundColor(palette.muted)
                    Button {
                        store.claimLegacyVisits()
                    } label: {
                        Text("Claim \(store.legacyClaimableVisitCount) visit\(store.legacyClaimableVisitCount == 1 ? "" : "s") for \(account)")
                            .font(.subheadline.bold())
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(palette.primaryBg)
                            .foregroundColor(palette.primaryInk)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                    .disabled(store.legacyClaimableVisitCount == 0)
                }
            }
            if !store.teamKey.isEmpty || !store.serverUrl.isEmpty {
                FieldCard(palette: palette) {
                    Text("Self-hosted visit inbox").font(.headline).foregroundColor(palette.ink)
                    Text("Use the same HTTPS server URL and team key on the phone and computer.")
                        .font(.caption).foregroundColor(palette.muted)
                    TextField("https://studio.example.com", text: $typedUrl)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .padding(10).background(palette.well).foregroundColor(palette.ink)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    SecureField("Team key (24+ chars)", text: $typedKey)
                        .padding(10).background(palette.well).foregroundColor(palette.ink)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    HStack(spacing: 8) {
                        Button("Sync now") { store.triggerAutoSync() }
                            .disabled(!store.network.isOnline || store.teamKey.isEmpty)
                            .font(.caption.bold()).padding(.horizontal, 12).padding(.vertical, 9)
                            .background(palette.secondaryBg).foregroundColor(palette.secondaryInk)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                        Button("Connect / Save") { store.saveTeamSettings(url: typedUrl, key: typedKey) }
                            .font(.caption.bold()).padding(.horizontal, 12).padding(.vertical, 9)
                            .background(palette.primaryBg).foregroundColor(palette.primaryInk)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                    Text("\(store.pendingSyncCount) pending visits · \(store.network.isOnline ? "Online" : "Offline")")
                        .font(.caption).foregroundColor(palette.muted)
                }
            }

            FieldCard(palette: palette) {
                Button("Privacy and data") { store.go(.privacy) }
                    .font(.subheadline.bold())
                    .foregroundColor(palette.ink)
            }
        }
        .onAppear {
            store.refreshCloudAccount()
            typedUrl = store.serverUrl
            typedKey = store.teamKey
        }
    }
}

private struct ThemeAppearanceCard: View {
    let mode: AppearanceMode
    let active: Bool
    let enclosingPalette: FieldPalette
    let select: () -> Void
    private var preview: FieldPalette { FieldPalette(theme: mode) }

    var body: some View {
        Button(action: select) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: 4).fill(preview.bg).frame(height: 28)
                    RoundedRectangle(cornerRadius: 4).fill(preview.paper).frame(height: 28)
                    RoundedRectangle(cornerRadius: 4).fill(preview.accentDot).frame(height: 28)
                    RoundedRectangle(cornerRadius: 4).fill(preview.warningBg).frame(height: 28)
                }
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(mode.name).font(.caption.bold()).foregroundColor(enclosingPalette.ink)
                        Text(mode.description)
                            .font(.caption2)
                            .foregroundColor(enclosingPalette.muted)
                            .lineLimit(2)
                    }
                    Spacer(minLength: 4)
                    Image(systemName: active ? "checkmark.circle.fill" : "circle")
                        .foregroundColor(active ? enclosingPalette.accentDot : enclosingPalette.subtle)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(enclosingPalette.well)
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(active ? enclosingPalette.accentDot : enclosingPalette.line,
                            lineWidth: active ? 2 : 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(mode.name), \(mode.description)")
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

private struct PrivacyView: View {
    @EnvironmentObject var store: FieldStore
    let palette: FieldPalette

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button("← Field settings") { store.go(.settings) }
                .font(.subheadline.bold()).foregroundColor(palette.ink)
            Text("Privacy and data").font(.title2.bold()).foregroundColor(palette.ink)
            FieldCard(palette: palette) {
                Text("Field records").font(.headline).foregroundColor(palette.ink)
                Text("Landscape Logics uses foreground location to find parcels, map zones and tag photos. Voice memos stay on the device during offline transcription. Visits and downloaded job packs are saved locally.")
                    .font(.caption).foregroundColor(palette.muted)
                Text("Map and sync services").font(.headline).foregroundColor(palette.ink).padding(.top, 4)
                Text("Public GIS providers receive only the coordinates or address needed for parcels, imagery, buildings, and terrain. When you choose Sync visit to Studio, the visit ZIP is uploaded to the Landscape Logics account you signed in with.")
                    .font(.caption).foregroundColor(palette.muted)
                if FieldNoteSummary.isAvailable {
                    Text("AI note summaries").font(.headline).foregroundColor(palette.ink).padding(.top, 4)
                    Text("If you confirm a summary, Google Gemini receives the saved notes in scope and any CRM wish list and open change requests you chose to include. If you save the reviewed summary, it is stored in the selected Landscape Logics project.")
                        .font(.caption).foregroundColor(palette.muted)
                }
            }
        }
    }
}

private struct SyncInboxView: View {
    @EnvironmentObject var store: FieldStore
    let palette: FieldPalette

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button("← Back") { store.go(store.activeVisit != nil ? .workspace : .visits) }
                .font(.subheadline.bold()).foregroundColor(palette.ink)
            Text("Sync inbox").font(.title2.bold()).foregroundColor(palette.ink)
            FieldCard(palette: palette) {
                if store.cloudAccount == nil && (store.teamKey.isEmpty || store.serverUrl.isEmpty) {
                    Text("Sign in to Landscape Logics in Field settings to see your synced visits.")
                        .font(.caption).foregroundColor(palette.muted)
                    Button("Open Field settings") { store.go(.settings) }
                        .font(.caption.bold()).padding(.horizontal, 12).padding(.vertical, 9)
                        .background(palette.primaryBg).foregroundColor(palette.primaryInk)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                } else {
                    Button("Refresh inbox") { store.refreshInbox() }
                        .disabled(!store.network.isOnline)
                        .font(.caption.bold()).padding(.horizontal, 12).padding(.vertical, 9)
                        .background(palette.secondaryBg).foregroundColor(palette.secondaryInk)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    ForEach(store.inboxEntries) { entry in
                        Button { store.downloadInboxEntry(entry) } label: {
                            HStack {
                                Text(entry.title ?? "\(formatDate(entry.updated)) · Rev \(entry.revision)")
                                    .font(.caption.bold()).foregroundColor(palette.ink)
                                Spacer()
                                Image(systemName: "square.and.arrow.up").foregroundColor(palette.muted)
                            }
                            .padding(10)
                            .background(palette.well)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .onAppear { store.refreshCloudAccount() }
    }
}

private struct ActivityShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

private func formatDate(_ ms: Double) -> String {
    let fmt = DateFormatter()
    fmt.dateFormat = "MMM d, h:mm a"
    return fmt.string(from: Date(timeIntervalSince1970: ms / 1000.0))
}
