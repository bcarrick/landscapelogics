import SwiftUI
import UIKit

struct AmbientView: View {
    @EnvironmentObject private var model: AppModel
    @State private var index = 0
    @State private var kenBurns = false

    var slides: [(title: String, subtitle: String, image: UIImage?)] {
        var out: [(String, String, UIImage?)] = []
        for project in model.projects {
            if let thumb = project.meta.thumb, let image = imageFromThumb(thumb) {
                out.append((project.meta.name, project.meta.address ?? project.meta.status.label, image))
            }
        }
        if let selected = model.selectedProject {
            for photo in selected.photos {
                if let data = photo.data, let image = downsample(data, maxPixel: 2560) {
                    out.append((selected.record.meta.name, photo.title, image))
                }
            }
        }
        return out
    }

    var body: some View {
        ZStack {
            BrandTheme.ink.ignoresSafeArea()
            if slides.isEmpty {
                VStack(spacing: 20) {
                    Image("BrandMark").resizable().scaledToFit().frame(width: 180, height: 180)
                    Text("Ambient Showroom").font(.largeTitle.weight(.bold))
                    Text("Completed AI renders and before/after transformations appear here once projects sync.")
                        .foregroundStyle(BrandTheme.mist)
                }
            } else {
                let slide = slides[index % slides.count]
                if let image = slide.image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .scaleEffect(kenBurns ? 1.12 : 1.0)
                        .offset(x: kenBurns ? -30 : 30, y: kenBurns ? -16 : 16)
                        .ignoresSafeArea()
                        .animation(.easeInOut(duration: 12), value: kenBurns)
                }
                LinearGradient(colors: [.clear, BrandTheme.ink.opacity(0.85)], startPoint: .center, endPoint: .bottom)
                    .ignoresSafeArea()
                VStack {
                    Spacer()
                    HStack {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(slide.title).font(.largeTitle.weight(.bold))
                            Text(slide.subtitle).font(.title3).foregroundStyle(BrandTheme.mist)
                        }
                        Spacer()
                        Image("BrandMark").resizable().scaledToFit().frame(width: 72, height: 72)
                    }
                    .padding(70)
                }
            }
        }
        .onPlayPauseCommand { model.showAmbient.toggle() }
        .onExitCommand { model.showAmbient = false }
        .task {
            while !Task.isCancelled {
                kenBurns.toggle()
                try? await Task.sleep(nanoseconds: 12_000_000_000)
                if !slides.isEmpty { index = (index + 1) % slides.count }
            }
        }
    }
}
