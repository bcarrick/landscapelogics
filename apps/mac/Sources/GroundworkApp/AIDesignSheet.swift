// Design with AI, as in the web app's AI Design dialog (src/ai/AiDesignDialog.tsx there):
//   Proposals: customer input → Gemini drafts a brief and Good / Better / Best options → you edit them → each option
//              is built on its own copy of the "before" (the captured design stays untouched), in its own window,
//              saved as a linked design option for the same client.
//   Edit:      a plain request ("move the patio 4 ft east, add a fire pit") applied to the open design.
// The customer input is kept as the client's requirements, the drafted brief and options as the design's aiPlan (so
// closing the sheet loses nothing and reopening needs no new AI call), and each built option keeps its brief
// (ClientRequirements, the web app's crm/requirements.ts).

import GroundworkCore
import SwiftUI

struct AIDesignSheet: View {
    let editor: EditorHandle
    @Environment(\.dismiss) private var dismiss

    private enum Mode: String, CaseIterable { case proposals = "Proposals", edit = "Edit this design" }
    private enum Phase { case input, planning, review, building, done }

    private struct LogLine: Identifiable {
        enum Tone { case info, ok, err, say }
        let id: Int
        let text: String
        let tone: Tone
    }

    private struct Built: Identifiable {
        let id: String
        let name: String
        let summary: String
        var error: String?
        let url: URL?
    }

    @State private var mode: Mode = .proposals
    @State private var phase: Phase = .input
    @State private var input = ""
    @State private var tiers: Set<AITier> = [.good, .better, .best]
    @State private var style: AIPlanStyle = .ideas
    @State private var plan: ProposalPlan?
    @State private var include: [Bool] = []
    @State private var log: [LogLine] = []
    @State private var built: [Built] = []
    @State private var error: String?
    @State private var status = ""
    @State private var task: Task<Void, Never>?
    @State private var nextID = 1

    private var project: Project { editor.project() }
    private var savedPlan: SavedAIPlan? { ClientRequirements.savedPlan(in: project.crm) }
    private var busy: Bool { phase == .planning || phase == .building }
    private var pickedTiers: [AITier] { AITier.allCases.filter(tiers.contains) }

