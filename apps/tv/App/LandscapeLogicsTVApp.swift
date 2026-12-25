import SwiftUI

@main
struct LandscapeLogicsTVApp: App {
    @StateObject private var store = TVStore()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .preferredColorScheme(.dark)
                .onAppear { store.start() }
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var store: TVStore

    var body: some View {
        ZStack {
            BotanicalBackground()
            if store.session == nil {
                SignInView()
            } else if store.ambientEnabled {
                AmbientShowcaseView()
            } else {
                TabView {
                    HomeHubView().tabItem { Label("Home", systemImage: "house.fill") }
                    CatalogView().tabItem { Label("Catalog", systemImage: "leaf.fill") }
                    AmbientLauncherView().tabItem { Label("Showroom", systemImage: "sparkles.tv.fill") }
                    SettingsView().tabItem { Label("Settings", systemImage: "gearshape.fill") }
                }
                .tint(.llLime)
            }
            if let error = store.error {
                VStack {
                    Spacer()
                    HStack(spacing: 18) {
                        Image(systemName: "wifi.exclamationmark")
                        Text(error)
                            .font(.callout)
                            .lineLimit(2)
                    }
                    .padding(.horizontal, 36)
                    .padding(.vertical, 22)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18))
                    .padding(.bottom, 40)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
    }
}
