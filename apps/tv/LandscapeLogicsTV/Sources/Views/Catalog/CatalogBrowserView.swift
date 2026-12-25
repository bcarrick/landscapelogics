import LLTVCore
import SwiftUI

/// Native tvOS Plant, Hardscape Material, and Outdoor Living Item Catalog Browser
/// powered directly by the live Landscape Logics JSON catalogs (`npm run catalogs:native`).
struct CatalogBrowserView: View {
    @Environment(TVAppStore.self) private var store

    @State private var section: CatalogSection = .plants
    @State private var selectedCategory: String = "All"
    @State private var selectedZone: Int? = nil
    @State private var searchText: String = ""
    @State private var selectedPlant: PlantDef?
    @State private var selectedMaterial: MaterialDef?
    @State private var selectedItem: ItemDef?

    enum CatalogSection: String, CaseIterable {
        case plants = "Plants"
        case materials = "Materials & Stone"
        case items = "Outdoor Living"
    }

    private let columns = [
        GridItem(.adaptive(minimum: 340, maximum: 420), spacing: 28)
    ]

    private var filteredPlants: [PlantDef] {
        store.catalog.plants.filter { p in
            if selectedCategory != "All" && p.category != selectedCategory { return false }
            if let z = selectedZone, !p.isHardy(in: z) { return false }
            let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !q.isEmpty else { return true }
            return p.common.lowercased().contains(q)
                || p.botanical.lowercased().contains(q)
                || (p.tags ?? []).contains(where: { $0.lowercased().contains(q) })
        }
    }

    private var filteredMaterials: [MaterialDef] {
        store.catalog.materials.filter { m in
            if selectedCategory != "All" && m.category != selectedCategory { return false }
            let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !q.isEmpty else { return true }
            return m.name.lowercased().contains(q) || m.category.lowercased().contains(q)
        }
    }

