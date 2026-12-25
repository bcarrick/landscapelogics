#if os(macOS)
import Foundation

/// Reads the cached values of the first visible worksheet in an XLSX workbook.
/// Workbook formulas are read from their saved results.
public enum SurveyWorkbook {
    public static func rows(_ file: URL) throws -> [[String]] {
        let book = try xml(try member("xl/workbook.xml", in: file))
        let rels = try xml(try member("xl/_rels/workbook.xml.rels", in: file))
        let sheets = try book.nodes(forXPath: "//*[local-name()='sheet']").compactMap { $0 as? XMLElement }
        guard let first = sheets.first(where: { element in
            let state = element.attribute(forName: "state")?.stringValue
            return state == nil || state == "visible"
        }), let key = first.attributes?.first(where: { $0.localName == "id" })?.stringValue else {
            throw ToolError("The workbook has no visible worksheet.")
        }
        let relationships = try rels.nodes(forXPath: "//*[local-name()='Relationship']").compactMap { $0 as? XMLElement }
        guard let relationship = relationships.first(where: { $0.attribute(forName: "Id")?.stringValue == key }),
              relationship.attribute(forName: "TargetMode")?.stringValue != "External",
              let target = relationship.attribute(forName: "Target")?.stringValue else {
            throw ToolError("Couldn’t locate the workbook’s first worksheet.")
        }
        let path = target.hasPrefix("/") ? String(target.dropFirst()) : "xl/" + target
        let sharedData = try? member("xl/sharedStrings.xml", in: file)
        let shared: [String]
        if let sharedData {
            let strings = try xml(sharedData)
            shared = try strings.nodes(forXPath: "//*[local-name()='si']").map { try richText($0) }
        } else {
            shared = []
        }
        let sheet = try xml(try member(path, in: file))
        let rows = try sheet.nodes(forXPath: "//*[local-name()='sheetData']/*[local-name()='row']")
        var result: [[String]] = []
        for row in rows {
            let cells = (row.children ?? []).compactMap { $0 as? XMLElement }.filter { $0.localName == "c" }
            var values: [String] = []
            for cell in cells {
                let ref = cell.attribute(forName: "r")?.stringValue
                let index = ref.flatMap(column) ?? values.count
                guard index < 16384 else { throw ToolError("Invalid worksheet column reference.") }
                let type = cell.attribute(forName: "t")?.stringValue
                let cached = cell.children?.first { $0.localName == "v" }?.stringValue ?? ""
                let value: String
                switch type {
                case "s":
                    guard let i = Int(cached), shared.indices.contains(i) else { throw ToolError("The workbook contains an invalid shared string.") }
                    value = shared[i]
                case "inlineStr":
                    value = try richText(cell)
                default:
                    value = cached
                }
                if index >= values.count { values += Array(repeating: "", count: index + 1 - values.count) }
                values[index] = value
            }
            if values.contains(where: { !$0.isEmpty }) { result.append(values) }
        }
        return result
    }

    private static func richText(_ element: XMLNode) throws -> String {
        try element.nodes(forXPath: ".//*[local-name()='t' and not(ancestor::*[local-name()='rPh'])]")
            .compactMap(\.stringValue).joined()
    }

    private static func column(_ reference: String) -> Int? {
        var value = 0
        let letters = reference.utf8.prefix { (65...90).contains($0) }
        guard !letters.isEmpty, letters.count <= 3 else { return nil }
        for byte in letters { value = value * 26 + Int(byte) - 64 }
        return value - 1
    }

    private static func xml(_ data: Data) throws -> XMLDocument {
        try XMLDocument(data: data, options: [.nodeLoadExternalEntitiesNever])
    }

    /// Streams a named entry from the archive without writing any archive paths to disk.
    private static func member(_ name: String, in workbook: URL) throws -> Data {
        let pieces = name.split(separator: "/", omittingEmptySubsequences: false)
        guard !pieces.isEmpty, pieces.allSatisfy({ part in
            !part.isEmpty && part != "." && part != ".." && part.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "-_.".contains($0)) }
        }) else { throw ToolError("The workbook contains an invalid worksheet path.") }
        let pipe = Pipe()
        let reader = pipe.fileHandleForReading
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        process.arguments = ["-p", workbook.path, name]
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        try process.run()
        var data = Data()
        while let piece = try reader.read(upToCount: 262_144), !piece.isEmpty {
            data.append(piece)
            if data.count > 60_000_000 {
                try? reader.close()
                if process.isRunning { process.terminate() }
                process.waitUntilExit()
                throw ToolError("A worksheet exceeds the supported import size.")
            }
        }
        process.waitUntilExit()
        guard process.terminationStatus == 0, !data.isEmpty else { throw ToolError("Couldn’t read \(name) in the workbook.") }
        return data
    }
}
#endif
