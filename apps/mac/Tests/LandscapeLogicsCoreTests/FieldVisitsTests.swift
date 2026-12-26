import Foundation
import Testing
@testable import LandscapeLogicsCore

// The account's Field visits, against the web app's rules. Expected ids, names and quote numbers were computed with
// the web app's own functions (importedProjectId, importedProjectName, linkedActivityId, generateQuoteNumber), so a
// visit imported on the Mac is the same project as the web app's import. The two packages are the sample packages
// of the Field visit package spec (written by Field for iOS, stored; and by the Field web app, deflated).
@Suite struct FieldVisitsTests {
    func fixture(_ name: String) throws -> Data {
        try Data(contentsOf: Bundle.module.url(forResource: "Fixtures/\(name)", withExtension: nil)!)
    }

    func record(_ over: (inout [String: JSONValue]) -> Void = { _ in }) -> [String: JSONValue] {
        var f: [String: JSONValue] = ["schemaVersion": .number(1), "title": .string("Juniper Lane"), "revision": .number(2),
                                      "projectId": .string(""), "updatedAt": .string("2026-11-03T15:30:00Z"),
                                      "bytes": .number(1234), "packageId": .string("pkg-1.zip")]
        over(&f)
        return f
    }

    @Test func idsNamesAndQuoteNumbersMatchTheWebApp() {
        #expect(FieldVisits.importedProjectID(visitID: "3125e8c7-ae19-419d-a3c7-2ffd08c10291", revision: 2) == "prj_fv_3125e8c7-ae19-419d-a3c7-2ffd08c10291_1xcj801_r2")
        #expect(FieldVisits.importedProjectID(visitID: "visit-juniper", revision: 1) == "prj_fv_visit-juniper_1syrcf2_r1")
        #expect(FieldVisits.importedProjectID(visitID: "Visite été №5 🌳", revision: 3) == "prj_fv_Visitet5_h2mobd_r3")
        #expect(FieldVisits.linkedActivityID(visitID: "visit-juniper", revision: 1) == "act_fv_visit-juniper_1syrcf2_r1")
        // Later revisions update the visit's one project, so its name is the title alone (the web app's importedProjectName).
        #expect(FieldVisits.importedProjectName(title: "  Back yard ", revision: 2) == "Back yard")
        #expect(FieldVisits.importedProjectName(title: "  Back yard ", revision: 1) == "Back yard")
        #expect(FieldVisits.importedProjectName(title: "   ", revision: 1) == "Field visit")
        #expect(FieldVisits.fieldProjectID(visitID: "visit-juniper") == "prj_fv_visit-juniper_1syrcf2_r1")
        #expect(FieldVisits.quoteNumber(projectID: "prj_fv_visitjuniper_abc_r1", year: 2026) == "LL-2026-97207")
        #expect(FieldVisits.quoteNumber(projectID: "prj_fv_3125e8c7-ae19-419d-a3c7-2ffd08c10291_1xcj801_r2", year: 2026) == "LL-2026-30539")
    }

    @Test func recordsFollowTheSchemaRules() {
        let ok = FieldVisits.parse(id: "visit-juniper", fields: record())
        #expect(ok == FieldVisitRecord(id: "visit-juniper", title: "Juniper Lane", revision: 2, projectId: "", updatedAt: Date(timeIntervalSince1970: 1_793_719_800), bytes: 1234, packageId: "pkg-1.zip"))
        #expect(FieldVisits.parse(id: "v", fields: record { $0["updatedAt"] = nil })?.updatedAt == nil)
        // Rejected, like the web app's parseVisitDoc
        #expect(FieldVisits.parse(id: "a/b", fields: record()) == nil)
        #expect(FieldVisits.parse(id: "v", fields: record { $0["schemaVersion"] = .number(2) }) == nil)
        #expect(FieldVisits.parse(id: "v", fields: record { $0["revision"] = .number(0) }) == nil)
        #expect(FieldVisits.parse(id: "v", fields: record { $0["revision"] = .number(1.5) }) == nil)
        #expect(FieldVisits.parse(id: "v", fields: record { $0["bytes"] = .number(-1) }) == nil)
        #expect(FieldVisits.parse(id: "v", fields: record { $0["packageId"] = .string("..") }) == nil)
        #expect(FieldVisits.parse(id: "v", fields: record { $0["projectId"] = .string("x/y") }) == nil)
        #expect(FieldVisits.parse(id: "v", fields: record { $0["title"] = nil }) == nil)
        #expect(FieldVisits.parse(id: "v", fields: record { $0["updatedAt"] = .string("not a date") }) == nil)
    }

