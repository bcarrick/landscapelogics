// First-use tool tips: the shared catalogue (ids and text identical to the web and Windows apps),
// the stored state, which tip applies, and macOS key glyphs.

import Foundation

public struct Tip: Sendable {
    public let title: String
    public let body: String
    /// (key, what it does). Keys use the shared tokens Mod, Shift, Alt, Enter, Esc, Delete.
    public let keys: [(String, String)]

    public init(title: String, body: String, keys: [(String, String)] = []) {
        self.title = title
        self.body = body
        self.keys = keys
    }
}

public enum ToolTips {
    /// The UserDefaults key, shared with the web app's localStorage key.
    public static let storageKey = "groundwork.tips.v1"

    public static let methodTips: [String: Tip] = [
        "rect": Tip(title: "Rectangle", body: "Drag from one corner to the opposite corner."),
        "line": Tip(title: "Polyline", body: "Click each corner. Click the first point or press Enter to finish.",
                    keys: [("Shift", "lock the angle"), ("type a length + Enter", "exact segment length"), ("Esc", "cancel")]),
        "curve": Tip(title: "Curve", body: "Click points along the edge for a smooth curve. Double-click to finish.",
                     keys: [("Esc", "cancel")]),
        "circle": Tip(title: "Circle", body: "Drag from the center outward."),
        "arc": Tip(title: "Arc", body: "Click the start, click the end, then move to bend it and click. Double-click to finish."),
    ]

