// Design with AI, as in the web app's AI Design dialog (src/ai/AiDesignDialog.tsx there):
//   Proposals: customer input → Gemini drafts a brief and Good / Better / Best options → you edit them → each option
//              is built on its own copy of the "before" (the captured design stays untouched), in its own window,
//              saved as a linked design option for the same client.
//   Edit:      a plain request ("move the patio 4 ft east, add a fire pit") applied to the open design.
//   Saved:     every set of options drafted for this design and every edit made with AI, kept in the design (AIHistory,
//              the web app's crm/aiHistory.ts), so closing the sheet loses nothing: reopen a set, show it to the
//              client, open the designs built from it, or go back to before an edit.
// Idea cards (AIIdeas, the web app's src/ai/ideas.ts) show as soon as the sheet opens: instant starters from the design
// and the client's words, then fresh ideas from Gemini, kept on the design. Picked ideas steer the drafted options, and
// unused ideas can be added to a set as extra options. (The web app's per-option Remix isn't on the Mac yet.)
// The customer input is kept as the client's requirements, and each built option keeps its brief
// (ClientRequirements, the web app's crm/requirements.ts).

import LandscapeLogicsCore
import SwiftUI

struct AIDesignSheet: View {
    let editor: EditorHandle
    @Environment(\.dismiss) private var dismiss

    private enum Mode: String, CaseIterable { case proposals = "Proposals", edit = "Edit this design", saved = "Saved" }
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
    /// Set when an AI edit ran without a saved version to go back to (Saved has no Go Back for it).
    @State private var noGoBack = false
    @State private var error: String?
    @State private var status = ""
    @State private var task: Task<Void, Never>?
    @State private var nextID = 1
    /// The saved option set the review shows (AIHistory), so edits and builds land on it.
    @State private var setID: String?
    @State private var savedTab = 0
    @State private var showcase: AIOptionSet?
    @State private var renaming: AIOptionSet?
    @State private var renameText = ""
    /// Bumped after a change to the saved history, so the lists redraw.
    @State private var historyRev = 0
    /// Idea cards: the design summary the starters read, Gemini's fresh ideas (kept as crm.aiIdeas) and the picks.
    @State private var designText = ""
    @State private var aiIdeas: [DesignIdea] = []
    @State private var picked: [DesignIdea] = []
    @State private var ideasBusy = false
    @State private var ideasNote: String?
    @State private var ideasTask: Task<Void, Never>?
    @State private var ideasAsked = false
    /// Options per tier: 3 drafts nine for the designer, who picks which the client sees.
    @AppStorage("landscapelogics.aiOptionsPerTier") private var perTier = 3

    private var project: Project { editor.project() }
    private var sets: [AIOptionSet] { _ = historyRev; return AIHistory.sets(in: project.crm) }
    private var edits: [AIEditRecord] { _ = historyRev; return AIHistory.edits(in: project.crm) }
    /// For a design built from an option: the "before" it came from.
    private var sourceID: String? { ClientRequirements.savedBrief(in: project.crm)?.sourceId }
    private var clientName: String {
        let n = project.info.client.trimmingCharacters(in: .whitespacesAndNewlines)
        return n.isEmpty ? (CRMStore.shared.client(id: project.crm?.clientID)?.name ?? "") : n
    }
    private var busy: Bool { phase == .planning || phase == .building }
    private var pickedTiers: [AITier] { AITier.allCases.filter(tiers.contains) }

    /// Every idea on screen: starters for the yard and the input, Gemini's ideas, and picks the input no longer suggests.
    private var allIdeas: [DesignIdea] {
        var seen = Set<String>()
        let list = AIIdeas.starters(designText: designText, customerInput: input) + Array(aiIdeas.prefix(12)) + picked
        return list.filter { seen.insert($0.name.lowercased()).inserted }
    }

