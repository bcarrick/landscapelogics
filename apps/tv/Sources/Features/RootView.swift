import SwiftUI

struct RootView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        ZStack {
            BotanicalBackground()
            if model.showAmbient {
                AmbientView()
            } else if model.session == nil {
                SignInView()
            } else if let project = model.selectedProject {
                StudioView(project: project)
            } else {
                MainTabs()
            }
        }
        .onPlayPauseCommand {
            model.showAmbient.toggle()
        }
    }
}

struct MainTabs: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        TabView {
            HomeView()
                .tabItem { Label("Home", systemImage: "house.fill") }
            CatalogBrowserView()
                .tabItem { Label("Catalog", systemImage: "leaf.fill") }
            AmbientView()
                .tabItem { Label("Showroom", systemImage: "sparkles.tv") }
            SettingsView()
                .tabItem { Label("Settings", systemImage: "gearshape.fill") }
        }
    }
}
