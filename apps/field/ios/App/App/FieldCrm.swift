import FirebaseAuth
import CoreFoundation
import FirebaseCore
import FirebaseFirestore
import FirebaseStorage
import GoogleSignIn
import SwiftUI
import UIKit

/// Automated end-to-end tests only (.github/workflows/e2e.yml, e2e/README.md). A Debug build launched with
/// `-GWE2EEmulatorHost <host>` talks to the local Firebase emulators instead of landscape-logics and signs in with an
/// account that exists only in the Auth emulator. Release builds compile none of this, so they can't be switched.
enum FieldTestMode {
    #if DEBUG
    static let host: String? = {
        let value = UserDefaults.standard.string(forKey: "GWE2EEmulatorHost")?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return value.isEmpty ? nil : value
    }()
    static var email: String {
        let value = UserDefaults.standard.string(forKey: "GWE2EEmail")?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return value.isEmpty ? "field-e2e@example.com" : value
    }
    #else
    static let host: String? = nil
    static let email = ""
    #endif
    static var isActive: Bool { host != nil }

    /// The Auth emulator accepts an unsigned JSON token as a Google ID token; the real Auth service never does.
    static func credential() -> AuthCredential {
        let claims: [String: Any] = [
            "sub": "e2e-" + email.lowercased(), "email": email, "email_verified": true, "name": "Field E2E",
        ]
        let data = (try? JSONSerialization.data(withJSONObject: claims)) ?? Data()
        return GoogleAuthProvider.credential(withIDToken: String(decoding: data, as: UTF8.self), accessToken: "")
    }
}

@MainActor
enum FieldCrm {
    typealias Project = StudioProjectSummary

    struct ProjectPayload {
        let summary: Project
        let json: Data
    }

    struct Context {
        let projectID: String
        let ownerID: String
        let projectName: String
        let text: String
    }

    struct StudioThemeSnapshot {
        let preference: FieldThemePreference?
        let authoritative: Bool
        let exists: Bool
    }

    private struct ProjectBody: Decodable {
        struct CRM: Decodable {
            struct Revision: Decodable {
                let text: String?
                let done: Bool?
            }
            let clientId: String?
            let revisions: [Revision]?
        }
        let crm: CRM?
    }

    enum LoadError: LocalizedError {
        case signedOut, unavailable, changed, tooLarge, invalidPackage, packageTooLarge, saveConflict

        var errorDescription: String? {
            switch self {
            case .signedOut: "Sign in with the Google account you use for Landscape Logics."
            case .unavailable: "Google sign-in is unavailable in this build."
            case .changed: "The project changed or was removed. Refresh and try again."
            case .tooLarge: "This project is too large to load on the phone."
            case .invalidPackage: "The visit ZIP is missing or invalid."
            case .packageTooLarge: "This visit exceeds the 200 MB handoff limit."
            case .saveConflict: "This summary ID already belongs to another saved summary."
            }
        }
    }

    private static let database: Firestore = {
        let database = Firestore.firestore()
        let settings = database.settings
        settings.cacheSettings = PersistentCacheSettings()
        if let host = FieldTestMode.host {
            settings.host = "\(host):8080"
            settings.isSSLEnabled = false
            settings.cacheSettings = MemoryCacheSettings()
        }
        database.settings = settings
        return database
    }()

    private static var clientID: String? {
        guard let id = FirebaseApp.app()?.options.clientID,
              let schemes = Bundle.main.object(forInfoDictionaryKey: "CFBundleURLTypes") as? [[String: Any]],
              schemes.contains(where: {
                  ($0["CFBundleURLSchemes"] as? [String])?.contains(id.split(separator: ".").reversed().joined(separator: ".")) == true
              }) else { return nil }
        return id
    }

    static var isAvailable: Bool { FieldTestMode.isActive || clientID != nil }
    static var account: String? { Auth.auth().currentUser?.email }
    static func handleURL(_ url: URL) { _ = GIDSignIn.sharedInstance.handle(url) }
    static func observeCloudAccountChanges(_ handler: @escaping @MainActor () -> Void) {
        _ = Auth.auth().addStateDidChangeListener { _, _ in
            Task { @MainActor in handler() }
        }
    }

