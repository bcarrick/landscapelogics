import ShowroomKit
import SwiftUI

@main
struct LLTVApp: App {
    @State private var app = AppModel()
    var body: some Scene {
        WindowGroup {
            RootView().environment(app).preferredColorScheme(.dark).onOpenURL { app.follow($0) }
        }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var phase

    var body: some View {
        @Bindable var app = app
        ZStack {
            BotanicalBackground()
            IdleWatch().frame(width: 1, height: 1)
            if app.accounts.isSignedIn { MainTabs().transition(.opacity) } else { SignInView().transition(.opacity) }
        }
        .animation(.easeInOut(duration: 0.45), value: app.accounts.isSignedIn)
        .fullScreenCover(isPresented: $app.addingAccount) { SignInView(isExtra: true).background(BotanicalBackground()) }
        // One live loop for the signed-in account while the app is in front. Switching account starts it again.
        .task(id: "\(app.accounts.uid ?? "")|\(phase == .active)") {
            guard app.accounts.isSignedIn, phase == .active, !app.isDemo else { return }
            await app.accounts.refreshRole()
            await app.store.live()
        }
        .task(id: app.store.lastSync) { app.openPendingLink() }
        .task(id: app.store.projects.prefix(8).map { "\($0.id)|\($0.version)" }) {
            guard app.accounts.isSignedIn, !app.store.projects.isEmpty else { return }
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { await app.warmCovers() }
        }
        .task(id: app.ambientMinutes) { await watchIdle() }
        .onChange(of: app.showsAmbient) { UIApplication.shared.isIdleTimerDisabled = app.showsAmbient || app.presenting; IdleWatcher.lastUse = Date() }
    }

    private func watchIdle() async {
        while !Task.isCancelled, app.ambientMinutes > 0 {
            try? await Task.sleep(for: .seconds(15))
            // Someone in the middle of a client presentation, or waiting for the AI, isn't idle.
            guard app.accounts.isSignedIn, app.open == nil, !app.showsAmbient, !app.addingAccount, phase == .active else { continue }
            if Date().timeIntervalSince(IdleWatcher.lastUse) > Double(app.ambientMinutes) * 60, !app.store.projects.isEmpty { app.showsAmbient = true }
        }
    }
}

struct MainTabs: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        @Bindable var app = app
        TabView(selection: $app.tab) {
            Tab("Home", systemImage: "house", value: AppTab.home) { HomeView() }
            Tab("Projects", systemImage: "square.grid.2x2", value: AppTab.projects) { ProjectsView() }
            Tab("Catalog", systemImage: "leaf", value: AppTab.catalog) { CatalogView() }
            Tab("Settings", systemImage: "gearshape", value: AppTab.settings) { SettingsView() }
            Tab("Search", systemImage: "magnifyingglass", value: AppTab.search, role: .search) { SearchView() }
        }
        .onPlayPauseCommand { app.playPause() }
        .fullScreenCover(item: $app.open) { session in StudioView(session: session).background(BotanicalBackground()) }
        .fullScreenCover(isPresented: $app.showsAmbient) { AmbientView() }
    }
}
