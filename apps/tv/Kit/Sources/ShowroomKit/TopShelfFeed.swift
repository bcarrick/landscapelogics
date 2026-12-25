// What the Top Shelf shows, handed to its extension through the shared App Group: names and pictures only, never tokens.

import Foundation

public struct TopShelfFeed: Codable, Equatable, Sendable {
    public struct Item: Codable, Equatable, Sendable, Identifiable {
        public var id: String
        public var title: String
        public var subtitle: String
        /// File name in the shared folder.
        public var image: String?
        public init(id: String, title: String, subtitle: String, image: String?) { self.id = id; self.title = title; self.subtitle = subtitle; self.image = image }
    }
    public var items: [Item]
    public init(items: [Item]) { self.items = items }

    public static let group = "group.com.brettcarrick.landscapelogics.tv.claude"
    /// The shared folder, or nil when this build isn't signed for the App Group.
    public static func folder(_ base: URL? = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)) -> URL? {
        // On tvOS only Library/Caches inside the group can be written to.
        base?.appendingPathComponent("Library/Caches/TopShelf", isDirectory: true)
    }
    public static func link(_ id: String) -> URL { URL(string: "lltv-claude://project/\(id.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")")! }
    public static func projectID(from url: URL) -> String? {
        guard url.scheme == "lltv-claude", url.host == "project" else { return nil }
        let id = url.lastPathComponent.removingPercentEncoding ?? ""
        return id.isEmpty || id == "/" ? nil : id
    }

    public static func read(in folder: URL?) -> TopShelfFeed {
        guard let folder, let data = try? Data(contentsOf: folder.appendingPathComponent("feed.json")), let f = try? JSONDecoder().decode(TopShelfFeed.self, from: data) else { return TopShelfFeed(items: []) }
        return f
    }

    /// Writes the feed and its pictures, replacing the last one. Returns whether anything changed.
    @discardableResult
    public static func write(_ items: [(item: Item, picture: Data?)], in folder: URL?) throws -> Bool {
        guard let folder else { return false }
        var list: [Item] = []
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (i, entry) in items.enumerated() {
            var item = entry.item
            item.image = nil
            if let p = entry.picture {
                let name = "item-\(i)-\(p.count).jpg"
                try p.write(to: folder.appendingPathComponent(name), options: .atomic)
                item.image = name
            }
            list.append(item)
        }
        let feed = TopShelfFeed(items: list), changed = read(in: folder) != feed
        try JSONEncoder().encode(feed).write(to: folder.appendingPathComponent("feed.json"), options: .atomic)
        let keep = Set(list.compactMap(\.image) + ["feed.json"])
        for f in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where !keep.contains(f) { try? FileManager.default.removeItem(at: folder.appendingPathComponent(f)) }
        return changed
    }
    public static func clear(in folder: URL?) { if let folder { try? FileManager.default.removeItem(at: folder) } }
}