    public static let tips: [String: Tip] = [
        // Shapes
        "house": Tip(title: "House", body: "Outline the footprint. Then set wall height, roof style and pitch on the right, and add doors and windows with the Door / Window tool."),
        "patio": Tip(title: "Patio", body: "Draw the paved area. Pick its surface under Materials, and turn on coping for a finished edge."),
        "walkway": Tip(title: "Walkway", body: "Trace the path’s outline. Use the Curve or Arc mode above the shapes for flowing edges."),
        "driveway": Tip(title: "Driveway", body: "Draw the drive. Concrete drives can get score lines with the Score tool."),
        "lawn": Tip(title: "Lawn", body: "Draw the turf area. It sits just above grade so beds and paths read clearly against it."),
        "bed": Tip(title: "Planting bed", body: "Draw a curved bed, then fill it from the Plants tab, or select it and use Auto-Populate to plant it for you."),
        "deck": Tip(title: "Wood deck", body: "Draw the deck outline. Boards, framing, skirt and railings are built for you; set the height and railing on the right."),
        "planter": Tip(title: "Raised planter", body: "Draw the planter. Set wall height and width on the right; the fill volume shows in Data."),
        "custom": Tip(title: "Custom shape", body: "Extrude any outline: benches, bars, columns, fire-pit surrounds. Set height, edge profile and materials on the right."),
        "pergola": Tip(title: "Pergola", body: "Draw the footprint. Choose an open, louvered, polycarbonate or shade-cloth cover on the right."),
        "pool": Tip(title: "Pool", body: "Click the pool’s corners (or switch to Curve for freeform). Depth, coping, steps and lights are on the right; the ground is dug out for you."),
        "spa": Tip(title: "Spa / hot tub", body: "Drag out from the center. Jets, lights and a spillover edge are on the right."),
        "pond": Tip(title: "Pond", body: "Click points for a natural edge. Set the water depth and liner on the right."),
        "stream": Tip(title: "Stream", body: "Click along the course of the water, then adjust its width and depth on the right."),
        "kitchen": Tip(title: "Outdoor kitchen", body: "Click along the back of the counter run. Add a grill, sink and fridge from Objects."),
        "stringLights": Tip(title: "String lights", body: "Click from post to post. They glow automatically after sunset."),
        // Boundaries
        "wall": Tip(title: "Wall", body: "Click along the wall’s path. It steps or slopes with the ground; set height, cap and pillars on the right."),
        "retaining": Tip(title: "Retaining wall", body: "Draw it along the slope; the high side is backfilled for you. Set the height on the right."),
        "fence": Tip(title: "Fence", body: "Click along the fence line. Pick from 13 styles or a preset on the right, and add gates with the Gate tool."),
        "hedge": Tip(title: "Hedge", body: "Click along the hedge line, then set its height and width on the right."),
        "railing": Tip(title: "Railing", body: "Click along the edge that needs a guard, such as a raised patio or steps."),
        "propertyLine": Tip(title: "Property line", body: "Click the lot corners and click the first one to close it. You can also enter bearings and distances under Site."),
        "terrainLine": Tip(title: "Contour line", body: "Click along a line of equal height, then set its elevation on the right. The ground is shaped to pass through it."),
        // Tools
        "opening": Tip(title: "Doors & windows", body: "Click on a house wall to place one. Pick the type, size and sill height on the right first."),
        "gate": Tip(title: "Gate", body: "Click on a wall or fence where the gate goes."),
        "stairs": Tip(title: "Steps", body: "Click the top edge, then drag in the direction they go down. The step count follows the height change, with a code check."),
        "deck-stair": Tip(title: "Deck stairs", body: "Click on a deck edge to add stairs down to the ground."),
        "carve": Tip(title: "Cut a hole", body: "Select an object first, then draw a closed shape inside it to cut out a planting pocket or opening."),
        "sculpt": Tip(title: "Sculpt the ground", body: "Drag on the site to raise, lower, smooth or flatten. Brush size and strength are on the right.",
                      keys: [("Mod+Z", "undo a stroke")]),
        "terrain-paint": Tip(title: "Paint ground cover", body: "Drag to paint mulch, gravel or soil onto the ground. Pick the material and brush size on the right."),
        "terrain-point": Tip(title: "Elevation point", body: "Click to pin a spot height, then type the elevation on the right. The terrain bends to pass through it."),
        "markup-line": Tip(title: "Markup line", body: "Draws on the active markup layer (electrical, irrigation, gas…) for construction plans. Double-click to finish."),
        "dimension": Tip(title: "Dimension", body: "Click two points, then click where the dimension line should sit."),
        "text": Tip(title: "Text", body: "Click to place a label, then type it on the right."),
        "callout": Tip(title: "Callout", body: "Click the thing to call out, then click where the note goes."),
        "section": Tip(title: "Cross section", body: "Click two points across the site. The section view appears under Plans."),
        "measure": Tip(title: "Measure", body: "Drag between two points to read the distance and the change in elevation. Nothing is added to the design.",
                       keys: [("M", "measure anytime")]),
        "measure3d": Tip(title: "3D measure", body: "In the 3D view, click two points on any surface."),
        "symbol": Tip(title: "Symbol", body: "Click to place a plan symbol on the active layer."),
        "guide": Tip(title: "Guide line", body: "Click two points. Shapes snap to guides while you draw."),
        "triangulate": Tip(title: "A/B layout", body: "Pick reference points A and B, then click shapes to add measurements a crew can lay out from."),
        "background-scale": Tip(title: "Scale the plot plan", body: "Click two points a known distance apart on the image, then type that distance."),
        // Modes
        "place-plant": Tip(title: "Placing plants", body: "Click to drop the plant; keep clicking to place more. Set the zone under Site to see only plants that survive there.",
                           keys: [("[ ]", "rotate"), ("Esc", "stop placing")]),
        "place-item": Tip(title: "Placing objects", body: "Click to place it; keep clicking for more. Select one afterwards to change its colors.",
                          keys: [("[ ]", "rotate"), ("Esc", "stop placing")]),
        "place-template": Tip(title: "Placing a preset", body: "Click to drop the whole group. Ungroup it to edit the pieces.",
                              keys: [("Mod+Shift+G", "ungroup")]),
        "material-brush": Tip(title: "Material brush", body: "Click any surface in 2D or 3D to paint it with this material. Click Done in the bar below when you’re finished.",
                              keys: [("Shift+click", "paint the coping, roof or cap")]),
        "selection": Tip(title: "Editing a selection", body: "Drag to move it, or drag its points to reshape. Exact sizes, heights and materials are on the right.",
                         keys: [("R", "rotate 15°"), ("Mod+D", "duplicate"), ("Delete", "remove"), ("arrows", "nudge")]),
    ]

