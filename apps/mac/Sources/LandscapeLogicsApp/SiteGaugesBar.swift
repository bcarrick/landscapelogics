// Live Status Bar Budget Gauge & Impervious/Setback Compliance Pills + Popovers,
// plus compact 2D Plan legends for Drainage Flow Arrows and Sun-Hours Shade Map.

import LandscapeLogicsCore
import SwiftUI

struct SiteGaugesCluster: View {
    let project: Project
    let model: EditorModel
    let edit: (String, (inout Project) -> Void) -> Void

    @State private var showBudgetPopover = false
    @State private var showCompliancePopover = false

    private var report: SiteComplianceReport {
        SiteCompliance.analyze(project, site: SiteModel(project))
    }

    var body: some View {
        let rep = report
        HStack(spacing: 6) {
            budgetPill(rep.budget, settings: rep.settings)
            compliancePill(rep)
        }
    }

    // MARK: - Live Budget Gauge Pill

    private func budgetPill(_ b: BudgetSummary, settings: SitePlanningSettings) -> some View {
        let color: Color = {
            switch b.status {
            case .unset: LandscapeLogicsStyle.accent
            case .under: .green
            case .nearLimit: .orange
            case .over: .red
            }
        }()

        return Button {
            showBudgetPopover.toggle()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: b.status == .over ? "exclamationmark.triangle.fill" : "dollarsign.circle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(color)

                if let target = b.targetBudget, target > 0 {
                    Text("\(compactCurrency(b.grandTotal)) / \(compactCurrency(target))")
                        .font(.system(size: 11, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(b.status == .over ? .red : .primary)

                    // Mini horizontal gauge
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.primary.opacity(0.12))
                            Capsule().fill(color)
                                .frame(width: min(geo.size.width, max(2, geo.size.width * CGFloat(min(1, b.utilization)))))
                        }
                    }
                    .frame(width: 34, height: 5)
                } else {
                    Text(compactCurrency(b.grandTotal))
                        .font(.system(size: 11, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(.primary)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.11), in: Capsule())
            .overlay { Capsule().strokeBorder(color.opacity(0.28), lineWidth: 0.75) }
        }
        .buttonStyle(.plain)
        .help("Live Smart Data budget gauge — click to set target client budget and see category breakdown")
        .popover(isPresented: $showBudgetPopover, arrowEdge: .top) {
            BudgetGaugePopover(budget: b, settings: settings, edit: edit)
        }
    }

    // MARK: - Impervious Coverage & Setback Compliance Pill

