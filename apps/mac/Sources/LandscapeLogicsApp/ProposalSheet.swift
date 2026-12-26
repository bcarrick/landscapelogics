// Interactive Branded Client Proposal PDF sheet: configure quote details, deposit %,
// optional add-ons, terms, and branding with a live multi-page PDFKit preview,
// one-click PDF export, printing, and pre-filled mailto: proposal email handoff.

import AppKit
import LandscapeLogicsCore
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

struct ProposalSheet: View {
    let project: Project
    let edit: (String, (inout Project) -> Void) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var store = CRMStore.shared
    @State private var settings: ProposalSettings
    @State private var pdfData: Data?
    @State private var busy = false
    @State private var status = "Rendering 3D views…"
    @State private var errorMessage: String?
    @State private var showBrandSheet = false
    @State private var markAsSentOnExport = true
    @State private var renderTask: Task<Void, Never>?

    // Inline add-on creation
    @State private var newAddOnLabel = ""
    @State private var newAddOnDesc = ""
    @State private var newAddOnPrice = ""

    init(project: Project, edit: @escaping (String, (inout Project) -> Void) -> Void) {
        self.project = project
        self.edit = edit
        let brand = CRMStore.shared.brand
        let existing = project.crm?.proposal ?? ProposalSettings(
            quoteNumber: ProposalSettings.defaultQuoteNumber(sequence: max(1, brand.nextQuoteSequence)),
            depositPercent: brand.defaultDepositPercent,
            paymentSchedule: brand.defaultPaymentSchedule,
            terms: brand.defaultTerms
        )
        _settings = State(initialValue: existing)
        let currentStage = project.crm?.stage ?? .designing
        _markAsSentOnExport = State(initialValue: currentStage == .lead || currentStage == .siteVisit || currentStage == .designing)
    }

    private var linkedClient: ClientRecord? {
        guard let cid = project.crm?.clientID else { return nil }
        return store.client(id: cid)
    }

    private var site: SiteModel { SiteModel(project) }

    private var baseTotal: Double {
        SmartData.estimate(project, site: site).reduce(0) { $0 + $1.total }
    }

    private var grandTotal: Double {
        baseTotal + settings.addOns.filter(\.included).reduce(0) { $0 + $1.price }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                WorkflowSheetHeader(
                    title: "Client Proposal PDF",
                    subtitle: "Combine your branding, 2D plan, 3D renders, plant schedule, estimate, and signature block.",
                    systemImage: "doc.text.image"
                )
                Button {
                    showBrandSheet = true
                } label: {
                    Label(store.brand.companyName.isEmpty ? "Set Company Logo & Brand…" : "Company Brand…", systemImage: "building.2")
                }
                .help("Configure company logo, license #, contact details, and proposal defaults")
            }
            .padding(20)

            Divider()

            HSplitView {
                configForm
                    .frame(minWidth: 340, idealWidth: 375, maxWidth: 430)
                previewPane
                    .frame(minWidth: 460, idealWidth: 560)
            }

            Divider()