    static func observeStudioTheme(
        userID: String,
        _ handler: @escaping @MainActor (StudioThemeSnapshot) -> Void
    ) -> () -> Void {
        let reference = database.collection("users").document(userID)
            .collection("preferences").document("studio")
        let registration = reference.addSnapshotListener(includeMetadataChanges: true) { snapshot, error in
            Task { @MainActor in
                guard error == nil, let snapshot,
                      snapshot.metadata.hasPendingWrites == false else { return }
                let preference = parseStudioTheme(snapshot.data())
                handler(StudioThemeSnapshot(
                    preference: preference,
                    authoritative: !snapshot.metadata.isFromCache,
                    exists: snapshot.exists
                ))
            }
        }
        return registration.remove
    }

    static func saveStudioTheme(_ preference: FieldThemePreference, userID: String) async throws {
        let user = try userDocument()
        guard user.documentID == userID,
              FieldThemePreferencePolicy.validModified(preference.modified) else {
            throw LoadError.signedOut
        }
        let reference = user.collection("preferences").document("studio")
        try await reference.setData([
            "schemaVersion": 1,
            "studioTheme": preference.studioTheme.rawValue,
            "modified": preference.modified,
        ])
        guard cloudUserID == userID else { throw LoadError.signedOut }
    }

    static func signIn() async throws {
        if FieldTestMode.isActive {
            _ = try await Auth.auth().signIn(with: FieldTestMode.credential())
            return
        }
        guard let clientID,
              let window = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
                .flatMap(\.windows).first(where: \.isKeyWindow),
              var presenter = window.rootViewController else { throw LoadError.unavailable }
        while let next = presenter.presentedViewController { presenter = next }
        GIDSignIn.sharedInstance.configuration = GIDConfiguration(clientID: clientID)
        let result = try await GIDSignIn.sharedInstance.signIn(withPresenting: presenter)
        guard let token = result.user.idToken?.tokenString else { throw LoadError.signedOut }
        let credential = GoogleAuthProvider.credential(withIDToken: token,
                                                        accessToken: result.user.accessToken.tokenString)
        _ = try await Auth.auth().signIn(with: credential)
    }

    static func signOut() throws {
        try Auth.auth().signOut()
        GIDSignIn.sharedInstance.signOut()
    }

    private static func userDocument() throws -> DocumentReference {
        guard let user = Auth.auth().currentUser, user.isEmailVerified else { throw LoadError.signedOut }
        return database.collection("users").document(user.uid)
    }