    /// The client's budget as the web app reads it (budgetRange, else budgetTarget).
    private var budget: String {
        let other = project.crm?.otherFields ?? [:]
        if let r = other["budgetRange"]?.stringValue, !r.isEmpty { return r }
        if let t = other["budgetTarget"]?.doubleValue, t > 0 { return "$" + Int(t).formatted() }
        return ""
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Design with AI", systemImage: "sparkles").font(.title2.bold())
                Spacer()
                Picker("Mode", selection: $mode) { ForEach(Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    .disabled(phase != .input)
            }
            content
            if let error {
                Label(error, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.red)
                    .font(.callout)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            footer
        }
        .padding(20)
        .frame(width: 660)
        .frame(minHeight: 460)
        .onAppear(perform: prefill)
        .interactiveDismissDisabled(busy)
    }

    // MARK: - Content

    @ViewBuilder private var content: some View {
        switch phase {
        case .input:
            Text(mode == .proposals
                 ? "Describe what the client wants. Gemini reads the design and a plan image, drafts a brief and one option per tier, and then builds each option on its own copy of this design."
                 : "Describe the change. Gemini makes it on this design; every edit is undoable.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if mode == .proposals, let saved = savedPlan {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "clock.arrow.circlepath")
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Saved brief\(saved.created > 0 ? " from " + Date(timeIntervalSince1970: saved.created / 1000).formatted(date: .abbreviated, time: .omitted) : "") · \(saved.options.count) option\(saved.options.count == 1 ? "" : "s")")
                            .bold()
                        Text(saved.brief).foregroundStyle(.secondary).lineLimit(2)
                    }
                    .font(.callout)
                    Spacer()
                    Button("Open Saved Options") { openSavedPlan(saved) }
                }
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 8).fill(.quaternary.opacity(0.4)))
            }
            if mode == .proposals {
                Text("Customer input (saved as the client's requirements)").font(.caption.bold()).foregroundStyle(.secondary)
            }
            TextEditor(text: $input)
                .font(.body)
                .frame(minHeight: 140)
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.quaternary))
            if mode == .proposals {
                Picker("Options:", selection: $style) {
                    ForEach(AIPlanStyle.allCases, id: \.self) { s in Text(s.label).help(s.help).tag(s) }
                }
                .pickerStyle(.segmented)
                .fixedSize()
                HStack(spacing: 14) {
                    Text("Tiers:")
                    ForEach(AITier.allCases, id: \.self) { t in
                        Toggle(t.label, isOn: Binding(get: { tiers.contains(t) }, set: { on in if on { tiers.insert(t) } else { tiers.remove(t) } }))
                    }
                    Spacer()
                    if !budget.isEmpty { Text("Budget: \(budget)").foregroundStyle(.secondary) }
                }
            }
        case .planning:
            HStack(spacing: 10) { ProgressView().controlSize(.small); Text(status).foregroundStyle(.secondary) }
                .frame(maxWidth: .infinity, minHeight: 200)
        case .review:
            reviewList
        case .building, .done:
            logView
            if phase == .done && !built.isEmpty { builtList }
        }
    }

    private var reviewList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let plan {
                    Text(plan.brief).font(.callout).fixedSize(horizontal: false, vertical: true)
                    ForEach(Array(plan.options.enumerated()), id: \.offset) { i, opt in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Toggle(isOn: Binding(get: { include.indices.contains(i) && include[i] }, set: { if include.indices.contains(i) { include[i] = $0 } })) {
                                    Text(opt.tier.label).font(.caption.bold()).foregroundStyle(.secondary)
                                }
                                TextField("Name", text: optionBinding(i, \.name)).textFieldStyle(.roundedBorder)
                                TextField("Budget", value: optionBinding(i, \.budget), format: .currency(code: "USD").precision(.fractionLength(0)))
                                    .textFieldStyle(.roundedBorder)
                                    .frame(width: 110)
                            }
                            TextField("Summary", text: optionBinding(i, \.summary), axis: .vertical).textFieldStyle(.roundedBorder)
                            TextField("Scope, one item per line", text: Binding(
                                get: { opt.scope.joined(separator: "\n") },
                                set: { v in editOption(i) { $0.scope = v.split(separator: "\n").map(String.init).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty } } }
                            ), axis: .vertical)
                                .textFieldStyle(.roundedBorder)
                                .lineLimit(3...10)
                        }
                        .padding(10)
                        .background(RoundedRectangle(cornerRadius: 8).fill(.quaternary.opacity(0.4)))
                    }
                }
            }
        }
        .frame(minHeight: 300)
    }

    private var logView: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(log) { line in
                        Text(line.text)
                            .font(line.tone == .say ? .callout : .caption.monospaced())
                            .foregroundStyle(line.tone == .err ? Color.red : line.tone == .ok ? Color.green : line.tone == .say ? Color.primary : Color.secondary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .id(line.id)
                    }
                }
                .padding(8)
            }
            .frame(minHeight: 240)
            .background(RoundedRectangle(cornerRadius: 6).fill(.quaternary.opacity(0.3)))
            .onChange(of: log.count) { proxy.scrollTo(log.last?.id, anchor: .bottom) }
        }
    }

    private var builtList: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(built) { b in
                HStack(alignment: .top) {
                    Image(systemName: b.error == nil ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(b.error == nil ? .green : .orange)
                    VStack(alignment: .leading) {
                        Text(b.name).bold()
                        Text(b.error ?? b.summary).font(.caption).foregroundStyle(.secondary).lineLimit(3)
                    }
                    Spacer()
                    if let url = b.url {
                        Button("Open") { NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { _, _, _ in } }
                    }
                }
            }
        }
    }

    @ViewBuilder private var footer: some View {
        HStack {
            if busy {
                Text(status).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                Button("Stop", role: .destructive) { task?.cancel() }.disabled(phase == .planning)
            } else {
                Text(phase == .done ? "Done with \(AIDesigner.lastModel ?? GeminiModels.shared.preferred)." : "Gemini: \(GeminiModels.shared.order().first ?? GeminiModels.shared.preferred)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button(phase == .done ? "Close" : "Cancel") { dismiss() }
                switch phase {
                case .input:
                    Button(mode == .proposals ? "Draft Options" : "Make the Change") { start(mode == .proposals ? makePlan : applyEdit) }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                        .disabled(mode == .edit ? input.trimmingCharacters(in: .whitespacesAndNewlines).count <= 3 : pickedTiers.isEmpty)
                case .review:
                    Button("Back") { phase = .input }
                    Button("Build \(include.filter { $0 }.count) Option\(include.filter { $0 }.count == 1 ? "" : "s")") { start(buildOptions) }
                        .buttonStyle(.borderedProminent)
                        .disabled(!include.contains(true))
                default:
                    EmptyView()
                }
            }
        }
    }

    // MARK: - Editing the plan

    private func optionBinding<T>(_ i: Int, _ key: WritableKeyPath<ProposalOption, T>) -> Binding<T> {
        Binding(get: { plan!.options[i][keyPath: key] }, set: { v in editOption(i) { $0[keyPath: key] = v } })
    }

    private func editOption(_ i: Int, _ change: (inout ProposalOption) -> Void) {
        guard var p = plan, p.options.indices.contains(i) else { return }
        change(&p.options[i])
        plan = p
    }

    // MARK: - Running

    /// Starts from the client's saved requirements, else what the CRM already knows: the project notes, the client's
    /// notes; with the open revisions either way.
    private func prefill() {
        guard input.isEmpty else { return }
        let client = CRMStore.shared.client(id: project.crm?.clientID)
        input = ClientRequirements.prefill(notes: project.info.notes, crm: project.crm, client: client)
    }

    /// Keeps the customer input as the requirements: on the design, and on its saved client (shared by all of the
    /// client's designs, and synced).
    private func saveRequirements() {
        let text = ClientRequirements.clean(input)
        if project.crm?.otherFields["requirements"]?.stringValue != text {
            editor.apply("AI: Requirements") { p in
                if p.crm == nil { p.crm = ProjectCRM() }
                p.crm?.otherFields["requirements"] = .string(text)
            }
        }
        if var client = CRMStore.shared.client(id: project.crm?.clientID), client.requirements != text {
            client.requirements = text
            CRMStore.shared.upsertClient(client)
        }
    }

    /// Keeps the drafted (or edited) plan on the open design, so it outlasts the sheet.
    private func keepPlan(_ p: ProposalPlan) {
        guard let value = ClientRequirements.jsonValue(SavedAIPlan(plan: p, input: input)) else { return }
        editor.apply("AI: Brief") { proj in
            if proj.crm == nil { proj.crm = ProjectCRM() }
            proj.crm?.otherFields["aiPlan"] = value
        }
    }

    /// Reopens the plan drafted earlier, with no AI call.
    private func openSavedPlan(_ saved: SavedAIPlan) {
        error = nil
        if !saved.input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { input = saved.input }
        plan = saved.plan
        if let s = saved.style { style = s }
        include = saved.options.map { _ in true }
        phase = .review
    }

    private func push(_ text: String, _ tone: LogLine.Tone = .info) {
        log = Array(log.suffix(300)) + [LogLine(id: nextID, text: text, tone: tone)]
        nextID += 1
    }

    private func onEvent(_ e: AIDesigner.Event) {
        switch e {
        case .tool(let name, let args): push(Self.describe(name, args))
        case .toolFailed(let name, let text): push("\(name): \(text)", .err)
        case .text(let text): push(text, .say)
        }
    }

    private func start(_ work: @escaping @MainActor () async -> Void) {
        error = nil
        task = Task { await work() }
    }

    private func explain(_ e: Error) -> String { e.localizedDescription }

    private func makePlan() async {
        phase = .planning
        status = "Reading the property and the customer input…"
        // Saved before the AI call, so the requirements are kept even if it fails.
        saveRequirements()
        do {
            let p = try await AIDesigner.planProposals(on: editor, customerInput: input, tiers: pickedTiers, budget: budget.isEmpty ? nil : budget, style: style)
            keepPlan(p)
            plan = p
            include = p.options.map { _ in true }
            phase = .review
        } catch {
            self.error = explain(error)
            phase = .input
        }
        status = ""
    }

    private func applyEdit() async {
        log = []
        phase = .building
        status = "Editing the design…"
        do {
            let summary = try await AIDesigner.runDesignAgent(on: editor, instructions: AIRules.editInstructions(input), onEvent: onEvent)
            push(summary, .say)
            phase = .done
        } catch is CancellationError {
            push("Stopped.", .err)
            phase = .done
        } catch {
            self.error = explain(error)
            phase = .input
        }
        status = ""
    }

    private func buildOptions() async {
        guard let plan else { return }
        built = []
        log = []
        phase = .building
        keepPlan(plan) // with the designer's edits to names, budgets and scope
        if editor.fileURL != nil { _ = try? AgentHost.save(editor) }
        let before = editor.project()
        let client = before.crm?.clientID.flatMap { id in CRMStore.shared.clients.first { $0.id == id } }
        let chosen = plan.options.enumerated().filter { include.indices.contains($0.offset) && include[$0.offset] }.map(\.element)
        for (i, opt) in chosen.enumerated() {
            if Task.isCancelled { break }
            status = "Building option \(i + 1) of \(chosen.count): \(opt.name)"
            push("— \(opt.tier.label): \(opt.name) —", .ok)
            guard let url = CRMStore.shared.createProject(name: "\(before.name) – \(opt.name)", client: client, optionLabel: "\(opt.tier.label) · \(opt.name)",
                                                          stage: before.crm?.stage ?? .designing, copying: before),
                  let copy = await Self.openedEditor(for: url) else {
                error = "Could not copy the design. Save it and try again."
                break
            }
            let brief = ClientRequirements.jsonValue(SavedAIBrief(brief: plan.brief, option: opt))
            copy.apply("AI: Option Tier") { p in
                p.crm?.otherFields["optionTier"] = opt.tier == .custom ? .string("") : .string(opt.tier.rawValue)
                // The drafted plan belongs to the "before"; the option keeps the brief it was built from.
                p.crm?.otherFields["aiPlan"] = nil
                if let brief { p.crm?.otherFields["aiBrief"] = brief }
            }
            do {
                let summary = try await AIDesigner.runDesignAgent(on: copy, instructions: AIRules.optionInstructions(plan: plan, option: opt, customerInput: input),
                                                                  budget: opt.budget, onEvent: onEvent)
                push(summary, .say)
                let model = AIDesigner.lastModel ?? ""
                copy.apply("AI: Notes") { p in
                    p.crm?.addActivity("AI (\(model)) built \"\(opt.name)\" from \"\(before.name)\". \(summary.prefix(400))")
                    p.info.notes = [p.info.notes, "\(opt.name): \(opt.summary)\n" + opt.scope.map { "• \($0)" }.joined(separator: "\n")]
                        .filter { !$0.isEmpty }.joined(separator: "\n\n")
                }
                built.append(Built(id: copy.project().id, name: copy.project().name, summary: summary, url: url))
            } catch is CancellationError {
                push("Stopped.", .err)
                built.append(Built(id: copy.project().id, name: copy.project().name, summary: "", error: "Stopped", url: url))
                _ = try? AgentHost.save(copy)
                break
            } catch {
                let msg = explain(error)
                push(msg, .err)
                built.append(Built(id: copy.project().id, name: copy.project().name, summary: "", error: msg, url: url))
                // Billing, quota and setup errors fail every remaining option the same way: stop here.
                let raw = (error as? GeminiError)?.message ?? msg
                if AIRules.isBillingError(raw) || raw.range(of: #"\b429\b|RESOURCE_EXHAUSTED|quota|SERVICE_DISABLED"#, options: [.regularExpression, .caseInsensitive]) != nil {
                    let left = chosen.count - i - 1
                    if left > 0 { push("Stopped: the remaining \(left) option\(left == 1 ? " was" : "s were") not started.", .err) }
                    _ = try? AgentHost.save(copy)
                    break
                }
            }
            _ = try? AgentHost.save(copy)
        }
        phase = .done
        status = ""
    }

    /// The window a just-created project opened in (createProject opens it), once it's ready.
    private static func openedEditor(for url: URL) async -> EditorHandle? {
        struct Head: Decodable { let id: String }
        guard let data = try? Data(contentsOf: url), let id = try? JSONDecoder().decode(Head.self, from: data).id else { return nil }
        for _ in 0..<100 {
            if let h = EditorRegistry.shared.all.first(where: { $0.project().id == id }) { return h }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return nil
    }

    // MARK: - Log text (the web app's labels)

    private static let toolLabel: [String: String] = [
        "get_design": "Reading the design", "search_catalog": "Searching the catalog", "add_object": "Adding", "add_opening": "Adding a door/window",
        "place_plants": "Planting", "place_items": "Placing objects", "update_object": "Adjusting", "delete_objects": "Removing",
        "set_terrain": "Shaping terrain", "set_environment": "Setting the scene", "render_plan": "Checking the plan", "render_3d": "Checking in 3D",
        "get_quantities": "Pricing it out",
    ]

    private static func describe(_ name: String, _ args: JSONValue) -> String {
        let base = toolLabel[name] ?? name
        let a = args.objectValue ?? [:]
        switch name {
        case "add_object": return "\(base) \(a["name"]?.stringValue ?? a["kind"]?.stringValue ?? a["type"]?.stringValue ?? "")".trimmingCharacters(in: .whitespaces)
        case "place_plants": return "\(base) \(a["species"]?.stringValue ?? "")".trimmingCharacters(in: .whitespaces)
        case "place_items": return "\(base): \(a["item"]?.stringValue ?? "")"
        default: return base
        }
    }
}
