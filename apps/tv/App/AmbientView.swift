import SwiftUI

struct AmbientLauncherView: View {
    @EnvironmentObject private var store: TVStore
    var body: some View {
        ZStack {
            if let hero = store.projects.flatMap(\.media).first(where: \.isImage) {
                RemoteImage(url: hero.url, token: store.session?.idToken).blur(radius: 2).overlay(Color.black.opacity(0.46))
            }
            VStack(spacing: 32) {
                Image(systemName: "sparkles.tv.fill").font(.system(size: 120)).foregroundStyle(Color.llLime)
                Text("Ambient 4K Showroom").font(.system(size: 70, weight: .bold, design: .rounded))
                Text("A cinematic Ken Burns showcase of completed landscapes and before/after transformations.")
                    .font(.title2).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 1100)
                Button {
                    withAnimation(.easeInOut) { store.ambientEnabled = true }
                } label: {
                    Label("Start Showroom", systemImage: "play.fill")
                        .font(.title3.weight(.semibold)).padding(.horizontal, 50).padding(.vertical, 22)
                }
                .buttonStyle(.borderedProminent).tint(.llEmerald)
            }
        }.ignoresSafeArea()
    }
}

struct AmbientShowcaseView: View {
    @EnvironmentObject private var store: TVStore
    @State private var index = 0
    @State private var zoom = false
    @State private var paused = false

    private var images: [(project: TVProject, media: MediaAsset)] {
        store.projects.flatMap { project in project.media.filter { $0.isImage && $0.kind != "photo" }.map { (project, $0) } }
    }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            if images.isEmpty {
                BotanicalBackground()
                    .overlay(VStack(spacing: 20) {
                        Image(systemName: "photo.stack").font(.system(size: 100))
                        Text("Sync project imagery to begin the showroom").font(.title)
                    })
            } else {
                RemoteImage(url: images[index].media.url, token: store.session?.idToken)
                    .scaleEffect(zoom ? 1.12 : 1.0)
                    .animation(.linear(duration: 11), value: zoom)
                    .id(images[index].media.id)
                    .ignoresSafeArea()
                LinearGradient(colors: [.clear, .black.opacity(0.08), .black.opacity(0.74)], startPoint: .center, endPoint: .bottom)
                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 9) {
                        Text(images[index].project.name).font(.system(size: 46, weight: .semibold, design: .rounded))
                        Text(images[index].media.name).font(.title3).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image("Wordmark").resizable().scaledToFit().frame(width: 380).opacity(0.86)
                }
                .padding(70)
            }
        }
        .focusable()
        .onExitCommand { withAnimation { store.ambientEnabled = false } }
        .onPlayPauseCommand { paused.toggle() }
        .onMoveCommand { direction in
            if direction == .left { previous() }
            if direction == .right { next() }
        }
        .task {
            zoom = true
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(8))
                guard !paused, !images.isEmpty else { continue }
                next()
                zoom.toggle()
            }
        }
    }

    private func next() {
        guard !images.isEmpty else { return }
        withAnimation(.easeInOut(duration: 1.2)) { index = (index + 1) % images.count }
    }
    private func previous() {
        guard !images.isEmpty else { return }
        withAnimation(.easeInOut(duration: 1.2)) { index = (index - 1 + images.count) % images.count }
    }
}