    @Test func newestFirstWithUnstampedOnTop() {
        let a = FieldVisitRecord(id: "a", title: "", revision: 1, projectId: "", updatedAt: Date(timeIntervalSince1970: 10), bytes: 0, packageId: "p")
        let b = FieldVisitRecord(id: "b", title: "", revision: 1, projectId: "", updatedAt: Date(timeIntervalSince1970: 20), bytes: 0, packageId: "p")
        let c = FieldVisitRecord(id: "c", title: "", revision: 1, projectId: "", updatedAt: nil, bytes: 0, packageId: "p")
        #expect(FieldVisits.sorted([a, b, c]).map(\.id) == ["c", "b", "a"])
    }

    @Test func automaticImportPlanSkipsExistingAndDeletedRevisions() {
        let a = FieldVisitRecord(id: "a", title: "", revision: 1, projectId: "", updatedAt: nil, bytes: 0, packageId: "p")
        let b = FieldVisitRecord(id: "b", title: "", revision: 2, projectId: "", updatedAt: nil, bytes: 0, packageId: "p")
        let c = FieldVisitRecord(id: "c", title: "", revision: 3, projectId: "", updatedAt: nil, bytes: 0, packageId: "p")
        let existing = FieldVisits.importedProjectID(visitID: "a", revision: 1)
        let deleted = FieldVisits.importedProjectID(visitID: "b", revision: 2)
        #expect(FieldVisits.pendingImports([a, b, c], accountProjectIDs: [existing],
                                           deletedProjectIDs: [deleted]).map(\.id) == ["c"])
    }

    @Test func newerRevisionsGoToTheVisitsOneProject() {
        let v3 = FieldVisitRecord(id: "a", title: "", revision: 3, projectId: "", updatedAt: nil, bytes: 0, packageId: "p")
        let home = FieldVisits.fieldProjectID(visitID: "a")
        let legacy = FieldVisits.importedProjectID(visitID: "a", revision: 3)
        #expect(FieldVisits.projectIDs(for: v3) == [home, legacy])
        #expect(FieldVisits.projectID(for: v3, in: [legacy]) == legacy)
        #expect(FieldVisits.projectID(for: v3, in: [home, legacy]) == home)
        // The project holds revision 2: revision 3 updates it.
        #expect(FieldVisits.pendingImports([v3], accountProjectIDs: [home], deletedProjectIDs: [], appliedRevisions: [home: 2]).map(\.id) == ["a"])
        #expect(FieldVisits.pendingImports([v3], accountProjectIDs: [home], deletedProjectIDs: [], appliedRevisions: [home: 3]).isEmpty)
        // Not on this Mac yet (cloud only): wait for sync rather than guess.
        #expect(FieldVisits.pendingImports([v3], accountProjectIDs: [home], deletedProjectIDs: []).isEmpty)
        // Kept as its own project before this change, or deleted: left alone.
        #expect(FieldVisits.pendingImports([v3], accountProjectIDs: [legacy], deletedProjectIDs: []).isEmpty)
        #expect(FieldVisits.pendingImports([v3], accountProjectIDs: [], deletedProjectIDs: [home]).isEmpty)
    }

    @Test func unreadUntilOpenedAndAgainForANewRevision() {
        let after = FieldVisits.unreadSince.addingTimeInterval(60)
        let fresh = FieldVisitRecord(id: "a", title: "", revision: 2, projectId: "", updatedAt: after, bytes: 0, packageId: "p")
        let seen = FieldVisitRecord(id: "b", title: "", revision: 2, projectId: "", updatedAt: after, bytes: 0, packageId: "p", seenRevision: 2)
        let older = FieldVisitRecord(id: "c", title: "", revision: 1, projectId: "", updatedAt: Date(timeIntervalSince1970: 10), bytes: 0, packageId: "p")
        #expect(FieldVisits.isUnread(fresh))
        #expect(!FieldVisits.isUnread(seen))
        #expect(!FieldVisits.isUnread(older), "visits saved before unread dots count as seen")
        let ids: Set<String> = [FieldVisits.fieldProjectID(visitID: "a"), FieldVisits.fieldProjectID(visitID: "b")]
        #expect(FieldVisits.unreadProjectIDs([fresh, seen, older], in: ids) == [FieldVisits.fieldProjectID(visitID: "a")])
        #expect(FieldVisits.parse(id: "v", fields: record { $0["seenRevision"] = .number(2) })?.seenRevision == 2)
        #expect(FieldVisits.parse(id: "v", fields: record { $0["seenRevision"] = .number(9) })?.seenRevision == 2)
        #expect(FieldVisits.parse(id: "v", fields: record())?.seenRevision == 0)
    }

    @Test func aNewerRevisionReplacesAnUntouchedDesignAndKeepsAnEditedOne() throws {
        let extracted = try FieldVisits.extractPackage(fromPackage: try fixture("field-visit-ios.zip"))
        let r1 = FieldVisitRecord(id: "visit-r", title: "Practice property", revision: 1, projectId: "", updatedAt: nil, bytes: 0, packageId: "pkg-1.zip")
        var first = try FieldVisits.project(from: r1, design: extracted.design, linked: nil, now: Date(timeIntervalSince1970: 1_796_600_000),
                                            photoIds: [])
        first.name = "Practice (renamed)"
        let r2 = FieldVisitRecord(id: "visit-r", title: "Practice property", revision: 2, projectId: "",
                                  updatedAt: Date(timeIntervalSince1970: 1_796_700_000), bytes: 0, packageId: "pkg-2.zip")
        let updated = try FieldVisits.projectWithRevision(first, visit: r2, design: extracted.design, linked: nil,
                                                          photoIds: extracted.photoIds)
        #expect(!updated.designKept)
        #expect(updated.project.id == first.id && updated.project.name == "Practice (renamed)")
        #expect(updated.project.modified == 1_796_700_000_000, "the same time the web app writes")
        #expect(updated.project.fieldVisit?.revision == 2 && updated.project.fieldVisit?.packageId == "pkg-2.zip")
        #expect(updated.project.fieldVisit?.appliedModified == updated.project.modified)
        #expect(updated.project.crm?.activities.first?.text.hasPrefix("Updated from field visit “Practice property” (revision 2)") == true)

        var edited = first
        edited.objects = Array(edited.objects.prefix(1))
        edited.modified += 5000
        let kept = try FieldVisits.projectWithRevision(edited, visit: r2, design: extracted.design, linked: nil,
                                                       photoIds: extracted.photoIds)
        #expect(kept.designKept)
        #expect(kept.project.objects == edited.objects)
        #expect(kept.project.fieldVisit?.revision == 2)
        #expect(FieldVisits.designChangedSinceField(kept.project))
        #expect(kept.project.crm?.activities.first?.text.contains("Your design changes were kept") == true)
    }

    @Test func inboxOwnershipClearsOnAccountChangeAndRejectsStaleSnapshots() {
        let visit = FieldVisitRecord(id: "a", title: "", revision: 1, projectId: "", updatedAt: nil, bytes: 0, packageId: "p")
        #expect(FieldVisitOwnership.visits(afterBinding: "account-a", previousOwnerUID: "account-a", visits: [visit]) == [visit])
        #expect(FieldVisitOwnership.visits(afterBinding: "account-b", previousOwnerUID: "account-a", visits: [visit]).isEmpty)
        #expect(FieldVisitOwnership.visits(afterBinding: nil, previousOwnerUID: "account-a", visits: [visit]).isEmpty)

        let snapshot = FieldVisitInboxSnapshot(ownerUID: "account-a", visits: [visit])
        #expect(snapshot.isCurrent(accountUID: "account-a", activeOwnerUID: "account-a"))
        #expect(!snapshot.isCurrent(accountUID: "account-b", activeOwnerUID: "account-a"))
        #expect(!snapshot.isCurrent(accountUID: "account-a", activeOwnerUID: nil))
    }

    @Test func listsTheAccountsVisitsAcrossPages() async throws {
        let http = StubHTTP { request in
            let token = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "pageToken" }?.value
            func doc(_ id: String, _ stamp: String) -> [String: Any] {
                ["name": "projects/p/databases/(default)/documents/users/u1/fieldVisits/\(id)",
                 "fields": ["schemaVersion": ["integerValue": "1"], "title": ["stringValue": id], "revision": ["integerValue": "1"],
                            "projectId": ["stringValue": ""], "updatedAt": ["timestampValue": stamp], "bytes": ["integerValue": "10"], "packageId": ["stringValue": "p.zip"]]]
            }
            if token == nil { return (200, ["documents": [doc("old", "2026-01-01T00:00:00Z"), ["name": "x/bad", "fields": [:]]], "nextPageToken": "t2"]) }
            return (200, ["documents": [doc("new", "2026-06-01T00:00:00Z")]])
        }
        let visits = try await FieldVisits.list(uid: "u1", idToken: "tok", http: http)
        #expect(visits.map(\.id) == ["new", "old"])
        #expect(http.requests.count == 2)
        #expect(http.requests[0].url!.path.hasSuffix("/documents/users/u1/fieldVisits"))
        #expect(http.requests[0].value(forHTTPHeaderField: "Authorization") == "Bearer tok")
    }

    @Test func downloadsFromTheAccountsOwnFolder() async throws {
        let visit = FieldVisitRecord(id: "v1", title: "T", revision: 1, projectId: "", updatedAt: nil, bytes: 10, packageId: "pkg.zip")
        let url = try FieldVisits.packageURL(uid: "u1", visit: visit)
        #expect(url.absoluteString == "https://firebasestorage.googleapis.com/v0/b/\(CloudConfig.storageBucket)/o/users%2Fu1%2FfieldVisits%2Fv1%2Fpkg.zip?alt=media")
        let missing = StubHTTP { _ in (404, [:]) }
        await #expect(throws: FieldVisitError.message("The visit’s package isn’t in the cloud yet. Wait for the phone to finish uploading, then try again.")) {
            _ = try await FieldVisits.download(uid: "u1", visit: visit, idToken: "t", http: missing)
        }
        #expect(missing.requests.first?.value(forHTTPHeaderField: "Authorization") == "Firebase t")
        #expect(throws: FieldVisitError.self) { _ = try FieldVisits.packageURL(uid: "u1", visit: FieldVisitRecord(id: "..", title: "", revision: 1, projectId: "", updatedAt: nil, bytes: 0, packageId: "p")) }
    }

    @Test func readsTheDesignFromBothSamplePackages() throws {
        for name in ["field-visit-ios.zip", "field-visit-web.zip"] {
            let archive = try fixture(name)
            let extracted = try FieldVisits.extractPackage(fromPackage: archive)
            let p = try Project.decode(extracted.design)
            #expect(p.name == "Practice property", "\(name)")
            #expect(extracted.photoIds.count == 1, "\(name)")
            #expect(try FieldVisits.designData(fromPackage: archive) == extracted.design, "\(name)")
        }
        #expect(throws: FieldVisitError.message("The visit package isn’t a readable ZIP file.")) { _ = try FieldVisits.designData(fromPackage: Data([1, 2, 3])) }
    }

    @Test func extractsOnlyPathSafeUniquePhotoIDsFromTheDesignsMetadata() throws {
        let design = try Project.new(name: "Photos").encoded()
        let metadata = try JSONSerialization.data(withJSONObject: [
            "fieldVisit": [
                "photos": [
                    ["id": "photo-1"],
                    ["id": "photo-1"],
                    ["id": "../escape"],
                    ["id": "photo/two"],
                    ["id": "."],
                    ["id": "not ascii-🌳"],
                    ["id": "photo_2.jpg"],
                    ["id": 4],
                ],
            ],
        ])
        let archive = ZipWriter.archive([
            .init(path: "visit/design.landscapelogics", data: design),
            .init(path: "other/metadata.json", data: Data(#"{"fieldVisit":{"photos":[{"id":"wrong-root"}]}}"#.utf8)),
            .init(path: "visit/metadata.json", data: metadata),
        ])

        let extracted = try FieldVisits.extractPackage(fromPackage: archive)
        #expect(extracted.design == design)
        #expect(extracted.photoIds == ["photo-1", "photo_2.jpg"])
    }

    @Test func extractsManifestPhotosWithoutWritingArchivePaths() throws {
        let design = try Project.new(name: "Photos").encoded()
        let photo = Data([1, 2, 3, 4])
        func archive(file: String) throws -> Data {
            let metadata = try JSONSerialization.data(withJSONObject: [
                "fieldVisit": ["photos": [["id": "photo-1", "file": file]]],
            ])
            return ZipWriter.archive([
                .init(path: "visit/design.landscapelogics", data: design),
                .init(path: "visit/metadata.json", data: metadata),
                .init(path: "visit/photos/photo-1.jpg", data: photo),
            ])
        }

        let extracted = try FieldVisits.extractPhoto(id: "photo-1", fromPackage: try archive(file: "photos/photo-1.jpg"))
        #expect(extracted.id == "photo-1")
        #expect(extracted.path == "photos/photo-1.jpg")
        #expect(extracted.data == photo)
        #expect(throws: FieldVisitError.self) {
            _ = try FieldVisits.extractPhoto(id: "photo-1", fromPackage: try archive(file: "photos/photo-1.jpg"), maxBytes: 3)
        }
        #expect(throws: FieldVisitError.self) {
            _ = try FieldVisits.extractPhoto(id: "../photo-1", fromPackage: try archive(file: "photos/photo-1.jpg"))
        }
        #expect(throws: FieldVisitError.self) {
            _ = try FieldVisits.extractPhoto(id: "photo-1", fromPackage: try archive(file: "../secret.jpg"))
        }
    }

    @Test func packageCacheIsFoundFromPersistedProjectOriginAndMaterializesPhotos() throws {
        let visit = FieldVisitRecord(id: "visit-cache", title: "Cached", revision: 3, projectId: "",
                                     updatedAt: nil, bytes: 0, packageId: "package.zip")
        let origin = FieldVisitOrigin(visitId: visit.id, revision: visit.revision, packageId: visit.packageId,
                                      linkedProjectId: "", importedAt: 1_700_000_000_000)
        var project = Project.new(name: "Cached")
        project.id = FieldVisits.importedProjectID(visitID: visit.id, revision: visit.revision)
        project.fieldVisit = origin
        let photo = Data([9, 8, 7])
        let metadata = try JSONSerialization.data(withJSONObject: [
            "fieldVisit": ["photos": [["id": "photo-old", "file": "photos/photo-old.jpg"]]],
        ])
        let package = ZipWriter.archive([
            .init(path: "visit/design.landscapelogics", data: try Project.new().encoded()),
            .init(path: "visit/metadata.json", data: metadata),
            .init(path: "visit/photos/photo-old.jpg", data: photo),
        ])
        let cacheRoot = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
            .appendingPathComponent(".field-visits-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: cacheRoot) }

        let packageURL = try FieldVisits.cachePackage(package, uid: "account-1", visit: visit, in: cacheRoot)
        #expect(try FieldVisits.packageCacheURL(uid: "account-1", project: project, in: cacheRoot) == packageURL)
        #expect(FieldVisits.cachedPackage(uid: "account-1", project: project, in: cacheRoot) == package)
        let materialized = try FieldVisits.materializeCachedPhoto(id: "photo-old", uid: "account-1",
                                                                   project: project, in: cacheRoot)
        #expect(try Data(contentsOf: materialized) == photo)
        #expect(try Data(contentsOf: packageURL) == package)
        #expect(project.fieldVisit?.photoIds == nil)

        project.id = "prj_different"
        #expect(throws: FieldVisitError.self) {
            _ = try FieldVisits.packageCacheURL(uid: "account-1", project: project, in: cacheRoot)
        }
    }

    @Test func resolvesFieldCameraPhotoIDsFromOriginMetadata() {
        let origin = FieldVisitOrigin(visitId: "visit-123", revision: 2, packageId: "package.zip",
                                      linkedProjectId: "", importedAt: 0)
        #expect(FieldVisits.photoID(fromCameraID: "field-visit-123-photo-7.jpg", origin: origin) == "photo-7.jpg")
        #expect(FieldVisits.photoID(fromCameraID: "property-approach", origin: origin) == nil)
        #expect(FieldVisits.photoID(fromCameraID: "field-another-visit-photo-7", origin: origin) == nil)
        #expect(FieldVisits.photoID(fromCameraID: "field-visit-123-../photo-7", origin: origin) == nil)
        #expect(FieldVisits.photoID(fromCameraID: "field-visit-123-photo", visitID: "../unsafe") == nil)
    }

    @Test func importBuildsTheSameProjectAsTheWebApp() throws {
        let visit = FieldVisitRecord(id: "3125e8c7-ae19-419d-a3c7-2ffd08c10291", title: "Practice property", revision: 2, projectId: "prj_linked",
                                     updatedAt: nil, bytes: 25161, packageId: "pkg.zip")
        let extracted = try FieldVisits.extractPackage(fromPackage: try fixture("field-visit-ios.zip"))
        var linked = Project.new(name: "Smith backyard")
        linked.id = "prj_linked"
        linked.info.client = "Pat Smith"
        linked.info.clientEmail = "pat@example.com"
        var lcrm = ProjectCRM(stage: .proposalSent, clientID: "client-7")
        lcrm.otherFields["leadSource"] = .string("Referral")
        linked.crm = lcrm
        let now = Date(timeIntervalSince1970: 1_796_600_000)

        let p = try FieldVisits.project(from: visit, design: extracted.design, linked: linked, now: now,
                                        photoIds: extracted.photoIds + ["../unsafe", "1b6f3a2e-0c4d-4f5e-9a7b-2c3d4e5f6a7b"])
        // Every revision lands in the visit's one project: revision 1's id.
        #expect(p.id == "prj_fv_3125e8c7-ae19-419d-a3c7-2ffd08c10291_1xcj801_r1")
        #expect(p.name == "Practice property")
        #expect(p.created == 1_796_600_000_000 && p.modified == p.created)
        #expect(p.fieldVisit == FieldVisitOrigin(visitId: visit.id, revision: 2, packageId: "pkg.zip",
                                                photoIds: ["1b6f3a2e-0c4d-4f5e-9a7b-2c3d4e5f6a7b"],
                                                linkedProjectId: "prj_linked", importedAt: 1_796_600_000_000,
                                                appliedModified: 1_796_600_000_000))
        let crm = try #require(p.crm)
        #expect(crm.otherFields["quoteNumber"] == .string("LL-2026-30538"))
        #expect(crm.stage == .proposalSent && crm.clientID == "client-7" && crm.otherFields["leadSource"] == .string("Referral"))
        #expect(crm.activities.map(\.id) == ["act_fv_3125e8c7-ae19-419d-a3c7-2ffd08c10291_1xcj801_r2"])
        #expect(crm.activities.first?.kind == .visit)
        #expect(crm.activities.first?.text == "Imported from field visit “Practice property” (revision 2), linked to “Smith backyard”")
        #expect(crm.revisions.map(\.title) == ["Back lawn · Drainage issue", "Whole property · Client wants patio"])
        #expect(p.info.client == "Pat Smith" && p.info.clientEmail == "pat@example.com")
        // It saves and opens again with the origin kept.
        #expect(try Project.decode(try p.encoded()).fieldVisit == p.fieldVisit)

        let entry = FieldVisits.linkedProjectActivity(visit: visit, importedName: p.name, now: now)
        #expect(entry.id == crm.activities.first?.id)
        #expect(entry.text == "Field visit “Practice property” (revision 2) imported as “Practice property”")
    }

    @Test func oldFieldVisitOriginDecodesAndReencodesWithoutPhotoIDs() throws {
        var projectJSON = try #require(try JSONSerialization.jsonObject(with: Project.new().encoded()) as? [String: Any])
        projectJSON["fieldVisit"] = [
            "visitId": "old-visit",
            "revision": 1,
            "packageId": "old.zip",
            "linkedProjectId": "",
            "importedAt": 1_700_000_000_000,
        ]
        let oldData = try JSONSerialization.data(withJSONObject: projectJSON)

        let opened = try Project.decode(oldData)
        #expect(opened.fieldVisit?.photoIds == nil)
        let saved = try JSONSerialization.jsonObject(with: try opened.encoded()) as? [String: Any]
        let savedOrigin = try #require(saved?["fieldVisit"] as? [String: Any])
        #expect(savedOrigin["photoIds"] == nil)
    }
}
