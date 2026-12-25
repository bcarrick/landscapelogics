import Foundation
import LLTVCore
import Observation

/// Unified root application store managing Firebase Auth, Keychain multi-account persistence,
/// live Firestore/Storage sync, Client Presentation Mode, AI Routing, and deep links on Apple TV.
@MainActor
@Observable
final class TVAppStore {
    enum AuthStatus: Equatable {
        case loading
        case signedOut
        case denied
        case signedIn
    }

    enum MainTab: String, CaseIterable, Hashable {
        case home
        case pipeline
        case catalog
        case ambient
        case settings
    }

    // MARK: - Navigation & Mode
    var selectedTab: MainTab = .home
    var activeStudioProject: CloudProjectRecord?
    var isClientPresentationMode: Bool = false
    var presentationPrefs: PresentationPreferences
    var featureFlags: StudioFeatureFlags

    // MARK: - Auth & Account
    private(set) var authStatus: AuthStatus = .loading
    private(set) var session: FirebaseSession?
    private(set) var savedSessions: [FirebaseSession] = []
    private(set) var role: AccountRole?
    private(set) var authError: String?

    // Device Flow & Companion QR state
    private(set) var deviceCode: DeviceCodeResponse?
    private(set) var devicePollMessage: String = ""
    private(set) var isPollingDeviceAuth: Bool = false
    private(set) var companionPairingURL: String?
    private(set) var companionPairingCode: String?

    // MARK: - Live Firestore Data
    private(set) var projects: [CloudProjectRecord] = []
    private(set) var clients: [ClientRecord] = []
    private(set) var leads: [WebsiteLead] = []
    private(set) var fieldVisits: [FieldVisitRecord] = []
    private(set) var captures: [CaptureRecord] = []
    private(set) var shares: [HomeownerShare] = []
    private(set) var shareFeedbackByShareID: [String: [ShareFeedback]] = [:]

    // Per-project loaded details
    private(set) var loadedDocuments: [String: ProjectDocument] = [:]
    private(set) var loadedMedia: [String: [ProjectMediaItem]] = [:]
    private(set) var loadedFieldSummaries: [String: [FieldSummary]] = [:]
    private(set) var loadedFieldPhotos: [String: [(number: Int, id: String, data: Data)]] = [:]
    private(set) var generatedConceptsByProject: [String: [GeneratedAIDesignConcept]] = [:]

    // MARK: - AI Routing & Diagnostics
    private(set) var aiRoutingPrefs: AIRoutingPreferences = .defaults
    private(set) var aiLocalStatus: AILocalEndpointStatus = .none
    private(set) var aiRoutingTestResult: AIRoutingTestResult?
    private(set) var mapsKeyStatus: (set: Bool, last4: String?) = (false, nil)
    private(set) var healthStatus: (ok: Bool, latencyMs: Int, message: String) = (false, 0, "Not checked")
    private(set) var lastSyncedAt: Date?
    private(set) var isSyncing: Bool = false
    private(set) var syncError: String?
    private(set) var cachedMapsKey: String?

    let catalog: NativeCatalog = .shared
    let http: any CloudHTTP = URLSessionHTTP()
    private let keychain = SessionKeychainStore()
    private let appCheckStore = AppCheckDebugTokenStore()
    private let companionServer = CompanionAuthServer()
    @ObservationIgnored private var devicePollTask: Task<Void, Never>?
    @ObservationIgnored private var backgroundSyncTask: Task<Void, Never>?

    init() {
        let loadedPrefs: PresentationPreferences
        if let data = UserDefaults.standard.data(forKey: PresentationPreferences.storageKey),
           let prefs = try? JSONDecoder().decode(PresentationPreferences.self, from: data) {
            loadedPrefs = prefs
        } else {
            loadedPrefs = PresentationPreferences()
        }
        self.presentationPrefs = loadedPrefs
        self.featureFlags = StudioFeatureFlags(json: UserDefaults.standard.string(forKey: StudioFeatureFlags.storageKey) ?? "")
        self.isClientPresentationMode = loadedPrefs.defaultPresentationMode
        self.savedSessions = keychain.allSessions()
    }

    // MARK: - Computed Properties & KPIs

