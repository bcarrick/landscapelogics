// Construction document pages (same JSON as the web app's pages), paper sizes and plan scales.

import Foundation

public struct PageBlock: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    /// plan, title, north, scale, plant-legend, object-legend, data, text, image, section, render
    public var kind: String
    /// Position and size in inches from the page's top-left corner.
    public var x: Double, y: Double, w: Double, h: Double
    public var props: [String: JSONValue]
    public init(id: String = uid("b"), kind: String, x: Double, y: Double, w: Double, h: Double, props: [String: JSONValue] = [:]) {
        self.id = id; self.kind = kind; self.x = x; self.y = y; self.w = w; self.h = h; self.props = props
    }
}

public struct Page: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var size: String
    /// landscape or portrait
    public var orientation: String
    public var blocks: [PageBlock]
    public init(id: String = uid("pg"), name: String, size: String = "tabloid", orientation: String = "landscape", blocks: [PageBlock]) {
        self.id = id; self.name = name; self.size = size; self.orientation = orientation; self.blocks = blocks
    }

    /// Page size in inches.
    public var inches: (w: Double, h: Double) {
        let p = Paper.size(size)
        return orientation == "portrait" ? (p.h, p.w) : (p.w, p.h)
    }

    /// Changes paper or orientation, scaling the blocks to keep the layout.
    public mutating func resize(size newSize: String? = nil, orientation newOrientation: String? = nil) {
        let (w0, h0) = inches
        if let newSize { size = newSize }
        if let newOrientation { orientation = newOrientation }
        let (w1, h1) = inches
        let sx = w1 / w0, sy = h1 / h0
        blocks = blocks.map { var b = $0; b.x *= sx; b.y *= sy; b.w *= sx; b.h *= sy; return b }
    }
}

public enum Paper {
    /// id, label, landscape width and height in inches.
    public static let sizes: [(id: String, label: String, w: Double, h: Double)] = [
        ("letter", "Letter 8.5 × 11\"", 11, 8.5), ("legal", "Legal 8.5 × 14\"", 14, 8.5), ("tabloid", "Tabloid 11 × 17\"", 17, 11),
        ("arch-c", "ARCH C 18 × 24\"", 24, 18), ("arch-d", "ARCH D 24 × 36\"", 36, 24), ("arch-e", "ARCH E 36 × 48\"", 48, 36),
        ("a4", "A4", 11.69, 8.27), ("a3", "A3", 16.54, 11.69), ("a2", "A2", 23.39, 16.54), ("a1", "A1", 33.11, 23.39),
    ]
    public static func size(_ id: String) -> (w: Double, h: Double) {
        let s = sizes.first { $0.id == id } ?? sizes[2]
        return (s.w, s.h)
    }

    /// Plan scales as feet per inch (0 = fit to block).
    public static let scales: [(v: Double, label: String)] = [
        (0, "Fit to block"), (4, "1/4\" = 1'"), (8, "1/8\" = 1'"), (10, "1\" = 10'"), (16, "1/16\" = 1'"),
        (20, "1\" = 20'"), (30, "1\" = 30'"), (40, "1\" = 40'"), (50, "1\" = 50'"),
    ]

    public static func scaleLabel(feetPerInch f: Double) -> String {
        scales.first { $0.v > 0 && abs($0.v - f) < 0.05 }?.label ?? String(format: "1\" = %.1f'", f)
    }
}

extension Project {
    /// Construction pages; the web app's two default pages when the project has none.
    public var pageList: [Page] {
        get {
            let p = (try? JSONDecoder().decode([Page].self, from: JSONEncoder().encode(pages))) ?? []
            return p.isEmpty ? Project.defaultPages() : p
        }
        set { pages = (try? JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(newValue))) ?? pages }
    }

    /// The default pages, with fixed ids so they stay stable until the project saves its own.
    public static func defaultPages() -> [Page] {
        var pages = [sitePlanPage(), Page(name: "Materials & Quantities", blocks: [
            PageBlock(kind: "render", x: 0.5, y: 0.5, w: 8, h: 5.2),
            PageBlock(kind: "data", x: 8.8, y: 0.5, w: 7.7, h: 10),
            PageBlock(kind: "object-legend", x: 0.5, y: 6, w: 8, h: 4.5),
        ])]
        for i in pages.indices {
            pages[i].id = "pg-default-\(i + 1)"
            for j in pages[i].blocks.indices { pages[i].blocks[j].id = "b-default-\(i + 1)-\(j + 1)" }
        }
        return pages
    }

    /// Page templates offered by "Add Page".
    public static let pageTemplates: [(name: String, make: () -> Page)] = [
        ("Site Plan", { sitePlanPage() }), ("Planting Plan", { plantingPlanPage() }), ("Cross Sections", { sectionPage() }),
        ("Materials & Quantities", { var p = defaultPages()[1]; p.id = uid("pg"); p.blocks = p.blocks.map { var b = $0; b.id = uid("b"); return b }; return p }),
        ("Blank Page", { Page(name: "Page", blocks: [PageBlock(kind: "title", x: 13.4, y: 0.5, w: 3.1, h: 4.2)]) }),
    ]

    /// Block kinds and their default sizes in inches.
    public static let blockKinds: [(kind: String, label: String, w: Double, h: Double)] = [
        ("plan", "Plan View", 8, 6), ("title", "Title Block", 3.1, 4.2), ("north", "North Arrow", 1.4, 1.4), ("scale", "Scale Bar", 1.6, 0.8),
        ("plant-legend", "Plant Legend", 3.1, 4), ("object-legend", "Object Legend", 6, 3), ("data", "Quantities", 6, 6),
        ("text", "Notes", 4, 3), ("image", "Image", 4, 3), ("render", "3D View", 6, 4), ("section", "Cross Section", 10, 3.5),
    ]

    public static func sitePlanPage(name: String = "Site Plan") -> Page {
        Page(name: name, blocks: [
            PageBlock(kind: "plan", x: 0.5, y: 0.5, w: 12.6, h: 10, props: ["scale": .number(0), "style": .string("color"), "showDims": .bool(true), "showLabels": .bool(true)]),
            PageBlock(kind: "title", x: 13.4, y: 0.5, w: 3.1, h: 4.2),
            PageBlock(kind: "north", x: 13.4, y: 4.9, w: 1.4, h: 1.4),
            PageBlock(kind: "scale", x: 14.9, y: 5.2, w: 1.6, h: 0.8),
            PageBlock(kind: "plant-legend", x: 13.4, y: 6.5, w: 3.1, h: 4.0),
        ])
    }

    public static func plantingPlanPage() -> Page {
        Page(name: "Planting Plan", blocks: [
            PageBlock(kind: "plan", x: 0.5, y: 0.5, w: 11.4, h: 10, props: ["scale": .number(0), "style": .string("color"), "showDims": .bool(false), "showLabels": .bool(true), "plantTags": .bool(true), "title": .string("Planting Plan")]),
            PageBlock(kind: "plant-legend", x: 12.2, y: 0.5, w: 4.3, h: 7.6),
            PageBlock(kind: "title", x: 12.2, y: 8.3, w: 4.3, h: 2.2),
        ])
    }

    public static func sectionPage() -> Page {
        Page(name: "Cross Sections", blocks: [
            PageBlock(kind: "section", x: 0.5, y: 0.5, w: 16, h: 4.6),
            PageBlock(kind: "section", x: 0.5, y: 5.4, w: 16, h: 4.6, props: ["index": .number(1)]),
        ])
    }
}
