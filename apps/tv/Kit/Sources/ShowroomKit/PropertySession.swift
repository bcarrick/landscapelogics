// One property open on the TV: the "before" design, the options built from it, its photos, brief, proposal and
// homeowner link.

import CoreGraphics
import Foundation
import GroundworkCore
import Observation
import ShowroomScene

@MainActor
@Observable
public final class PropertySession: Identifiable {
    public enum Phase: Equatable { case loading, ready, failed(String) }

    public let store: StudioStore
    public private(set) var card: ProjectCard
    public private(set) var phase: Phase = .loading
    public private(set) var root: Project?
    /// The options beside each other, Good to Best. Empty when the design stands alone.
    public private(set) var options: [Project] = []
    public private(set) var sheets: [ProposalSheet] = []
    public private(set) var items: [GalleryItem] = []
    public private(set) var comparisons: [Comparison] = []
    public private(set) var photoIDs: [String] = []
    public private(set) var brief: VisitBrief?
    public private(set) var requirements = ""
    public private(set) var media: [ProjectMediaItem] = []
    public private(set) var share: HomeownerShare?
    public private(set) var feedback: [ShareFeedback] = []
    public private(set) var shareChecked = false
    /// Parts that couldn't be read, by part, in words.
    public private(set) var problems: [String: String] = [:]
    /// The option on screen.
    public var selectedID: String

    @ObservationIgnored private let images: ImageStore
    @ObservationIgnored private var package: Task<URL?, Error>?

    public nonisolated var id: ObjectIdentifier { ObjectIdentifier(self) }

    public init(store: StudioStore, card: ProjectCard, images: ImageStore = .shared) {
        self.store = store
        self.card = card
        self.images = images
        selectedID = card.id
    }

    public var designs: [Project] { options.isEmpty ? root.map { [$0] } ?? [] : options }
    public var selected: Project? { designs.first { $0.id == selectedID } ?? designs.first }
    public var selectedSheet: ProposalSheet? { sheets.first { $0.projectID == selected?.id } }
    public var client: ClientRecord? { store.clients[card.clientID] }
    public var clientName: String { client?.name ?? root?.info.client ?? card.client }
    public var approval: ShareFeedback? { HomeownerShares.currentApproval(feedback) }
    public var favorite: ShareFeedback? { HomeownerShares.currentFavorite(feedback) }
    public var comments: [ShareFeedback] { feedback.filter { !$0.text.isEmpty }.sorted { $0.createdAt > $1.createdAt } }
    /// Matches how the option is named on the homeowner's link.
    public func optionName(_ id: String) -> String {
        share?.options.first { $0.id == id }?.label ?? sheets.first { $0.projectID == id }?.name ?? "an option"
    }

    // MARK: Loading

    /// The design this one was built from, the options built from it, and the client's other designs.
    static func related(to p: Project, card: ProjectCard, cards: [ProjectCard]) -> (root: String, others: [String]) {
        let known = Set(cards.map(\.id))
        let root = ProjectStacks.source(of: p).flatMap { known.contains($0) ? $0 : nil } ?? p.id
        var ids = AIHistory.sets(in: p.crm).flatMap { $0.options.compactMap(\.designId) }
        if !card.clientID.isEmpty { ids += cards.filter { $0.clientID == card.clientID }.map(\.id) }
        var seen: Set<String> = [p.id, root]
        return (root, ids.filter { known.contains($0) && seen.insert($0).inserted })
    }

