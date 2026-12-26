import Foundation
import Testing
@testable import LandscapeLogicsCore

@Suite struct ToolTipsTests {
    @Test func catalogueHas52Tips() {
        #expect(ToolTips.methodTips.count == 5)
        #expect(ToolTips.tips.count == 47)
    }

    @Test func objectTipCarriesMethod() throws {
        let card = try #require(ToolTips.card(for: TipKey(id: "wall", method: "line")))
        #expect(card.title == "Wall")
        #expect(card.body.hasSuffix("Click each corner. Click the first point or press Enter to finish."))
        #expect(card.keys.map(\.1) == ["lock the angle", "exact segment length", "cancel"])
    }

    @Test func methodAloneFallback() {
        var c = TipContext()
        c.drawingObject = "road"
        c.method = "line"
        #expect(ToolTips.tipKey(for: c) == TipKey(id: "method-line"))
        #expect(ToolTips.card(for: TipKey(id: "method-line"))?.title == "Polyline")
    }

    @Test func ruleOrder() {
        var c = TipContext()
        c.selectTool = true
        #expect(ToolTips.tipKey(for: c) == nil)
        c.selectionCount = 1
        #expect(ToolTips.tipKey(for: c)?.id == "selection")
        c.sculpting = true
        #expect(ToolTips.tipKey(for: c)?.id == "sculpt")
        c.drawingObject = "patio"
        c.method = "rect"
        #expect(ToolTips.tipKey(for: c) == TipKey(id: "patio", method: "rect"))
        c.placing = "plant"
        #expect(ToolTips.tipKey(for: c)?.id == "place-plant")
        c.materialBrush = true
        #expect(ToolTips.tipKey(for: c)?.id == "material-brush")
    }

    @Test func stateRoundTripsWebJSON() {
        var s = TipState(json: #"{"off":false,"seen":["patio"]}"#)
        #expect(s.hasSeen("patio"))
        s.markSeen("wall")
        s.markSeen("wall")
        s.off = true
        #expect(TipState(json: s.json) == TipState(off: true, seen: ["patio", "wall"]))
        #expect(TipState(json: "garbage") == TipState())
    }

    @Test func macKeyGlyphs() {
        #expect(MacKeys.format("Mod+D") == "⌘D")
        #expect(MacKeys.format("Mod+Shift+G") == "⌘⇧G")
        #expect(MacKeys.format("Shift+click") == "⇧-click")
        #expect(MacKeys.format("Shift") == "⇧")
        #expect(MacKeys.format("Delete") == "⌫")
        #expect(MacKeys.format("Esc") == "Esc")
        #expect(MacKeys.format("type a length + Enter") == "type a length + Return")
        #expect(MacKeys.format("[ ]") == "[ ]")
        #expect(MacKeys.format("arrows") == "arrows")
        #expect(MacKeys.body("Click the first point or press Enter to finish.") == "Click the first point or press Return to finish.")
    }
}

@Suite struct BearingsTests {
    @Test func parsesQuadrantBearings() {
        #expect(Bearings.azimuth("N 45°30' E") == 45.5)
        #expect(Bearings.azimuth("S45-30-00E") == 134.5)
        #expect(Bearings.azimuth("s 10 w") == 190)
        #expect(Bearings.azimuth("N 0 W") == 0)
        #expect(Bearings.azimuth("N 30 W") == 330)
        #expect(Bearings.azimuth("270") == 270)
        #expect(Bearings.azimuth("N 95 E") == nil)
        #expect(Bearings.azimuth("N 45 75 E") == nil)
        #expect(Bearings.azimuth("") == nil)
    }

    @Test func tracesASquare() {
        let pts = Bearings.trace([(0, 10), (90, 10), (180, 10), (270, 10)], from: Vec2(0, 0), north: 0)
        #expect(pts.count == 5)
        #expect(abs(pts[1].y - 10) < 1e-9 && abs(pts[2].x - 10) < 1e-9)
        #expect(abs(pts[4].x) < 1e-9 && abs(pts[4].y) < 1e-9)
    }
}
