// The Design with AI screen's state: what to design from, the options the AI proposes, and building them.

import Foundation
import GroundworkCore
import Observation
import ShowroomScene

public struct StylePreset: Identifiable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var symbol: String
    /// Added to the brief, in words the planner can use.
    public var wording: String

    public static let all: [StylePreset] = [
        .init(id: "brief", name: "From the brief", symbol: "text.quote", wording: ""),
        .init(id: "modern", name: "Clean Modern", symbol: "square.split.2x1", wording: "Clean modern style: straight lines, large-format pavers, simple masses of grasses and evergreens, few materials."),
        .init(id: "cottage", name: "Cottage Garden", symbol: "camera.macro", wording: "Cottage garden style: curved beds, layered flowering perennials for color from spring to fall, natural stone paths."),
        .init(id: "native", name: "Native & Low Water", symbol: "leaf", wording: "Native, low-water planting for pollinators, less lawn, gravel or mulch paths, little upkeep."),
        .init(id: "outdoor", name: "Outdoor Living", symbol: "flame", wording: "Outdoor living first: patio for dining, a fire feature with seating, shade and evening lighting, planting to frame it."),
        .init(id: "family", name: "Family Yard", symbol: "figure.2.and.child.holdinghands", wording: "Family yard: open lawn to play on, sight lines from the house, a gathering patio, tough planting and privacy screening."),
        .init(id: "woodland", name: "Woodland Shade", symbol: "tree", wording: "Woodland style for shade: canopy and understory trees, ferns and hostas, boulders, winding natural paths."),
    ]
}

@MainActor
@Observable
public final class DesignRun {
    public enum Phase: Equatable { case setup, planning, choosing, building, done, failed(String) }
    public struct Entry: Identifiable, Equatable { public let id: Int; public var text: String; public var isProblem = false }
    public struct Result: Identifiable, Equatable { public var id: String; public var name: String; public var summary: String; public var render: PictureSource }

    public let session: PropertySession
    public var photo: GalleryItem?
    public var brief: String
    public var preset = StylePreset.all[0]
    public var tiers: Set<AITier> = [.good, .better, .best]
    public var planStyle = AIPlanStyle.ideas
    /// Total budget for the top option; nil leaves it to the planner.
    public var budget: Double?

    public private(set) var phase: Phase = .setup
    public private(set) var plan: ProposalPlan?
    public var chosen: Set<Int> = []
    public private(set) var log: [Entry] = []
    public private(set) var status = ""
    public private(set) var step = 0
    public private(set) var steps = 1
    public private(set) var results: [Result] = []
    public private(set) var startedAt: Date?

    @ObservationIgnored private var setID: String?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var photoData: Data?

    public init(session: PropertySession) {
        self.session = session
        photo = session.items.first { $0.kind == .sitePhoto }
        brief = Self.startingBrief(session)
    }

    static func startingBrief(_ s: PropertySession) -> String {
        let visit = s.brief.map { b in
            b.sections.map { ([$0.heading].filter { !$0.isEmpty } + $0.lines.map { "- \($0.text)" }).joined(separator: "\n") }.joined(separator: "\n\n")
        } ?? ""
        return ClientRequirements.prefill(notes: s.root?.info.notes ?? "", crm: s.root?.crm, client: s.client, visitBrief: visit)
    }

    public var input: String { [brief.trimmingCharacters(in: .whitespacesAndNewlines), preset.wording.isEmpty ? "" : "Style: \(preset.wording)"].filter { !$0.isEmpty }.joined(separator: "\n\n") }
    public var canPlan: Bool { !input.isEmpty && !tiers.isEmpty && session.root != nil && !isWorking }
    public var isWorking: Bool { phase == .planning || phase == .building }
    public var progress: Double { min(1, Double(step) / Double(max(1, steps))) }

    private var agent: DesignAgent {
        let accounts = session.store.accounts
        return DesignAgent(http: accounts.http, token: { try await accounts.session().idToken })
    }