    var presentationFilter: PresentationFilter {
        PresentationFilter(
            isClientPresentationMode: isClientPresentationMode,
            hidePrices: isClientPresentationMode && presentationPrefs.hidePricesInPresentation
        )
    }

    var unreadLeadCount: Int {
        leads.filter(\.isUnread).count
    }

    var unreadFieldVisitCount: Int {
        fieldVisits.filter(\.isUnread).count
    }

    var unreadProjectIDs: Set<String> {
        FieldVisitRecord.unreadProjectIDs(fieldVisits, projectIDs: Set(projects.map(\.id)))
    }

    var activeLeadsCount: Int {
        leads.filter { $0.status == .new }.count + projects.filter { $0.meta.stage == .lead }.count
    }

    var pendingProposalsCount: Int {
        projects.filter { $0.meta.stage == .proposalSent }.count
    }

    var homeownerApprovalsCount: Int {
        let approvedShares = shares.filter { share in
            let fb = shareFeedbackByShareID[share.id] ?? []
            return ShareFeedback.currentApproval(fb) != nil
        }.count
        let approvedProjects = projects.filter { $0.meta.stage == .approved }.count
        return max(approvedShares, approvedProjects)
    }

    var activePipelineValue: Double {
        projects
            .filter { $0.meta.stage != .completed && $0.meta.stage != .archived }
            .reduce(0.0) { $0 + ($1.meta.estimateTotal ?? 0) }
    }

    var appCheckDebugToken: String {
        appCheckStore.value() ?? ""
    }

    func updatePresentationPrefs(_ update: (inout PresentationPreferences) -> Void) {
        update(&presentationPrefs)
        if let encoded = try? JSONEncoder().encode(presentationPrefs) {
            UserDefaults.standard.set(encoded, forKey: PresentationPreferences.storageKey)
        }
    }

    func setFeature(_ feature: StudioFeature, enabled: Bool) {
        featureFlags.set(feature, enabled)
        UserDefaults.standard.set(featureFlags.json, forKey: StudioFeatureFlags.storageKey)
    }

    func resetFeatureDefaults() {
        featureFlags = StudioFeatureFlags()
        UserDefaults.standard.set(featureFlags.json, forKey: StudioFeatureFlags.storageKey)
    }

    // MARK: - Auth Lifecycle

    func bootstrap() async {
        savedSessions = keychain.allSessions()
        guard let saved = keychain.activeSession() else {
            authStatus = .signedOut
            return
        }
        await activateSession(saved, needsRefresh: true)
    }

    func startDeviceSignIn() async {
        devicePollTask?.cancel()
        authError = nil
        let creds = CloudConfig.tvOAuthCredentials()
        guard !creds.clientID.isEmpty else {
            authError = "Google OAuth Client ID is missing. Configure LLTVOAuthClientID or use Companion Phone QR Sign-In."
            return
        }
        devicePollMessage = "Requesting verification code from Google…"
        do {
            let response = try await GoogleDeviceAuthService.requestDeviceCode(clientID: creds.clientID, http: http)
            self.deviceCode = response
            self.isPollingDeviceAuth = true
            self.devicePollMessage = "Scan the QR code or enter \(response.userCode) at \(response.verificationURL)"

            devicePollTask = Task { [weak self] in
                guard let self else { return }
                var interval = Double(response.interval)
                while !Task.isCancelled && Date() < response.expiresAt {
                    try? await Task.sleep(for: .seconds(interval))
                    if Task.isCancelled { return }
                    do {
                        let outcome = try await GoogleDeviceAuthService.pollOnce(
                            deviceCode: response.deviceCode,
                            clientID: creds.clientID,
                            clientSecret: creds.clientSecret,
                            http: self.http
                        )
                        switch outcome {
                        case .pending:
                            continue
                        case .slowDown:
                            interval += 5
                        case .expired:
                            self.isPollingDeviceAuth = false
                            self.devicePollMessage = "Code expired. Select Refresh Code to get a new one."
                            return
                        case .denied:
                            self.isPollingDeviceAuth = false
                            self.devicePollMessage = "Sign-in was declined on your device."
                            return
                        case .authorized(let tokens):
                            self.isPollingDeviceAuth = false
                            self.devicePollMessage = "Signing into landscape-logics…"
                            let fbSession = try await FirebaseAuthREST.signIn(googleIDToken: tokens.idToken, http: self.http)
                            try? self.keychain.save(fbSession, makeActive: true)
                            self.savedSessions = self.keychain.allSessions()
                            await self.activateSession(fbSession, needsRefresh: false)
                            return
                        }
                    } catch {
                        self.isPollingDeviceAuth = false
                        self.authError = error.localizedDescription
                        return
                    }
                }
            }
        } catch {
            self.isPollingDeviceAuth = false
            self.authError = error.localizedDescription
        }
    }

