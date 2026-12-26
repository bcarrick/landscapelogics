import Foundation

extension PlantDef {
    public func grows(in zone: Double) -> Bool {
        guard let first = zones.first, let last = zones.last else { return false }
        return zone >= Double(first) && zone < Double(last + 1)
    }

    /// Approximate maturity for visualization. The placed size is the starting size.
    public func previewScale(from scale: Double, years: Double) -> Double {
        guard years > 0, scale < 1 else { return scale }
        let maturity: Double
        switch category {
        case "shade-tree", "conifer", "palm": maturity = 28
        case "ornamental-tree", "fruit-tree": maturity = 16
        case "shrub", "evergreen-shrub", "vine", "bamboo", "tropical": maturity = 8
        default: maturity = 4
        }
        let duration = maturity * ((tags ?? []).contains("fast-growing") ? 0.72 : 1)
        let progress = min(1, years / max(0.25, duration * (1 - scale)))
        return scale + (1 - scale) * (1 - pow(1 - progress, 1.6))
    }
}

extension Project {
    public func plantScale(_ plant: PlantObj) -> Double {
        if plant.estimatedExisting == true { return plant.scale }
        return Catalog.shared.plant(plant.species)?.previewScale(from: plant.scale, years: env.plantGrowthYears ?? 0) ?? plant.scale
    }
}