    private func push(_ text: String, problem: Bool = false) {
        log.append(Entry(id: (log.last?.id ?? 0) + 1, text: text, isProblem: problem))
        if log.count > 80 { log.removeFirst(log.count - 80) }
    }

    public func stop() { task?.cancel() }
    public func startOver() { task?.cancel(); phase = .setup; plan = nil; results = []; log = []; step = 0 }

    static func explain(_ error: Error) -> String { (error as? LocalizedError)?.errorDescription ?? error.localizedDescription }

    public func startPlanning() {
        guard canPlan, let root = session.root else { return }
        phase = .planning; log = []; startedAt = Date(); status = "Reading the site and the brief"
        let tiers = AITier.allCases.filter(self.tiers.contains), input = self.input, style = planStyle, money = budget.map { Money.whole($0) }
        task = Task {
            do {
                photoData = nil
                if let photo {
                    let p = try await session.picture(photo.source, maxPixels: 1600)
                    photoData = p.flatMap { ImageCoding.jpeg($0.image, quality: 0.8) }
                }
                let agent = self.agent, picture = photoData
                let made = try await agent.plan(root, input: input, photo: picture, tiers: tiers, budget: money, style: style)
                try Task.checkCancellation()
                plan = made.plan
                chosen = Set(made.plan.options.indices)
                setID = nil
                push("Options drafted by \(made.model)")
                phase = .choosing
            } catch { finish(error) }
        }
    }

    private func finish(_ error: Error) {
        if error is CancellationError || Task.isCancelled || error is GeminiStopped { phase = results.isEmpty ? (plan == nil ? .setup : .choosing) : .done; status = "Stopped" }
        else { phase = .failed(Self.explain(error)) }
    }

    /// A copy of the "before" for one option, set up as the Mac and web apps set theirs up.
    static func copy(of before: Project, option: ProposalOption, plan: ProposalPlan, setID: String, now: Date = Date()) -> Project {
        var p = before
        let ms = (now.timeIntervalSince1970 * 1000).rounded()
        p.id = uid("prj"); p.name = "\(before.name) – \(option.name)"; p.created = ms; p.modified = ms
        var crm = p.crm ?? ProjectCRM(stage: .designing)
        AIHistory.dropFromCopy(&crm)
        crm.optionLabel = "\(option.tier.label) · \(option.name)"
        crm.otherFields["optionTier"] = .string(option.tier == .custom ? "" : option.tier.rawValue)
        crm.otherFields["aiBrief"] = ClientRequirements.jsonValue(SavedAIBrief(brief: plan.brief, option: option, sourceId: before.id, setId: setID))
        crm.activities = []
        crm.revisions = []
        crm.proposal?.quoteNumber = FieldVisits.quoteNumber(projectID: p.id, year: Calendar.current.component(.year, from: now))
        p.crm = crm
        return p
    }

