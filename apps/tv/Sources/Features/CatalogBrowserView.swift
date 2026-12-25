import SwiftUI

struct CatalogBrowserView: View {
    @State private var tab: Tab = .plants
    @State private var query = ""
    @State private var selectedPlant: PlantDef?
    @State private var selectedMaterial: MaterialDef?
    @State private var selectedItem: ItemDef?

    enum Tab: String, CaseIterable { case plants = "Plants", materials = "Hardscape", items = "Objects" }

    var body: some View {
        NavigationStack {
        VStack(alignment: .leading, spacing: 20) {
            HStack {
                Text("Catalog").font(.largeTitle.weight(.bold))
                Spacer()
                ForEach(Tab.allCases, id: \.self) { item in
                    Button(item.rawValue) { tab = item }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(tab == item ? BrandTheme.lime : Color.white.opacity(0.08), in: Capsule())
                        .foregroundStyle(tab == item ? BrandTheme.ink : .white)
                }
            }
            .padding(.horizontal, 80)
            .padding(.top, 36)
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 280), spacing: 22)], spacing: 22) {
                    switch tab {
                    case .plants:
                        ForEach(filteredPlants) { plant in
                            Button { selectedPlant = plant } label: { plantCard(plant) }
                                .buttonStyle(FocusCardButtonStyle())
                        }
                    case .materials:
                        ForEach(filteredMaterials) { material in
                            Button { selectedMaterial = material } label: { materialCard(material) }
                                .buttonStyle(FocusCardButtonStyle())
                        }
                    case .items:
                        ForEach(filteredItems) { item in
                            Button { selectedItem = item } label: { itemCard(item) }
                                .buttonStyle(FocusCardButtonStyle())
                        }
                    }
                }
                .padding(.horizontal, 80)
                .padding(.bottom, 60)
            }
        }
        .searchable(text: $query, prompt: "Search the Landscape Logics catalog")
        .sheet(item: $selectedPlant) { plant in
            plantDetail(plant)
        }
        .sheet(item: $selectedMaterial) { material in
            materialDetail(material)
        }
        .sheet(item: $selectedItem) { item in
            itemDetail(item)
        }
        }
    }

    private var filteredPlants: [PlantDef] {
        Catalog.shared.plants.filter { query.isEmpty || $0.common.localizedCaseInsensitiveContains(query) || $0.botanical.localizedCaseInsensitiveContains(query) }
    }
    private var filteredMaterials: [MaterialDef] {
        Catalog.shared.materials.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }
    }
    private var filteredItems: [ItemDef] {
        Catalog.shared.items.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }
    }

    private func plantCard(_ plant: PlantDef) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            RoundedRectangle(cornerRadius: 18)
                .fill(Color(hex: plant.foliage))
                .frame(height: 150)
                .overlay {
                    Text(plant.evergreen ? "Evergreen" : "Deciduous")
                        .font(.caption.weight(.bold))
                        .padding(8)
                        .background(.black.opacity(0.35), in: Capsule())
                }
            Text(plant.common).font(.headline).lineLimit(1)
            Text(plant.botanical).italic().foregroundStyle(BrandTheme.mist).lineLimit(1)
            Text("Zones \(plant.zones.first ?? 0)–\(plant.zones.last ?? 0) · \(plant.sun ?? "sun varies")")
                .font(.caption)
        }
        .padding(14)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private func materialCard(_ material: MaterialDef) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            RoundedRectangle(cornerRadius: 18).fill(Color(hex: material.color)).frame(height: 150)
            Text(material.name).font(.headline).lineLimit(2)
            Text(material.category).foregroundStyle(BrandTheme.mist)
        }
        .padding(14)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private func itemCard(_ item: ItemDef) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Image("CatalogPlaceholder").resizable().scaledToFill().frame(height: 150).clipped()
            Text(item.name).font(.headline).lineLimit(2)
            Text(item.category).foregroundStyle(BrandTheme.mist)
        }
        .padding(14)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private func plantDetail(_ plant: PlantDef) -> some View {
        let tier = Catalog.shared.priceTier(for: plant)
        return VStack(alignment: .leading, spacing: 16) {
            Text(plant.common).font(.largeTitle.weight(.bold))
            Text(plant.botanical).italic().font(.title2)
            Text("Mature \(plant.height.formatted()) m × \(plant.spread.formatted()) m")
            Text("USDA zones \(plant.zones.map(String.init).joined(separator: ", "))")
            Text("Sun: \(plant.sun ?? "—")   Water: \(plant.water ?? "—")")
            Text("Containers: \(plant.containers.map { Catalog.shared.containerLabel($0) }.joined(separator: ", "))")
            Text("Pricing tier: \(tier.label) · \(ProposalMath.money(tier.usd)) installed")
                .font(.title3.weight(.semibold))
            Button("Close") { selectedPlant = nil }
        }
        .padding(60)
    }

    private func materialDetail(_ material: MaterialDef) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(material.name).font(.largeTitle.weight(.bold))
            Text(material.category).font(.title2)
            Text("Tile size \(material.size.formatted()) m · roughness \(material.roughness.formatted())")
            RoundedRectangle(cornerRadius: 20).fill(Color(hex: material.color)).frame(height: 180)
            Button("Close") { selectedMaterial = nil }
        }
        .padding(60)
    }

    private func itemDetail(_ item: ItemDef) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(item.name).font(.largeTitle.weight(.bold))
            Text("\(item.category) \(item.subcategory ?? "")")
            if item.size.count == 3 {
                Text("Size \(item.size[0].formatted()) × \(item.size[1].formatted()) × \(item.size[2].formatted()) m")
            }
            Button("Close") { selectedItem = nil }
        }
        .padding(60)
    }
}