    /// Ideas not in the open set yet, for "Also worth a look".
    private var unusedIdeas: [DesignIdea] {
        let used = Set((plan?.options.map(\.name) ?? []).map { $0.lowercased() } + picked.map { $0.name.lowercased() })
        var seen = Set<String>()
        let list = aiIdeas + AIIdeas.starters(designText: designText, customerInput: input)
        return Array(list.filter { !used.contains($0.name.lowercased()) && seen.insert($0.id).inserted }.prefix(8))
    }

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
                Picker("Mode", selection: $mode) {
                    ForEach(Mode.allCases, id: \.self) { m in
                        Text(m == .saved && !(sets.isEmpty && edits.isEmpty) ? "Saved (\(sets.count + edits.count))" : m.rawValue).tag(m)
                    }
                }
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
        .frame(width: 780)
        .frame(minHeight: 460)
        .onAppear(perform: prefill)
        .task { await loadIdeas() }
        // Edits made in the review are kept with the set, even when the sheet is closed without building.
        .onDisappear {
            if phase == .review, let plan { keepPlan(plan) }
            ideasTask?.cancel()
        }
        .interactiveDismissDisabled(busy)
        .sheet(item: $showcase) { set in
            AIOptionShowcase(set: set, client: clientName, property: project.name, open: openDesign, isGone: designGone)
        }
        .alert("Rename these options", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $renameText)
            Button("Rename") { if let r = renaming { changeHistory("AI: Rename Options") { AIHistory.rename(r.id, to: renameText, in: &$0) } }; renaming = nil }
            Button("Cancel", role: .cancel) { renaming = nil }
        } message: {
            Text("A name such as \u{201C}After the budget talk\u{201D}. Leave it empty to show the date.")
        }
    }

    // MARK: - Content

    @ViewBuilder private var content: some View {
        switch phase {
        case .input where mode == .saved:
            savedView
        case .input where mode == .proposals:
            proposalsInput
        case .input:
            Text("Describe the change. Gemini makes it on this design; every edit is undoable.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let last = edits.first {
                banner(icon: "clock.arrow.circlepath", title: "Last AI edit: \(last.request)",
                       detail: dateText(last.created) + (last.ok ? "" : " · didn\u{2019}t finish")) {
                    Button("All Edits") { savedTab = 1; mode = .saved }
                }
            }
            TextEditor(text: $input)
                .font(.body)
                .frame(minHeight: 140)
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.quaternary))
        case .planning:
            HStack(spacing: 10) { ProgressView().controlSize(.small); Text(status).foregroundStyle(.secondary) }
                .frame(maxWidth: .infinity, minHeight: 200)
        case .review:
            reviewList
        case .building, .done:
            logView
            if phase == .done && mode == .proposals && !built.isEmpty { builtList }
            if phase == .done && mode == .edit && noGoBack {
                Label("A version from before this edit couldn't be saved to your account, so Saved won't offer Go Back for it.", systemImage: "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Proposal options: ideas first, then the client's wishes and how the options differ

    private var proposalsInput: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let latest = sets.first {
                    banner(icon: "clock.arrow.circlepath",
                           title: "Saved options: \(latest.displayTitle)",
                           detail: setMeta(latest) + (sets.count > 1 ? " · \(sets.count) sets saved" : "")) {
                        Button("Show Client") { showcase = latest }
                        Button("Open") { openSet(latest) }
                        if sets.count > 1 { Button("All") { savedTab = 0; mode = .saved } }
                    }
                }
                if let source = sourceID {
                    banner(icon: "arrow.turn.up.left", title: "Built from a set of AI options",
                           detail: "The other options and the brief are kept with the \u{201C}before\u{201D} design.") {
                        Button("Open \u{201C}Before\u{201D}") { openDesign(source) }
                    }
                }
                ideasBoard
                VStack(alignment: .leading, spacing: 6) {
                    Text("What does the client want?").font(.headline)
                    TextEditor(text: $input)
                        .font(.body)
                        .frame(minHeight: 84)
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.quaternary))
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 132), spacing: 6)], alignment: .leading, spacing: 6) {
                        ForEach(AIIdeas.vibes) { v in
                            let on = AIIdeas.hasVibe(input, v.text)
                            Button { input = AIIdeas.toggleVibe(input, v.text) } label: {
                                Label(v.label, systemImage: on ? "checkmark" : "plus").font(.caption).frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                            .tint(on ? Color.accentColor : nil)
                            .controlSize(.small)
                        }
                    }
                    Text("Saved as the client\u{2019}s requirements.").font(.caption).foregroundStyle(.secondary)
                }
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("How should the options differ?").font(.headline)
                        Spacer()
                        if !budget.isEmpty { Text("Budget \(budget)").font(.caption).foregroundStyle(.secondary) }
                    }
                    Picker("Options:", selection: $style) {
                        ForEach(AIPlanStyle.allCases, id: \.self) { s in Text(s.label).help(s.help).tag(s) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    Text(style.help).font(.caption).foregroundStyle(.secondary)
                    Picker("How many:", selection: $perTier) {
                        Text("\(AIRules.wantedCount(pickedTiers, perTier: 1)) options").tag(1)
                        Text("\(AIRules.wantedCount(pickedTiers, perTier: 3)) to choose from").tag(3)
                    }
                    .pickerStyle(.segmented)
                    .fixedSize()
                    .help("Three ideas at each tier for you to choose from; you pick which ones the client sees")
                    HStack(spacing: 14) {
                        Text("Tiers:")
                        ForEach(AITier.allCases, id: \.self) { t in
                            Toggle(t.label, isOn: Binding(get: { tiers.contains(t) }, set: { on in if on { tiers.insert(t) } else { tiers.remove(t) } }))
                        }
                    }
                }
                Text("Each option is built on its own copy of this design, so it stays as the \u{201C}before\u{201D}.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(.trailing, 4)
        }
        .frame(minHeight: 380, maxHeight: 600)
    }

    private var ideasBoard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "sparkles").foregroundStyle(.orange)
                Text("Ideas for this yard").font(.headline)
                if ideasBusy {
                    ProgressView().controlSize(.small)
                    Text("thinking up more\u{2026}").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if !picked.isEmpty { Button("Clear Picks") { picked = [] }.controlSize(.small) }
                Button(aiIdeas.isEmpty ? "AI Ideas" : "More Ideas") { askIdeas(more: true) }
                    .controlSize(.small)
                    .disabled(ideasBusy)
                    .help("Ask AI for another batch of ideas")
            }
            Text(pickHint).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 8)], alignment: .leading, spacing: 8) {
                ForEach(allIdeas) { idea in
                    ideaCard(idea, isPicked: picked.contains { $0.id == idea.id }) { togglePick(idea) }
                }
            }
            if let ideasNote { Text(ideasNote).font(.caption).foregroundStyle(.secondary).textSelection(.enabled) }
        }
    }

    /// " · Idea 2", or " · Plan B" for one plan at three sizes; "" with one option per tier.
    private func groupLabel(_ group: Int?, sizes: Bool) -> String {
        guard let g = group, g >= 1 else { return "" }
        let letters = ["A", "B", "C", "D", "E", "F", "G", "H", "I"]
        return sizes ? " · Plan " + letters[min(g, letters.count) - 1] : " · Idea \(g)"
    }

    /// Whether any option of the open plan is picked for the client.
    private var anyShown: Bool { plan?.options.contains(where: \.isShown) ?? false }

    private var pickHint: String {
        let n = picked.count
        if n == 0 { return "Tap the ideas you like. Each one you pick becomes an option, or skip this and let AI choose." }
        if style == .sizes { return "\(n) picked: they\u{2019}re combined into one plan at three sizes." }
        let left = AIRules.wantedCount(pickedTiers, perTier: perTier) - n
        return left <= 0 ? "\(n) picked: each becomes an option." : "\(n) picked: AI fills the other \(left == 1 ? "option" : "\(left) options") with its own ideas."
    }

    private func ideaCard(_ idea: DesignIdea, isPicked: Bool, disabled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(idea.emoji).font(.title2)
                    if idea.isFresh { Text("NEW").font(.caption2.bold()).foregroundStyle(.orange) }
                    Spacer()
                    if idea.budget > 0 { Text("~" + Self.shortUSD(idea.budget)).font(.caption.bold()).foregroundStyle(.secondary) }
                    Image(systemName: isPicked ? "checkmark.circle.fill" : "plus.circle")
                        .foregroundStyle(isPicked ? Color.accentColor : Color.secondary)
                }
                Text(idea.name).font(.callout.bold())
                Text(idea.pitch).font(.caption).foregroundStyle(.secondary).lineLimit(3).fixedSize(horizontal: false, vertical: true)
            }
            .padding(9)
            .frame(maxWidth: .infinity, minHeight: 92, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 10).fill(isPicked ? Color.accentColor.opacity(0.15) : Color.secondary.opacity(0.07)))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(isPicked ? Color.accentColor : Color.secondary.opacity(0.25)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.45 : 1)
        .help(([idea.pitch] + idea.scope.map { "\u{2022} " + $0 }).joined(separator: "\n"))
    }

    /// "$16k", "$4.5k" for an idea card's corner.
    private static func shortUSD(_ n: Double) -> String {
        if n < 1000 { return "$\(Int(n.rounded()))" }
        let k = n / 1000
        if k >= 10 { return "$\(Int(k.rounded()))k" }
        let tenths = Int((k * 10).rounded())
        return tenths % 10 == 0 ? "$\(tenths / 10)k" : "$\(tenths / 10).\(tenths % 10)k"
    }

    private func togglePick(_ idea: DesignIdea) {
        if picked.contains(where: { $0.id == idea.id }) { picked.removeAll { $0.id == idea.id } } else { picked.append(idea) }
    }

    /// The design summary for the starters, the ideas kept on the design, and fresh ones when there are none recent.
    private func loadIdeas() async {
        designText = await AIDesigner.designSummary(on: editor)
        let saved = AIIdeas.saved(in: project.crm)
        aiIdeas = saved?.ideas ?? []
        guard !ideasAsked else { return }
        ideasAsked = true
        if let saved, Date().timeIntervalSince1970 * 1000 - saved.created < AIIdeas.freshForMs { return }
        askIdeas(more: false)
    }

    /// Asks Gemini for fresh ideas; `more` adds a batch to the ones shown, otherwise they replace the saved ones.
    private func askIdeas(more: Bool) {
        ideasTask?.cancel()
        ideasBusy = true
        ideasNote = nil
        let avoid = (allIdeas + aiIdeas).map(\.name)
        let text = input
        let previous = aiIdeas
        ideasTask = Task { @MainActor in
            do {
                let got = try await AIDesigner.suggestIdeas(on: editor, customerInput: text, budget: budget.isEmpty ? nil : budget, avoid: avoid)
                guard !Task.isCancelled else { return }
                let next = more ? got + previous : got
                aiIdeas = next
                changeHistory("AI: Ideas") { AIIdeas.save(next, in: &$0) }
            } catch is CancellationError {
                return
            } catch {
                if !Task.isCancelled { ideasNote = explain(error) }
            }
            ideasBusy = false
        }
    }

    /// An idea added to the open set as one more option (Custom tier), with no AI call.
    private func addIdea(_ idea: DesignIdea) {
        guard var p = plan, p.options.count < AIHistory.maxSetOptions else { return }
        p.options.append(AIIdeas.option(from: idea))
        plan = p
        include.append(true)
    }

    private var reviewList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let plan {
                    if let set = sets.first(where: { $0.id == setID }) {
                        HStack {
                            Label("Kept with this design", systemImage: "checkmark.circle").font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Button("Show Client") { keepPlan(plan); showcase = sets.first { $0.id == set.id } }
                        }
                    }
                    Text(plan.brief).font(.callout).fixedSize(horizontal: false, vertical: true)
                    if plan.options.contains(where: { ($0.group ?? 1) > 1 }) {
                        Label("The client sees only the options marked Client Sees This (\(plan.options.filter(\.isShown).count) of \(plan.options.count)). The ticked ones get built.", systemImage: "eye")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    ForEach(Array(plan.options.enumerated()), id: \.offset) { i, opt in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Toggle(isOn: Binding(get: { include.indices.contains(i) && include[i] }, set: { if include.indices.contains(i) { include[i] = $0 } })) {
                                    Text(opt.tier.label + groupLabel(opt.group, sizes: plan.style == .sizes))
                                        .font(.caption.bold()).foregroundStyle(.secondary)
                                }
                                .help("Build this option")
                                Button { editOption(i) { $0.shown = $0.shown == true ? nil : true } } label: {
                                    Label(opt.isShown ? "Client Sees This" : (anyShown ? "Hidden" : "Pick for Client"), systemImage: opt.isShown ? "eye" : "eye.slash")
                                        .font(.caption)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .tint(opt.isShown ? Color.accentColor : nil)
                                .help(opt.isShown ? "The client sees this option." : "The client view shows only the options you pick; with none picked it shows them all.")
                                TextField("Name", text: optionBinding(i, \.name)).textFieldStyle(.roundedBorder)
                                TextField("Budget", value: optionBinding(i, \.budget), format: .currency(code: "USD").precision(.fractionLength(0)))
                                    .textFieldStyle(.roundedBorder)
                                    .frame(width: 110)
                            }
                            if let made = builtDesign(i) {
                                HStack {
                                    Label("Built as \(made.name)", systemImage: "checkmark.seal").font(.caption).foregroundStyle(.secondary)
                                    Spacer()
                                    Button("Open") { openDesign(made.id) }.controlSize(.small)
                                }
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
                    if !unusedIdeas.isEmpty {
                        HStack(spacing: 8) {
                            Image(systemName: "sparkles").foregroundStyle(.orange)
                            Text("Also worth a look").font(.headline)
                            Text(plan.options.count >= AIHistory.maxSetOptions ? "The set is full (\(AIHistory.maxSetOptions) options)." : "Click one to add it as an extra option.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        .padding(.top, 4)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 8)], alignment: .leading, spacing: 8) {
                            ForEach(unusedIdeas) { idea in
                                ideaCard(idea, isPicked: false, disabled: plan.options.count >= AIHistory.maxSetOptions) { addIdea(idea) }
                            }
                        }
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
                if phase == .review && setID != nil {
                    Label("Saved with this design", systemImage: "checkmark").font(.caption).foregroundStyle(.secondary)
                }
                Text(phase == .done ? "Done with \(AIDesigner.lastModel ?? GeminiModels.shared.preferred)." : "Gemini: \(GeminiModels.shared.order().first ?? GeminiModels.shared.preferred)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button(phase == .done ? "Close" : "Cancel") { dismiss() }
                switch phase {
                case .input where mode == .saved:
                    EmptyView()
                case .input:
                    Button(mode == .proposals ? "Create \(AIRules.wantedCount(pickedTiers, perTier: perTier)) Options" + (picked.isEmpty ? "" : " from \(picked.count) Idea\(picked.count == 1 ? "" : "s")") : "Make the Change") { start(mode == .proposals ? makePlan : applyEdit) }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                        .disabled(mode == .edit ? input.trimmingCharacters(in: .whitespacesAndNewlines).count <= 3 : pickedTiers.isEmpty)
                case .review:
                    Button("Back") { if let plan { keepPlan(plan) }; phase = .input }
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
        let notes = project.info.notes, crm = project.crm, projectID = project.id, fieldVisit = project.fieldVisit
        let base = ClientRequirements.prefill(notes: notes, crm: crm, client: client)
        input = base
        // Then the site visit brief reviewed on the phone, once it has loaded, unless the text was already changed.
        Task { @MainActor in
            guard let brief = await Self.latestVisitBrief(projectID: projectID, fieldVisit: fieldVisit), input == base else { return }
            input = ClientRequirements.prefill(notes: notes, crm: crm, client: client, visitBrief: brief)
        }
    }

    /// The newest field summary reviewed on the phone for this design, or nil (signed out, none, or unreadable). A design
    /// imported from a Field visit also finds the briefs saved for that visit on the phone's linked project.
    @MainActor
    private static func latestVisitBrief(projectID: String, fieldVisit: FieldVisitOrigin?) async -> String? {
        let account = AccountStore.shared
        guard account.isSignedIn, let uid = account.uid, let session = try? await account.validSession() else { return nil }
        let items = try? await FieldSummaries.list(uid: uid, projectID: projectID, fieldVisit: fieldVisit,
                                                   idToken: session.idToken, http: account.http)
        guard let text = items?.first(where: { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })?.text.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text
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

    /// Keeps the drafted (or edited) options with the open design as a saved set (AIHistory), so they outlast the
    /// sheet: a new set for a new draft, the same set again for edits to it.
    private func keepPlan(_ p: ProposalPlan) {
        let id = setID ?? uid("aiset")
        setID = id
        let text = input
        let model = AIDesigner.lastModel
        changeHistory("AI: Proposal Options") { crm in
            if let old = AIHistory.sets(in: crm).first(where: { $0.id == id }) {
                if old.plan != p || old.input != text { AIHistory.update(id, plan: p, input: text, in: &crm) }
            } else {
                AIHistory.add(AIOptionSet(id: id, plan: p, input: text, model: model, style: p.style ?? style), to: &crm)
            }
        }
    }

    /// Changes the saved AI history on the open design (and saves the file, so a closed window keeps it).
    private func changeHistory(_ name: String, _ change: (inout ProjectCRM) -> Void) {
        let before = project.crm
        var crm = before ?? ProjectCRM()
        change(&crm)
        guard crm != before else { return }
        editor.apply(name) { $0.crm = crm }
        if editor.fileURL != nil { _ = try? AgentHost.save(editor) }
        historyRev &+= 1
    }

    /// Whether a built design is no longer in the projects (deleted, or moved to the Trash). Until the projects have
    /// been read, every built design counts as there.
    private func designGone(_ id: String) -> Bool {
        let store = CRMStore.shared
        guard store.lastScanDate != nil, !store.isScanning else { return false }
        return !store.projects.contains { $0.projectID == id }
    }

    /// Reopens a saved set for review, with no AI call; options not built yet, or whose design was deleted, are
    /// ticked. With `only`, just that option is ticked (Build Again).
    private func openSet(_ set: AIOptionSet, only: Int? = nil) {
        error = nil
        if !set.input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { input = set.input }
        setID = set.id
        plan = set.plan
        if let s = set.style { style = s }
        if let only {
            include = set.options.indices.map { $0 == only }
        } else {
            include = set.options.map { !$0.isBuilt || designGone($0.designId ?? "") }
            if !include.contains(true) { include = set.options.map { _ in true } }
        }
        mode = .proposals
        phase = .review
    }

    /// The design an option in the open set was built into.
    private func builtDesign(_ i: Int) -> (id: String, name: String)? {
        guard let set = sets.first(where: { $0.id == setID }), set.options.indices.contains(i),
              let id = set.options[i].designId, let current = plan, current.options.indices.contains(i),
              current.options[i].tier == set.options[i].tier, !designGone(id) else { return nil }
        return (id, set.options[i].designName ?? "the design")
    }

    private func openDesign(_ id: String) {
        if let s = CRMStore.shared.projects.first(where: { $0.projectID == id }) {
            CRMStore.shared.openProject(s)
        } else {
            error = "That design isn\u{2019}t in your projects any more."
        }
    }

    private func dateText(_ ms: Double) -> String {
        ms > 0 ? Date(timeIntervalSince1970: ms / 1000).formatted(date: .abbreviated, time: .shortened) : ""
    }

    private func setMeta(_ set: AIOptionSet) -> String {
        let built = set.options.filter { $0.isBuilt && !designGone($0.designId ?? "") }.count
        return [set.style?.label ?? "", "\(set.options.count) option\(set.options.count == 1 ? "" : "s")", set.budgetRange,
                built > 0 ? "\(built) built" : ""].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private func confirm(_ title: String, _ detail: String, _ button: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.addButton(withTitle: button)
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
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
            let drafted = try await AIDesigner.planProposals(on: editor, customerInput: input, tiers: pickedTiers, budget: budget.isEmpty ? nil : budget, style: style, picks: picked, perTier: perTier)
            setID = nil // a new set; the earlier ones stay in Saved
            // With several per tier, the first idea at each tier starts as the client's pick; the designer changes it.
            let firstPicks = AIRules.defaultClientPicks(drafted.options)
            var p = drafted
            for i in p.options.indices where firstPicks[i] { p.options[i].shown = true }
            keepPlan(p)
            plan = p
            include = firstPicks.contains(true) ? firstPicks : p.options.map { _ in true }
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
        let request = input.trimmingCharacters(in: .whitespacesAndNewlines)
        // A version from just before the edit, so it can be undone after the window is closed (Saved → Go Back).
        status = "Keeping a version to go back to…"
        let versionID = await keepVersion(label: "Before AI edit: " + String(request.prefix(120)))
        noGoBack = versionID == nil && AccountStore.shared.isSignedIn
        status = "Editing the design…"
        do {
            let summary = try await AIDesigner.runDesignAgent(on: editor, instructions: AIRules.editInstructions(input), onEvent: onEvent)
            push(summary, .say)
            recordEdit(request, summary: summary, ok: true, versionID: versionID)
            phase = .done
        } catch is CancellationError {
            push("Stopped.", .err)
            recordEdit(request, summary: "Stopped before it finished.", ok: false, versionID: versionID)
            phase = .done
        } catch {
            self.error = explain(error)
            recordEdit(request, summary: explain(error), ok: false, versionID: versionID)
            phase = .input
        }
        status = ""
    }

    /// Saves a version of the open design in the account (signed in only), giving up after 15 seconds.
    private func keepVersion(label: String) async -> String? {
        guard AccountStore.shared.isSignedIn else { return nil }
        let snapshot = project
        let saving = Task { try? await DesignVersionsStore.shared.save(snapshot, reason: .manual, label: label).id }
        let timer = Task { try? await Task.sleep(for: .seconds(15)); saving.cancel() }
        let id = await saving.value
        timer.cancel()
        return id
    }

    private func recordEdit(_ request: String, summary: String, ok: Bool, versionID: String?) {
        guard !request.isEmpty else { return }
        let rec = AIEditRecord(id: uid("aiedit"), created: Date().timeIntervalSince1970 * 1000,
                               request: String(request.prefix(ClientRequirements.maxLength)), summary: String(summary.prefix(8000)),
                               ok: ok, model: AIDesigner.lastModel, versionId: versionID)
        changeHistory("AI: Edit Saved") { AIHistory.addEdit(rec, to: &$0) }
    }

    /// Puts the design back to the version kept just before an AI edit (keeping its name, client and history).
    private func goBack(before edit: AIEditRecord) async {
        guard let vid = edit.versionId,
              confirm("Go back to before this AI edit?", "The design goes back to how it was before \u{201C}\(edit.request.prefix(80))\u{201D}, including any changes made since. Edit → Undo brings it back.", "Go Back") else { return }
        status = "Going back…"
        defer { status = "" }
        do {
            let store = DesignVersionsStore.shared
            guard let v = try await store.list(projectId: project.id).first(where: { $0.id == vid }) else {
                error = "That version isn\u{2019}t in your account any more."
                return
            }
            let old = try await store.project(v)
            let restored = DesignVersions.restored(current: project, version: old, takenAt: Date(timeIntervalSince1970: v.createdAt / 1000))
            editor.apply("Go Back Before AI Edit") { $0 = restored }
            if editor.fileURL != nil { _ = try? AgentHost.save(editor) }
            historyRev &+= 1
        } catch {
            self.error = "Couldn\u{2019}t go back. \(error.localizedDescription)"
        }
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
        let chosen = plan.options.enumerated().filter { include.indices.contains($0.offset) && include[$0.offset] }
        let setID = self.setID
        for (i, pick) in chosen.enumerated() {
            let at = pick.offset, opt = pick.element
            if Task.isCancelled { break }
            status = "Building option \(i + 1) of \(chosen.count): \(opt.name)"
            push("— \(opt.tier.label): \(opt.name) —", .ok)
            guard let url = CRMStore.shared.createProject(name: "\(before.name) – \(opt.name)", client: client, optionLabel: "\(opt.tier.label) · \(opt.name)",
                                                          stage: before.crm?.stage ?? .designing, copying: before),
                  let copy = await Self.openedEditor(for: url) else {
                error = "Could not copy the design. Save it and try again."
                break
            }
            let brief = ClientRequirements.jsonValue(SavedAIBrief(brief: plan.brief, option: opt, sourceId: before.id, setId: setID))
            copy.apply("AI: Option Tier") { p in
                p.crm?.otherFields["optionTier"] = opt.tier == .custom ? .string("") : .string(opt.tier.rawValue)
                // The saved options belong to the "before"; the option keeps the brief it was built from.
                if p.crm != nil { AIHistory.dropFromCopy(&p.crm!) }
                if let brief { p.crm?.otherFields["aiBrief"] = brief }
            }
            // The set remembers which design each option became (Saved → Open), even if the build stops.
            if let setID {
                let made = (id: copy.project().id, name: copy.project().name)
                changeHistory("AI: Option Built") { AIHistory.markBuilt(setID, option: at, designId: made.id, designName: made.name, in: &$0) }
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

    // MARK: - Saved

    private func banner<Buttons: View>(icon: String, title: String, detail: String, @ViewBuilder buttons: () -> Buttons) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).bold().lineLimit(1)
                if !detail.isEmpty { Text(detail).foregroundStyle(.secondary).lineLimit(2) }
            }
            .font(.callout)
            Spacer()
            buttons()
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8).fill(.quaternary.opacity(0.4)))
    }

    @ViewBuilder private var savedView: some View {
        Picker("Saved", selection: $savedTab) {
            Text("Proposal Options (\(sets.count))").tag(0)
            Text("AI Edits (\(edits.count))").tag(1)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if savedTab == 0 {
                    if sets.isEmpty {
                        Text("No saved options yet. Every set you draft in Proposals is kept here with this design, so you can reopen it, build from it or show it to the client.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(Array(sets.enumerated()), id: \.element.id) { n, set in setRow(set, latest: n == 0) }
                } else {
                    if edits.isEmpty {
                        Text("No AI edits yet. Every change you ask for in Edit this design is kept here, with a way back to before it.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(edits) { e in editRow(e) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minHeight: 300)
    }

    private func setRow(_ set: AIOptionSet, latest: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(set.displayTitle).bold().lineLimit(1)
                if latest {
                    Text("Latest").font(.caption2.bold()).padding(.horizontal, 6).padding(.vertical, 1)
                        .background(Capsule().fill(Color.accentColor.opacity(0.2)))
                }
                Spacer()
                Button("Show Client") { showcase = set }
                Button("Open") { openSet(set) }
                Menu {
                    Button("Rename…") { renameText = set.title; renaming = set }
                    Button("Remove…", role: .destructive) {
                        if confirm("Remove these saved options?", "The designs already built from them stay as they are.", "Remove") {
                            changeHistory("AI: Remove Options") { AIHistory.remove(set.id, in: &$0) }
                        }
                    }
                } label: { Image(systemName: "ellipsis.circle") }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
            }
            Text(setMeta(set)).font(.caption).foregroundStyle(.secondary)
            if !set.brief.isEmpty { Text(set.brief).font(.callout).foregroundStyle(.secondary).lineLimit(2) }
            ForEach(set.byBudget.map { $0.index }, id: \.self) { i in
                let o = set.options[i]
                HStack {
                    Text(o.tier.label).font(.caption.bold()).foregroundStyle(.secondary).frame(width: 52, alignment: .leading)
                    Text(o.name).lineLimit(1)
                    Spacer()
                    if o.budget > 0 { Text(AIHistory.money(o.budget)).monospacedDigit().foregroundStyle(.secondary) }
                    if let id = o.designId, !id.isEmpty {
                        if designGone(id) {
                            Text("Deleted").font(.caption).foregroundStyle(.secondary)
                                .help("This design isn\u{2019}t in your projects any more (deleted, or in the Trash).")
                            Button("Build Again") { openSet(set, only: i) }.controlSize(.small)
                        } else {
                            Button("Open Design") { openDesign(id) }.controlSize(.small)
                        }
                    }
                }
                .font(.callout)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(.quaternary.opacity(0.4)))
    }

    private func editRow(_ e: AIEditRecord) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(e.request).bold().lineLimit(3)
                Spacer()
                Button("Use Again") { input = e.request; mode = .edit }
                if e.versionId != nil && AccountStore.shared.isSignedIn {
                    Button("Go Back to Before") { start { await goBack(before: e) } }
                }
                Button { changeHistory("AI: Remove Edit") { AIHistory.removeEdit(e.id, in: &$0) } } label: { Image(systemName: "trash") }
                    .buttonStyle(.borderless)
                    .help("Remove from this list")
            }
            Text([dateText(e.created), e.model ?? "", e.ok ? "" : "didn\u{2019}t finish"].filter { !$0.isEmpty }.joined(separator: " · "))
                .font(.caption)
                .foregroundStyle(e.ok ? Color.secondary : Color.orange)
            if !e.summary.isEmpty {
                Text(e.summary).font(.callout).foregroundStyle(.secondary).lineLimit(4).textSelection(.enabled)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(.quaternary.opacity(0.4)))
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

/// A saved set laid out to show the client (the web app's OptionSetShowcase): lowest budget first.
struct AIOptionShowcase: View {
    let set: AIOptionSet
    let client: String
    let property: String
    let open: (String) -> Void
    /// a built design no longer in the projects: no Open button for it
    var isGone: (String) -> Bool = { _ in false }
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(client.isEmpty ? "Design options" : "Design options for \(client)").font(.largeTitle.bold())
                Text([property, set.created > 0 ? Date(timeIntervalSince1970: set.created / 1000).formatted(date: .long, time: .omitted) : ""]
                    .filter { !$0.isEmpty }.joined(separator: " · "))
                    .foregroundStyle(.secondary)
            }
            if !set.brief.isEmpty { Text(set.brief).font(.title3).fixedSize(horizontal: false, vertical: true) }
            if set.style == .sizes {
                Text("One plan at three sizes: each option builds on the one before it.").foregroundStyle(.secondary)
            }
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 240), spacing: 14, alignment: .top)], spacing: 14) {
                    ForEach(set.forClient.map { $0.index }, id: \.self) { i in card(set.options[i]) }
                }
            }
            HStack {
                Text("Budgets are estimates for planning and will be confirmed in the proposal.").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(28)
        .frame(minWidth: 820, minHeight: 600)
    }

    private func card(_ o: AISetOption) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(o.tier == .custom ? "Option" : o.tier.label).font(.caption.bold()).textCase(.uppercase).foregroundStyle(.secondary)
            Text(o.name).font(.title2.bold())
            if o.budget > 0 {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(AIHistory.money(o.budget)).font(.title.bold()).monospacedDigit()
                    Text("estimated").foregroundStyle(.secondary)
                }
            }
            if !o.summary.isEmpty { Text(o.summary).fixedSize(horizontal: false, vertical: true) }
            if !o.scope.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(Array(o.scope.prefix(12).enumerated()), id: \.offset) { _, line in Text("• " + line).font(.callout) }
                }
            }
            Spacer(minLength: 0)
            if let id = o.designId, !id.isEmpty, !isGone(id) { Button("Open This Design") { dismiss(); open(id) } }
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 260, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 12).fill(.quaternary.opacity(0.35)))
    }
}
