import Foundation
import Testing
@testable import LandscapeLogicsCore

@Suite struct CaptureAccountKeepTests {
    func tempRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("capture-keep-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    func writeDesign(id: String, name: String, modified: Double, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let json = """
        {"format":"groundwork","version":1,"id":"\(id)","name":"\(name)","created":1,"modified":\(modified)}
        """
        try Data(json.utf8).write(to: url)
    }

    @Test func captureFoldersYieldTheirDesignAndIgnorePhotos() throws {
        let root = try tempRoot()
        let captures = root.appendingPathComponent("Landscape Logics Property Captures", isDirectory: true)
        let folder = captures.appendingPathComponent("12 Main St.landscapelogics", isDirectory: true)
        let design = folder.appendingPathComponent("12 Main St.landscapelogics")
        try writeDesign(id: "prj_cap", name: "12 Main St", modified: 10, to: design)
        try Data("photo".utf8).write(to: folder.appendingPathComponent("context.md"))
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("aerial"), withIntermediateDirectories: true)

        let found = CaptureAccountKeep.captureDesigns(in: [captures])
        #expect(found.map(\.standardizedFileURL.path) == [design.standardizedFileURL.path])
        #expect(CaptureAccountKeep.isCaptureFolderName("12 Main St.landscapelogics"))
        #expect(CaptureAccountKeep.isCaptureFolderName("12 Main St.groundwork"))
        #expect(!CaptureAccountKeep.isCaptureFolderName("aerial"))
    }

    @Test func keepingACaptureCopiesItIntoTheAccountFolderOnce() throws {
        let root = try tempRoot()
        let captures = root.appendingPathComponent("captures", isDirectory: true)
        let account = root.appendingPathComponent("Projects", isDirectory: true)
        let design = captures.appendingPathComponent("12 Main St.landscapelogics/12 Main St.landscapelogics")
        try writeDesign(id: "prj_cap", name: "12 Main St", modified: 50, to: design)

        let first = try #require(try CaptureAccountKeep.keep(captureDesign: design, accountFolder: account))
        #expect(first.created)
        #expect(first.projectID == "prj_cap")
        #expect(CaptureAccountKeep.head(of: first.accountURL)?.id == "prj_cap")
        #expect(FileManager.default.fileExists(atPath: design.path))

        let second = try #require(try CaptureAccountKeep.keep(captureDesign: design, accountFolder: account))
        #expect(!second.created)
        #expect(second.accountURL.standardizedFileURL.path == first.accountURL.standardizedFileURL.path)
        #expect(CaptureAccountKeep.localAccountProjects(in: account).count == 1)
    }

    @Test func aNewerCaptureUpdatesTheAccountCopyAndANewerAccountCopyUpdatesTheCapture() throws {
        let root = try tempRoot()
        let account = root.appendingPathComponent("Projects", isDirectory: true)
        let design = root.appendingPathComponent("captures/Lot.landscapelogics/Lot.landscapelogics")
        try writeDesign(id: "prj_cap", name: "Lot", modified: 10, to: design)
        let kept = try #require(try CaptureAccountKeep.keep(captureDesign: design, accountFolder: account))

        try writeDesign(id: "prj_cap", name: "Lot", modified: 20, to: design)
        let newerCapture = try #require(try CaptureAccountKeep.keep(captureDesign: design, accountFolder: account))
        #expect(newerCapture.updatedAccount)
        #expect(CaptureAccountKeep.head(of: kept.accountURL)?.modified == 20)

        try writeDesign(id: "prj_cap", name: "Lot edited", modified: 30, to: kept.accountURL)
        let newerAccount = try #require(try CaptureAccountKeep.keep(captureDesign: design, accountFolder: account))
        #expect(newerAccount.updatedCapture)
        #expect(CaptureAccountKeep.head(of: design)?.modified == 30)
        #expect(CaptureAccountKeep.head(of: design)?.name == "Lot edited")
    }

    @Test func deletedAccountProjectsAreNotAdoptedAgain() throws {
        let root = try tempRoot()
        let account = root.appendingPathComponent("Projects", isDirectory: true)
        let design = root.appendingPathComponent("captures/Lot.landscapelogics/Lot.landscapelogics")
        try writeDesign(id: "prj_gone", name: "Lot", modified: 10, to: design)
        let kept = try CaptureAccountKeep.keep(captureDesign: design, accountFolder: account, deletedIDs: ["prj_gone"])
        #expect(kept == nil)
        #expect(CaptureAccountKeep.localAccountProjects(in: account).isEmpty)
        #expect(FileManager.default.fileExists(atPath: design.path))
    }

    @Test func signedOutCaptureStaysLocalUntilAdopted() throws {
        let root = try tempRoot()
        let captures = root.appendingPathComponent("captures", isDirectory: true)
        let account = root.appendingPathComponent("Projects", isDirectory: true)
        let design = captures.appendingPathComponent("Lot.landscapelogics/Lot.landscapelogics")
        try writeDesign(id: "prj_local", name: "Lot", modified: 10, to: design)
        #expect(CaptureAccountKeep.localAccountProjects(in: account).isEmpty)

        let adopted = CaptureAccountKeep.adoptAll(captureRoots: [captures], accountFolder: account)
        #expect(adopted.count == 1)
        #expect(adopted[0].created)
        #expect(CaptureAccountKeep.localAccountProjects(in: account)["prj_local"] != nil)
        #expect(FileManager.default.fileExists(atPath: design.path))
    }

    @Test func savingACaptureMirrorsIntoTheAccountAndSavingTheAccountMirrorsBack() throws {
        let root = try tempRoot()
        let captures = root.appendingPathComponent("captures", isDirectory: true)
        let account = root.appendingPathComponent("Projects", isDirectory: true)
        let design = captures.appendingPathComponent("Lot.landscapelogics/Lot.landscapelogics")
        try writeDesign(id: "prj_cap", name: "Lot", modified: 10, to: design)
        _ = try CaptureAccountKeep.keep(captureDesign: design, accountFolder: account)

        try writeDesign(id: "prj_cap", name: "Lot", modified: 40, to: design)
        let fromCapture = try #require(try CaptureAccountKeep.syncSaved(
            projectID: "prj_cap", savedURL: design, accountFolder: account, captureRoots: [captures]
        ))
        #expect(fromCapture.updatedAccount)
        #expect(CaptureAccountKeep.head(of: fromCapture.accountURL)?.modified == 40)

        try writeDesign(id: "prj_cap", name: "Lot MCP", modified: 50, to: fromCapture.accountURL)
        let fromAccount = try #require(try CaptureAccountKeep.syncSaved(
            projectID: "prj_cap", savedURL: fromCapture.accountURL, accountFolder: account, captureRoots: [captures]
        ))
        #expect(fromAccount.updatedCapture)
        #expect(CaptureAccountKeep.head(of: design)?.name == "Lot MCP")
    }

    @Test func listingsDeduplicateTheSameProjectIdPreferringOpenThenAccountCopy() {
        let capture = CaptureAccountKeep.Listing(projectID: "prj_cap", path: "/captures/Lot.landscapelogics/Lot.landscapelogics",
                                                 modified: 20, isOpen: false, isAccountCopy: false)
        let account = CaptureAccountKeep.Listing(projectID: "prj_cap", path: "/Account/u1/Projects/Lot.landscapelogics",
                                                 modified: 20, isOpen: false, isAccountCopy: true)
        let other = CaptureAccountKeep.Listing(projectID: "prj_other", path: "/Account/u1/Projects/Other.landscapelogics",
                                               modified: 5, isOpen: false, isAccountCopy: true)
        let closed = CaptureAccountKeep.deduplicated([capture, account, other])
        #expect(Set(closed.map(\.projectID)) == ["prj_cap", "prj_other"])
        #expect(closed.first { $0.projectID == "prj_cap" }?.isAccountCopy == true)

        var openCapture = capture
        openCapture.isOpen = true
        let withOpen = CaptureAccountKeep.deduplicated([openCapture, account])
        #expect(withOpen.count == 1)
        #expect(withOpen[0].isOpen)
        #expect(withOpen[0].path == capture.path)
    }

    @Test func skipWritingLeavesAnOpenFileAlone() throws {
        let root = try tempRoot()
        let account = root.appendingPathComponent("Projects", isDirectory: true)
        let design = root.appendingPathComponent("captures/Lot.landscapelogics/Lot.landscapelogics")
        try writeDesign(id: "prj_cap", name: "Lot", modified: 10, to: design)
        let kept = try #require(try CaptureAccountKeep.keep(captureDesign: design, accountFolder: account))
        try writeDesign(id: "prj_cap", name: "Lot", modified: 20, to: design)
        let skipped = try #require(try CaptureAccountKeep.keep(
            captureDesign: design,
            accountFolder: account,
            skipWriting: [kept.accountURL.standardizedFileURL.path]
        ))
        #expect(!skipped.updatedAccount)
        #expect(CaptureAccountKeep.head(of: kept.accountURL)?.modified == 10)
    }

    @Test func openAccountCopyStillWinsOverAClosedCapture() {
        let capture = CaptureAccountKeep.Listing(projectID: "prj_cap", path: "/captures/a.landscapelogics",
                                                 modified: 99, isOpen: false, isAccountCopy: false)
        let account = CaptureAccountKeep.Listing(projectID: "prj_cap", path: "/Projects/a.landscapelogics",
                                                 modified: 10, isOpen: true, isAccountCopy: true)
        let kept = CaptureAccountKeep.deduplicated([capture, account])
        #expect(kept.count == 1)
        #expect(kept[0].isAccountCopy)
        #expect(kept[0].isOpen)
    }
}