    /// The card for a resolved tip key. "method-<m>" is a drawing method alone; an object tip
    /// with a method gets the method's body as a second paragraph and its keys listed first.
    public static func card(for key: TipKey) -> Tip? {
        if key.id.hasPrefix("method-") {
            return methodTips[String(key.id.dropFirst("method-".count))]
        }
        guard let tip = tips[key.id] else { return nil }
        guard let method = key.method.flatMap({ methodTips[$0] }) else { return tip }
        return Tip(title: tip.title, body: tip.body + "\n\n" + method.body, keys: method.keys + tip.keys)
    }
}

/// Which tip applies, with the drawing method shown under an object tip.
public struct TipKey: Equatable, Sendable {
    public let id: String
    public let method: String?
    public init(id: String, method: String? = nil) {
        self.id = id
        self.method = method
    }
}

/// What the editor is doing, reduced to what picks a tip.
public struct TipContext: Sendable {
    public var materialBrush = false
    /// "plant", "item" or "template" while placing from the library.
    public var placing: String?
    /// Kind (walls) or type of the shape or boundary being drawn.
    public var drawingObject: String?
    /// Drawing method: rect, line, curve, circle or arc.
    public var method: String?
    public var sculpting = false
    /// Any other tool with a tip.
    public var tool: String?
    public var selectTool = false
    public var selectionCount = 0
    public init() {}
}

public extension ToolTips {
    /// The six rules, in order.
    static func tipKey(for c: TipContext) -> TipKey? {
        if c.materialBrush { return TipKey(id: "material-brush") }
        if let placing = c.placing, ["plant", "item", "template"].contains(placing) { return TipKey(id: "place-\(placing)") }
        if c.drawingObject != nil || c.method != nil {
            if let object = c.drawingObject, tips[object] != nil { return TipKey(id: object, method: c.method) }
            if let method = c.method, methodTips[method] != nil { return TipKey(id: "method-\(method)") }
        }
        if c.sculpting { return TipKey(id: "sculpt") }
        if let tool = c.tool, tips[tool] != nil { return TipKey(id: tool) }
        if c.selectTool, c.selectionCount > 0 { return TipKey(id: "selection") }
        return nil
    }
}

/// The stored state, as JSON {"off": Bool, "seen": [String]}.
public struct TipState: Codable, Equatable, Sendable {
    public var off: Bool
    public var seen: [String]

    public init(off: Bool = false, seen: [String] = []) {
        self.off = off
        self.seen = seen
    }

    public init(json: String) {
        self = (try? JSONDecoder().decode(TipState.self, from: Data(json.utf8))) ?? TipState()
    }

    public var json: String {
        (try? JSONEncoder().encode(self)).flatMap { String(data: $0, encoding: .utf8) } ?? #"{"off":false,"seen":[]}"#
    }

    public func hasSeen(_ id: String) -> Bool { seen.contains(id) }

    public mutating func markSeen(_ id: String) {
        if !seen.contains(id) { seen.append(id) }
    }
}

/// macOS key names: glyphs, no plus signs (⌘⇧G), ⇧-click, Return.
public enum MacKeys {
    static let glyphs = ["Mod": "⌘", "Shift": "⇧", "Alt": "⌥", "Enter": "Return", "Delete": "⌫", "Esc": "Esc"]
    static let modifiers: Set<String> = ["Mod", "Shift", "Alt"]

    /// Body text with the Enter key named the Mac way.
    public static func body(_ text: String) -> String {
        text.replacingOccurrences(of: "press Enter", with: "press Return")
    }

    public static func format(_ key: String) -> String {
        // A phrase such as "type a length + Enter": swap the tokens, keep the words.
        if key.contains(" + ") || key.contains(" ") && !key.contains("+") {
            return key.split(separator: " ", omittingEmptySubsequences: false)
                .map { glyphs[String($0)] ?? String($0) }
                .joined(separator: " ")
        }
        let parts = key.split(separator: "+").map(String.init)
        guard parts.count > 1 else { return glyphs[key] ?? key }
        let mods = parts.dropLast()
        guard mods.allSatisfy(modifiers.contains) else { return key }
        let prefix = mods.compactMap { glyphs[$0] }.joined()
        let last = parts.last!
        if last.lowercased() == "click" { return prefix + "-click" }
        return prefix + (glyphs[last] ?? last.uppercased())
    }
}