    public func load() async {
        if root == nil { phase = .loading }
        problems = [:]
        do {
            let opened = try await store.design(card.id)
            let found = Self.related(to: opened, card: card, cards: store.projects)
            var before = opened
            if found.root != opened.id, let r = try? await store.design(found.root) { before = r }
            // The before's saved sets name options that a copy opened first can't.
            let more = Self.related(to: before, card: card, cards: store.projects).others
            var ids = found.others + more.filter { !found.others.contains($0) }
            ids.removeAll { $0 == before.id }
            if opened.id != before.id, !ids.contains(opened.id) { ids.insert(opened.id, at: 0) }
            var others: [Project] = []
            await withTaskGroup(of: Project?.self) { group in
                for id in ids.prefix(HomeownerShares.maxOptions) { group.addTask { try? await self.store.design(id) } }
                for await p in group { if let p { others.append(p) } }
            }
            if others.count < min(ids.count, HomeownerShares.maxOptions) { problems["options"] = "Some options couldn’t be opened." }
            install(root: before, others: others)
            phase = .ready
        } catch is CancellationError {
            return
        } catch {
            if root == nil { phase = .failed(error.localizedDescription) } else { problems["design"] = error.localizedDescription }
            return
        }
        async let b: Void = loadBrief()
        async let m: Void = loadMedia()
        async let s: Void = refreshShare()
        _ = await (b, m, s)
        await store.markSeen(project: card.id)
    }

