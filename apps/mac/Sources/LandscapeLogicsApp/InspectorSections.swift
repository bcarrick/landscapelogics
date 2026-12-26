// Building blocks for the shorter Project Settings inspector: remembered collapsible sections,
// "More" folds for rarely changed settings, compact import tiles, and the bearings sheet.

import LandscapeLogicsCore
import SwiftUI

/// A form section that collapses to its title and a one-line summary. Its open state is
/// remembered per id under groundwork.section.<id>.
struct InspectorSection<Content: View>: View {
    let title: String
    let summary: String?
    @AppStorage private var expanded: Bool
    @ViewBuilder let content: () -> Content

    init(_ title: String, id: String, open: Bool, summary: String? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.summary = summary
        self.content = content
        _expanded = AppStorage(wrappedValue: open, "groundwork.section.\(id)")
    }

    var body: some View {
        Section {
            DisclosureGroup(isExpanded: $expanded) {
                content()
            } label: {
                HStack(spacing: 8) {
                    Text(title).font(.headline)
                    Spacer(minLength: 6)
                    if !expanded, let summary, !summary.isEmpty {
                        Text(summary)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture { expanded.toggle() }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
            }
        }
    }
}

/// Settings people rarely change, folded inside a section.
struct MoreFold<Content: View>: View {
    let title: String
    @AppStorage private var expanded: Bool
    @ViewBuilder let content: () -> Content

    init(_ title: String = "More", id: String, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.content = content
        _expanded = AppStorage(wrappedValue: false, "groundwork.section.\(id)")
    }

    var body: some View {
        DisclosureGroup(title, isExpanded: $expanded) { content() }
            .foregroundStyle(.secondary)
    }
}

/// A compact square button with an icon above a short label.
struct ImportTile: View {
    let title: String
    let symbol: String
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: symbol)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(LandscapeLogicsStyle.accent)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .frame(maxWidth: .infinity, minHeight: 50)
            .contentShape(Rectangle())
        }
        .buttonStyle(LibraryTileStyle(selected: false, outlined: true))
        .help(help)
        .accessibilityHint(help)
    }
}

/// Draws the property line from surveyor bearings and distances.
struct BearingsSheet: View {
    let project: Project
    let edit: (String, (inout Project) -> Void) -> Void
    @Environment(\.dismiss) private var dismiss

    private struct Call: Identifiable {
        let id = UUID()
        var bearing = ""
        var distance = ""
    }

    @State private var calls = [Call(), Call(), Call(), Call()]
    @State private var close = true

    private var unit: Double { project.units == .imperial ? FT : 1 }

    private var parsed: [(azimuth: Double, distance: Double)]? {
        let filled = calls.filter { !$0.bearing.isEmpty || !$0.distance.isEmpty }
        guard filled.count >= 2 else { return nil }
        var out: [(Double, Double)] = []
        for c in filled {
            guard let a = Bearings.azimuth(c.bearing), let d = Double(c.distance.trimmingCharacters(in: .whitespaces)), d > 0 else { return nil }
            out.append((a, d * unit))
        }
        return out
    }

