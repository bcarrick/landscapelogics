// Inspector Details tab — CRM Suite:
// Pipeline stage, Client Directory link, Next Follow-Up Reminder, Client Revision / Change-Order
// Checklist, Timestamped Activity Log, Branded Proposal PDF, and Email Proposal handoff.

import AppKit
import LandscapeLogicsCore
import SwiftUI

struct ProjectCRMDetailsSection: View {
    let project: Project
    let edit: (String, (inout Project) -> Void) -> Void
    let showSiteVisitNotes: Bool

    @Environment(\.openWindow) private var openWindow
    @State private var store = CRMStore.shared
    @State private var showProposalSheet = false

    // Revision quick-add
    @State private var newRevisionTitle = ""
    @State private var newRevisionDelta = ""

    // Activity quick-add
    @State private var newActivityKind: ActivityKind = .note
    @State private var newActivityText = ""

    private var crm: ProjectCRM { project.crm ?? ProjectCRM() }

    private var linkedClient: ClientRecord? {
        guard let cid = crm.clientID else { return nil }
        return store.client(id: cid)
    }

    private var site: SiteModel { SiteModel(project) }

    private var estimateTotal: Double {
        let base = SmartData.estimate(project, site: site).reduce(0) { $0 + $1.total }
        let inc = (crm.proposal?.addOns ?? []).filter(\.included).reduce(0) { $0 + $1.price }
        return base + inc
    }

    var body: some View {
        clientAndProjectSection
        ClientRequirementsSection(project: project, edit: edit, showSiteVisitNotes: showSiteVisitNotes)
        pipelineSection
        clientLinkSection
        followUpSection
        revisionsSection
        savedDocumentsSection
        activityLogSection
    }

    // MARK: - Saved documents (proposal and crew PDFs kept in the account with their quote numbers)

    private var savedDocumentsSection: some View {
        InspectorSection("Saved Documents", id: "crm-saved-documents", open: false) {
            SavedDocumentsList(projectIds: [project.id], clientId: nil)
        }
    }

    private struct ClientRequirementsSection: View {
        let project: Project
        let edit: (String, (inout Project) -> Void) -> Void
        let showSiteVisitNotes: Bool

        @State private var store = CRMStore.shared
        @State private var draft = ""
        @FocusState private var editing: Bool

        private var client: ClientRecord? { store.client(id: project.crm?.clientID) }
        private var saved: String { ClientRequirements.requirements(crm: project.crm, client: client) }

        var body: some View {
            InspectorSection("Client Requirements", id: "crm-requirements", open: false,
                             summary: saved.isEmpty ? nil : "Saved") {
                TextEditor(text: $draft)
                    .font(.callout)
                    .frame(minHeight: 90, maxHeight: 180)
                    .focused($editing)
                    .onAppear { draft = saved }
                    .onChange(of: saved) { if !editing { draft = saved } }
                    .onChange(of: editing) { if !editing { save() } }
                Text(client.map { "Saved on \($0.name), so all of their designs share it. " } ?? "Saved on this design. ")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                + Text("Design with AI starts from it.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if showSiteVisitNotes {
                    SiteVisitNotesSection(project: project)
                }
            }
        }

        private func save() {
            let text = ClientRequirements.clean(draft)
            draft = text
            guard text != saved else { return }
            edit("Change Client Requirements") { p in
                if p.crm == nil { p.crm = ProjectCRM() }
                p.crm?.otherFields["requirements"] = text.isEmpty ? nil : .string(text)
            }
            if var client = client, client.requirements != text {
                client.requirements = text.isEmpty ? nil : text
                store.upsertClient(client)
            }
        }
    }

    // MARK: - 1. Pipeline & Proposal Quick Actions