    public func startBuilding() {
        guard phase == .choosing, let plan, !chosen.isEmpty, let start = session.root else { return }
        phase = .building; results = []; startedAt = Date()
        let picks = chosen.sorted().filter(plan.options.indices.contains)
        // Building, saving and drawing for each option.
        steps = picks.count * 3; step = 0
        let input = self.input, picture = photoData, agent = self.agent, store = session.store
        // The render is taken where the site photo was, when Field recorded that spot.
        var ref = ViewRef.hero
        if case .fieldPhoto(_, let id)? = photo?.source, let cam = Gallery.cameraID(photo: id, in: start) { ref = .saved(cam) }
        task = Task {
            var before = start
            do {
                let set = AIOptionSet(id: self.setID ?? uid("aiset"), plan: plan, input: input, model: nil, style: planStyle)
                if self.setID == nil {
                    before.crm = before.crm ?? ProjectCRM(stage: .designing)
                    _ = AIHistory.add(set, to: &before.crm!)
                    before.modified = (Date().timeIntervalSince1970 * 1000).rounded()
                    try await store.save(before, thumb: nil)
                    self.setID = set.id
                    session.replace(root: before)
                }
                for index in picks {
                    try Task.checkCancellation()
                    let option = plan.options[index]
                    status = "Building \(option.tier.label): \(option.name)"
                    push("\(option.tier.label): \(option.name)")
                    let made = try await agent.build(Self.copy(of: before, option: option, plan: plan, setID: set.id),
                                                     instructions: AIRules.optionInstructions(plan: plan, option: option, customerInput: input),
                                                     photo: picture, budget: option.budget) { event in await self.show(event) }
                    var p = made.project
                    p.crm?.addActivity("AI (\(made.model)) built “\(option.name)” from “\(before.name)” on Apple TV. \(made.summary.prefix(400))")
                    p.info.notes = [p.info.notes, "\(option.name): \(option.summary)\n" + option.scope.map { "• \($0)" }.joined(separator: "\n")].filter { !$0.isEmpty }.joined(separator: "\n\n")
                    p.modified = (Date().timeIntervalSince1970 * 1000).rounded()
                    step += 1; status = "Drawing \(option.name) in 4K"
                    let camera = ref.camera(in: p, root: before)
                    let small = try await RenderQueue.shared.jpeg(p, camera: .overview(p), size: CGSize(width: 320, height: 200), quality: 0.75)
                    let render = try await RenderQueue.shared.jpeg(p, camera: camera, size: PropertySession.renderSize)
                    step += 1; status = "Saving \(option.name) to your account"
                    try await store.save(p, thumb: small.map { "data:image/jpeg;base64," + $0.base64EncodedString() })
                    AIHistory.markBuilt(set.id, option: index, designId: p.id, designName: p.name, in: &before.crm!)
                    before.modified = (Date().timeIntervalSince1970 * 1000).rounded()
                    try await store.save(before, thumb: nil)
                    session.replace(root: before)
                    session.add(option: p, render: render, ref: ref)
                    if let render { await upload(render, project: p.id, name: "\(option.name).jpg") }
                    results.append(Result(id: p.id, name: "\(option.tier.label) · \(option.name)", summary: made.summary, render: .view(project: p.id, ref)))
                    step += 1
                }
                phase = .done; status = ""
            } catch { finish(error) }
        }
    }

    /// Keeps the 4K render with the project so every app can show it. The design is already saved, so a failure here
    /// is only a note.
    private func upload(_ data: Data, project: String, name: String) async {
        let item = ProjectMediaItem(id: ProjectMedia.newID(), projectId: project, kind: .image, name: name, created: (Date().timeIntervalSince1970 * 1000).rounded(),
                                    width: Int(PropertySession.renderSize.width), height: Int(PropertySession.renderSize.height), contentType: "image/jpeg", file: "", uploaded: true)
        do {
            let s = try await session.store.accounts.session()
            try await CloudMedia.upload(uid: s.uid, item: item, data: data, idToken: s.idToken, http: session.store.http)
            session.add(media: item)
        } catch { push("The render is on this TV but didn’t reach the account: \(error.localizedDescription)", problem: true) }
    }

    static func describe(_ tool: String, _ n: Int) -> String {
        let s = n == 1 ? "" : "s"
        return switch tool {
        case "place_plants": "Planted \(n) group\(s)"
        case "place_items": "Placed furniture and features (\(n))"
        case "add_object": "Added \(n) patio\(s), bed\(s) or structure\(s)"
        case "update_object": "Adjusted \(n) object\(s)"
        case "delete_objects": "Cleared existing objects"
        case "set_terrain": "Shaped the ground"
        case "set_environment": "Set the light and season"
        case "set_site": "Set up the site"
        case "add_opening": "Added \(n) opening\(s)"
        default: "\(tool.replacingOccurrences(of: "_", with: " ").capitalized) (\(n))"
        }
    }

    private func show(_ e: DesignEvent) {
        switch e {
        case .edit(let tool, let n): push(Self.describe(tool, n))
        case .note(let s): push(s)
        case .problem(let s): push(s, problem: true)
        }
    }
}
