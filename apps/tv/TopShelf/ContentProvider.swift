import TVServices

final class ContentProvider: TVTopShelfContentProvider, @unchecked Sendable {
    override func loadTopShelfContent(completionHandler: @escaping ((any TVTopShelfContent)?) -> Void) {
        let defaults = UserDefaults(suiteName: "group.com.brettcarrick.landscapelogics.tv.mai")
        let projects = defaults?.array(forKey: "recentProjects") as? [[String: String]] ?? []
        let items = projects.prefix(12).compactMap { project -> TVTopShelfSectionedItem? in
            guard let id = project["id"], let name = project["name"],
                  let url = URL(string: "landscapelogicstv://project/\(id)") else { return nil }
            let item = TVTopShelfSectionedItem(identifier: "project-\(id)")
            item.title = name
            item.imageShape = .hdtv
            let imageURL = project["image"].map { URL(fileURLWithPath: $0) }
                ?? Bundle.main.url(forResource: "TopShelfPlaceholder", withExtension: "png")
            item.setImageURL(imageURL, for: .screenScale1x)
            item.displayAction = TVTopShelfAction(url: url)
            item.playAction = item.displayAction
            return item
        }
        guard !items.isEmpty else {
            completionHandler(nil)
            return
        }
        let section = TVTopShelfItemCollection(items: items)
        section.title = "Recent LandscapeLogics Projects"
        let content = TVTopShelfSectionedContent(sections: [section])
        completionHandler(content)
    }
}
