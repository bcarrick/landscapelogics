// Central Client Directory + Good / Better / Best Multi-Option Comparison + Property Captures link.

import AppKit
import LandscapeLogicsCore
import SwiftUI

struct ClientDirectoryView: View {
    let store: CRMStore
    @State private var search = ""
    @State private var selectedID: String?
    @State private var showNewClient = false
    @State private var newOptionClient: ClientRecord?
    @State private var cloneSource: ProjectSummary?

    private var filteredClients: [ClientRecord] {
        let q = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return store.clients }
        return store.clients.filter {
            $0.name.lowercased().contains(q)
                || $0.email.lowercased().contains(q)
                || $0.address.lowercased().contains(q)
                || $0.phone.lowercased().contains(q)
                || $0.leadSource.lowercased().contains(q)
        }
    }

    private var selectedClient: ClientRecord? {
        if let id = selectedID, let c = store.clients.first(where: { $0.id == id }) { return c }
        return filteredClients.first
    }

    var body: some View {
        HSplitView {
            // Left: Client List
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        TextField("Search clients…", text: $search)
                            .textFieldStyle(.plain)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .background(LandscapeLogicsStyle.raisedSurface, in: RoundedRectangle(cornerRadius: 7))
                    Button { showNewClient = true } label: {
                        Image(systemName: "person.badge.plus")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .help("Add a new client to the directory")
                }
                .padding(12)
                Divider()

                if filteredClients.isEmpty {
                    ContentUnavailableView(
                        store.clients.isEmpty ? "No Clients Yet" : "No Matching Clients",
                        systemImage: "person.2",
                        description: Text(store.clients.isEmpty
                            ? "Add clients centrally so their contact info, options (Good / Better / Best), and property captures stay linked."
                            : "Try another name, email, or address.")
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List(selection: $selectedID) {
                        ForEach(filteredClients) { client in
                            let linked = store.projects(for: client)
                            let maxVal = linked.map(\.estimateTotal).max() ?? 0
                            VStack(alignment: .leading, spacing: 3) {
                                HStack {
                                    Text(client.name.isEmpty ? "Unnamed Client" : client.name)
                                        .font(.headline)
                                        .lineLimit(1)
                                    Spacer()
                                    if !linked.isEmpty {
                                        Text("\(linked.count) \(linked.count == 1 ? "design" : "options")")
                                            .font(.caption2.weight(.semibold))
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(LandscapeLogicsStyle.accent.opacity(0.18), in: Capsule())
                                            .foregroundStyle(LandscapeLogicsStyle.accent)
                                    }
                                }
                                if !client.address.isEmpty {
                                    Text(client.address)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                HStack(spacing: 8) {
                                    if !client.leadSource.isEmpty {
                                        Text(client.leadSource).font(.caption2).foregroundStyle(.secondary)
                                    }
                                    if !client.budgetRange.isEmpty {
                                        Text("· \(client.budgetRange)").font(.caption2).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if maxVal > 0 {
                                        Text(currency(maxVal))
                                            .font(.caption.weight(.semibold))
                                            .monospacedDigit()
                                    }
                                }
                            }
                            .padding(.vertical, 4)
                            .tag(client.id)
                        }
                    }
                    .listStyle(.sidebar)
                }
            }
            .frame(minWidth: 260, idealWidth: 290, maxWidth: 360)

            // Right: Client Card + Multi-Option Good/Better/Best Comparison + Captures
            if let client = selectedClient {
                ClientDetailPane(
                    client: client,
                    store: store,
                    onNewOption: { src in
                        cloneSource = src
                        newOptionClient = client
                    },
                    onDeleted: { selectedID = nil }
                )
            } else {
                ContentUnavailableView(
                    "Select a Client",
                    systemImage: "person.crop.rectangle",
                    description: Text("View contact details, compare Good / Better / Best design options side by side, and jump into property captures.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .sheet(isPresented: $showNewClient) {
            NewClientSheet { created in
                let saved = store.upsertClient(created)
                selectedID = saved.id
            }
        }
        .sheet(item: $newOptionClient) { client in
            NewOptionSheet(client: client, source: cloneSource) { name, optionLabel, stage in
                store.createProject(name: name, client: client, optionLabel: optionLabel, stage: stage, basedOn: cloneSource?.url)
            }
        }
    }

    private func currency(_ v: Double) -> String {
        v.formatted(.currency(code: "USD").precision(.fractionLength(0)))
    }
}

private struct ClientDetailPane: View {
    let client: ClientRecord
    let store: CRMStore
    let onNewOption: (ProjectSummary?) -> Void
    let onDeleted: () -> Void

    @State private var draft: ClientRecord
    @State private var confirmDelete = false
    @State private var showShare = false

    init(client: ClientRecord, store: CRMStore, onNewOption: @escaping (ProjectSummary?) -> Void, onDeleted: @escaping () -> Void) {
        self.client = client
        self.store = store
        self.onNewOption = onNewOption
        self.onDeleted = onDeleted
        _draft = State(initialValue: client)
    }

    /// The draft's requirements; left unset (as saved) until something is typed, so viewing a client changes nothing.
    private var requirementsBinding: Binding<String> {
        Binding(
            get: { draft.requirements ?? "" },
            set: { v in draft.requirements = v.isEmpty && client.requirements == nil ? nil : String(v.prefix(ClientRequirements.maxLength)) }
        )
    }

    var body: some View {
        let linked = store.projects(for: client)
        let captures = store.captureFolders(matching: client)
        let baseEstimate = linked.map(\.estimateTotal).filter { $0 > 0 }.min()

        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                // Header
                HStack(alignment: .top, spacing: 14) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12)
                            .fill(LandscapeLogicsStyle.accent.opacity(0.2))
                            .frame(width: 48, height: 48)
                        Text(initials(client.name))
                            .font(.title3.weight(.bold))
                            .foregroundStyle(LandscapeLogicsStyle.accent)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(client.name.isEmpty ? "Unnamed Client" : client.name)
                            .font(.title2.weight(.semibold))
                        if !client.address.isEmpty {
                            Label(client.address, systemImage: "mappin.and.ellipse")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    if !client.email.isEmpty, let url = URL(string: "mailto:\(client.email)") {
                        Button { NSWorkspace.shared.open(url) } label: {
                            Label("Email", systemImage: "envelope")
                        }
                    }
                    Button { showShare = true } label: {
                        Label("Share with Homeowner…", systemImage: "link")
                    }
                    .help("A link where the homeowner spins each design around in 3D, picks a favorite and sends comments")
                    Button { onNewOption(nil) } label: {
                        Label("New Option…", systemImage: "plus")
                    }
                    .buttonStyle(.borderedProminent)
                }

                // Editable Client Record Card
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Client Information").font(.headline)
                        Spacer()
                        if draft != client {
                            Button("Save Changes") { store.upsertClient(draft) }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                        }
                    }
                    Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 8) {
                        GridRow {
                            field("Full Name", text: $draft.name)
                            field("Phone", text: $draft.phone)
                        }
                        GridRow {
                            field("Email", text: $draft.email)
                            field("Property Address", text: $draft.address)
                        }
                        GridRow {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Lead Source").font(.caption).foregroundStyle(.secondary)
                                Picker("Lead Source", selection: $draft.leadSource) {
                                    ForEach(ClientRecord.commonLeadSources, id: \.self) { Text($0).tag($0) }
                                }
                                .labelsHidden()
                            }
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Budget Range").font(.caption).foregroundStyle(.secondary)
                                Picker("Budget Range", selection: $draft.budgetRange) {
                                    Text("Not specified").tag("")
                                    ForEach(ClientRecord.commonBudgetRanges, id: \.self) { Text($0).tag($0) }
                                }
                                .labelsHidden()
                            }
                        }
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Client Notes & Preferences").font(.caption).foregroundStyle(.secondary)
                        TextEditor(text: $draft.notes)
                            .font(.callout)
                            .frame(minHeight: 56, maxHeight: 90)
                            .padding(4)
                            .background(LandscapeLogicsStyle.subtleSurface, in: RoundedRectangle(cornerRadius: 6))
                            .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(LandscapeLogicsStyle.border) }
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Requirements (Design with AI starts from these)").font(.caption).foregroundStyle(.secondary)
                        TextEditor(text: requirementsBinding)
                            .font(.callout)
                            .frame(minHeight: 70, maxHeight: 140)
                            .padding(4)
                            .background(LandscapeLogicsStyle.subtleSurface, in: RoundedRectangle(cornerRadius: 6))
                            .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(LandscapeLogicsStyle.border) }
                    }
                }
                .padding(14)
                .background(LandscapeLogicsStyle.surface, in: RoundedRectangle(cornerRadius: 12))
                .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(LandscapeLogicsStyle.border) }

                // Multi-Option Comparison (Good / Better / Best)
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Label("Design Options Comparison (Good / Better / Best)", systemImage: "square.split.2x1")
                            .font(.headline)
                        Spacer()
                        Text("\(linked.count) linked")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    if linked.isEmpty {
                        HStack {
                            Text("No designs linked to this client yet. Create Option A (Patio) or link an existing project in the Inspector.")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("Create Option A…") { onNewOption(nil) }
                        }
                        .padding(14)
                        .background(LandscapeLogicsStyle.raisedSurface, in: RoundedRectangle(cornerRadius: 10))
                    } else {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(alignment: .top, spacing: 12) {
                                ForEach(linked) { summary in
                                    optionCard(summary, baseEstimate: baseEstimate)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }

                // Saved proposals and PDFs (kept in the account with their quote numbers)
                VStack(alignment: .leading, spacing: 8) {
                    Label("Saved Proposals & PDFs", systemImage: "doc.richtext")
                        .font(.headline)
                    SavedDocumentsList(projectIds: linked.map(\.projectID), clientId: client.id, showsProject: true)
                }

                // Linked Property Captures
                if !captures.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("Matching Property Captures (\(captures.count))", systemImage: "camera.metering.multispot")
                            .font(.headline)
                        ForEach(captures, id: \.path) { folder in
                            HStack {
                                Image(systemName: "folder.fill").foregroundStyle(LandscapeLogicsStyle.accent)
                                Text(folder.lastPathComponent).font(.callout).lineLimit(1)
                                Spacer()
                                let ctxFile = folder.appendingPathComponent("context.md")
                                if FileManager.default.fileExists(atPath: ctxFile.path) {
                                    Button("Open context.md") { NSWorkspace.shared.open(ctxFile) }
                                        .controlSize(.small)
                                }
                                Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([folder]) }
                                    .controlSize(.small)
                            }
                            .padding(10)
                            .background(LandscapeLogicsStyle.raisedSurface, in: RoundedRectangle(cornerRadius: 9))
                            .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(LandscapeLogicsStyle.border) }
                        }
                    }
                }

                Divider()
                HStack {
                    Button("Delete Client…", role: .destructive) { confirmDelete = true }
                    Spacer()
                }
            }
            .padding(20)
        }
        .onChange(of: client) { draft = client }
        .sheet(isPresented: $showShare) { HomeownerShareSheet(client: client) }
        .confirmationDialog("Delete \(client.name)?", isPresented: $confirmDelete) {
            Button("Delete Client", role: .destructive) {
                store.deleteClient(id: client.id)
                onDeleted()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Project files on disk are not deleted; only the client directory record is removed. If they have a homeowner link, it stops working.")
        }
    }

    private func optionCard(_ s: ProjectSummary, baseEstimate: Double?) -> some View {
        let delta: Double? = baseEstimate.map { s.estimateTotal - $0 }
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                if let opt = s.optionLabel, !opt.isEmpty {
                    Text(opt)
                        .font(.caption.weight(.bold))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(LandscapeLogicsStyle.accent.opacity(0.2), in: Capsule())
                        .foregroundStyle(LandscapeLogicsStyle.accent)
                }
                Spacer()
                StageBadge(stage: s.stage)
            }
            Text(s.name).font(.headline).lineLimit(2)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(currency(s.estimateTotal))
                    .font(.title2.weight(.bold))
                    .monospacedDigit()
                if let d = delta, s.estimateTotal > 0 {
                    if abs(d) < 1 {
                        Text("Base")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                    } else {
                        Text("+\(currency(d))")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.orange)
                            .monospacedDigit()
                    }
                }
            }
            Divider()
            VStack(spacing: 4) {
                breakdownRow("Hardscapes & Walls", s.hardscapeTotal)
                breakdownRow("Decks, Pergolas & Kitchen", s.structuresTotal)
                breakdownRow("Pools & Water", s.waterTotal)
                breakdownRow("Plants (\(s.plantCount))", s.plantTotal)
                breakdownRow("Lighting & Custom", s.otherTotal)
            }
            .font(.caption)
            if s.openRevisions > 0 {
                Label("\(s.openRevisions) open revision\(s.openRevisions == 1 ? "" : "s")", systemImage: "checklist")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.orange)
            }
            Spacer(minLength: 0)
            HStack(spacing: 6) {
                Button("Open") { store.openProject(s) }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                Button("Clone Option…") { onNewOption(s) }
                    .controlSize(.small)
            }
        }
        .padding(14)
        .frame(width: 248, alignment: .leading)
        .background(LandscapeLogicsStyle.surface, in: RoundedRectangle(cornerRadius: 12))
        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(LandscapeLogicsStyle.border) }
    }

    private func breakdownRow(_ label: String, _ value: Double) -> some View {
        HStack {
            Text(label).foregroundStyle(.secondary)
            Spacer()
            Text(value > 0 ? currency(value) : "—").monospacedDigit()
        }
    }

    private func field(_ label: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            TextField(label, text: text)
                .textFieldStyle(.roundedBorder)
        }
    }

    private func initials(_ name: String) -> String {
        let parts = name.split(separator: " ").prefix(2)
        let chars = parts.compactMap(\.first).map(String.init).joined()
        return chars.isEmpty ? "C" : chars.uppercased()
    }

    private func currency(_ v: Double) -> String {
        v.formatted(.currency(code: "USD").precision(.fractionLength(0)))
    }
}