    private func compliancePill(_ rep: SiteComplianceReport) -> some View {
        let issues = rep.issueCount
        let tint: Color = issues > 0 ? .red : rep.impervious.imperviousPercent >= rep.impervious.maxPercent * 0.88 ? .orange : .green
        let impPct = Int(rep.impervious.imperviousPercent.rounded())
        let maxPct = Int(rep.impervious.maxPercent.rounded())

        return Button {
            showCompliancePopover.toggle()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: issues > 0 ? "exclamationmark.shield.fill" : "checkmark.shield.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(tint)
                Text("Imp \(impPct)%/\(maxPct)%")
                    .font(.system(size: 11, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(rep.impervious.isOverLimit ? .red : .primary)
                if !rep.setbacks.violations.isEmpty {
                    Text("· \(rep.setbacks.violations.count) Setback")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(.red)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(tint.opacity(0.11), in: Capsule())
            .overlay { Capsule().strokeBorder(tint.opacity(0.28), lineWidth: 0.75) }
        }
        .buttonStyle(.plain)
        .help("Impervious coverage & property-line setback compliance checker — click to configure limits")
        .popover(isPresented: $showCompliancePopover, arrowEdge: .top) {
            CompliancePopover(report: rep, project: project, model: model, edit: edit)
        }
    }

    private func compactCurrency(_ v: Double) -> String {
        if v >= 1_000_000 { return String(format: "$%.2fM", v / 1_000_000) }
        if v >= 10_000 { return String(format: "$%.1fk", v / 1_000) }
        return v.formatted(.currency(code: "USD").precision(.fractionLength(0)))
    }
}

// MARK: - Budget Gauge Popover

private struct BudgetGaugePopover: View {
    let budget: BudgetSummary
    let settings: SitePlanningSettings
    let edit: (String, (inout Project) -> Void) -> Void

    @State private var targetText: String

    init(budget: BudgetSummary, settings: SitePlanningSettings, edit: @escaping (String, (inout Project) -> Void) -> Void) {
        self.budget = budget
        self.settings = settings
        self.edit = edit
        _targetText = State(initialValue: settings.targetBudget.map { String(format: "%.0f", $0) } ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Live Budget Gauge", systemImage: "dollarsign.circle.fill")
                    .font(.headline)
                Spacer()
                Text(fullCurrency(budget.grandTotal))
                    .font(.title3.weight(.bold))
                    .monospacedDigit()
                    .foregroundStyle(budget.status == .over ? .red : LandscapeLogicsStyle.accent)
            }

            HStack(spacing: 8) {
                Text("Client Target Budget ($)")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Spacer()
                TextField("e.g. 85000", text: $targetText)
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 110)
                    .onSubmit(commitBudget)
                Button("Set") { commitBudget() }
                    .controlSize(.small)
            }

            if let target = budget.targetBudget, target > 0 {
                VStack(alignment: .leading, spacing: 5) {
                    ProgressView(value: min(1.0, budget.utilization))
                        .tint(budget.status == .over ? .red : budget.status == .nearLimit ? .orange : .green)
                    HStack {
                        Text("\(Int((budget.utilization * 100).rounded()))% of \(fullCurrency(target))")
                            .font(.caption.weight(.semibold))
                        Spacer()
                        Text(budget.remaining >= 0
                             ? "\(fullCurrency(budget.remaining)) remaining"
                             : "\(fullCurrency(abs(budget.remaining))) OVER budget")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(budget.remaining >= 0 ? .green : .red)
                    }
                }
            }

            if !budget.categories.isEmpty {
                Divider()
                Text("Top Spend Categories")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                VStack(spacing: 5) {
                    ForEach(budget.categories.prefix(6)) { slice in
                        let frac = budget.grandTotal > 0 ? slice.total / budget.grandTotal : 0
                        HStack(spacing: 8) {
                            Text(slice.category)
                                .font(.caption)
                                .frame(width: 82, alignment: .leading)
                            GeometryReader { g in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(Color.primary.opacity(0.08))
                                    Capsule().fill(LandscapeLogicsStyle.accent.opacity(0.75))
                                        .frame(width: max(3, g.size.width * CGFloat(frac)))
                                }
                            }
                            .frame(height: 6)
                            Text(fullCurrency(slice.total))
                                .font(.caption.weight(.medium))
                                .monospacedDigit()
                                .frame(width: 64, alignment: .trailing)
                        }
                    }
                }
            }
        }
        .padding(16)
        .frame(width: 340)
    }

    private func commitBudget() {
        let cleaned = targetText.replacingOccurrences(of: "$", with: "").replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespaces)
        let val = Double(cleaned)
        edit("Set Target Budget") { p in
            var pl = p.planning ?? SitePlanningSettings()
            pl.targetBudget = (val != nil && val! > 0) ? val : nil
            p.planning = pl
        }
    }

    private func fullCurrency(_ v: Double) -> String {
        v.formatted(.currency(code: "USD").precision(.fractionLength(0)))
    }
}

// MARK: - Impervious & Setback Compliance Popover

struct CompliancePopover: View {
    var embedded = false
    let report: SiteComplianceReport
    let project: Project
    let model: EditorModel
    let edit: (String, (inout Project) -> Void) -> Void

    @State private var maxImp: Double
    @State private var countDecks: Bool
    @State private var frontFt: Double
    @State private var rearFt: Double
    @State private var sideFt: Double
    @State private var frontEdge: SetbackEdge

