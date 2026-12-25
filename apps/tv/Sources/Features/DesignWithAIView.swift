import SwiftUI
import UIKit

struct DesignWithAIView: View {
    @EnvironmentObject private var model: AppModel
    var project: LoadedProject
    @State private var photoID: String?
    @State private var style = "Modern woodland"
    @State private var brief = ""
    @State private var running = false

    let styles = ["Modern woodland", "Mediterranean courtyard", "Native meadow", "Formal garden", "Outdoor living"]

    var body: some View {
        HStack(alignment: .top, spacing: 32) {
            VStack(alignment: .leading, spacing: 18) {
                Text("Design with AI").font(.largeTitle.weight(.bold))
                Text("Uses the live designGenerate Cloud Function and your Gemini vs Local AI routing.")
                    .foregroundStyle(BrandTheme.mist)
                Text("Style preset").font(.headline)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        ForEach(styles, id: \.self) { item in
                            Button(item) { style = item }
                                .padding(.horizontal, 16)
                                .padding(.vertical, 10)
                                .background(style == item ? BrandTheme.lime : Color.white.opacity(0.08), in: Capsule())
                                .foregroundStyle(style == item ? BrandTheme.ink : .white)
                        }
                    }
                }
                Text("Site visit brief").font(.headline)
                TextField("What should the design solve?", text: $brief, axis: .vertical)
                    .textFieldStyle(.plain)
                    .padding()
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                Button(running ? "Designing…" : "Generate 4K design board") {
                    running = true
                    Task {
                        let photo = project.photos.first { $0.id == photoID } ?? project.photos.first
                        await model.runDesignWithAI(photo: photo, brief: brief, style: style)
                        running = false
                    }
                }
                .disabled(running)
                if running {
                    ProgressView("Calling designGenerate…")
                        .tint(BrandTheme.lime)
                }
            }
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 240))], spacing: 16) {
                    ForEach(project.photos) { photo in
                        Button {
                            photoID = photo.id
                        } label: {
                            VStack {
                                if let data = photo.data, let image = downsample(data, maxPixel: 800) {
                                    Image(uiImage: image).resizable().scaledToFill().frame(height: 140).clipped()
                                }
                                Text(photo.title).lineLimit(1)
                            }
                            .overlay {
                                RoundedRectangle(cornerRadius: 16).strokeBorder(photoID == photo.id ? BrandTheme.lime : .clear, lineWidth: 4)
                            }
                        }
                    }
                }
            }
            .frame(width: 560)
        }
        .onAppear {
            brief = project.summaries.first?.text ?? project.client?.requirements ?? ""
            photoID = project.photos.first?.id
        }
    }
}
