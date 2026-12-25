import Foundation
import LLTVCore
@preconcurrency import TVServices

/// Apple TV Home Screen Top Shelf Extension for LL TV (Gemini).
/// Showcases recent Landscape Logics projects & AI renders right on the Apple TV home screen
/// with deep links straight into Project Studio or 4K Ambient Showroom.
final class ContentProvider: TVTopShelfContentProvider {
    override func loadTopShelfContent(completionHandler: @escaping ((any TVTopShelfContent)?) -> Void) {
        let items = TopShelfSharedStore.load()
        if items.isEmpty {
            completionHandler(makeWelcomeCarousel())
            return
        }
        let carouselItems: [TVTopShelfCarouselItem] = items.prefix(8).map { project in
            let item = TVTopShelfCarouselItem(identifier: project.id)
            item.title = project.title
            item.summary = [project.subtitle, project.stageLabel, project.estimateLabel]
                .compactMap { $0 }
                .filter { !$0.isEmpty }
                .joined(separator: "  ·  ")
            if let fileName = project.imageFileName, let url = TopShelfSharedStore.imageURL(for: fileName) {
                item.setImageURL(url, for: .screenScale1x)
                item.setImageURL(url, for: .screenScale2x)
            }
            if let projectURL = URL(string: "\(CloudConfig.deepLinkScheme)://project/\(project.id)") {
                item.displayAction = TVTopShelfAction(url: projectURL)
            }
            if let ambientURL = URL(string: "\(CloudConfig.deepLinkScheme)://ambient") {
                item.playAction = TVTopShelfAction(url: ambientURL)
            }
            return item
        }
        completionHandler(TVTopShelfCarouselContent(style: .details, items: carouselItems))
    }

    private func makeWelcomeCarousel() -> TVTopShelfCarouselContent {
        let hero = TVTopShelfCarouselItem(identifier: "lltv-welcome")
        hero.title = "Landscape Logics · 4K Client Showroom"
        hero.summary = "Sign in to showcase AI landscape designs, 2D/3D site plans, Field walk-and-talk briefs, and live homeowner proposals."
        if let ambientURL = URL(string: "\(CloudConfig.deepLinkScheme)://ambient") {
            hero.playAction = TVTopShelfAction(url: ambientURL)
        }
        return TVTopShelfCarouselContent(style: .details, items: [hero])
    }
}
