// What the whole app shares: the account, the live studio, the open project, Client Presentation Mode and the ambient showcase.

import GroundworkCore
import ShowroomKit
import SwiftUI
import TVServices

enum AppTab: String, Hashable { case home, projects, search, catalog, settings }

@MainActor @Observable
final class AppModel {
    let accounts: AccountStore
    let store: StudioStore
    let health: StudioHealth
    let isDemo: Bool
    var tab: AppTab = .home
    var open: PropertySession?
    var showsAmbient = false
    var addingAccount = false
    /// Goes up when a card gets a better picture.
    private(set) var coverRevision = 0
    var presenting = false { didSet { UIApplication.shared.isIdleTimerDisabled = presenting || showsAmbient } }
    private var pendingLink: String?

    var presentOnOpen: Bool { didSet { UserDefaults.standard.set(presentOnOpen, forKey: "showroom.presentOnOpen") } }
    var presentPrices: Bool { didSet { UserDefaults.standard.set(presentPrices, forKey: "showroom.presentPrices") } }
    var ambientMinutes: Int { didSet { UserDefaults.standard.set(ambientMinutes, forKey: "showroom.ambientMinutes") } }
    var ambientSeconds: Int { didSet { UserDefaults.standard.set(ambientSeconds, forKey: "showroom.ambientSeconds") } }
    var ambientCaptions: Bool { didSet { UserDefaults.standard.set(ambientCaptions, forKey: "showroom.ambientCaptions") } }
    var features: StudioFeatureFlags { didSet { UserDefaults.standard.set(features.json, forKey: StudioFeatureFlags.storageKey) } }
    var starred: Set<String> { didSet { UserDefaults.standard.set(Array(starred), forKey: "showroom.starred") } }

    var view: ClientView { ClientView(isPresenting: presenting, showsPrices: presentPrices) }

    init() {
        let d = UserDefaults.standard
        d.register(defaults: ["showroom.presentPrices": true, "showroom.ambientMinutes": 10, "showroom.ambientSeconds": 12, "showroom.ambientCaptions": true])
        presentOnOpen = d.bool(forKey: "showroom.presentOnOpen")
        presentPrices = d.bool(forKey: "showroom.presentPrices")
        ambientMinutes = d.integer(forKey: "showroom.ambientMinutes")
        ambientSeconds = max(6, d.integer(forKey: "showroom.ambientSeconds"))
        ambientCaptions = d.bool(forKey: "showroom.ambientCaptions")
        starred = Set(d.stringArray(forKey: "showroom.starred") ?? [])
        // A showroom TV starts with everything the TV can show; turning one off here changes this Apple TV only, as on the other apps.
        features = d.string(forKey: StudioFeatureFlags.storageKey).map { StudioFeatureFlags(json: $0) } ?? .allOn
        #if DEBUG
        if let demo = DemoStudio.make() {
            accounts = demo.accounts; store = demo.store; isDemo = true
            health = StudioHealth(accounts: demo.accounts)
            return
        }
        #endif
        accounts = AccountStore()
        store = StudioStore(accounts: accounts)
        health = StudioHealth(accounts: accounts)
        isDemo = false
    }

    // MARK: Opening projects

    func open(_ card: ProjectCard) {
        presenting = presentOnOpen
        let s = PropertySession(store: store, card: card)
        #if DEBUG
        if isDemo { Task { await DemoStudio.fill(s) } }
        #endif
        open = s
        if store.unreadProjectIDs.contains(card.id), !isDemo { Task { await store.markSeen(project: card.id) } }
    }

    func close() { presenting = false; open = nil }

    func follow(_ url: URL) {
        guard let id = TopShelfFeed.projectID(from: url) else { return }
        pendingLink = id
        openPendingLink()
    }
    /// A Top Shelf tap can arrive before the projects have loaded, so it waits for them.
    func openPendingLink() {
        guard let id = pendingLink, let card = store.card(id) else { return }
        pendingLink = nil
        showsAmbient = false
        if open?.card.id != id { open(card) }
    }

    func playPause() {
        guard accounts.isSignedIn, open == nil else { return }
        showsAmbient.toggle()
    }

    // MARK: Pictures for cards and the Top Shelf

    /// Draws full pictures for the newest projects while nothing else needs the 3D engine, then updates the Top Shelf.
    func warmCovers() async {
        for card in store.projects.prefix(8) {
            while open != nil || showsAmbient { try? await Task.sleep(for: .seconds(3)); if Task.isCancelled { return } }
            if Task.isCancelled { return }
            if CoverArt.has(card, uid: accounts.uid) { continue }
            #if DEBUG
            if isDemo { await DemoStudio.cover(card); coverRevision += 1; continue }
            #endif
            if await CoverArt.make(card, store: store) { coverRevision += 1 }
        }
        await writeTopShelf()
    }

    func writeTopShelf() async {
        var entries: [(item: TopShelfFeed.Item, picture: Data?)] = []
        for card in store.projects.prefix(8) {
            let picture = await CoverArt.picture(card, uid: accounts.uid, maxPixels: 1280)
            let jpeg = picture.flatMap { ImageCoding.jpeg($0.image, quality: 0.85) }
            entries.append((TopShelfFeed.Item(id: card.id, title: card.name, subtitle: card.stage.label, image: nil), jpeg))
        }
        if (try? TopShelfFeed.write(entries, in: TopShelfFeed.folder())) == true { TVTopShelfContentProvider.topShelfContentDidChange() }
    }

    func signOut(_ uid: String) {
        let wasActive = uid == accounts.uid
        if wasActive { close(); showsAmbient = false; ImageStore.shared.clear(); TopShelfFeed.clear(in: TopShelfFeed.folder()); TVTopShelfContentProvider.topShelfContentDidChange(); store.clear() }
        ProjectFiles().remove(uid: uid)
        accounts.signOut(uid)
    }

    func switchTo(_ uid: String) {
        guard uid != accounts.uid else { return }
        close()
        store.clear()
        TopShelfFeed.clear(in: TopShelfFeed.folder())
        accounts.switchTo(uid)
    }
}

/// Notices any use of the remote, without taking the press away from the screen that wants it.
final class IdleWatcher: UIGestureRecognizer {
    static var lastUse = Date()
    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        cancelsTouchesInView = false; delaysTouchesBegan = false; delaysTouchesEnded = false
        allowedTouchTypes = [UITouch.TouchType.indirect.rawValue as NSNumber, UITouch.TouchType.direct.rawValue as NSNumber]
    }
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) { Self.lastUse = Date(); state = .failed }
    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent) { Self.lastUse = Date(); state = .failed }
}

struct IdleWatch: UIViewRepresentable {
    final class Probe: UIView {
        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard let window, !(window.gestureRecognizers ?? []).contains(where: { $0 is IdleWatcher }) else { return }
            window.addGestureRecognizer(IdleWatcher(target: nil, action: nil))
        }
    }
    func makeUIView(context: Context) -> Probe { let v = Probe(); v.isUserInteractionEnabled = false; return v }
    func updateUIView(_ v: Probe, context: Context) {}
}
