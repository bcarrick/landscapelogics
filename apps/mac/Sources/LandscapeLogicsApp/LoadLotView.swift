// Load a real property: address lookup, aerial imagery, terrain elevation and building footprints.

import LandscapeLogicsCore
import SwiftUI

struct LoadLotView: View {
    let project: Project
    let edit: (String, (inout Project) -> Void) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""
    @State private var results: [GeoResult] = []
    @State private var chosen: GeoResult?
    @State private var options = GISOptions()
    @State private var status = ""
    @State private var busy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Load Lot from Address").font(.title2.bold())
            Text("Looks up the address with OpenStreetMap, then loads aerial imagery to scale, terrain elevation and building footprints. The address is sent to OpenStreetMap, and imagery comes from the provider you choose.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                TextField("Street address, city", text: $address).textFieldStyle(.roundedBorder).onSubmit(search)
                Button("Search", action: search).disabled(address.trimmingCharacters(in: .whitespaces).isEmpty || busy)
            }
            if !results.isEmpty {
                List(results, selection: $chosen) { r in Text(r.label).lineLimit(2).tag(r) }
                    .frame(height: 130)
            }
            Form {
                Toggle("Aerial imagery", isOn: $options.imagery)
                if options.imagery {
                    Picker("Imagery source", selection: $options.source) {
                        ForEach(GIS.sources, id: \.id) { Text($0.label).tag($0.id) }
                    }
                }
                Toggle("Terrain elevation", isOn: $options.terrain)
                Toggle("Building footprints (as houses)", isOn: $options.buildings)
            }
            .formStyle(.grouped)
            .frame(height: options.imagery ? 190 : 150)
            HStack {
                if busy { ProgressView().controlSize(.small) }
                Text(status).font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Load", action: load).keyboardShortcut(.defaultAction).disabled(chosen == nil || busy)
            }
        }
        .padding(20)
        .frame(width: 560)
        .onAppear { address = project.info.address.isEmpty ? project.site.address : project.info.address }
    }

    private func search() {
        let q = address.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return }
        busy = true
        status = "Searching…"
        Task {
            do {
                results = try await GIS.geocode(q)
                chosen = results.first
                status = results.isEmpty ? "No matches. Try adding the city and state." : "\(results.count) match\(results.count == 1 ? "" : "es")."
            } catch {
                status = error.localizedDescription
            }
            busy = false
        }
    }

    private func load() {
        guard let geo = chosen else { return }
        busy = true
        let p = project, o = options
        Task {
            let r = await GIS.load(p, geo, options: o) { msg in Task { @MainActor in status = msg } }
            edit("Load Lot") { GIS.apply(r, to: &$0) }
            busy = false
            status = r.notes.joined(separator: " ")
            if r.notes.allSatisfy({ !$0.contains("wasn't") && !$0.contains("unavailable") }) { dismiss() }
        }
    }
}