    static func projects() async throws -> [Project] {
        let user = try userDocument()
        let snapshot = try await user.collection("projects").getDocuments(source: .server)
        guard cloudUserID == user.documentID else { throw LoadError.signedOut }
        return snapshot.documents.compactMap { doc -> Project? in
            let data = doc.data()
            guard data["deleted"] as? Bool != true, let meta = data["meta"] as? [String: Any] else { return nil }
            guard let version = integer(data["version"]),
                  let chunks = integer(data["chunks"]) else { return nil }
            return Project(
                id: doc.documentID,
                ownerID: user.documentID,
                name: meta["name"] as? String ?? "Untitled project",
                address: meta["address"] as? String ?? "",
                option: meta["optionLabel"] as? String ?? "",
                modified: number(data["modified"]) ?? number(meta["modified"]) ?? 0,
                version: version,
                chunks: Int(chunks),
                objectCount: Int(integer(meta["objects"]) ?? 0)
            )
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func openProject(_ requested: Project) async throws -> ProjectPayload {
        let user = try userDocument()
        guard user.documentID == requested.ownerID else { throw LoadError.signedOut }
        let reference = user.collection("projects").document(requested.id)
        guard let record = try await reference.getDocument(source: .server).data(),
              record["deleted"] as? Bool != true,
              let countValue = integer(record["chunks"]),
              let version = integer(record["version"]),
              countValue > 0 else { throw LoadError.changed }
        guard countValue <= 128 else { throw LoadError.tooLarge }
        let count = Int(countValue)

        var json = ""
        for index in 0..<count {
            try Task.checkCancellation()
            let chunk = try await reference.collection("chunks").document("\(version)_\(index)").getDocument(source: .server)
            guard let part = chunk.get("d") as? String else { throw LoadError.changed }
            json.append(part)
            guard json.utf8.count <= 120 * 1024 * 1024 else { throw LoadError.tooLarge }
        }
        let data = Data(json.utf8)
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw LoadError.changed
        }
        guard user.documentID == Auth.auth().currentUser?.uid else { throw LoadError.signedOut }
        let meta = record["meta"] as? [String: Any] ?? [:]
        let objects = (root["objects"] as? [Any])?.count
            ?? Int(integer(meta["objects"]) ?? 0)
        let summary = Project(
            id: requested.id,
            ownerID: user.documentID,
            name: meta["name"] as? String ?? requested.name,
            address: meta["address"] as? String ?? requested.address,
            option: meta["optionLabel"] as? String ?? requested.option,
            modified: number(record["modified"]) ?? number(meta["modified"]) ?? requested.modified,
            version: version,
            chunks: count,
            objectCount: objects
        )
        return ProjectPayload(summary: summary, json: data)
    }

    static func context(for project: Project) async throws -> Context {
        let user = try userDocument()
        let payload = try await openProject(project)
        let projectBody = try JSONDecoder().decode(ProjectBody.self, from: payload.json)
        let reference = user.collection("projects").document(project.id)
        guard let record = try await reference.getDocument(source: .server).data(),
              record["deleted"] as? Bool != true,
              integer(record["version"]) == payload.summary.version else { throw LoadError.changed }
        var blocks: [String] = []
        if let clientID = projectBody.crm?.clientId ?? (record["meta"] as? [String: Any])?["clientId"] as? String,
           !clientID.isEmpty, !clientID.contains("/") {
            let client = try await user.collection("clients").document(clientID).getDocument(source: .server)
            if client.get("deleted") as? Bool != true,
               let notes = (client.get("rec") as? [String: Any])?["notes"] as? String {
                let wishList = notes.trimmingCharacters(in: .whitespacesAndNewlines)
                if !wishList.isEmpty { blocks.append("Client notes and wish list\n\(wishList)") }
            }
        }
        let requests = (projectBody.crm?.revisions ?? []).compactMap { revision -> String? in
            guard let text = revision.text?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !text.isEmpty, revision.done != true else { return nil }
            return "• \(text)"
        }
        if !requests.isEmpty { blocks.append("Open change requests\n\(requests.joined(separator: "\n"))") }
        guard user.documentID == Auth.auth().currentUser?.uid else { throw LoadError.signedOut }
        return Context(projectID: project.id, ownerID: user.documentID, projectName: payload.summary.name,
                       text: blocks.joined(separator: "\n\n"))
    }

    private static func number(_ value: Any?) -> Double? {
        if let number = value as? NSNumber { return number.doubleValue }
        if let number = value as? Int { return Double(number) }
        if let number = value as? Int64 { return Double(number) }
        if let number = value as? Double { return number }
        return nil
    }

    private static func parseStudioTheme(_ data: [String: Any]?) -> FieldThemePreference? {
        guard let data, Set(data.keys) == ["schemaVersion", "studioTheme", "modified"],
              let schemaVersion = firestoreInteger(data["schemaVersion"]),
              schemaVersion == 1,
              let raw = data["studioTheme"] as? String,
              let theme = AppearanceMode(rawValue: raw),
              let modified = firestoreNumber(data["modified"]),
              FieldThemePreferencePolicy.validModified(modified) else {
            return nil
        }
        return FieldThemePreference(
            studioTheme: theme,
            modified: modified,
            needsCloudSync: false
        )
    }

    private static func firestoreNumber(_ value: Any?) -> Double? {
        guard let value = value as? NSNumber,
              CFGetTypeID(value) != CFBooleanGetTypeID() else { return nil }
        return value.doubleValue
    }

    private static func firestoreInteger(_ value: Any?) -> Int64? {
        guard let value = value as? NSNumber,
              CFGetTypeID(value) != CFBooleanGetTypeID(),
              !CFNumberIsFloatType(value) else { return nil }
        return value.int64Value
    }

    private static func integer(_ value: Any?) -> Int64? {
        guard let value = number(value), value.isFinite, value.rounded() == value else { return nil }
        return Int64(value)
    }

    #if DEBUG
    static func assertStudioThemeCases() {
        let valid: [String: Any] = [
            "schemaVersion": 1,
            "studioTheme": "signal",
            "modified": NSNumber(value: 1_796_572_123.0),
        ]
        assert(parseStudioTheme(valid)?.studioTheme == .signal)
        assert(parseStudioTheme(valid.merging(["modified": 1.5]) { _, next in next }) == nil)
        assert(parseStudioTheme(valid.merging(["modified": -1]) { _, next in next }) == nil)
        assert(parseStudioTheme(valid.merging(["modified": Timestamp(date: Date())]) { _, next in next }) == nil)
        assert(parseStudioTheme(valid.merging(["schemaVersion": true]) { _, next in next }) == nil)
        assert(parseStudioTheme(valid.merging(["schemaVersion": 1.0]) { _, next in next }) == nil)
        assert(parseStudioTheme(valid.merging(["studioTheme": "unknown"]) { _, next in next }) == nil)
        assert(parseStudioTheme(valid.merging(["extra": true]) { _, next in next }) == nil)
    }
    #endif

    /// Writes a saved Property Capture's record (users/{uid}/captures/{id}; firestore.rules validCaptureRecord).
    static func saveCaptureRecord(uid: String, id: String, data: [String: Any]) async throws {
        guard cloudUserID == uid else { throw LoadError.signedOut }
        try await database.collection("users").document(uid).collection("captures").document(id).setData(data)
    }

    static var cloudUserID: String? {
        guard FirebaseApp.app() != nil, let user = Auth.auth().currentUser, user.isEmailVerified else { return nil }
        return user.uid
    }

    static func cloudInbox() async throws -> [InboxEntry] {
        let user = try userDocument()
        let result = try await user.collection("fieldVisits").order(by: "updatedAt", descending: true)
            .limit(to: 50).getDocuments(source: .server)
        guard cloudUserID == user.documentID else { throw LoadError.signedOut }
        return result.documents.compactMap { document in
            guard let revision = document.get("revision") as? Int,
                  let bytes = document.get("bytes") as? Int,
                  let updated = document.get("updatedAt") as? Timestamp,
                  let packageID = document.get("packageId") as? String else { return nil }
            return InboxEntry(id: document.documentID, revision: revision,
                              updated: updated.dateValue().timeIntervalSince1970 * 1000, bytes: bytes,
                              title: document.get("title") as? String, packageID: packageID, ownerID: user.documentID)
        }
    }

    static func downloadCloudVisit(_ entry: InboxEntry, to destination: URL) async throws -> URL {
        guard let owner = entry.ownerID, cloudUserID == owner, let packageID = entry.packageID,
              let path = FieldSyncPolicy.packagePath(
                  ownerID: owner, visitID: entry.id, packageID: packageID
              ) else {
            throw LoadError.signedOut
        }
        let file = try await Storage.storage().reference(withPath: path).writeAsync(toFile: destination)
        guard cloudUserID == owner else {
            try? FileManager.default.removeItem(at: file)
            throw LoadError.signedOut
        }
        return file
    }

    static func retryStalePackages(
        visitID: String,
        owner: String,
        packages: [FieldCloudStalePackage]
    ) async -> [FieldCloudStalePackage]? {
        guard FieldSyncPolicy.isSafeAccountID(owner),
              FieldSyncPolicy.isSafePathID(visitID),
              let user = try? userDocument(),
              user.documentID == owner,
              cloudUserID == owner else { return nil }

        let index = user.collection("fieldVisits").document(visitID)
        let currentPackageID: String?
        do {
            currentPackageID = try await index.getDocument(source: .server).get("packageId") as? String
        } catch {
            return nil
        }
        guard cloudUserID == owner else { return nil }

        var remaining = packages.filter { $0.ownerID != owner }
        let ownedPackageIDs = packages
            .filter { $0.ownerID == owner }
            .map(\.packageID)
        for packageID in FieldSyncPolicy.packagesToDelete(
            candidates: ownedPackageIDs, currentPackageID: currentPackageID
        ) {
            guard let path = FieldSyncPolicy.packagePath(
                ownerID: owner, visitID: visitID, packageID: packageID
            ) else {
                continue
            }
            do {
                try await Storage.storage().reference(withPath: path).delete()
            } catch {
                remaining.append(FieldCloudStalePackage(ownerID: owner, packageID: packageID))
            }
            guard cloudUserID == owner else { return packages }
        }
        return FieldSyncPolicy.enqueueStalePackages(remaining, ownerID: owner, packageIDs: [])
    }

    static func uploadVisit(
        _ visit: Visit,
        zip: URL,
        owner: String,
        stalePackagesDidChange: @escaping ([FieldCloudStalePackage]) -> Void
    ) async throws -> FieldVisitUploadResult {
        let user = try userDocument()
        guard user.documentID == owner,
              visit.cloudSyncOwner == owner,
              FieldVisitAccessPolicy.isVisible(visit, verifiedUserID: owner),
              FieldSyncPolicy.isSafeAccountID(owner),
              FieldSyncPolicy.isSafePathID(visit.id) else {
            throw LoadError.signedOut
        }
        let index = user.collection("fieldVisits").document(visit.id)
        let initial = try await index.getDocument(source: .server)
        let remoteRevision = initial.get("revision") as? Int ?? 0
        if !FieldSyncPolicy.acceptsUpload(incoming: visit.revision, remote: remoteRevision) {
            return .staleRemoteRevision(remoteRevision)
        }
        let initialPackageID = initial.get("packageId") as? String

        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: zip.path, isDirectory: &isDirectory),
              !isDirectory.boolValue else {
            throw LoadError.invalidPackage
        }
        let bytes = try zip.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard bytes > 4 else { throw LoadError.invalidPackage }
        guard bytes <= FieldExport.archiveLimit else { throw LoadError.packageTooLarge }
        let packageID = UUID().uuidString.lowercased() + ".zip"
        guard let path = FieldSyncPolicy.packagePath(
            ownerID: owner, visitID: visit.id, packageID: packageID
        ) else { throw LoadError.invalidPackage }
        var stalePackages = visit.cloudStalePackages ?? []
        func enqueue(_ packageIDs: [String]) {
            stalePackages = FieldSyncPolicy.enqueueStalePackages(
                stalePackages, ownerID: owner, packageIDs: packageIDs
            )
            stalePackagesDidChange(stalePackages)
        }
        func cleanupQueuedPackages() async {
            guard let remaining = await retryStalePackages(
                visitID: visit.id, owner: owner, packages: stalePackages
            ) else { return }
            stalePackages = remaining
            stalePackagesDidChange(remaining)
        }

        let metadata = StorageMetadata()
        metadata.contentType = "application/zip"
        do {
            _ = try await Storage.storage().reference(withPath: path).putFileAsync(from: zip, metadata: metadata)
        } catch {
            enqueue([packageID])
            await cleanupQueuedPackages()
            throw error
        }
        guard cloudUserID == owner else {
            enqueue([packageID])
            await cleanupQueuedPackages()
            throw LoadError.signedOut
        }
        let fields: [String: Any] = [
            "schemaVersion": 1, "revision": visit.revision, "title": String(visit.title.prefix(240)),
            "projectId": visit.projectId ?? "", "updatedAt": FieldValue.serverTimestamp(),
            "bytes": bytes, "packageId": packageID,
        ]
        let result: Any?
        do {
            result = try await database.runTransaction { transaction, error in
                do {
                    let current = try transaction.getDocument(index)
                    let currentRevision = current.get("revision") as? Int ?? 0
                    if !FieldSyncPolicy.acceptsUpload(incoming: visit.revision, remote: currentRevision) {
                        return [
                            "succeeded": false,
                            "revision": currentRevision,
                            "priorPackageID": current.get("packageId") as? String ?? "",
                        ]
                    }
                    transaction.setData(fields, forDocument: index)
                    return [
                        "succeeded": true,
                        "revision": visit.revision,
                        "priorPackageID": current.get("packageId") as? String ?? "",
                    ]
                } catch let failure as NSError {
                    error?.pointee = failure
                    return nil
                }
            }
        } catch {
            enqueue([initialPackageID, packageID].compactMap { $0 })
            await cleanupQueuedPackages()
            throw error
        }
        let outcome = result as? [String: Any]
        let succeeded = outcome?["succeeded"] as? Bool ?? false
        let revision = outcome?["revision"] as? Int ?? remoteRevision
        let priorPackageID = (outcome?["priorPackageID"] as? String).flatMap {
            $0.isEmpty ? nil : $0
        }
        enqueue(FieldSyncPolicy.cleanupCandidates(
            pointerSucceeded: succeeded,
            priorPackageID: priorPackageID,
            uploadedPackageID: packageID
        ))
        await cleanupQueuedPackages()
        return succeeded
            ? .acceptedLocalRevision(visit.revision)
            : .staleRemoteRevision(revision)
    }