            footer
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
                .background(.bar)
        }
        .frame(minWidth: 880, idealWidth: 1020, minHeight: 620, idealHeight: 720)
        .sheet(isPresented: $showBrandSheet, onDismiss: {
            regeneratePreview()
        }) {
            BrandProfileSheet()
        }
        .alert("Proposal Export Error", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
        .task {
            await buildPDF(previewQuality: true)
        }
        .onDisappear {
            renderTask?.cancel()
            persistSettingsToProject()
        }
    }

    // MARK: - Left Configuration Form

    private var configForm: some View {
        Form {
            Section("Quote Details") {
                HStack {
                    TextField("Quote #", text: $settings.quoteNumber)
                    Button("Next #") {
                        settings.quoteNumber = store.allocateQuoteNumber()
                    }
                    .controlSize(.small)
                    .help("Generate the next sequential quote number")
                }
                DatePicker("Issue Date", selection: isoDateBinding(\.issueDate), displayedComponents: .date)
                DatePicker("Valid Until", selection: isoDateBinding(\.expirationDate), displayedComponents: .date)
            }

            Section("Investment & Payment") {
                LabeledContent("Smart Data Base") {
                    Text(formatCurrency(baseTotal)).monospacedDigit().foregroundStyle(.secondary)
                }
                LabeledContent("Proposal Total") {
                    Text(formatCurrency(grandTotal)).monospacedDigit().fontWeight(.semibold).foregroundStyle(LandscapeLogicsStyle.accent)
                }
                HStack {
                    Text("Deposit %")
                    Spacer()
                    TextField("30", value: $settings.depositPercent, format: .number)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 58)
                    Text("% (\(formatCurrency(grandTotal * settings.depositPercent / 100)))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Payment Schedule").font(.caption).foregroundStyle(.secondary)
                    TextEditor(text: $settings.paymentSchedule)
                        .font(.callout)
                        .frame(height: 54)
                        .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(Color(nsColor: .separatorColor)) }
                }
            }

            Section("Monthly Financing Offer") {
                Toggle("Show Monthly Financing Line", isOn: $settings.showFinancing)
                if settings.showFinancing {
                    HStack {
                        Text("Est. Monthly")
                        Spacer()
                        Text(FinancingCalculator.formattedMonthly(principal: grandTotal, aprPercent: settings.financingAPR, termMonths: settings.financingTermMonths))
                            .fontWeight(.semibold)
                            .foregroundStyle(LandscapeLogicsStyle.accent)
                            .monospacedDigit()
                    }
                    HStack {
                        Text("APR %")
                        Spacer()
                        TextField("8.99", value: $settings.financingAPR, format: .number)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 68)
                    }
                    Picker("Term", selection: $settings.financingTermMonths) {
                        Text("36 months (3 yr)").tag(36)
                        Text("60 months (5 yr)").tag(60)
                        Text("84 months (7 yr)").tag(84)
                        Text("120 months (10 yr)").tag(120)
                        Text("144 months (12 yr)").tag(144)
                    }
                    TextField("Promo Note", text: $settings.financingPromoNote)
                        .font(.caption)
                }
            }

            Section("Scope Summary") {
                TextEditor(text: $settings.scopeSummary)
                    .font(.callout)
                    .frame(height: 62)
                    .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(Color(nsColor: .separatorColor)) }
                Text("Leave blank to auto-generate a summary from your design features.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Section("Optional Upgrades & Add-Ons") {
                ForEach($settings.addOns) { $addOn in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            Toggle("", isOn: $addOn.included)
                                .labelsHidden()
                                .help(addOn.included ? "Included in total" : "Shown as optional upgrade checkbox")
                            TextField("Upgrade title", text: $addOn.label)
                                .font(.callout.weight(.medium))
                            TextField("Price", value: $addOn.price, format: .currency(code: "USD"))
                                .multilineTextAlignment(.trailing)
                                .frame(width: 86)
                            Button(role: .destructive) {
                                settings.addOns.removeAll { $0.id == addOn.id }
                            } label: {
                                Image(systemName: "trash").font(.caption)
                            }
                            .buttonStyle(.borderless)
                        }
                        HStack {
                            Text(addOn.included ? "Included in Total" : "Optional Checkbox")
                                .font(.caption2)
                                .foregroundStyle(addOn.included ? LandscapeLogicsStyle.accent : .secondary)
                            Spacer()
                            TextField("Short note (optional)", text: $addOn.description)
                                .font(.caption)
                                .textFieldStyle(.plain)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.trailing)
                        }
                    }
                    .padding(.vertical, 2)
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        TextField("Add upgrade (e.g. Low-Voltage Lighting)", text: $newAddOnLabel)
                        TextField("$", text: $newAddOnPrice)
                            .frame(width: 68)
                        Button {
                            addAddOn()
                        } label: {
                            Image(systemName: "plus.circle.fill")
                        }
                        .buttonStyle(.borderless)
                        .disabled(newAddOnLabel.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    TextField("Description (optional)", text: $newAddOnDesc)
                        .font(.caption)
                }
            }

            Section("Included Pages") {
                Toggle("2D Site Plan", isOn: $settings.includePlan)
                Toggle("3D Perspective Showcase", isOn: $settings.includeHeroRenders)
                Toggle("Plant Schedule", isOn: $settings.includePlantSchedule)
                Toggle("4-Season Bloom & Color Calendar", isOn: $settings.includeBloomCalendar)
                Toggle("Itemized Smart Data Estimate", isOn: $settings.includeEstimate)
                Toggle("Terms & Client Signature Block", isOn: $settings.includeSignatureBlock)
            }

            Section("Terms & Conditions") {
                TextEditor(text: $settings.terms)
                    .font(.caption)
                    .frame(height: 88)
                    .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(Color(nsColor: .separatorColor)) }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - Right Live PDF Preview

    private var previewPane: some View {
        VStack(spacing: 0) {
            HStack {
                Label("Live Proposal Preview", systemImage: "doc.richtext")
                    .font(.callout.weight(.semibold))
                Spacer()
                if let data = pdfData, let doc = PDFDocument(data: data) {
                    Text("\(doc.pageCount) \(doc.pageCount == 1 ? "page" : "pages")")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Button {
                    regeneratePreview()
                } label: {
                    Label("Refresh Preview", systemImage: "arrow.clockwise")
                }
                .controlSize(.small)
                .disabled(busy)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Color(nsColor: .controlBackgroundColor))

            Divider()

            ZStack {
                if let pdfData {
                    ProposalPDFPreviewView(data: pdfData)
                } else if !busy {
                    ContentUnavailableView("No Preview Yet", systemImage: "doc.text.image", description: Text("Click Refresh Preview to render your proposal."))
                }
                if busy {
                    VStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.regular)
                        Text(status)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    .padding(18)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .underPageBackgroundColor))
        }
    }

    // MARK: - Footer

    private var footer: some View {
        HStack(spacing: 10) {
            Button {
                emailProposal()
            } label: {
                Label("Email Proposal…", systemImage: "envelope")
            }
            .help("Open your Mail app with client address, quote #, and investment summary pre-filled")

            Button {
                exportTearSheetPDF()
            } label: {
                Label("Crew / Nursery Tear-Sheet…", systemImage: "checklist")
            }
            .help("Export internal Crew & Nursery pull-list PDF (no pricing, +10% material waste, keyed 2D field map)")

            Button {
                printProposal()
            } label: {
                Label("Print…", systemImage: "printer")
            }
            .disabled(pdfData == nil || busy)

            Spacer()

            Toggle("Mark as Proposal Sent", isOn: $markAsSentOnExport)
                .toggleStyle(.checkbox)
                .font(.callout)

            Button("Cancel") { dismiss() }
                .keyboardShortcut(.cancelAction)

            Button {
                exportHighResPDF()
            } label: {
                Label("Export Proposal PDF…", systemImage: "square.and.arrow.up")
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.defaultAction)
            .disabled(busy)
        }
    }

    // MARK: - Actions

    private func addAddOn() {
        let label = newAddOnLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !label.isEmpty else { return }
        let cleaned = newAddOnPrice.replacingOccurrences(of: "$", with: "").replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespaces)
        let price = Double(cleaned) ?? 0
        settings.addOns.append(ProposalAddOn(
            label: label,
            description: newAddOnDesc.trimmingCharacters(in: .whitespacesAndNewlines),
            price: price,
            included: false
        ))
        newAddOnLabel = ""
        newAddOnDesc = ""
        newAddOnPrice = ""
        regeneratePreview()
    }

    private func persistSettingsToProject() {
        let current = settings
        edit("Update Proposal Settings") { p in
            var crm = p.crm ?? ProjectCRM()
            crm.proposal = current
            p.crm = crm
        }
    }

    private func regeneratePreview() {
        renderTask?.cancel()
        renderTask = Task { await buildPDF(previewQuality: true) }
    }

    private func buildPDF(previewQuality: Bool) async {
        busy = true
        status = previewQuality ? "Rendering proposal preview…" : "Rendering high-resolution 3D views…"
        defer { busy = false }
        let renderer = ProposalPDFRenderer(
            project: project,
            brand: store.brand,
            client: linkedClient,
            settings: settings
        )
        await renderer.prepareRenders(previewQuality: previewQuality)
        guard !Task.isCancelled else { return }
        pdfData = renderer.renderPDF()
    }

    private func exportHighResPDF() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        let safeName = project.name.replacingOccurrences(of: "/", with: "-")
        panel.nameFieldStringValue = "\(safeName) - Proposal \(settings.quoteNumber).pdf"
        guard panel.runModal() == .OK, let url = panel.url else { return }

        renderTask?.cancel()
        renderTask = Task {
            await buildPDF(previewQuality: false)
            guard let data = pdfData else {
                errorMessage = "Failed to generate proposal PDF data."
                return
            }
            do {
                try data.write(to: url, options: .atomic)
                let quoteNum = settings.quoteNumber
                SavedDocumentsStore.shared.keep(project: project, kind: .proposal, data: data, fileName: url.lastPathComponent,
                                                total: grandTotal, quoteNumber: quoteNum)
                DesignVersionsStore.shared.keep(project, reason: .proposal, quoteNumber: quoteNum)
                let shouldMarkSent = markAsSentOnExport
                let currentSettings = settings
                edit("Export Client Proposal") { p in
                    var crm = p.crm ?? ProjectCRM()
                    crm.proposal = currentSettings
                    if shouldMarkSent && (crm.stage == .lead || crm.stage == .siteVisit || crm.stage == .designing) {
                        crm.stage = .proposalSent
                    }
                    crm.addActivity("Exported Branded Proposal PDF (\(quoteNum))", kind: .proposal)
                    p.crm = crm
                }
                CRMStore.shared.refreshProjects()
                NSWorkspace.shared.open(url)
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func exportTearSheetPDF() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        let safe = project.name.replacingOccurrences(of: "/", with: "-")
        panel.nameFieldStringValue = "\(safe) - Crew & Nursery Tear-Sheet.pdf"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let renderer = TearSheetPDFRenderer(project: project, brand: store.brand, client: linkedClient)
        let data = renderer.renderPDF()
        do {
            try data.write(to: url, options: .atomic)
            SavedDocumentsStore.shared.keep(project: project, kind: .tearSheet, data: data, fileName: url.lastPathComponent,
                                            quoteNumber: settings.quoteNumber)
            NSWorkspace.shared.open(url)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func printProposal() {
        guard let pdfData, let doc = PDFDocument(data: pdfData) else { return }
        let info = NSPrintInfo.shared.copy() as! NSPrintInfo
        info.paperSize = NSSize(width: 612, height: 792)
        info.orientation = .portrait
        info.topMargin = 0; info.bottomMargin = 0; info.leftMargin = 0; info.rightMargin = 0
        guard let op = doc.printOperation(for: info, scalingMode: .pageScaleToFit, autoRotate: false) else { return }
        op.jobTitle = "\(project.name) — Proposal \(settings.quoteNumber)"
        op.run()
    }

    private func emailProposal() {
        var tempProject = project
        var crm = tempProject.crm ?? ProjectCRM()
        crm.proposal = settings
        tempProject.crm = crm
        if let mailto = CRMExport.proposalMailtoURL(project: tempProject, site: site, brand: store.brand, client: linkedClient) {
            NSWorkspace.shared.open(mailto)
            let q = settings.quoteNumber
            edit("Log Proposal Email") { p in
                var c = p.crm ?? ProjectCRM()
                c.proposal = settings
                c.addActivity("Drafted proposal email (\(q))", kind: .email)
                p.crm = c
            }
        }
    }

    private func isoDateBinding(_ keyPath: WritableKeyPath<ProposalSettings, String>) -> Binding<Date> {
        Binding(
            get: { CRMDate.parseISO(settings[keyPath: keyPath]) ?? Date() },
            set: { settings[keyPath: keyPath] = CRMDate.isoString($0) }
        )
    }

    private func formatCurrency(_ v: Double) -> String {
        let f = NumberFormatter()
        f.numberStyle = .currency
        f.currencyCode = "USD"
        f.maximumFractionDigits = 0
        return f.string(from: NSNumber(value: v)) ?? "$\(Int(v.rounded()))"
    }
}

private struct ProposalPDFPreviewView: NSViewRepresentable {
    let data: Data

    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.displaysPageBreaks = true
        view.backgroundColor = NSColor.underPageBackgroundColor
        view.document = PDFDocument(data: data)
        return view
    }

    func updateNSView(_ view: PDFView, context: Context) {
        view.document = PDFDocument(data: data)
    }
}
