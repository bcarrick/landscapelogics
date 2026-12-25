import LLTVCore
import SwiftUI

@main
struct LandscapeLogicsTVApp: App {
    @State private var store = TVAppStore()

    var body: some Scene {
        WindowGroup {
            RootContainerView()
                .environment(store)
                .preferredColorScheme(.dark)
                .task {
                    await store.bootstrap()
                }
                .onOpenURL { url in
                    store.handleDeepLink(url)
                }
        }
    }
}

struct RootContainerView: View {
    @Environment(TVAppStore.self) private var store

    var body: some View {
        Group {
            switch store.authStatus {
            case .loading:
                launchSplashView
            case .signedOut, .denied:
                SignInView()
            case .signedIn:
                mainTabExperience
            }
        }
        .fullScreenCover(item: Bindable(store).activeStudioProject) { project in
            ProjectStudioView(project: project)
                .environment(store)
        }
    }

    private var launchSplashView: some View {
        ZStack {
            BotanicalTheme.ambientBackdrop.ignoresSafeArea()
            VStack(spacing: 28) {
                BrandMarkView(size: 120)
                Text("Landscape Logics")
                    .font(.system(size: 48, weight: .bold))
                    .foregroundStyle(.white)
                Text("Connecting to landscape-logics…")
                    .font(.system(size: 22))
                    .foregroundStyle(BotanicalTheme.sageAccent)
                ProgressView()
                    .scaleEffect(1.3)
            }
        }
    }

    private var mainTabExperience: some View {
        TabView(selection: Bindable(store).selectedTab) {
            NavigationStack {
                HomeHubView()
            }
            .tabItem {
                Label("Home", systemImage: "sparkles.tv.fill")
            }
            .tag(TVAppStore.MainTab.home)

            NavigationStack {
                ProjectsPipelineView()
            }
            .tabItem {
                Label("Projects", systemImage: "square.grid.2x2.fill")
            }
            .tag(TVAppStore.MainTab.pipeline)

            NavigationStack {
                CatalogBrowserView()
            }
            .tabItem {
                Label("Catalog", systemImage: "leaf.fill")
            }
            .tag(TVAppStore.MainTab.catalog)

            AmbientShowroomView()
                .tabItem {
                    Label("Showroom", systemImage: "photo.on.rectangle.angled")
                }
                .tag(TVAppStore.MainTab.ambient)

            SettingsDiagnosticsView()
                .tabItem {
                    Label("Settings", systemImage: "gearshape.fill")
                }
                .tag(TVAppStore.MainTab.settings)
        }
        .tint(BotanicalTheme.lime)
    }
}
