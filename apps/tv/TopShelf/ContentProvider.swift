// The Top Shelf row on the Apple TV home screen: the newest projects, opening straight into their studio.
// The app writes the list and pictures to the shared App Group, so this never touches an account or the network.

import ShowroomKit
@preconcurrency import TVServices

final class ContentProvider: TVTopShelfContentProvider {
    override func loadTopShelfContent() async -> (any TVTopShelfContent)? {
        let folder = TopShelfFeed.folder(), feed = TopShelfFeed.read(in: folder)
        // With nothing to show, tvOS falls back to the banner in the app's icon set.
        guard !feed.items.isEmpty else { return nil }
        let items = feed.items.map { entry in
            let item = TVTopShelfSectionedItem(identifier: entry.id)
            item.title = entry.subtitle.isEmpty ? entry.title : "\(entry.title) · \(entry.subtitle)"
            item.imageShape = .hdtv
            if let name = entry.image, let url = folder?.appendingPathComponent(name) {
                item.setImageURL(url, for: .screenScale1x)
                item.setImageURL(url, for: .screenScale2x)
            }
            let open = TVTopShelfAction(url: TopShelfFeed.link(entry.id))
            item.displayAction = open
            item.playAction = open
            return item
        }
        let section = TVTopShelfItemCollection(items: items)
        section.title = "Recent Projects"
        return TVTopShelfSectionedContent(sections: [section])
    }
}
