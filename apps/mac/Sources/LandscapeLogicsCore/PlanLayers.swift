// 2D plan layers. The same groups, labels, colors and object types as Studio's PLAN_LAYER_GROUPS
// (packages/studio/src/plan/planLayers.ts). Hiding a group hides those types on the site plan only.
// The choice is not saved: it lasts for this window, and turning Precision drawing aids off clears it.

import Foundation

public struct PlanLayerGroup: Equatable, Sendable, Identifiable {
    public var id: String
    public var label: String
    public var color: String
    public var types: [String]

    public init(id: String, label: String, color: String, types: [String]) {
        self.id = id
        self.label = label
        self.color = color
        self.types = types
    }
}

public enum PlanLayers {
    public static let groups: [PlanLayerGroup] = [
        PlanLayerGroup(id: "plants", label: "Plants & Trees", color: "#58b368", types: ["plant"]),
        PlanLayerGroup(id: "items", label: "Furniture & Lights", color: "#f59f00", types: ["item", "stringLights", "image3d"]),
        PlanLayerGroup(id: "structures", label: "Pergolas & Kitchens", color: "#d08c60", types: ["pergola", "kitchen", "custom"]),
        PlanLayerGroup(id: "walls", label: "Walls & Fences", color: "#9aa5b1", types: ["wall"]),
        PlanLayerGroup(id: "decks", label: "Decks & Stairs", color: "#b57b4c", types: ["deck", "stairs"]),
        PlanLayerGroup(id: "planters", label: "Planters", color: "#8d6e63", types: ["planter"]),
        PlanLayerGroup(id: "hardscape", label: "Patios, Paths & Pools", color: "#4dabf7", types: ["hardscape"]),
        PlanLayerGroup(id: "house", label: "House", color: "#e5989b", types: ["house"]),
        PlanLayerGroup(id: "site", label: "Site, Terrain & Markup", color: "#94a3b8", types: ["propertyLine", "terrainLine", "terrainPoint", "markup", "label", "measure", "guide", "section"]),
    ]

    public static func group(_ id: String) -> PlanLayerGroup? {
        groups.first { $0.id == id }
    }

    /// Every type in the group is hidden. A group with only some of its types hidden still counts as shown.
    public static func isGroupHidden(_ group: PlanLayerGroup, hidden: Set<String>) -> Bool {
        group.types.allSatisfy { hidden.contains($0) }
    }

    /// Every other plan-layer type is hidden, and this group is not fully hidden.
    public static func isSolo(_ group: PlanLayerGroup, hidden: Set<String>) -> Bool {
        let others = otherTypes(of: group)
        return !others.isEmpty && !isGroupHidden(group, hidden: hidden) && others.allSatisfy { hidden.contains($0) }
    }

    /// Hide every type in the group, or show them when they are already all hidden.
    public static func toggle(_ group: PlanLayerGroup, hidden: Set<String>) -> Set<String> {
        var next = hidden
        if isGroupHidden(group, hidden: hidden) {
            for t in group.types { next.remove(t) }
        } else {
            for t in group.types { next.insert(t) }
        }
        return next
    }

    /// Hide every other plan-layer type. Soloing a group that is already alone shows everything.
    public static func solo(_ group: PlanLayerGroup, hidden: Set<String>) -> Set<String> {
        let others = otherTypes(of: group)
        let already = others.allSatisfy { hidden.contains($0) } && group.types.allSatisfy { !hidden.contains($0) }
        return already ? [] : Set(others)
    }

    public static func hiddenGroupCount(_ hidden: Set<String>) -> Int {
        groups.filter { isGroupHidden($0, hidden: hidden) }.count
    }

    /// Objects of this group that are not individually hidden. Matches the count on the web row.
    public static func visibleCount(_ group: PlanLayerGroup, in project: Project) -> Int {
        project.objects.filter { group.types.contains($0.type) && !$0.isHidden }.count
    }

    private static func otherTypes(of group: PlanLayerGroup) -> [String] {
        groups.flatMap(\.types).filter { !group.types.contains($0) }
    }
}
