// The document type: a Landscape Logics for Mac design, saved as "<name>.landscapelogics" (plain JSON inside, the same
// format as the web version's .landscapelogics.json files, which still open and can still be saved).

import LandscapeLogicsCore
import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    /// Declared in Info.plist (UTExportedTypeDeclarations): extension .landscapelogics, conforms to public.json.
    static let landscapeLogicsDesign = UTType(exportedAs: "app.groundwork.native.design", conformingTo: .json)
}

struct ProjectDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.landscapeLogicsDesign, .json] }
    static var writableContentTypes: [UTType] { [.landscapeLogicsDesign, .json] }

    var project: Project

    init(project: Project = .new()) { self.project = project }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        project = try Project.decode(data)
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        var p = project
        p.modified = Date().timeIntervalSince1970 * 1000
        let data = try p.encoded()
        let savedId = p.id
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .landscapeLogicsDidSaveDocument, object: savedId)
        }
        return FileWrapper(regularFileWithContents: data)
    }
}