    init(report: SiteComplianceReport, project: Project, model: EditorModel, embedded: Bool = false, edit: @escaping (String, (inout Project) -> Void) -> Void) {
        self.embedded = embedded
        self.report = report
        self.project = project
        self.model = model
        self.edit = edit
        let s = report.settings
        let u = project.units == .imperial ? FT : 1.0
        _maxImp = State(initialValue: s.maxImperviousPercent)
        _countDecks = State(initialValue: s.countDecksAsImpervious)
        _frontFt = State(initialValue: (s.frontSetback / u * 10).rounded() / 10)
        _rearFt = State(initialValue: (s.rearSetback / u * 10).rounded() / 10)
        _sideFt = State(initialValue: (s.sideSetback / u * 10).rounded() / 10)
        _frontEdge = State(initialValue: s.frontEdge)
    }

    var body: some View {
        let imp = report.impervious
        let uLbl = project.units == .imperial ? "ft" : "m"

        VStack(alignment: .leading, spacing: 12) {
            HStack {
                if !embedded {
                    Label("Impervious & Setback Check", systemImage: "checkmark.shield")
                        .font(.headline)
                }
                Spacer()
                Toggle("Show on 2D Plan", isOn: Bindable(model).showSetbacksOverlay)
                    .toggleStyle(.switch)
                    .controlSize(.mini)
            }

            // Impervious Coverage Card
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Impervious Surface Coverage")
                        .font(.callout.weight(.semibold))
                    Spacer()
                    Text(String(format: "%.1f%% / %.0f%%", imp.imperviousPercent, imp.maxPercent))
                        .font(.callout.weight(.bold))
                        .monospacedDigit()
                        .foregroundStyle(imp.isOverLimit ? .red : .green)
                }
                ProgressView(value: min(1.0, imp.imperviousPercent / max(1, imp.maxPercent)))
                    .tint(imp.isOverLimit ? .red : imp.imperviousPercent >= imp.maxPercent * 0.88 ? .orange : .green)

                HStack {
                    Text("Lot: \(DataValue.area(imp.lotAreaM2).formatted(project.units))")
                    Spacer()
                    Text("Impervious: \(DataValue.area(imp.totalImperviousM2).formatted(project.units))")
                }
                .font(.caption)
                .foregroundStyle(.secondary)

                if imp.isOverLimit {
                    Text("Exceeds zoning cap by \(DataValue.area(imp.overageM2).formatted(project.units)). Consider permeable pavers or reducing hardscape.")
                        .font(.caption)
                        .foregroundStyle(.red)
                }

                HStack(spacing: 10) {
                    Text("Max %").font(.caption)
                    TextField("45", value: $maxImp, format: .number)
                        .textFieldStyle(.roundedBorder)
                        .labelsHidden()
                        .frame(width: 52)
                        .onSubmit(saveSettings)
                    Toggle("Count Wood Decks", isOn: $countDecks)
                        .font(.caption)
                        .onChange(of: countDecks) { saveSettings() }
                }
            }
            .padding(10)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))

            // Setback Settings
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Property-Line Setbacks (\(uLbl))").font(.callout.weight(.semibold))
                    Spacer()
                    Picker("Street Side", selection: $frontEdge) {
                        ForEach(SetbackEdge.allCases) { e in Text(e.label).tag(e) }
                    }
                    .labelsHidden()
                    .frame(width: 132)
                    .onChange(of: frontEdge) { saveSettings() }
                }
                HStack(spacing: 8) {
                    setbackField("Front", value: $frontFt)
                    setbackField("Rear", value: $rearFt)
                    setbackField("Sides", value: $sideFt)
                    if !embedded {
                        Button("Apply") { saveSettings() }
                            .controlSize(.small)
                    }
                }
                if embedded {
                    Button("Apply Setbacks") { saveSettings() }
                        .controlSize(.small)
                }
            }

            Divider()

            // Setback Violations List
            if report.setbacks.violations.isEmpty {
                Label("All houses, decks, pergolas, pools & kitchens are inside the buildable setback envelope.", systemImage: "checkmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.green)
            } else {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Setback Encroachments (\(report.setbacks.violations.count))")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.red)
                    ForEach(report.setbacks.violations) { v in
                        Button {
                            model.selection = v.objectID
                            model.showSetbacksOverlay = true
                        } label: {
                            HStack {
                                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red).font(.caption)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(v.objectName).font(.caption.weight(.semibold))
                                    Text("\(v.edges.joined(separator: ", ")) setback · over by \(LengthFormat.format(v.maxEncroachmentM, units: project.units))")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text("Select").font(.caption2).foregroundStyle(LandscapeLogicsStyle.accent)
                            }
                            .padding(.vertical, 3)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(embedded ? 0 : 16)
        .frame(width: embedded ? nil : 390)
    }

    private func setbackField(_ label: String, value: Binding<Double>) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption2).foregroundStyle(.secondary)
            TextField(label, value: value, format: .number)
                .textFieldStyle(.roundedBorder)
                .labelsHidden()
                .frame(width: 66)
                .onSubmit(saveSettings)
        }
    }

    private func saveSettings() {
        let u = project.units == .imperial ? FT : 1.0
        let f = max(0, frontFt * u)
        let r = max(0, rearFt * u)
        let s = max(0, sideFt * u)
        let imp = max(5, min(100, maxImp))
        let decks = countDecks
        let edge = frontEdge
        edit("Update Site Compliance Settings") { p in
            var pl = p.planning ?? SitePlanningSettings()
            pl.maxImperviousPercent = imp
            pl.countDecksAsImpervious = decks
            pl.frontSetback = f
            pl.rearSetback = r
            pl.sideSetback = s
            pl.frontEdge = edge
            p.planning = pl
        }
    }
}