    static func saveSummary(_ text: String, id: UUID, visitID: String, context: Context) async throws {
        let user = try userDocument()
        guard user.documentID == context.ownerID else { throw LoadError.signedOut }
        let project = user.collection("projects").document(context.projectID)
        let summary = project.collection("fieldSummaries").document(id.uuidString.lowercased())
        _ = try await database.runTransaction { transaction, error in
            do {
                let projectRecord = try transaction.getDocument(project)
                guard projectRecord.exists, projectRecord.get("deleted") as? Bool != true else {
                    throw LoadError.changed
                }
                let previous = try transaction.getDocument(summary)
                if previous.exists {
                    guard previous.get("text") as? String == text,
                          previous.get("visitId") as? String == visitID else { throw LoadError.saveConflict }
                } else {
                    transaction.setData(["schemaVersion": 1, "text": text, "visitId": visitID,
                                         "reviewedAt": FieldValue.serverTimestamp()], forDocument: summary)
                }
            } catch let failure as NSError {
                error?.pointee = failure
            }
            return nil
        }
    }
}

struct FieldCrmPicker: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: FieldStore
    let onSelect: (FieldCrm.Context) -> Void

    @State private var account = FieldCrm.account
    @State private var projects: [FieldCrm.Project]?
    @State private var status = ""
    @State private var loading = false
    private var palette: FieldPalette { FieldPalette(theme: store.appearance) }

    var body: some View {
        NavigationStack {
            List {
                if let account {
                    Section {
                        Text(account).foregroundStyle(palette.muted)
                        Button("Sign out") {
                            do {
                                try FieldCrm.signOut()
                                self.account = nil
                                projects = nil
                                status = ""
                                store.refreshCloudAccount()
                            } catch { status = "Couldn’t sign out. Try again." }
                        }.disabled(loading)
                    }
                    if let projects {
                        Section("Projects") {
                            if projects.isEmpty { Text("No synced projects found.") }
                            ForEach(projects) { project in
                                Button {
                                    load {
                                        let context = try await FieldCrm.context(for: project)
                                        try Task.checkCancellation()
                                        onSelect(context)
                                        dismiss()
                                    }
                                } label: {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(project.name)
                                        let details = [project.address, project.option].filter { !$0.isEmpty }
                                        if !details.isEmpty {
                                            Text(details.joined(separator: " · ")).font(.caption).foregroundStyle(palette.muted)
                                        }
                                    }
                                }.disabled(loading)
                            }
                        }
                    } else if !loading {
                        Button("Load projects") { load { projects = try await FieldCrm.projects() } }
                    }
                } else {
                    Button("Sign in with Google") {
                        load {
                            try await FieldCrm.signIn()
                            account = FieldCrm.account
                            projects = try await FieldCrm.projects()
                            store.refreshCloudAccount()
                            store.refreshCloudProjects()
                        }
                    }.disabled(loading)
                }
                if loading { ProgressView() }
                if !status.isEmpty { Text(status).foregroundStyle(palette.muted) }
            }
            .scrollContentBackground(.hidden)
            .background(palette.bg)
            .foregroundStyle(palette.ink)
            .navigationTitle("Landscape Logics CRM")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() }.disabled(loading) } }
            .interactiveDismissDisabled(loading)
            .preferredColorScheme(palette.colorScheme)
            .tint(palette.accentDot)
            .task {
                if account != nil, projects == nil { load { projects = try await FieldCrm.projects() } }
            }
        }
    }

    private func load(_ operation: @escaping @MainActor () async throws -> Void) {
        loading = true
        status = ""
        Task {
            defer { loading = false }
            do { try await operation() }
            catch let error as FieldCrm.LoadError { status = error.localizedDescription }
            catch {
                status = "Couldn’t access the CRM. Check your connection and use the Google account you use for Landscape Logics."
            }
        }
    }
}
