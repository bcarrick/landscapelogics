import SwiftUI
import UIKit

struct GalleryView: View {
    var project: LoadedProject
    @State private var selected: GalleryImage?
    @State private var zoom: CGFloat = 1
    @State private var pan: CGSize = .zero

    var body: some View {
        if let selected {
            inspector(selected)
        } else {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 420), spacing: 24)], spacing: 24) {
                    ForEach(project.photos) { photo in
                        Button {
                            selected = photo
                            zoom = 1
                            pan = .zero
                        } label: {
                            VStack(alignment: .leading, spacing: 10) {
                                photoView(photo)
                                    .frame(height: 240)
                                    .clipped()
                                Text(photo.title).font(.headline)
                                Text(photo.caption).foregroundStyle(BrandTheme.mist).lineLimit(2)
                            }
                            .padding(14)
                            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                        }
                        .buttonStyle(FocusCardButtonStyle())
                    }
                }
            }
        }
    }

    private func inspector(_ photo: GalleryImage) -> some View {
        VStack {
            photoView(photo)
                .scaleEffect(zoom)
                .offset(pan)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
            HStack {
                Text(photo.title).font(.title2.weight(.semibold))
                Spacer()
                Button("Zoom in") { zoom = min(zoom + 0.25, 4) }
                Button("Zoom out") { zoom = max(zoom - 0.25, 1) }
                Button("Reset") { zoom = 1; pan = .zero }
                Button("Gallery") { selected = nil }
            }
        }
        .onMoveCommand { direction in
            let step: CGFloat = 40
            switch direction {
            case .left: pan.width += step
            case .right: pan.width -= step
            case .up: pan.height += step
            case .down: pan.height -= step
            @unknown default: break
            }
        }
        .onExitCommand { selected = nil }
    }

    @ViewBuilder
    private func photoView(_ photo: GalleryImage) -> some View {
        if let data = photo.data, let image = downsample(data, maxPixel: 2560) {
            Image(uiImage: image).resizable().scaledToFill()
        } else {
            CachedRemoteImage(key: photo.id, data: photo.data, url: photo.url)
        }
    }
}

struct BeforeAfterView: View {
    var project: LoadedProject
    @State private var wipe: CGFloat = 0.5
    @State private var optionA = 0
    @State private var optionB = 1
    @State private var sideBySide = false

    var befores: [GalleryImage] { project.photos.filter(\.before) }
    var afters: [GalleryImage] { project.photos.filter { !$0.before } }

    var body: some View {
        VStack(spacing: 20) {
            HStack {
                Button(sideBySide ? "Wipe compare" : "Option A vs B") { sideBySide.toggle() }
                Spacer()
                Text("Play/Pause toggles Ambient Showroom from any screen")
                    .foregroundStyle(BrandTheme.mist)
            }
            if sideBySide {
                HStack(spacing: 24) {
                    optionCard(index: optionA, title: "Option A")
                    optionCard(index: optionB, title: "Option B")
                }
                HStack {
                    Button("Previous A") { optionA = max(0, optionA - 1) }
                    Button("Next A") { optionA = min(max(afters.count - 1, 0), optionA + 1) }
                    Button("Previous B") { optionB = max(0, optionB - 1) }
                    Button("Next B") { optionB = min(max(afters.count - 1, 0), optionB + 1) }
                }
            } else {
                wipeView
                Text("Swipe the Siri Remote to scrub between the original site photo and the AI render.")
                    .foregroundStyle(BrandTheme.mist)
            }
        }
        .onMoveCommand { direction in
            if direction == .left { wipe = max(0, wipe - 0.06) }
            if direction == .right { wipe = min(1, wipe + 0.06) }
        }
        .onPlayPauseCommand { wipe = wipe < 0.5 ? 1 : 0 }
    }

    private var wipeView: some View {
        GeometryReader { geo in
            let before = befores.first ?? project.photos.first
            let after = afters.first ?? project.photos.last
            ZStack(alignment: .leading) {
                galleryImage(after).frame(width: geo.size.width, height: geo.size.height).clipped()
                galleryImage(before)
                    .frame(width: geo.size.width, height: geo.size.height)
                    .clipped()
                    .mask(alignment: .leading) {
                        Rectangle().frame(width: geo.size.width * wipe)
                    }
                Rectangle()
                    .fill(BrandTheme.lime)
                    .frame(width: 6)
                    .offset(x: geo.size.width * wipe)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
    }

    private func optionCard(index: Int, title: String) -> some View {
        let image = afters.indices.contains(index) ? afters[index] : project.photos.last
        return VStack(alignment: .leading) {
            Text(title).font(.title2.weight(.bold))
            galleryImage(image).frame(height: 520).clipped()
            Text(image?.title ?? "No render yet").font(.headline)
            Text(image?.caption ?? "").foregroundStyle(BrandTheme.mist)
        }
        .padding(18)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    @ViewBuilder
    private func galleryImage(_ photo: GalleryImage?) -> some View {
        if let photo, let data = photo.data, let image = downsample(data, maxPixel: 2560) {
            Image(uiImage: image).resizable().scaledToFill()
        } else {
            BrandTheme.inkSoft.overlay { Text("No image").foregroundStyle(BrandTheme.mist) }
        }
    }
}
