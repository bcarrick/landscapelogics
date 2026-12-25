// The studio's real catalog: plants, paving and furnishings, drawn from the same models the designs use.

import ShowroomKit
import SwiftUI

struct CatalogView: View {
    @Environment(AppModel.self) private var app
    @State private var kind = CatalogEntry.Kind.plants
    @State private var category: String?
    @State private var picked: CatalogEntry?

    var body: some View {
        let list = CatalogBook.find(kind, category: category)
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                HStack(spacing: 20) {
                    Text("Catalog").font(.screen)
                    Spacer()
                    ForEach(CatalogEntry.Kind.allCases) { k in Button(k.rawValue) { kind = k; category = nil }.buttonStyle(PillStyle(selected: kind == k)).accessibilityIdentifier("catalog-\(k)") }
                }.padding(.horizontal, Brand.edge).shelfFocus()
                ScrollView(.horizontal) {
                    HStack(spacing: 18) {
                        Button("All \(CatalogBook.find(kind, category: nil).count)") { category = nil }.buttonStyle(PillStyle(selected: category == nil))
                        ForEach(CatalogBook.categories(kind), id: \.self) { c in Button(CatalogBook.title(c)) { category = c }.buttonStyle(PillStyle(selected: category == c)) }
                    }.padding(.horizontal, Brand.edge).padding(.vertical, 14)
                }.scrollClipDisabled().shelfFocus()
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(405), spacing: 46), count: 4), spacing: 50) {
                    ForEach(list) { e in Button { picked = e } label: { tile(e) }.buttonStyle(.borderless) }
                }.padding(.horizontal, Brand.edge).padding(.bottom, 80).shelfFocus()
            }
        }
        .scrollClipDisabled().ignoresSafeArea(edges: .horizontal)
        .fullScreenCover(item: $picked) { e in CatalogDetail(entries: list, entry: e) }
    }

    private func tile(_ e: CatalogEntry) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            CatalogPicture(entry: e).frame(width: 405, height: 304).clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous)).modifier(FocusRing()).hoverEffect(.highlight)
            Text(e.name).font(.cardTitle).lineLimit(1).padding(.top, 18)
            HStack {
                Text(e.detail).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
                Spacer(minLength: 8)
                if let low = e.prices.map(\.price).min(), app.features.isOn(.estimates) { Text(low == low.rounded() ? Money.whole(low) : Money.exact(low)).foregroundStyle(Brand.lime).fixedSize() }
            }.font(.small)
        }.frame(width: 405, alignment: .leading)
    }
}

struct CatalogDetail: View {
    let entries: [CatalogEntry]
    @State var entry: CatalogEntry
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            BotanicalBackground()
            HStack(alignment: .center, spacing: 80) {
                CatalogPicture(entry: entry, maxPixels: 1280).id(entry.id).frame(width: 880, height: 700).clipShape(RoundedRectangle(cornerRadius: 34, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 34, style: .continuous).strokeBorder(.white.opacity(0.18), lineWidth: 2))
                VStack(alignment: .leading, spacing: 22) {
                    Eyebrow(CatalogBook.title(entry.category))
                    Text(entry.name).font(.screen).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                    if entry.kind == .plants { Text(entry.detail).font(.shelf).italic().foregroundStyle(.white.opacity(0.75)).lineLimit(1) }
                    VStack(alignment: .leading, spacing: 16) {
                        ForEach(entry.facts) { f in
                            HStack(spacing: 20) { Image(systemName: f.symbol).foregroundStyle(Brand.lime).frame(width: 44); Text(f.name).foregroundStyle(.white.opacity(0.7)).frame(width: 210, alignment: .leading); Text(f.value).lineLimit(2) }.font(.read)
                        }
                    }
                    if app.features.isOn(.estimates), !entry.prices.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            ForEach(entry.prices) { p in HStack { Text(p.name); Spacer(); Text("\(p.price == p.price.rounded() ? Money.whole(p.price) : Money.exact(p.price)) \(p.unit)").foregroundStyle(Brand.lime) }.font(.read) }
                            Text("Your studio’s standard prices. A project can set its own.").font(.system(size: 23)).foregroundStyle(.white.opacity(0.6)).padding(.top, 4)
                        }.padding(28).glass()
                    }
                    HStack(spacing: 20) {
                        Button { go(-1) } label: { Label("Previous", systemImage: "chevron.left") }.buttonStyle(PillStyle())
                        Button { go(1) } label: { Label("Next", systemImage: "chevron.right") }.buttonStyle(PillStyle(prominent: true))
                        Button("Done") { dismiss() }.buttonStyle(PillStyle())
                    }.padding(.top, 10).shelfFocus()
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.padding(.horizontal, Brand.edge)
        }
        .animation(.easeInOut(duration: 0.25), value: entry)
    }
    private func go(_ by: Int) { if let i = entries.firstIndex(of: entry) { entry = entries[(i + by + entries.count) % entries.count] } }
}
