// Pictures that load off the main thread at the size they're shown, with a quiet shimmer and a real error state.

import ShowroomKit
import SwiftUI

struct Shimmer: View {
    @State private var on = false
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        LinearGradient(colors: [Brand.ink, Brand.emerald.opacity(0.30), Brand.ink], startPoint: on ? .init(x: 0.6, y: 0) : .init(x: -1, y: 0), endPoint: on ? .init(x: 2, y: 1) : .init(x: 0.4, y: 1))
            .onAppear { if !still { withAnimation(.easeInOut(duration: 1.7).repeatForever(autoreverses: true)) { on = true } } }
            .accessibilityHidden(true)
    }
}

/// Fills its frame with a picture, whatever the picture's shape.
struct Fill: View {
    let picture: Picture
    var fits = false
    var body: some View {
        Color.clear.overlay { Image(decorative: picture.image, scale: 1).resizable().interpolation(.high).aspectRatio(contentMode: fits ? .fit : .fill) }.clipped()
    }
}

/// A picture that belongs to an open project.
struct ProjectPicture: View {
    let session: PropertySession
    let source: PictureSource
    var maxPixels = 1280
    var fits = false
    @State private var picture: Picture?
    @State private var problem: String?

    var body: some View {
        ZStack {
            if let picture { Fill(picture: picture, fits: fits).transition(.opacity) }
            else if let problem {
                VStack(spacing: 14) {
                    Image(systemName: "photo.badge.exclamationmark").font(.system(size: 44))
                    if maxPixels > 600 { Text(problem).font(.small).multilineTextAlignment(.center).lineLimit(3) }
                }.accessibilityLabel(problem).foregroundStyle(.white.opacity(0.7)).padding(24).frame(maxWidth: .infinity, maxHeight: .infinity).background(Brand.ink)
            } else { Shimmer() }
        }
        .task(id: "\(source)|\(maxPixels)") {
            if let ready = session.cached(source, maxPixels: maxPixels) { picture = ready; return }
            if picture != nil { withAnimation(.easeOut(duration: 0.15)) { picture = nil } }
            problem = nil
            do {
                let p = try await session.picture(source, maxPixels: maxPixels)
                if Task.isCancelled { return }
                if let p { withAnimation(.easeOut(duration: 0.3)) { picture = p } } else { problem = "This picture isn’t available." }
            } catch is CancellationError {
            } catch { if !Task.isCancelled { problem = error.localizedDescription } }
        }
    }
}

/// A project's cover, which gets sharper once the design has been drawn.
struct CoverPicture: View {
    let card: ProjectCard
    var maxPixels = 960
    @Environment(AppModel.self) private var app
    @State private var picture: Picture?
    @State private var looked = false

    var body: some View {
        ZStack {
            if let picture { Fill(picture: picture).transition(.opacity) }
            else if looked {
                LinearGradient(colors: [Color(hex: card.stage.hexColor).opacity(0.45), Brand.ink], startPoint: .topTrailing, endPoint: .bottomLeading)
                    .overlay { Image(systemName: card.stage.symbol).font(.system(size: 76, weight: .light)).foregroundStyle(.white.opacity(0.55)) }
            } else { Brand.ink }
        }
        .task(id: "\(card.id)|\(card.version)|\(app.coverRevision)|\(maxPixels)") {
            let p = await CoverArt.picture(card, uid: app.accounts.uid, maxPixels: maxPixels)
            if Task.isCancelled { return }
            withAnimation(.easeOut(duration: 0.3)) { picture = p; looked = true }
        }
    }
}

struct CatalogPicture: View {
    let entry: CatalogEntry
    var maxPixels = 640
    @State private var picture: Picture?
    @State private var failed = false
    var body: some View {
        ZStack {
            if let picture { Fill(picture: picture).transition(.opacity) }
            else if failed { Brand.ink.overlay { Image(systemName: "leaf").font(.system(size: 54)).foregroundStyle(.white.opacity(0.4)) } }
            else { Shimmer() }
        }
        .task(id: "\(entry.id)|\(maxPixels)") {
            // Rows that only fly past while scrolling never start a 3D picture.
            try? await Task.sleep(for: .milliseconds(180))
            if Task.isCancelled { return }
            do {
                let p = try await CatalogBook.picture(entry, maxPixels: maxPixels)
                if !Task.isCancelled { withAnimation(.easeOut(duration: 0.25)) { picture = p; failed = p == nil } }
            } catch { if !Task.isCancelled, !(error is CancellationError) { failed = true } }
        }
    }
}
