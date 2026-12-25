import Foundation
import TVServices

final class TopShelfProvider: TVTopShelfContentProvider {
    override func loadTopShelfContent(completionHandler: @escaping ((any TVTopShelfContent)?) -> Void) {
        completionHandler(makeContent())
    }

    private func makeContent() -> any TVTopShelfContent {
        let defaults = UserDefaults(suiteName: "group.com.brettcarrick.landscapelogics.tv.grok") ?? .standard
        guard let data = defaults.data(forKey: "lltv.topshelf"),
              let rows = try? JSONSerialization.jsonObject(with: data) as? [[String: String]] else {
            return TVTopShelfCarouselContent(style: .details, items: [fallbackItem()])
        }
        let items: [TVTopShelfCarouselItem] = rows.prefix(8).map { row in
            let item = TVTopShelfCarouselItem(identifier: row["id"] ?? UUID().uuidString)
            item.title = row["name"] ?? "Project"
            item.contextTitle = "Landscape Logics"
            item.summary = "Open this project in LL TV (Grok)"
            if let id = row["id"], let url = URL(string: "lltvgrok://project/\(id)") {
                item.displayAction = TVTopShelfAction(url: url)
            }
            return item
        }
        return TVTopShelfCarouselContent(style: .details, items: items.isEmpty ? [fallbackItem()] : items)
    }

    private func fallbackItem() -> TVTopShelfCarouselItem {
        let item = TVTopShelfCarouselItem(identifier: "home")
        item.title = "Landscape Logics"
        item.contextTitle = "LL TV (Grok)"
        item.summary = "Sign in to show recent projects and AI renders."
        return item
    }
}
