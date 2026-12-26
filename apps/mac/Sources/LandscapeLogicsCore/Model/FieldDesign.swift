// Landscape Logics Field (iOS/Android) saves a slimmer design in its visit packages: the same project model with no
// `format`, the project name in `info.name`, the units in `site.units`, and objects that carry only what Field
// knows. The web app opens it with fromFieldDesign() and migrate() (src/app/projectFile.ts); this does the same
// here: Field's values are kept and every key it leaves out comes from the defaults for a new project or object.
// The visit package around it is specified in the Landscape Logics Field repo: docs/field-visit-package.md.

import Foundation

enum FieldDesign {
    /// Matches the web app's isFieldDesign(): no `format`, version 1, and objects, info and site present.
    static func isFieldDesign(_ raw: [String: Any]) -> Bool {
        raw["format"] == nil && (raw["version"] as? Int) == 1 && raw["objects"] is [Any]
            && raw["info"] is [String: Any] && raw["site"] is [String: Any]
    }

    /// Rewrites a Field design into a complete project file that `Project.decode` reads.
    static func completed(_ raw: [String: Any]) throws -> Data {
        var info = raw["info"] as? [String: Any] ?? [:]
        var site = raw["site"] as? [String: Any] ?? [:]
        let infoName = info.removeValue(forKey: "name")
        let siteUnits = site.removeValue(forKey: "units")
        let name = raw["name"] as? String ?? infoName as? String ?? ""

        var out = raw
        out["format"] = "groundwork"
        out["name"] = name
        out["info"] = info
        out["site"] = site
        out.removeValue(forKey: "units")
        if let units = (raw["units"] ?? siteUnits) as? String, units == "imperial" || units == "metric" { out["units"] = units }
        out["objects"] = try (raw["objects"] as? [Any] ?? []).map { item -> Any in
            guard let object = item as? [String: Any] else { return item }
            return try completedObject(object)
        }

        let project = merged(try jsonObject(Project.new(name: name)), out)
        var result = project
        result["crm"] = try completedCRM(raw["crm"] as? [String: Any], created: project["created"] as? Double ?? 0)
        return try JSONSerialization.data(withJSONObject: result)
    }

    /// Fills an object Field wrote from the defaults for a new object of its type. Types Field doesn't write
    /// (and its `guide` lines, which this app keeps as they are) pass through unchanged.
    private static func completedObject(_ object: [String: Any]) throws -> [String: Any] {
        var object = object
        let base: DesignObject
        switch object["type"] as? String {
        case "hardscape":
            let kind = HardscapeKind(rawValue: object["kind"] as? String ?? "") ?? .other
            object["kind"] = kind.rawValue
            base = .hardscape(Factory.hardscape([], kind: kind))
        case "plant":
            base = .plant(Factory.plant(object["species"] as? String ?? "", x: 0, y: 0))
        case "propertyLine":
            base = .propertyLine(Factory.propertyLine([]))
        case "label":
            base = .label(Factory.label(x: 0, y: 0, text: ""))
        default:
            return object
        }
        return merged(try jsonObject(base), object)
    }

    /// Field writes only its checklist. Like the web app's shared-file writer (src/app/interop.ts), each checklist
    /// item becomes a revision, so it shows in the project's CRM and proposal.
    private static func completedCRM(_ crm: [String: Any]?, created: Double) throws -> [String: Any]? {
        guard let crm else { return nil }
        var out = merged(try jsonObject(ProjectCRM()), crm)
        var revisions = out["revisions"] as? [[String: Any]] ?? []
        for case let item as [String: Any] in crm["fieldChecklist"] as? [Any] ?? [] {
            let id = "field-proposal-\(item["visitId"] as? String ?? "")-\(item["id"] as? String ?? "")"
            guard !revisions.contains(where: { $0["id"] as? String == id }) else { continue }
            revisions.append([
                "id": id,
                "title": "\(item["zone"] as? String ?? "Whole property") · \(item["text"] as? String ?? "")",
                "done": item["done"] as? Bool ?? false,
                "created": created,
            ])
        }
        out["revisions"] = revisions
        return out
    }

    /// `over` wins; nested objects merge key by key; a null in `over` leaves the default in place.
    private static func merged(_ base: [String: Any], _ over: [String: Any]) -> [String: Any] {
        var out = base
        for (key, value) in over where !(value is NSNull) {
            if let b = out[key] as? [String: Any], let o = value as? [String: Any] {
                out[key] = merged(b, o)
            } else {
                out[key] = value
            }
        }
        return out
    }

    private static func jsonObject<T: Encodable>(_ value: T) throws -> [String: Any] {
        try JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? [String: Any] ?? [:]
    }
}