struct NewClientSheet: View {
    let onSave: (ClientRecord) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var record = ClientRecord()

    var body: some View {
        VStack(spacing: 0) {
            WorkflowSheetHeader(title: "New Client", subtitle: "Save client contact details centrally to link multiple design options.", systemImage: "person.badge.plus")
                .padding(20)
            Divider()
            Form {
                TextField("Client Name", text: $record.name)
                TextField("Phone", text: $record.phone)
                TextField("Email", text: $record.email)
                TextField("Property Address", text: $record.address)
                Picker("Lead Source", selection: $record.leadSource) {
                    ForEach(ClientRecord.commonLeadSources, id: \.self) { Text($0).tag($0) }
                }
                Picker("Budget Range", selection: $record.budgetRange) {
                    Text("Not specified").tag("")
                    ForEach(ClientRecord.commonBudgetRanges, id: \.self) { Text($0).tag($0) }
                }
                TextField("Notes", text: $record.notes, axis: .vertical).lineLimit(2...4)
                TextField("Requirements", text: Binding(get: { record.requirements ?? "" }, set: { record.requirements = $0.isEmpty ? nil : String($0.prefix(ClientRequirements.maxLength)) }),
                          prompt: Text("What they asked for: must-haves, style, plants, pets…"), axis: .vertical)
                    .lineLimit(2...5)
            }
            .formStyle(.grouped)
            Divider()
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                Button("Add Client") {
                    onSave(record)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(record.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(16)
            .background(LandscapeLogicsStyle.bar)
        }
        .frame(width: 460, height: 520)
    }
}

struct NewOptionSheet: View {
    let client: ClientRecord?
    let source: ProjectSummary?
    let onCreate: (String, String?, ProjectStage) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var optionLabel: String
    @State private var stage: ProjectStage = .designing

    init(client: ClientRecord?, source: ProjectSummary?, onCreate: @escaping (String, String?, ProjectStage) -> Void) {
        self.client = client
        self.source = source
        self.onCreate = onCreate
        let baseName = client?.name.isEmpty == false ? "\(client!.name) Backyard" : (source?.name ?? "New Backyard")
        // New projects start empty so the placeholder disappears as soon as the user types. A cloned option keeps its suggested name.
        _name = State(initialValue: source != nil ? "\(baseName) — Option B" : "")
        _optionLabel = State(initialValue: source != nil ? "Option B — Better" : "Option A — Good")
    }

    private var defaultName: String {
        if let source { return "\(source.name) — Option B" }
        if let client, !client.name.isEmpty { return "\(client.name) Backyard" }
        return "New Backyard"
    }

    private var resolvedName: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? defaultName : trimmed
    }

    var body: some View {
        VStack(spacing: 0) {
            WorkflowSheetHeader(
                title: source != nil ? "Clone as New Design Option" : "New Project",
                subtitle: source != nil ? "Copies “\(source!.name)” so you can build a Good / Better / Best comparison." : "Starts a new .landscapelogics design linked to your pipeline.",
                systemImage: source != nil ? "doc.on.doc" : "doc.badge.plus"
            )
            .padding(20)
            Divider()
            Form {
                TextField(defaultName, text: $name)
                TextField("Option Label (optional)", text: $optionLabel, prompt: Text("e.g. Option A — Patio, Option B — Pool + Pergola"))
                Picker("Pipeline Stage", selection: $stage) {
                    ForEach(ProjectStage.allCases) { s in Text(s.label).tag(s) }
                }
            }
            .formStyle(.grouped)
            Divider()
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                Button(source != nil ? "Create Option" : "Create Project") {
                    onCreate(resolvedName, optionLabel, stage)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
            }
            .padding(16)
            .background(LandscapeLogicsStyle.bar)
        }
        .frame(width: 470, height: 340)
    }
}

struct StageBadge: View {
    let stage: ProjectStage
    var compact: Bool = false

    var body: some View {
        let col = Color(nsColor: NSColor(hex: stage.hexColor))
        HStack(spacing: 4) {
            Circle().fill(col).frame(width: 6, height: 6)
            Text(compact ? stage.shortLabel : stage.label)
                .font(.system(size: 10.5, weight: .semibold))
                .lineLimit(1)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 2.5)
        .background(col.opacity(0.16), in: Capsule())
        .foregroundStyle(col)
    }
}