    private var misclosure: Double? {
        guard let parsed else { return nil }
        let pts = Bearings.trace(parsed, from: Vec2(0, 0), north: 0)
        return hypot(pts.last!.x, pts.last!.y)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Property Line from Bearings").font(.title3.weight(.semibold))
            Text("Enter each call as a bearing (N 45°30′ E, S45-30-00W) and a distance in \(project.units == .imperial ? "feet" : "meters"). The first corner starts at the lot’s southwest corner.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 6) {
                GridRow {
                    Text("Bearing").font(.caption).foregroundStyle(.secondary)
                    Text("Distance").font(.caption).foregroundStyle(.secondary)
                    Color.clear.frame(width: 1, height: 1)
                }
                ForEach($calls) { $call in
                    GridRow {
                        TextField("N 45°30′ E", text: $call.bearing)
                            .frame(width: 170)
                            .foregroundStyle(call.bearing.isEmpty || Bearings.azimuth(call.bearing) != nil ? Color.primary : Color.red)
                        TextField("0", text: $call.distance).frame(width: 90)
                        Button {
                            calls.removeAll { $0.id == call.id }
                        } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Remove call")
                        .disabled(calls.count <= 2)
                    }
                }
            }
            .textFieldStyle(.roundedBorder)
            Button { calls.append(Call()) } label: { Label("Add Call", systemImage: "plus") }
                .buttonStyle(.borderless)
            Toggle("Close the outline", isOn: $close)
            if let misclosure {
                Text("Misclosure: \(LengthFormat.format(misclosure, units: project.units))")
                    .font(.caption)
                    .foregroundStyle(misclosure > 0.3 ? .orange : .secondary)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Draw Property Line", action: apply)
                    .keyboardShortcut(.defaultAction)
                    .disabled(parsed == nil)
            }
        }
        .padding(20)
        .frame(width: 420)
    }

    private func apply() {
        guard let parsed else { return }
        let start = Vec2(project.site.x, project.site.y)
        var pts = Bearings.trace(parsed, from: start, north: project.site.north)
        if close, pts.count > 2, hypot(pts.last!.x - start.x, pts.last!.y - start.y) < 0.5 { pts.removeLast() }
        let line = Factory.propertyLine(pts.map { PathPoint(x: $0.x, y: $0.y) }, closed: close)
        edit("Draw Property Line from Bearings") { $0.objects.append(.propertyLine(line)) }
        let unitName = project.units == .imperial ? "ft" : "m"
        let text = calls.filter { !$0.bearing.isEmpty || !$0.distance.isEmpty }
            .map { "\($0.bearing.trimmingCharacters(in: .whitespaces))\t\($0.distance.trimmingCharacters(in: .whitespaces)) \(unitName)" }
            .joined(separator: "\n") + "\n"
        SiteFilesStore.shared.keep(project: project, kind: .bearings, data: Data(text.utf8), fileName: SiteFiles.bearingsFileName(),
                                   summary: "\(close ? "Closed property line" : "Property line"), \(parsed.count) calls")
        dismiss()
    }
}

/// The Analysis tab: compliance and setbacks, and sun-hours and drainage. Everything here is
/// computed only while the tab is showing.
struct AnalysisSections: View {
    let project: Project
    let model: EditorModel
    let edit: (String, (inout Project) -> Void) -> Void

    @State private var drainage: DrainageAnalysis?
    @State private var sun: SunHoursMap?

    var body: some View {
        let report = SiteCompliance.analyze(project, site: SiteModel(project))
        InspectorSection("Site Compliance & Setbacks", id: "analysis-compliance", open: true) {
            CompliancePopover(report: report, project: project, model: model, embedded: true, edit: edit)
                .id(project.planning.map { "\($0.frontSetback)-\($0.rearSetback)-\($0.sideSetback)-\($0.maxImperviousPercent)" } ?? "")
                .padding(.vertical, 4)
        }
        InspectorSection("Sun-Hours & Drainage", id: "analysis-sun", open: true) {
            Toggle("Sun-hours shade map", isOn: Bindable(model).showSunHoursOverlay)
            Picker("Season", selection: Bindable(model).sunOverlaySeason) {
                ForEach(SunSeason.allCases) { Text($0.rawValue).tag($0) }
            }
            if let sun, !sun.hours.isEmpty {
                let full = sun.hours.filter { $0 >= 6 }.count, shade = sun.hours.filter { $0 < 3 }.count
                LabeledContent("Full sun (6 h+)", value: "\(Int((Double(full) / Double(sun.hours.count) * 100).rounded()))% of lot")
                LabeledContent("Shade (under 3 h)", value: "\(Int((Double(shade) / Double(sun.hours.count) * 100).rounded()))% of lot")
            }
            Toggle("Drainage flow arrows & ponding", isOn: Bindable(model).showDrainageOverlay)
            if let drainage {
                LabeledContent("Average slope", value: String(format: "%.1f%%", drainage.averageSlopePercent))
                LabeledContent("Ponding zones", value: "\(drainage.pondingZones.count)")
                if !drainage.foundationWarnings.isEmpty {
                    Label("\(drainage.foundationWarnings.count) spot\(drainage.foundationWarnings.count == 1 ? "" : "s") drain toward the house", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
            }
        }
        .task(id: AnalysisKey(project: project, season: model.sunOverlaySeason)) {
            let p = project, season = model.sunOverlaySeason
            let result = await Task.detached(priority: .utility) {
                let site = SiteModel(p)
                return (SiteAnalysis.computeSunHours(p, site: site, season: season, resolution: 28),
                        SiteAnalysis.computeDrainage(p, site: site, gridResolution: 18))
            }.value
            guard !Task.isCancelled else { return }
            sun = result.0
            drainage = result.1
        }
    }

    private struct AnalysisKey: Equatable {
        let project: Project
        let season: SunSeason
    }
}