    /// Puts designs on screen. The "before" isn't an option once options were built from it.
    public func install(root: Project, others: [Project]) {
        self.root = root
        let built = others.filter { ProjectStacks.source(of: $0) == root.id || $0.crm?.optionLabel?.isEmpty == false }
        let list = built.isEmpty && others.isEmpty ? [] : built.isEmpty ? [root] + others : others
        let made = ProposalSheet.ordered(list.isEmpty ? [ProposalSheet(root)] : list.map(ProposalSheet.init))
        sheets = made
        let byID = Dictionary(list.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        options = made.compactMap { byID[$0.projectID] }
        if !designs.contains(where: { $0.id == selectedID }) { selectedID = designs.first?.id ?? root.id }
        requirements = ClientRequirements.requirements(crm: root.crm, client: client)
        photoIDs = root.fieldVisit?.photoIds ?? []
        rebuildGallery()
    }

    private func rebuildGallery() {
        guard let root else { return }
        items = Gallery.items(root: root, options: options, photoIDs: photoIDs, media: media)
        comparisons = Gallery.comparisons(root: root, options: options, photoIDs: photoIDs, items: items)
    }

    private var visit: FieldVisitRecord? {
        guard let root else { return nil }
        if let origin = root.fieldVisit { return store.visits.first { $0.id == origin.visitId } }
        return store.visits.first { $0.projectId == root.id }
    }

    private func loadBrief() async {
        guard let root else { return }
        do {
            let s = try await store.accounts.session()
            let list = try await FieldSummaries.list(uid: s.uid, projectID: root.id, fieldVisit: root.fieldVisit, idToken: s.idToken, http: store.http)
            if photoIDs.isEmpty, visit != nil, let url = try? await visitPackage(), let zip = try? Data(contentsOf: url, options: .mappedIfSafe) {
                photoIDs = (try? FieldVisits.extractPackage(fromPackage: zip).photoIds) ?? []
                rebuildGallery()
            }
            brief = list.first.map { VisitBrief(text: $0.text, photoIDs: photoIDs, reviewedAt: $0.reviewedAt) }
                ?? (photoIDs.isEmpty ? nil : VisitBrief(text: "", photoIDs: photoIDs))
        } catch { problems["brief"] = error.localizedDescription }
    }

    private func loadMedia() async {
        guard let root else { return }
        do {
            let s = try await store.accounts.session()
            var found: [ProjectMediaItem] = []
            for id in Set([root.id] + options.map(\.id)) {
                for m in try await CloudMedia.list(uid: s.uid, projectId: id, idToken: s.idToken, http: store.http) {
                    if let item = try await MediaDetails.item(uid: s.uid, projectID: id, id: m, idToken: s.idToken, http: store.http) { found.append(item) }
                }
            }
            media = found
            rebuildGallery()
        } catch { problems["media"] = "Project photos: \(error.localizedDescription)" }
    }

    // MARK: Homeowner link

    public func refreshShare() async {
        guard !card.clientID.isEmpty else { shareChecked = true; return }
        do {
            let s = try await store.accounts.session()
            let found: HomeownerShare?
            if let share { found = try await HomeownerShares.get(share.id, idToken: s.idToken, http: store.http) }
            else { found = try await HomeownerShares.find(ownerUID: s.uid, clientID: card.clientID, idToken: s.idToken, http: store.http) }
            var notes: [ShareFeedback]?
            if let found { notes = try await HomeownerShares.feedback(shareID: found.id, idToken: s.idToken, http: store.http) }
            if share != found { share = found }
            if let notes, notes != feedback { feedback = notes }
            shareChecked = true
            problems["share"] = nil
        } catch is CancellationError {
        } catch { problems["share"] = error.localizedDescription }
    }

    /// Follows the homeowner's phone while the proposal is on screen.
    public func followShare(every seconds: Double = 4) async {
        while !Task.isCancelled {
            await refreshShare()
            try? await Task.sleep(for: .seconds(seconds))
        }
    }

    /// Creates the homeowner's link, or refreshes the designs on it, with what the Mac and web apps would send.
    public func publishShare(showPrices: Bool, progress: @escaping @MainActor (String) -> Void) async throws {
        guard let client else { throw StudioError.message("Give this project a client on the web or Mac first, then share it.") }
        progress("Preparing designs…")
        let list = designs, names = Dictionary(sheets.map { ($0.projectID, $0) }, uniquingKeysWith: { a, _ in a })
        let labels = share.map { Dictionary($0.options.map { ($0.id, $0.label) }, uniquingKeysWith: { a, _ in a }) } ?? [:]
        let prepared = try await Task.detached {
            try HomeownerShares.prepare(list.prefix(HomeownerShares.maxOptions).map { p in
                (projectID: p.id, webJSON: try WebInterop.shared.webProject(fromSharedFile: p.encoded()),
                 label: labels[p.id] ?? names[p.id]?.name ?? p.name, tier: names[p.id]?.tier ?? "")
            })
        }.value
        let s = try await store.accounts.session()
        let first = client.name.split(separator: " ").first.map(String.init) ?? "there"
        let details = ShareDetails(clientId: client.id, title: share?.title ?? "Landscape design for \(client.name)", clientName: client.name,
                                   company: share?.company ?? root?.info.company ?? "", designer: share?.designer ?? root?.info.designer ?? "", logo: share?.logo ?? "",
                                   message: share?.message ?? "Hi \(first), here are the designs for your yard. Spin each one around, pick your favorite, and send me any questions or changes.",
                                   showPrices: showPrices)
        progress("Updating the link…")
        _ = try await HomeownerShares.publish(ownerUID: s.uid, details: details, options: prepared, existingID: share?.id, idToken: s.idToken, http: store.http)
        await refreshShare()
    }

    // MARK: Pictures

    private func visitPackage() async throws -> URL? {
        if let package { return try await package.value }
        guard let visit else { return nil }
        let accounts = store.accounts, http = store.http
        let task = Task { () throws -> URL? in
            let s = try await accounts.session()
            let url = try FieldVisits.packageCacheURL(uid: s.uid, visit: visit)
            if FileManager.default.fileExists(atPath: url.path) { return url }
            let zip = try await FieldVisits.download(uid: s.uid, visit: visit, idToken: s.idToken, http: http)
            return try FieldVisits.cachePackage(zip, uid: s.uid, visit: visit)
        }
        package = task
        do { return try await task.value } catch { package = nil; throw error }
    }

    private func design(_ id: String) -> Project? { id == root?.id ? root : options.first { $0.id == id } }

    private func key(_ source: PictureSource) -> String {
        func stamp(_ id: String) -> String { "\(id)|\(Int64(design(id)?.modified ?? 0))" }
        let uid = store.accounts.uid ?? "-"
        switch source {
        case .view(let p, let ref): return "\(uid)|view|\(stamp(p))|\(ref.key)"
        case .fieldPhoto(_, let id): return "\(uid)|field|\(root?.fieldVisit?.visitId ?? visit?.id ?? "")|\(id)"
        case .media(let p, let id): return "\(uid)|media|\(p)|\(id)"
        case .photoDesign(let p): return "\(uid)|photo|\(stamp(p))"
        case .aerial(let p): return "\(uid)|aerial|\(stamp(p))"
        case .plan(let p): return "\(uid)|plan|\(stamp(p))"
        }
    }

    public func cached(_ source: PictureSource, maxPixels: Int) -> Picture? { images.cached(key(source), maxPixels: maxPixels) }

    public func picture(_ source: PictureSource, maxPixels: Int) async throws -> Picture? {
        try await images.picture(key(source), maxPixels: maxPixels) { [weak self] in try await self?.bytes(source) }
    }

    /// The original bytes: a 4K render, the photo as taken, or the saved file.
    private func bytes(_ source: PictureSource) async throws -> Data? {
        switch source {
        case .view(let id, let ref):
            guard let p = design(id), let root else { return nil }
            return try await RenderQueue.shared.jpeg(p, camera: ref.camera(in: p, root: root), size: Self.renderSize)
        case .fieldPhoto(_, let id):
            guard let url = try await visitPackage() else { throw StudioError.message("The visit’s photos aren’t in the account any more.") }
            return try await Task.detached { try FieldVisits.extractPhoto(id: id, fromPackage: Data(contentsOf: url, options: .mappedIfSafe)).data }.value
        case .media(let project, let id):
            let s = try await store.accounts.session()
            return try await CloudMedia.download(uid: s.uid, projectId: project, id: id, idToken: s.idToken, http: store.http)?.1
        case .photoDesign: return root?.photoDesign?.image
        case .aerial: return root?.background.flatMap { ImageCoding.bytes(dataURL: $0.image) }
        case .plan(let id):
            guard let p = design(id) else { return nil }
            return await Task.detached {
                var o = PlanOptions(); o.showLabels = true
                return PropertyImages.plan(p, size: Self.renderSize, options: o).flatMap { ImageCoding.jpeg($0) }
            }.value
        }
    }

    public nonisolated static let renderSize = CGSize(width: 3840, height: 2160)

    /// After Design with AI: put a new option beside the others and its render in the gallery.
    func add(option p: Project, render: Data?, ref: ViewRef) {
        guard let root else { return }
        if let render { images.keep(render, for: "\(store.accounts.uid ?? "-")|view|\(p.id)|\(Int64(p.modified))|\(ref.key)") }
        install(root: root, others: options.filter { $0.id != p.id && $0.id != root.id } + [p])
        selectedID = p.id
    }
    func replace(root p: Project) { install(root: p, others: options.filter { $0.id != p.id }) }
    func add(media item: ProjectMediaItem) { media.append(item); rebuildGallery() }

    #if DEBUG
    public func seed(brief: VisitBrief?, requirements: String, share: HomeownerShare?, feedback: [ShareFeedback], photoIDs: [String] = []) {
        self.brief = brief; self.requirements = requirements; self.share = share; self.feedback = feedback; self.photoIDs = photoIDs
        shareChecked = true; phase = .ready
        rebuildGallery()
    }
    #endif
}

/// A media file's details without its bytes, so a long walkthrough video isn't downloaded just to learn it's a video.
enum MediaDetails {
    static func request(uid: String, projectID: String, id: String, idToken: String) throws -> URLRequest {
        let path = try ProjectMedia.objectPath(uid: uid, projectId: projectID, id: id)
        let safe = path.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-._~"))) ?? path
        var r = URLRequest(url: URL(string: "https://firebasestorage.googleapis.com/v0/b/\(CloudConfig.storageBucket)/o/\(safe)")!)
        r.setValue("Firebase \(idToken)", forHTTPHeaderField: "Authorization")
        return r
    }
    static func item(uid: String, projectID: String, id: String, idToken: String, http: any CloudHTTP) async throws -> ProjectMediaItem? {
        let (data, response) = try await http.send(request(uid: uid, projectID: projectID, id: id, idToken: idToken))
        if response.statusCode == 404 { return nil }
        guard response.statusCode == 200, let j = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw CloudError.server(response.statusCode, "Couldn’t read a photo’s details (HTTP \(response.statusCode)).")
        }
        return ProjectMedia.item(projectId: projectID, id: id, metadata: (j["metadata"] as? [String: Any])?.compactMapValues { $0 as? String }, contentType: j["contentType"] as? String)
    }
}
