import SwiftUI

struct CatalogView: View {
    @EnvironmentObject private var store: TVStore
    @State private var query = ""
    @State private var category = "All"
    @State private var selected: CatalogItem?

    private var categories: [String] {
        ["All"] + Array(Set(store.catalog.map(\.category))).sorted()
    }
    private var filtered: [CatalogItem] {
        store.catalog.filter { item in
            (category == "All" || item.category == category)
            && (query.isEmpty || "\(item.name) \(item.botanicalName) \(item.description)"
                .localizedCaseInsensitiveContains(query))
        }
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 24) {
                HStack {
                    Text("Plant, Hardscape & Material Catalog").font(.largeTitle.weight(.bold))
                    Spacer()
                    Text("\(filtered.count) items").foregroundStyle(.secondary)
                    TextField("Search the native catalog", text: $query).frame(width: 620)
                }
                ScrollView(.horizontal) {
                    HStack(spacing: 14) {
                        ForEach(categories, id: \.self) { value in
                            FilterPill(title: value, selected: category == value) { category = value }
                        }
                    }
                }
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 26), count: 4), spacing: 28) {
                        ForEach(filtered) { item in
                            CatalogCard(item: item) { selected = item }
                        }
                    }.padding(.vertical, 24)
                }
            }
            .padding(.horizontal, 80).padding(.vertical, 40)
            .sheet(item: $selected) { item in CatalogDetail(item: item) }
        }
    }
}

struct CatalogCard: View {
    let item: CatalogItem
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 18).fill(background)
                    Image(systemName: symbol).font(.system(size: 78))
                        .foregroundStyle(.white.opacity(0.88))
                }.frame(height: 230)
                Text(item.name).font(.title3.weight(.semibold)).lineLimit(2)
                Text(item.botanicalName.isEmpty ? item.category : item.botanicalName)
                    .font(.callout).italic(!item.botanicalName.isEmpty).foregroundStyle(.secondary).lineLimit(1)
                Text(item.sizeDescription).font(.caption).foregroundStyle(Color.llLime)
                Spacer()
            }
            .padding(20).frame(height: 390)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24))
        }
        .buttonStyle(.plain).hoverEffect(.highlight)
    }

    private var background: LinearGradient {
        if let hex = item.color, let color = Color(hex: hex) {
            return LinearGradient(colors: [color, color.opacity(0.35)], startPoint: .topLeading, endPoint: .bottomTrailing)
        }
        return LinearGradient(colors: [Color.llEmerald.opacity(0.76), Color.llInk], startPoint: .topLeading, endPoint: .bottomTrailing)
    }
    private var symbol: String {
        if item.category.localizedCaseInsensitiveContains("plant") || item.category.localizedCaseInsensitiveContains("tree") {
            return "leaf.fill"
        }
        if item.category.localizedCaseInsensitiveContains("material") {
            return "square.stack.3d.down.right.fill"
        }
        return "cube.fill"
    }
}

struct CatalogDetail: View {
    let item: CatalogItem
    var body: some View {
        HStack(spacing: 60) {
            CatalogCard(item: item) {}.frame(width: 560)
            VStack(alignment: .leading, spacing: 24) {
                Text(item.name).font(.system(size: 58, weight: .bold, design: .rounded))
                if !item.botanicalName.isEmpty { Text(item.botanicalName).font(.title2).italic().foregroundStyle(.secondary) }
                DetailRow(label: "Category", value: item.category)
                DetailRow(label: "Mature size", value: item.sizeDescription)
                if let sun = item.sun { DetailRow(label: "Sun", value: sun.capitalized) }
                if !item.zones.isEmpty { DetailRow(label: "Zones", value: item.zones.map(String.init).joined(separator: ", ")) }
                if !item.description.isEmpty { DetailRow(label: "Characteristics", value: item.description) }
                Text("Plant, hardscape, and material data is generated from the shared LandscapeLogics catalog.")
                    .foregroundStyle(.secondary).padding(.top, 20).frame(maxWidth: 800)
            }
            .frame(maxWidth: 900, alignment: .leading)
        }
        .padding(90).background(BotanicalBackground())
    }
}

struct DetailRow: View {
    let label: String
    let value: String
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label.uppercased()).font(.caption.weight(.bold)).foregroundStyle(Color.llLime)
            Text(value).font(.title3)
        }
    }
}

private extension Color {
    init?(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard cleaned.count == 6, let value = UInt64(cleaned, radix: 16) else { return nil }
        self.init(red: Double((value >> 16) & 0xff) / 255,
                  green: Double((value >> 8) & 0xff) / 255,
                  blue: Double(value & 0xff) / 255)
    }
}