// MARK: - 2D Plan Engineering Overlay Legend

struct PlanAnalysisLegendOverlay: View {
    let model: EditorModel

    var body: some View {
        if model.showSunHoursOverlay || model.showDrainageOverlay || model.showSetbacksOverlay {
            VStack(alignment: .leading, spacing: 6) {
                if model.showSunHoursOverlay {
                    HStack(spacing: 6) {
                        Image(systemName: "sun.max.fill").foregroundStyle(.orange).font(.caption2)
                        Text("Sun Hours (\(model.sunOverlaySeason.rawValue))").font(.system(size: 10.5, weight: .semibold))
                        legendChip("0–2h", Color(red: 0.19, green: 0.27, blue: 0.62))
                        legendChip("2–4h", Color(red: 0.16, green: 0.56, blue: 0.64))
                        legendChip("4–6h", Color(red: 0.94, green: 0.65, blue: 0.18))
                        legendChip("6h+", Color(red: 0.98, green: 0.86, blue: 0.24))
                    }
                }
                if model.showDrainageOverlay {
                    HStack(spacing: 6) {
                        Image(systemName: "water.waves.and.arrow.down").foregroundStyle(.blue).font(.caption2)
                        Text("Drainage Slope").font(.system(size: 10.5, weight: .semibold))
                        legendChip("<1% Flat", .gray)
                        legendChip("1–5% Ideal", .blue)
                        legendChip("5–10%", .orange)
                        legendChip(">10% Steep", .red)
                    }
                }
                if model.showSetbacksOverlay {
                    HStack(spacing: 6) {
                        Image(systemName: "rectangle.dashed").foregroundStyle(.red).font(.caption2)
                        Text("Setback Envelope Active").font(.system(size: 10.5, weight: .semibold))
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
            .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.primary.opacity(0.14)) }
            .shadow(color: .black.opacity(0.15), radius: 6, y: 2)
            .padding(12)
        }
    }

    private func legendChip(_ label: String, _ color: Color) -> some View {
        HStack(spacing: 3) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(label).font(.system(size: 9.5, weight: .medium))
        }
    }
}