    private var pipelineSection: some View {
        InspectorSection("Pipeline & Proposal", id: "crm-pipeline", open: false, summary: crm.stage.label) {
            Picker("Stage", selection: Binding(
                get: { crm.stage },
                set: { newStage in
                    guard newStage != crm.stage else { return }
                    edit("Change Pipeline Stage") { p in
                        var c = p.crm ?? ProjectCRM()
                        c.stage = newStage
                        c.addActivity("Moved stage to \(newStage.label)", kind: .stage)
                        p.crm = c
                    }
                    CRMStore.shared.refreshProjects()
                }
            )) {
                ForEach(ProjectStage.allCases) { stage in
                    Label(stage.label, systemImage: stage.symbol).tag(stage)
                }
            }

            CommitTextField(label: "Option", value: crm.optionLabel ?? "") { v in
                let trimmed = v.trimmingCharacters(in: .whitespacesAndNewlines)
                edit("Change Option Label") { p in
                    var c = p.crm ?? ProjectCRM()
                    c.optionLabel = trimmed.isEmpty ? nil : trimmed
                    p.crm = c
                }
                CRMStore.shared.refreshProjects()
            }

            LabeledContent("Estimate") {
                Text(formatCurrency(estimateTotal))
                    .font(.callout.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(LandscapeLogicsStyle.accent)
            }

            VStack(spacing: 6) {
                Button {
                    showProposalSheet = true
                } label: {
                    Label("Branded Proposal PDF…", systemImage: "doc.text.image")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                HStack(spacing: 6) {
                    Button {
                        emailProposal()
                    } label: {
                        Label("Email…", systemImage: "envelope")
                            .frame(maxWidth: .infinity)
                    }
                    .controlSize(.small)
                    .help("Open a pre-filled proposal email in Mail")

                    Button {
                        openWindow(id: CRMHubView.windowID)
                    } label: {
                        Label("Pipeline", systemImage: "rectangle.3.group")
                            .frame(maxWidth: .infinity)
                    }
                    .controlSize(.small)
                    .help("Open Projects & CRM Pipeline window")
                }
            }
            .padding(.top, 2)
        }
        .sheet(isPresented: $showProposalSheet) {
            ProposalSheet(project: project, edit: edit)
        }
    }

    // MARK: - 2. Client Directory Link & Project Info

    private var clientLinkSection: some View {
        InspectorSection("Client Directory Link", id: "crm-client-link", open: false, summary: linkedClient?.name ?? "Not linked") {
            Picker("Client Record", selection: Binding<String>(
                get: { crm.clientID ?? "" },
                set: { newID in
                    if newID.isEmpty {
                        edit("Unlink Client") { p in
                            var c = p.crm ?? ProjectCRM()
                            c.clientID = nil
                            p.crm = c
                        }
                    } else if let rec = store.client(id: newID) {
                        edit("Link Client") { p in
                            var c = p.crm ?? ProjectCRM()
                            c.clientID = rec.id
                            p.crm = c
                            p.info.client = rec.name
                            p.info.clientPhone = rec.phone
                            p.info.clientEmail = rec.email
                            if !rec.address.isEmpty { p.info.address = rec.address }
                        }
                    }
                    CRMStore.shared.refreshProjects()
                }
            )) {
                Text("Not Linked").tag("")
                ForEach(store.clients) { c in
                    Text(c.name.isEmpty ? "Unnamed Client" : c.name).tag(c.id)
                }
            }

            if crm.clientID == nil && !project.info.client.trimmingCharacters(in: .whitespaces).isEmpty {
                Button {
                    saveCurrentAsNewClient()
                } label: {
                    Label("Save \"\(project.info.client)\" to Client Directory", systemImage: "person.badge.plus")
                        .font(.caption)
                }
                .controlSize(.small)
            }

        }
    }

    private var clientAndProjectSection: some View {
        InspectorSection("Client & Project", id: "details-client", open: true,
                         summary: project.info.client.isEmpty ? nil : project.info.client) {
            CommitTextField(label: "Project", value: project.name) { v in edit("Rename Project") { $0.name = v } }
            CommitTextField(label: "Client", value: project.info.client) { v in edit("Change Client") { $0.info.client = v } }
            CommitTextField(label: "Phone", value: project.info.clientPhone) { v in edit("Change Client Phone") { $0.info.clientPhone = v } }
            CommitTextField(label: "Email", value: project.info.clientEmail) { v in edit("Change Client Email") { $0.info.clientEmail = v } }
            CommitTextField(label: "Address", value: project.info.address) { v in edit("Change Address") { $0.info.address = v } }
            CommitTextField(label: "Designer", value: project.info.designer) { v in edit("Change Designer") { $0.info.designer = v } }
            CommitTextField(label: "Notes", value: project.info.notes) { v in edit("Change Notes") { $0.info.notes = v } }
        }
    }

    // MARK: - 3. Next Follow-Up Reminder

    private var followUpSection: some View {
        let status = crm.followUpStatus()
        return InspectorSection("Follow-Up Reminder", id: "crm-followup", open: false,
                                summary: crm.nextFollowUpDate.flatMap { CRMDate.parseISO($0) }?.formatted(date: .abbreviated, time: .omitted)) {
            Toggle(isOn: Binding(
                get: { crm.nextFollowUpDate != nil },
                set: { enabled in
                    edit(enabled ? "Set Follow-Up Reminder" : "Clear Follow-Up Reminder") { p in
                        var c = p.crm ?? ProjectCRM()
                        if enabled {
                            let target = Calendar.current.date(byAdding: .day, value: 3, to: Date()) ?? Date()
                            c.nextFollowUpDate = CRMDate.isoString(target)
                        } else {
                            c.nextFollowUpDate = nil
                            c.nextFollowUpNote = nil
                        }
                        p.crm = c
                    }
                    CRMStore.shared.refreshProjects()
                }
            )) {
                HStack {
                    Text("Next Follow-Up")
                    Spacer()
                    if let status {
                        Text(status.label)
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(followUpColor(status).opacity(0.16), in: Capsule())
                            .foregroundStyle(followUpColor(status))
                    }
                }
            }

            if let iso = crm.nextFollowUpDate {
                DatePicker("Date", selection: Binding(
                    get: { CRMDate.parseISO(iso) ?? Date() },
                    set: { newDate in
                        let s = CRMDate.isoString(newDate)
                        edit("Update Follow-Up Date") { p in
                            var c = p.crm ?? ProjectCRM()
                            c.nextFollowUpDate = s
                            p.crm = c
                        }
                        CRMStore.shared.refreshProjects()
                    }
                ), displayedComponents: .date)

                CommitTextField(label: "Reminder", value: crm.nextFollowUpNote ?? "") { note in
                    let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
                    edit("Update Follow-Up Note") { p in
                        var c = p.crm ?? ProjectCRM()
                        c.nextFollowUpNote = trimmed.isEmpty ? nil : trimmed
                        p.crm = c
                    }
                    CRMStore.shared.refreshProjects()
                }

                HStack(spacing: 6) {
                    Button("+3 Days") {
                        let base = CRMDate.parseISO(iso) ?? Date()
                        let next = Calendar.current.date(byAdding: .day, value: 3, to: max(base, Date())) ?? Date()
                        edit("Snooze Follow-Up") { p in
                            var c = p.crm ?? ProjectCRM()
                            c.nextFollowUpDate = CRMDate.isoString(next)
                            p.crm = c
                        }
                        CRMStore.shared.refreshProjects()
                    }
                    .controlSize(.small)

                    Spacer()

                    Button {
                        let prevNote = crm.nextFollowUpNote ?? ""
                        edit("Complete Follow-Up") { p in
                            var c = p.crm ?? ProjectCRM()
                            c.nextFollowUpDate = nil
                            c.nextFollowUpNote = nil
                            c.addActivity(prevNote.isEmpty ? "Completed follow-up" : "Completed follow-up: \(prevNote)", kind: .call)
                            p.crm = c
                        }
                        CRMStore.shared.refreshProjects()
                    } label: {
                        Label("Mark Done", systemImage: "checkmark.circle")
                    }
                    .controlSize(.small)
                }
            }
        }
    }

    // MARK: - 4. Client Revision / Change-Order Checklist

    private var revisionsSection: some View {
        let items = crm.revisions
        let openCount = crm.openRevisionCount
        return InspectorSection("Revisions & Change Orders", id: "crm-revisions", open: false,
                                summary: items.isEmpty ? nil : openCount == 0 ? "All done" : "\(openCount) open") {
            if items.isEmpty {
                Text("Track requested changes before presenting round 2 (e.g. \"Swap maple for river birch\").")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(items) { item in
                    HStack(alignment: .top, spacing: 8) {
                        Button {
                            toggleRevision(item.id)
                        } label: {
                            Image(systemName: item.done ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(item.done ? LandscapeLogicsStyle.accent : .secondary)
                                .font(.system(size: 14))
                        }
                        .buttonStyle(.plain)
                        .padding(.top, 1)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title)
                                .font(.callout)
                                .strikethrough(item.done)
                                .foregroundStyle(item.done ? .secondary : .primary)
                            if let delta = item.costDelta, delta != 0 {
                                Text(delta > 0 ? "+\(formatCurrency(delta))" : "-\(formatCurrency(abs(delta)))")
                                    .font(.caption2.weight(.semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(delta > 0 ? .orange : LandscapeLogicsStyle.accent)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)

                        Button(role: .destructive) {
                            deleteRevision(item.id)
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .buttonStyle(.plain)
                        .help("Remove revision item")
                    }
                    .padding(.vertical, 1)
                }
            }

            VStack(spacing: 6) {
                TextField("Add revision (e.g. Add 6 path lights)…", text: $newRevisionTitle)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(addRevision)
                HStack(spacing: 6) {
                    TextField("Cost +/- $ (optional)", text: $newRevisionDelta)
                        .textFieldStyle(.roundedBorder)
                        .font(.caption)
                        .onSubmit(addRevision)
                    Button("Add") { addRevision() }
                        .controlSize(.small)
                        .disabled(newRevisionTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .padding(.top, 2)
        }
    }

    // MARK: - 5. Project Activity Log

    private var activityLogSection: some View {
        let activities = crm.activities
        return InspectorSection("Activity Log", id: "crm-activity", open: false,
                                summary: activities.isEmpty ? nil : "\(activities.count) entr\(activities.count == 1 ? "y" : "ies")") {
            VStack(spacing: 6) {
                HStack(spacing: 6) {
                    Picker("Type", selection: $newActivityKind) {
                        ForEach([ActivityKind.note, .call, .visit, .email]) { k in
                            Label(k.label, systemImage: k.symbol).tag(k)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 96)

                    TextField("Log note, site visit, call…", text: $newActivityText)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(addActivity)

                    Button("Log") { addActivity() }
                        .controlSize(.small)
                        .disabled(newActivityText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }

            if activities.isEmpty {
                Text("No activity logged yet. Record site notes, client calls, and sent revisions here.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(activities.prefix(25)) { entry in
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: entry.kind.symbol)
                            .font(.caption)
                            .foregroundStyle(LandscapeLogicsStyle.accent)
                            .frame(width: 16)
                            .padding(.top, 2)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.text)
                                .font(.callout)
                                .fixedSize(horizontal: false, vertical: true)
                            Text("\(entry.kind.label) · \(formatTimestamp(entry.timestamp))")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)

                        Button(role: .destructive) {
                            deleteActivity(entry.id)
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .buttonStyle(.plain)
                        .help("Delete log entry")
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }

    // MARK: - Actions

    private func saveCurrentAsNewClient() {
        let name = project.info.client.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        let rec = ClientRecord(
            name: name,
            phone: project.info.clientPhone,
            email: project.info.clientEmail,
            address: project.info.address.isEmpty ? project.site.address : project.info.address
        )
        store.upsertClient(rec)
        edit("Link New Client") { p in
            var c = p.crm ?? ProjectCRM()
            c.clientID = rec.id
            c.addActivity("Created Client Directory card for \(name)", kind: .note)
            p.crm = c
        }
        CRMStore.shared.refreshProjects()
    }

    private func addRevision() {
        let title = newRevisionTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        let cleanDelta = newRevisionDelta
            .replacingOccurrences(of: "$", with: "")
            .replacingOccurrences(of: ",", with: "")
            .trimmingCharacters(in: .whitespaces)
        let delta = Double(cleanDelta)
        let item = RevisionItem(title: title, costDelta: delta)
        edit("Add Client Revision") { p in
            var c = p.crm ?? ProjectCRM()
            c.revisions.append(item)
            p.crm = c
        }
        newRevisionTitle = ""
        newRevisionDelta = ""
        CRMStore.shared.refreshProjects()
    }

    private func toggleRevision(_ id: String) {
        edit("Toggle Revision") { p in
            var c = p.crm ?? ProjectCRM()
            if let idx = c.revisions.firstIndex(where: { $0.id == id }) {
                c.revisions[idx].done.toggle()
                c.revisions[idx].completedAt = c.revisions[idx].done ? Date().timeIntervalSince1970 * 1000 : nil
            }
            p.crm = c
        }
        CRMStore.shared.refreshProjects()
    }

    private func deleteRevision(_ id: String) {
        edit("Remove Revision") { p in
            var c = p.crm ?? ProjectCRM()
            c.revisions.removeAll { $0.id == id }
            p.crm = c
        }
        CRMStore.shared.refreshProjects()
    }

    private func addActivity() {
        let txt = newActivityText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !txt.isEmpty else { return }
        let kind = newActivityKind
        edit("Log Activity") { p in
            var c = p.crm ?? ProjectCRM()
            c.addActivity(txt, kind: kind)
            p.crm = c
        }
        newActivityText = ""
    }

    private func deleteActivity(_ id: String) {
        edit("Delete Activity") { p in
            var c = p.crm ?? ProjectCRM()
            c.activities.removeAll { $0.id == id }
            p.crm = c
        }
    }

    private func emailProposal() {
        if let url = CRMExport.proposalMailtoURL(project: project, site: site, brand: store.brand, client: linkedClient) {
            NSWorkspace.shared.open(url)
            edit("Log Proposal Email") { p in
                var c = p.crm ?? ProjectCRM()
                c.addActivity("Opened proposal email draft", kind: .email)
                p.crm = c
            }
        }
    }

    private func followUpColor(_ status: FollowUpStatus) -> Color {
        switch status {
        case .overdue: .red
        case .dueToday: .orange
        case .upcoming: LandscapeLogicsStyle.accent
        }
    }

    private func formatCurrency(_ v: Double) -> String {
        let f = NumberFormatter()
        f.numberStyle = .currency
        f.currencyCode = "USD"
        f.maximumFractionDigits = 0
        return f.string(from: NSNumber(value: v)) ?? "$\(Int(v.rounded()))"
    }

    private func formatTimestamp(_ ms: Double) -> String {
        let d = Date(timeIntervalSince1970: ms / 1000)
        let f = DateFormatter()
        f.dateStyle = .short
        f.timeStyle = .short
        return f.string(from: d)
    }
}