    private var filteredItems: [ItemDef] {
        store.catalog.items.filter { i in
            if selectedCategory != "All" && i.category != selectedCategory { return false }
            let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !q.isEmpty else { return true }
            return i.name.lowercased().contains(q) || i.category.lowercased().contains(q)
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                headerBar
                categoryFilterBar

                if section == .plants {
                    usdaZoneBar
                    LazyVGrid(columns: columns, spacing: 28) {
                        ForEach(filteredPlants.prefix(120)) { plant in
                            plantCard(plant)
                        }
                    }
                    .padding(.horizontal, BotanicalTheme.tvHorizontalPadding)
                } else if section == .materials {
                    LazyVGrid(columns: columns, spacing: 28) {
                        ForEach(filteredMaterials.prefix(120)) { material in
                            materialCard(material)
                        }
                    }
                    .padding(.horizontal, BotanicalTheme.tvHorizontalPadding)
                } else {
                    LazyVGrid(columns: columns, spacing: 28) {
                        ForEach(filteredItems.prefix(120)) { item in
                            itemCard(item)
                        }
                    }
                    .padding(.horizontal, BotanicalTheme.tvHorizontalPadding)
                }
            }
            .padding(.vertical, BotanicalTheme.tvVerticalPadding)
        }
        .background(BotanicalTheme.background.ignoresSafeArea())
        .searchable(text: $searchText, prompt: "Dictate plant species, paver, stone, or outdoor kitchen item")
        .sheet(item: $selectedPlant) { plant in
            PlantSpecSheet(plant: plant, units: store.presentationPrefs.units)
        }
        .sheet(item: $selectedMaterial) { material in
            MaterialSpecSheet(material: material)
        }
        .sheet(item: $selectedItem) { item in
            ItemSpecSheet(item: item)
        }
    }

    private var headerBar: some View {
        HStack(spacing: 20) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Design Catalog")
                    .font(.system(size: 46, weight: .bold))
                    .foregroundStyle(BotanicalTheme.textPrimary)
                Text("\(store.catalog.plants.count) Plants  ·  \(store.catalog.materials.count) Materials  ·  \(store.catalog.items.count) Outdoor Living Items")
                    .font(.system(size: 20))
                    .foregroundStyle(BotanicalTheme.sageAccent)
            }
            Spacer()
            ForEach(CatalogSection.allCases, id: \.self) { sec in
                Button {
                    section = sec
                    selectedCategory = "All"
                } label: {
                    Text(sec.rawValue)
                        .font(.system(size: 20, weight: .semibold))
                        .padding(.horizontal, 24)
                        .padding(.vertical, 12)
                }
                .buttonStyle(.borderedProminent)
                .tint(section == sec ? BotanicalTheme.emerald : BotanicalTheme.surfaceRaised)
            }
        }
        .padding(.horizontal, BotanicalTheme.tvHorizontalPadding)
    }

    private var categoryFilterBar: some View {
        let categories: [String] = {
            switch section {
            case .plants: ["All"] + store.catalog.plantCategories
            case .materials: ["All"] + store.catalog.materialCategories
            case .items: ["All"] + store.catalog.itemCategories
            }
        }()
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 14) {
                ForEach(categories, id: \.self) { cat in
                    let label = cat == "All" ? "All Categories" : cat.split(separator: "-").map { $0.capitalized }.joined(separator: " ")
                    Button(label) { selectedCategory = cat }
                        .buttonStyle(.borderedProminent)
                        .tint(selectedCategory == cat ? BotanicalTheme.lime : BotanicalTheme.surfaceRaised)
                }
            }
            .padding(.horizontal, BotanicalTheme.tvHorizontalPadding)
            .padding(.vertical, 6)
        }
    }

    private var usdaZoneBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                Text("USDA ZONE:")
                    .font(.system(size: 16, weight: .bold))
                    .tracking(1.4)
                    .foregroundStyle(BotanicalTheme.textMuted)
                Button("Any") { selectedZone = nil }
                    .buttonStyle(.borderedProminent)
                    .tint(selectedZone == nil ? BotanicalTheme.emerald : BotanicalTheme.surfaceRaised)
                ForEach(3...11, id: \.self) { zone in
                    Button("Zone \(zone)") { selectedZone = zone }
                        .buttonStyle(.borderedProminent)
                        .tint(selectedZone == zone ? BotanicalTheme.emerald : BotanicalTheme.surfaceRaised)
                }
            }
            .padding(.horizontal, BotanicalTheme.tvHorizontalPadding)
            .padding(.vertical, 4)
        }
    }

    // MARK: - Cards

    private func plantCard(_ plant: PlantDef) -> some View {
        Button {
            selectedPlant = plant
        } label: {
            VStack(alignment: .leading, spacing: 14) {
                // Procedural botanical canopy preview
                ZStack {
                    LinearGradient(
                        colors: [Color(hex: plant.foliage).opacity(0.45), BotanicalTheme.botanicalInk],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    HStack(spacing: 18) {
                        ZStack {
                            Circle()
                                .fill(Color(hex: plant.foliage))
                                .frame(width: 82, height: 82)
                                .shadow(color: .black.opacity(0.4), radius: 10)
                            if let flower = plant.flower {
                                Circle()
                                    .fill(Color(hex: flower))
                                    .frame(width: 24, height: 24)
                                    .offset(x: 24, y: -22)
                            }
                            if let fall = plant.fall {
                                Circle()
                                    .fill(Color(hex: fall))
                                    .frame(width: 18, height: 18)
                                    .offset(x: -24, y: 22)
                            }
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            Text(plant.evergreen ? "EVERGREEN" : "DECIDUOUS")
                                .font(.system(size: 14, weight: .bold))
                                .tracking(1.3)
                                .foregroundStyle(BotanicalTheme.lime)
                            Text(plant.zoneRangeLabel)
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundStyle(.white)
                            Text(plant.sunLabel)
                                .font(.system(size: 16))
                                .foregroundStyle(BotanicalTheme.textSecondary)
                        }
                        Spacer()
                    }
                    .padding(20)
                }
                .frame(height: 132)

                VStack(alignment: .leading, spacing: 6) {
                    Text(plant.common)
                        .font(.system(size: 23, weight: .bold))
                        .foregroundStyle(BotanicalTheme.textPrimary)
                        .lineLimit(1)
                    Text(plant.botanical)
                        .font(.system(size: 17).italic())
                        .foregroundStyle(BotanicalTheme.sageAccent)
                        .lineLimit(1)
                    HStack {
                        let hFt = Int((plant.height / 0.3048).rounded())
                        let sFt = Int((plant.spread / 0.3048).rounded())
                        Text("\(hFt)' H × \(sFt)' W")
                            .font(.system(size: 17, design: .monospaced))
                            .foregroundStyle(BotanicalTheme.textSecondary)
                        Spacer()
                        Text("from \(SmartDataCalculator.formatCurrency(plant.startingInstalledPrice))")
                            .font(.system(size: 18, weight: .bold))
                            .foregroundStyle(BotanicalTheme.lime)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 18)
            }
            .background(BotanicalTheme.surface)
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(.card)
    }

    private func materialCard(_ material: MaterialDef) -> some View {
        Button {
            selectedMaterial = material
        } label: {
            VStack(alignment: .leading, spacing: 14) {
                ZStack(alignment: .bottomTrailing) {
                    Rectangle()
                        .fill(Color(hex: material.color))
                        .overlay(
                            LinearGradient(colors: [.white.opacity(0.16), .clear, .black.opacity(0.28)], startPoint: .topLeading, endPoint: .bottomTrailing)
                        )
                    Text(material.categoryLabel.uppercased())
                        .font(.system(size: 14, weight: .bold))
                        .tracking(1.2)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(.black.opacity(0.55), in: Capsule())
                        .padding(14)
                }
                .frame(height: 130)

                VStack(alignment: .leading, spacing: 6) {
                    Text(material.name)
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(BotanicalTheme.textPrimary)
                        .lineLimit(2)
                    HStack {
                        Text("Tile \(String(format: "%.1f", material.size / 0.3048)) ft")
                            .font(.system(size: 17))
                            .foregroundStyle(BotanicalTheme.textSecondary)
                        Spacer()
                        Text("\(SmartDataCalculator.formatCurrency(material.installedPricePerSqFt))/sq ft")
                            .font(.system(size: 18, weight: .bold))
                            .foregroundStyle(BotanicalTheme.lime)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 18)
            }
            .background(BotanicalTheme.surface)
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(.card)
    }

    private func itemCard(_ item: ItemDef) -> some View {
        Button {
            selectedItem = item
        } label: {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    RoundedRectangle(cornerRadius: 14)
                        .fill(Color(hex: item.primaryColorHex))
                        .frame(width: 64, height: 64)
                        .overlay(
                            Image(systemName: item.hasFire ? "flame.fill" : (item.isLight ? "lightbulb.fill" : "cube.fill"))
                                .font(.system(size: 26))
                                .foregroundStyle(.white)
                        )
                    Spacer()
                    Text((item.subcategory ?? item.categoryLabel).uppercased())
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(BotanicalTheme.sageAccent)
                }
                Text(item.name)
                    .font(.system(size: 23, weight: .bold))
                    .foregroundStyle(BotanicalTheme.textPrimary)
                    .lineLimit(2)
                Text(item.dimensionsFeetLabel)
                    .font(.system(size: 18, design: .monospaced))
                    .foregroundStyle(BotanicalTheme.textSecondary)
            }
            .padding(24)
            .frame(maxWidth: .infinity, minHeight: 205, alignment: .topLeading)
            .botanicalGlass(cornerRadius: 22)
        }
        .buttonStyle(.card)
    }
}

// MARK: - Spec Sheets

struct PlantSpecSheet: View {
    let plant: PlantDef
    let units: UnitsSystem

    var body: some View {
        HStack(spacing: 56) {
            ZStack {
                RoundedRectangle(cornerRadius: 32)
                    .fill(LinearGradient(colors: [Color(hex: plant.foliage), BotanicalTheme.botanicalInk], startPoint: .topLeading, endPoint: .bottomTrailing))
                VStack(spacing: 24) {
                    Circle()
                        .fill(Color(hex: plant.foliage))
                        .frame(width: 240, height: 240)
                        .overlay(Circle().strokeBorder(.white.opacity(0.35), lineWidth: 3))
                        .shadow(radius: 24)
                    HStack(spacing: 16) {
                        if let flower = plant.flower {
                            swatchBadge("Bloom", hex: flower)
                        }
                        if let fall = plant.fall {
                            swatchBadge("Fall", hex: fall)
                        }
                        if let bark = plant.bark {
                            swatchBadge("Bark", hex: bark)
                        }
                    }
                }
            }
            .frame(width: 480, height: 540)

            VStack(alignment: .leading, spacing: 20) {
                Text(plant.categoryLabel.uppercased())
                    .font(.system(size: 17, weight: .bold))
                    .tracking(1.6)
                    .foregroundStyle(BotanicalTheme.lime)
                Text(plant.common)
                    .font(.system(size: 48, weight: .bold))
                    .foregroundStyle(.white)
                Text(plant.botanical)
                    .font(.system(size: 28).italic())
                    .foregroundStyle(BotanicalTheme.sageAccent)

                Divider().overlay(BotanicalTheme.border)

                specRow("Mature Size", value: units == .metric
                    ? String(format: "%.1f m H × %.1f m Spread", plant.height, plant.spread)
                    : "\(Int((plant.height / 0.3048).rounded())) ft H × \(Int((plant.spread / 0.3048).rounded())) ft Spread")
                specRow("Hardiness", value: plant.zoneRangeLabel)
                specRow("Sun Exposure", value: plant.sunLabel)
                specRow("Water Needs", value: plant.waterLabel)
                specRow("Foliage Type", value: plant.evergreen ? "Evergreen" : "Deciduous")
                specRow("Nursery Containers", value: plant.containers.joined(separator: ", "))
                specRow("Installed Pricing Tier", value: "Starting at \(SmartDataCalculator.formatCurrency(plant.startingInstalledPrice))")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(72)
        .background(BotanicalTheme.background.ignoresSafeArea())
    }

    private func swatchBadge(_ title: String, hex: String) -> some View {
        HStack(spacing: 8) {
            Circle().fill(Color(hex: hex)).frame(width: 18, height: 18)
            Text(title).font(.system(size: 17, weight: .semibold)).foregroundStyle(.white)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.black.opacity(0.45), in: Capsule())
    }

    private func specRow(_ title: String, value: String) -> some View {
        HStack {
            Text(title).font(.system(size: 22)).foregroundStyle(BotanicalTheme.textSecondary)
            Spacer()
            Text(value).font(.system(size: 22, weight: .bold)).foregroundStyle(BotanicalTheme.textPrimary)
        }
    }
}

struct MaterialSpecSheet: View {
    let material: MaterialDef

    var body: some View {
        HStack(spacing: 56) {
            RoundedRectangle(cornerRadius: 32)
                .fill(Color(hex: material.color))
                .frame(width: 480, height: 480)
                .overlay(RoundedRectangle(cornerRadius: 32).strokeBorder(.white.opacity(0.25), lineWidth: 2))

            VStack(alignment: .leading, spacing: 22) {
                Text(material.categoryLabel.uppercased())
                    .font(.system(size: 17, weight: .bold))
                    .tracking(1.6)
                    .foregroundStyle(BotanicalTheme.lime)
                Text(material.name)
                    .font(.system(size: 46, weight: .bold))
                    .foregroundStyle(.white)
                Text("Installed Reference: \(SmartDataCalculator.formatCurrency(material.installedPricePerSqFt)) / sq ft")
                    .font(.system(size: 28, weight: .bold))
                    .foregroundStyle(BotanicalTheme.lime)
                Text("Tile Scale: \(String(format: "%.2f", material.size)) m  ·  Surface Roughness: \(Int((material.roughness * 100).rounded()))%")
                    .font(.system(size: 22))
                    .foregroundStyle(BotanicalTheme.textSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(72)
        .background(BotanicalTheme.background.ignoresSafeArea())
    }
}

struct ItemSpecSheet: View {
    let item: ItemDef

    var body: some View {
        VStack(alignment: .leading, spacing: 26) {
            Text((item.subcategory ?? item.categoryLabel).uppercased())
                .font(.system(size: 18, weight: .bold))
                .tracking(1.6)
                .foregroundStyle(BotanicalTheme.lime)
            Text(item.name)
                .font(.system(size: 48, weight: .bold))
                .foregroundStyle(.white)
            Text("Dimensions: \(item.dimensionsFeetLabel)")
                .font(.system(size: 26, design: .monospaced))
                .foregroundStyle(BotanicalTheme.sageAccent)
            if let slots = item.colorSlots, !slots.isEmpty {
                HStack(spacing: 18) {
                    ForEach(slots, id: \.key) { slot in
                        HStack(spacing: 10) {
                            Circle().fill(Color(hex: slot.default)).frame(width: 24, height: 24)
                            Text(slot.label).font(.system(size: 20, weight: .semibold)).foregroundStyle(.white)
                        }
                        .padding(.horizontal, 18)
                        .padding(.vertical, 10)
                        .botanicalGlass(cornerRadius: 16)
                    }
                }
            }
            Spacer()
        }
        .padding(72)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(BotanicalTheme.background.ignoresSafeArea())
    }
}