    func startCompanionQRSignIn() {
        authError = nil
        do {
            let info = try companionServer.start { [weak self] payload in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    await self.completeCompanionHandoff(payload)
                }
            }
            companionPairingURL = info.url
            companionPairingCode = info.code
        } catch {
            authError = "Couldn’t start Companion QR listener: \(error.localizedDescription)"
        }
    }

    func stopAuthFlows() {
        devicePollTask?.cancel()
        devicePollTask = nil
        isPollingDeviceAuth = false
        companionServer.stop()
        companionPairingURL = nil
        companionPairingCode = nil
    }

    private func completeCompanionHandoff(_ payload: CompanionAuthServer.HandoffPayload) async {
        authStatus = .loading
        authError = nil
        do {
            let fbSession: FirebaseSession
            switch payload {
            case .googleIDToken(let idToken):
                fbSession = try await FirebaseAuthREST.signIn(googleIDToken: idToken, http: http)
            case .firebaseRefreshToken(let refreshToken):
                fbSession = try await FirebaseAuthREST.signIn(firebaseRefreshToken: refreshToken, http: http)
            }
            try? keychain.save(fbSession, makeActive: true)
            savedSessions = keychain.allSessions()
            stopAuthFlows()
            await activateSession(fbSession, needsRefresh: false)
        } catch {
            authStatus = .signedOut
            authError = "Companion sign-in failed: \(error.localizedDescription)"
        }
    }

    func switchAccount(uid: String) async {
        guard let target = try? keychain.switchActive(uid: uid) else { return }
        savedSessions = keychain.allSessions()
        resetWorkspaceData()
        await activateSession(target, needsRefresh: true)
    }

    func recheckAccess() async {
        guard let session else { return }
        await activateSession(session, needsRefresh: true)
    }

    func signOut(removeCurrentFromKeychain: Bool = true) {
        stopAuthFlows()
        backgroundSyncTask?.cancel()
        if removeCurrentFromKeychain, let uid = session?.uid {
            try? keychain.remove(uid: uid)
        }
        savedSessions = keychain.allSessions()
        session = nil
        role = nil
        authError = nil
        resetWorkspaceData()
        authStatus = .signedOut
    }

    private func resetWorkspaceData() {
        activeStudioProject = nil
        projects = []
        clients = []
        leads = []
        fieldVisits = []
        captures = []
        shares = []
        shareFeedbackByShareID = [:]
        loadedDocuments = [:]
        loadedMedia = [:]
        loadedFieldSummaries = [:]
        loadedFieldPhotos = [:]
        generatedConceptsByProject = [:]
        cachedMapsKey = nil
    }

    private func activateSession(_ candidate: FirebaseSession, needsRefresh: Bool) async {
        authStatus = .loading
        authError = nil
        var active = candidate
        if needsRefresh || candidate.expiresSoon() {
            do {
                active = try await FirebaseAuthREST.refresh(candidate, http: http)
                try? keychain.save(active, makeActive: true)
                savedSessions = keychain.allSessions()
            } catch CloudError.server(let code, _) where (400..<500).contains(code) {
                try? keychain.remove(uid: candidate.uid)
                savedSessions = keychain.allSessions()
                session = nil
                authStatus = .signedOut
                authError = "Your session expired. Sign in again to reconnect."
                return
            } catch {
                session = candidate
                authStatus = .denied
                authError = "Couldn’t verify sign-in while offline. Check Apple TV Wi-Fi and retry."
                return
            }
        }

        session = active
        do {
            let verifiedRole = try await AccountAccessService.role(for: active, http: http)
            guard let verifiedRole else {
                role = nil
                authStatus = .denied
                authError = "\(active.email) is not on the Landscape Logics access list yet. Ask an admin to grant access in Manage Access."
                return
            }
            role = verifiedRole
            authStatus = .signedIn
            stopAuthFlows()
            await refreshAll()
            startPeriodicSync()
        } catch {
            role = nil
            authStatus = .denied
            authError = "Couldn’t verify account access: \(error.localizedDescription)"
        }
    }

    func validSession() async throws -> FirebaseSession {
        guard var current = session else { throw CloudError.unauthorized("Please sign in to Landscape Logics.") }
        if current.expiresSoon() {
            current = try await FirebaseAuthREST.refresh(current, http: http)
            session = current
            try? keychain.save(current, makeActive: true)
            savedSessions = keychain.allSessions()
        }
        return current
    }

    // MARK: - Live Firestore & Cloud Functions Sync

    private func startPeriodicSync() {
        backgroundSyncTask?.cancel()
        backgroundSyncTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(45))
                guard !Task.isCancelled, let self, self.authStatus == .signedIn else { return }
                await self.refreshAll(silent: true)
            }
        }
    }

    func refreshAll(silent: Bool = false) async {
        guard authStatus == .signedIn else { return }
        if !silent { isSyncing = true }
        syncError = nil
        defer { isSyncing = false }

        do {
            let s = try await validSession()
            let uid = s.uid
            let token = s.idToken
            let http = self.http

            async let pTask = FirestoreREST.listProjects(uid: uid, idToken: token, http: http)
            async let cTask = FirestoreREST.listClients(uid: uid, idToken: token, http: http)
            async let lTask = FirestoreREST.listLeads(uid: uid, idToken: token, http: http)
            async let vTask = FirestoreREST.listFieldVisits(uid: uid, idToken: token, http: http)
            async let capTask = FirestoreREST.listCaptures(uid: uid, idToken: token, http: http)
            async let shTask = FirestoreREST.listShares(ownerUID: uid, idToken: token, http: http)
            async let aiTask = FirestoreREST.readAIRouting(uid: uid, idToken: token, http: http)
            async let pingTask = FirestoreREST.healthPing(uid: uid, idToken: token, http: http)

            let (p, c, l, v, cap, sh, ai, ping) = (
                try await pTask,
                (try? await cTask) ?? [],
                (try? await lTask) ?? [],
                (try? await vTask) ?? [],
                (try? await capTask) ?? [],
                (try? await shTask) ?? [],
                (try? await aiTask) ?? .defaults,
                await pingTask
            )

            self.projects = p
            self.clients = c
            self.leads = l
            self.fieldVisits = v
            self.captures = cap
            self.shares = sh
            self.aiRoutingPrefs = ai
            self.healthStatus = ping
            self.lastSyncedAt = Date()

            // Refresh share feedback for all active shares
            for share in sh.prefix(12) {
                if let fb = try? await FirestoreREST.listShareFeedback(shareID: share.id, idToken: token, http: http) {
                    self.shareFeedbackByShareID[share.id] = fb
                }
            }

            // Refresh account feature toggles & diagnostics silently
            if let remoteFeatures = try? await FirestoreREST.readAccountFeatures(uid: uid, idToken: token, http: http) {
                self.featureFlags = remoteFeatures
                UserDefaults.standard.set(remoteFeatures.json, forKey: StudioFeatureFlags.storageKey)
            }

            publishTopShelfSnapshot()
        } catch {
            syncError = error.localizedDescription
        }
    }

    func refreshDiagnostics() async {
        guard let s = try? await validSession() else { return }
        let appCheck = await AppCheckService.limitedUseToken(http: http)
        healthStatus = await FirestoreREST.healthPing(uid: s.uid, idToken: s.idToken, http: http)
        if let local = try? await CloudFunctionsClient.aiLocalConfigStatus(idToken: s.idToken, appCheckToken: appCheck, http: http) {
            aiLocalStatus = local
        }
        let appCheck2 = await AppCheckService.limitedUseToken(http: http)
        if let mk = try? await CloudFunctionsClient.apiKeyStatus(idToken: s.idToken, appCheckToken: appCheck2, http: http) {
            mapsKeyStatus = mk
        }
    }

    func runAIRoutingBenchmark() async {
        guard let s = try? await validSession() else { return }
        let appCheck = await AppCheckService.limitedUseToken(http: http)
        if let result = try? await CloudFunctionsClient.testAiRouting(idToken: s.idToken, appCheckToken: appCheck, http: http) {
            aiRoutingTestResult = result
        }
    }

    // MARK: - Project Studio Loading

    func loadProjectDetails(_ record: CloudProjectRecord) async {
        guard let s = try? await validSession() else { return }
        let uid = s.uid
        let token = s.idToken

        if loadedDocuments[record.id] == nil {
            if let doc = try? await FirestoreREST.downloadProjectDocument(uid: uid, record: record, idToken: token, http: http) {
                loadedDocuments[record.id] = doc
            }
        }

        let doc = loadedDocuments[record.id]

        // Load project media from Firebase Storage
        if loadedMedia[record.id] == nil {
            if let ids = try? await StorageREST.listProjectMediaIDs(uid: uid, projectID: record.id, idToken: token, http: http) {
                var items: [ProjectMediaItem] = []
                for mediaID in ids.prefix(24) {
                    if let meta = try? await StorageREST.fetchProjectMediaMetadata(uid: uid, projectID: record.id, mediaID: mediaID, idToken: token, http: http) {
                        items.append(meta)
                    }
                }
                loadedMedia[record.id] = items.sorted { $0.created > $1.created }
            }
        }

        // Load Field summaries (merged across own project & linked project)
        if let summaries = try? await FirestoreREST.listFieldSummaries(
            uid: uid,
            projectID: record.id,
            fieldVisit: doc?.fieldVisit,
            idToken: token,
            http: http
        ) {
            loadedFieldSummaries[record.id] = summaries
        }

        // Extract numbered site photos from matching Field Visit ZIP package if available
        if loadedFieldPhotos[record.id] == nil {
            let matchingVisit = fieldVisits.first { v in
                v.id == doc?.fieldVisit?.visitId || v.candidateProjectIDs().contains(record.id)
            }
            if let visit = matchingVisit,
               let zipData = try? await StorageREST.downloadFieldVisitPackage(uid: uid, visit: visit, idToken: token, http: http),
               let reader = try? ZipReader(zipData) {
                let photos = reader.extractFieldPhotos()
                if !photos.isEmpty {
                    loadedFieldPhotos[record.id] = photos
                }
            }
        }

        // Mark unread Field Visit as seen when opened (outside Client Presentation Mode)
        if !isClientPresentationMode,
           let unreadVisit = fieldVisits.first(where: { $0.isUnread && $0.candidateProjectIDs().contains(record.id) }) {
            await markFieldVisitSeen(unreadVisit)
        }
    }

    func fetchMapsKeyIfNeeded() async -> String? {
        if let cachedMapsKey { return cachedMapsKey }
        guard let s = try? await validSession() else { return nil }
        let appCheck = await AppCheckService.limitedUseToken(http: http)
        if let key = try? await CloudFunctionsClient.fetchMapsKey(purpose: "capture", idToken: s.idToken, appCheckToken: appCheck, http: http) {
            cachedMapsKey = key
            return key
        }
        return nil
    }

    // MARK: - Lead & Field Visit Actions

    func markLeadSeen(_ lead: WebsiteLead) async {
        guard lead.isUnread, let s = try? await validSession() else { return }
        if let idx = leads.firstIndex(where: { $0.id == lead.id }) {
            leads[idx].seenAt = Date()
        }
        try? await FirestoreREST.markLeadSeen(uid: s.uid, leadID: lead.id, idToken: s.idToken, http: http)
    }

    func decideLead(_ lead: WebsiteLead, status: WebsiteLead.Status) async {
        guard let s = try? await validSession() else { return }
        if let idx = leads.firstIndex(where: { $0.id == lead.id }) {
            leads[idx].status = status
            if leads[idx].seenAt == nil { leads[idx].seenAt = Date() }
        }
        try? await FirestoreREST.decideLead(uid: s.uid, leadID: lead.id, status: status, idToken: s.idToken, http: http)
    }

    func markFieldVisitSeen(_ visit: FieldVisitRecord) async {
        guard visit.isUnread, let s = try? await validSession() else { return }
        if let idx = fieldVisits.firstIndex(where: { $0.id == visit.id }) {
            fieldVisits[idx].seenRevision = visit.revision
        }
        try? await FirestoreREST.markFieldVisitSeen(uid: s.uid, visit: visit, idToken: s.idToken, http: http)
    }

    // MARK: - Share Feedback Live Polling

    func shareFor(project: CloudProjectRecord) -> HomeownerShare? {
        if let direct = shares.first(where: { $0.optionIds.contains(project.id) && !$0.revoked }) {
            return direct
        }
        if let clientID = project.meta.clientId, !clientID.isEmpty,
           let byClient = shares.first(where: { $0.clientId == clientID && !$0.revoked }) {
            return byClient
        }
        return shares.first(where: { $0.optionIds.contains(project.id) })
    }

    func pollShareFeedback(shareID: String) async {
        guard let s = try? await validSession() else { return }
        if let fb = try? await FirestoreREST.listShareFeedback(shareID: shareID, idToken: s.idToken, http: http) {
            shareFeedbackByShareID[shareID] = fb
        }
    }

    // MARK: - On-TV Design with AI

    func runDesignWithAI(
        project: CloudProjectRecord,
        brief: String,
        style: TVDesignStylePreset,
        tier: AITier,
        sitePhotoJPEG: Data?
    ) async throws -> GeneratedAIDesignConcept {
        let s = try await validSession()
        let appCheck = await AppCheckService.limitedUseToken(http: http)
        let doc = loadedDocuments[project.id]
        let concept = try await CloudFunctionsClient.generateDesignConcept(
            projectName: project.meta.name,
            address: project.meta.displayAddress,
            zone: doc?.site.zone,
            brief: brief,
            style: style,
            tier: tier,
            sitePhotoJPEG: sitePhotoJPEG,
            idToken: s.idToken,
            appCheckToken: appCheck,
            http: http
        )
        var list = generatedConceptsByProject[project.id] ?? []
        list.insert(concept, at: 0)
        generatedConceptsByProject[project.id] = list
        return concept
    }

    // MARK: - Related Options (Good / Better / Best)

    func siblingOptions(for record: CloudProjectRecord) -> [CloudProjectRecord] {
        guard let clientID = record.meta.clientId, !clientID.isEmpty else {
            return [record]
        }
        let matching = projects.filter { $0.meta.clientId == clientID }
        guard matching.count > 1 else { return [record] }
        return matching.sorted {
            let a = ProjectStacks.tierRank($0.meta.optionTier)
            let b = ProjectStacks.tierRank($1.meta.optionTier)
            return a != b ? a < b : $0.modified > $1.modified
        }
    }

    func client(for record: CloudProjectRecord) -> ClientRecord? {
        if let cid = record.meta.clientId, let match = clients.first(where: { $0.id == cid }) {
            return match
        }
        return nil
    }

    // MARK: - Deep Links & Top Shelf Publishing

    func handleDeepLink(_ url: URL) {
        guard url.scheme == CloudConfig.deepLinkScheme else { return }
        switch url.host {
        case "ambient":
            selectedTab = .ambient
            activeStudioProject = nil
        case "project":
            let id = url.pathComponents.dropFirst().first ?? ""
            if let match = projects.first(where: { $0.id == id }) {
                activeStudioProject = match
            }
        default:
            break
        }
    }

    private func publishTopShelfSnapshot() {
        var thumbs: [String: Data] = [:]
        let items = projects.prefix(10).map { record -> TopShelfSharedItem in
            if let thumb = record.meta.thumb, let data = ProjectDocument.decodeDataURLOrBase64(thumb) {
                thumbs[record.id] = data
            }
            return TopShelfSharedItem(
                id: record.id,
                title: record.meta.name,
                subtitle: record.meta.displayAddress.isEmpty ? record.meta.displayClient : record.meta.displayAddress,
                stageLabel: record.meta.stage.label,
                estimateLabel: record.meta.estimateTotal.map { SmartDataCalculator.formatCurrency($0) },
                modified: record.modified
            )
        }
        TopShelfSharedStore.save(items, thumbnails: thumbs)
    }
}
