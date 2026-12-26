import Foundation
import Testing
@testable import LandscapeLogicsCore

@Suite struct AgentToolsTests {
    func args(_ json: String) throws -> JSONValue { try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8)) }
    func run(_ name: String, _ json: String, _ p: inout Project) throws -> JSONValue {
        let r = try AgentTools.run(name, args: try args(json), project: &p)
        return try JSONDecoder().decode(JSONValue.self, from: Data(r.text.utf8))
    }

    @Test func addsHouseInFeetAndDescribesIt() throws {
        var p = Project.new()
        let r = try run("add_object", #"{"type":"house","shape":{"rect":{"x":0,"y":30,"width":48,"depth":30}},"roof_style":"gable","roof_pitch":"8/12","material":"siding-lap-blue","height":"9'"}"#, &p)
        guard case .house(let h) = p.objects[0] else { Issue.record("not a house"); return }
        #expect(abs(Polygon.area(PathMath.tessellate(h.points, closed: true)) - 48 * 30 * FT * FT) < 1e-6)
        #expect(h.roof.style == .gable)
        #expect(abs(h.roof.pitch - 8.0 / 12) < 1e-9)
        #expect(h.wall.id == "siding-lap-blue")
        #expect(abs(h.wallHeight - 9 * FT) < 1e-9)
        let added = r["added"]
        if case .array(let a)? = added { #expect(a.first?["center"] == .array([.number(0), .number(30)])) }
    }

    @Test func setsEnvironmentIncludingClampedFog() throws {
        var p = Project.new()
        let r = try run("set_environment", #"{"time":19.5,"season":"fall","lights":"on","fog":1.7}"#, &p)
        #expect(p.env.time == 19.5)
        #expect(p.env.season == "fall")
        #expect(!p.env.lightsAuto && p.env.lightsOn)
        #expect(p.env.fog == 1)
        #expect(r["fog"] == .number(1))
        _ = try run("set_environment", #"{"fog":0}"#, &p)
        #expect(p.env.fog == 0)
    }

    @Test func placesPlantRowAndItems() throws {
        var p = Project.new()
        _ = try run("place_plants", #"{"species":"red maple","row":{"from":[-30,-10],"to":[-30,-50],"count":5}}"#, &p)
        #expect(p.objects.count == 5)
        if case .plant(let pl) = p.objects[4] { #expect(abs(pl.y - (-50 * FT)) < 1e-9); #expect(pl.container == "24box") }
        _ = try run("place_items", #"{"item":"adirondack-chair","positions":[[2,-19,180]]}"#, &p)
        if case .item(let i) = p.objects[5] { #expect(abs(i.rotation - .pi) < 1e-9) }
    }

    @Test func updatesMovesRotatesAndDeletes() throws {
        var p = Project.new()
        _ = try run("add_object", #"{"type":"hardscape","kind":"patio","shape":{"rect":{"x":0,"y":0,"width":20,"depth":10}},"secondary_material":"bluestone-pattern"}"#, &p)
        let id = p.objects[0].id
        _ = try run("update_object", #"{"id":"\#(id)","move":[10,0],"height":"2in","properties":{"coping":{"width":0.4}}}"#, &p)
        guard case .hardscape(let h) = p.objects[0] else { Issue.record("not hardscape"); return }
        #expect(abs((h.points[0].x) - (-10 * FT + 10 * FT)) < 1e-9)
        #expect(abs(h.height - 2 * IN) < 1e-9)
        #expect(h.coping.width == 0.4)
        #expect(h.coping.enabled)
        _ = try run("delete_objects", #"{"ids":["\#(id)"]}"#, &p)
        #expect(p.objects.isEmpty)
    }

    @Test func fencePresetAndOpening() throws {
        var p = Project.new()
        _ = try run("add_object", #"{"type":"fence","shape":{"points":[[-35,15],[-35,-55],[35,-55],[35,15]]},"preset":"cedar-privacy-6"}"#, &p)
        if case .wall(let w) = p.objects[0] { #expect(w.kind == .fence); #expect(abs(w.height - 6 * FT) < 1e-9) }
        _ = try run("add_object", #"{"type":"house","shape":{"rect":{"x":0,"y":30,"width":40,"depth":30}}}"#, &p)
        let hid = p.objects[1].id
        let r = try run("add_opening", #"{"house_id":"\#(hid)","wall":"south","kind":"slider"}"#, &p)
        #expect(r["edge"] == .number(0))
        if case .house(let h) = p.objects[1] { #expect(h.openings.count == 1) }
    }

    @Test func reportsHelpfulErrors() {
        var p = Project.new()
        #expect(throws: ToolError.self) { try AgentTools.run("add_object", args: .object(["type": .string("banana")]), project: &p) }
        #expect(throws: ToolError.self) { try AgentTools.run("place_plants", args: .object(["species": .string("not-a-plant"), "positions": .array([.array([.number(0), .number(0)])])]), project: &p) }
        #expect(throws: ToolError.self) { try AgentTools.run("add_object", args: .object(["type": .string("custom"), "shape": .object(["circle": .object(["x": .number(0), "y": .number(0), "radius": .number(2)])]), "material": .string("unobtainium")]), project: &p) }
    }

    @Test func designRoundTripsAfterEdits() throws {
        var p = Project.new()
        _ = try run("add_object", #"{"type":"string_lights","shape":{"points":[[0,0],[10,10]]}}"#, &p)
        _ = try run("add_object", #"{"type":"steps","position":[0,0],"direction_deg":270,"steps":4}"#, &p)
        let back = try Project.decode(try p.encoded())
        #expect(back == p)
        let d = try run("get_design", "{}", &p)
        #expect(d["units"] == .string("ft"))
        #expect(d["object_count"] == .number(2))
    }
}
