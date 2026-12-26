// Importing a plot plan (image or PDF) as the plan background, and CAD linework from DXF.

import AppKit
import LandscapeLogicsCore
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

struct PlotPlanSheet: View {
    let project: Project
    let model: EditorModel?
    let edit: (String, (inout Project) -> Void) -> Void
    /// A plot plan from the design's site files to place again (downloaded already); nil to choose a file.
    var initialURL: URL? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var url: URL?
    @State private var image: CGImage?
    @State private var isPDF = false
    @State private var pdfScale = 20.0
    @State private var widthText = ""
    @State private var error = ""

    /// PDFs are rasterized at this resolution.
    private let dpi = 150.0

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Import Plot Plan").font(.title2.bold())
            Text("Place a survey, plat or plot plan under the design to trace over. Images and PDFs work; for a PDF the first page is used.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Choose File…", action: choose)
                if let url { Text(url.lastPathComponent).lineLimit(1).truncationMode(.middle) }
            }
            if let image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(maxWidth: .infinity, maxHeight: 220)
                    .background(Color.white)
                    .border(Color.secondary.opacity(0.4))
                Form {
                    if isPDF {
                        Picker("Drawing scale", selection: $pdfScale) {
                            ForEach(Paper.scales.filter { $0.v > 0 }, id: \.v) { Text($0.label).tag($0.v) }
                        }
                        Text("Pick the scale printed on the drawing. You can fine-tune it afterward with Calibrate Scale.").font(.caption).foregroundStyle(.secondary)
                    } else {
                        TextField("Image width represents", text: $widthText, prompt: Text(project.units == .imperial ? "e.g. 120'" : "e.g. 36 m"))
                        Text("How wide the whole image is in real life. Leave it as is to fit the site, then use Calibrate Scale.").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .formStyle(.grouped)
                .frame(height: 120)
            }
            if !error.isEmpty { Text(error).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Import", action: place).keyboardShortcut(.defaultAction).disabled(image == nil)
            }
        }
        .padding(20)
        .frame(width: 520)
        .onAppear { if let initialURL, url == nil { load(initialURL) } }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image, .pdf]
        guard panel.runModal() == .OK, let u = panel.url else { return }
        load(u)
    }

    private func load(_ u: URL) {
        error = ""
        url = u
        isPDF = u.pathExtension.lowercased() == "pdf"
        if isPDF {
            guard let doc = PDFDocument(url: u), let pg = doc.page(at: 0) else { error = "Couldn't open the PDF."; image = nil; return }
            image = Self.rasterize(pg, dpi: dpi)
        } else {
            image = NSImage(contentsOf: u)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
            if image == nil { error = "Couldn't read that image." }
            widthText = LengthFormat.format(project.site.width, units: project.units)
        }
    }

    static func rasterize(_ page: PDFPage, dpi: Double) -> CGImage? {
        let box = page.bounds(for: .mediaBox)
        let k = dpi / 72
        let w = Int(box.width * k), h = Int(box.height * k)
        guard w > 0, h > 0, w * h < 120_000_000,
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.setFillColor(.white)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.scaleBy(x: k, y: k)
        ctx.translateBy(x: -box.minX, y: -box.minY)
        page.draw(with: .mediaBox, to: ctx)
        return ctx.makeImage()
    }

    private func place() {
        guard let image else { return }
        let pxW = Double(image.width), pxH = Double(image.height)
        let mpp: Double
        if isPDF {
            mpp = pdfScale * FT / dpi
        } else if let w = LengthFormat.parse(widthText, units: project.units), w > 0 {
            mpp = w / pxW
        } else {
            error = "Enter how wide the image is, like 120' or 36 m."
            return
        }
        guard let data = NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: 0.85]) else { error = "Couldn't encode the image."; return }
        let s = project.site
        let cx = s.x + s.width / 2, cy = s.y + s.depth / 2
        let bg = BackgroundImage(plotPlan: "data:image/jpeg;base64," + data.base64EncodedString(), x: cx - pxW * mpp / 2, y: cy + pxH * mpp / 2,
                                 metersPerPixel: mpp, source: url?.lastPathComponent ?? "Plot plan")
        // The overlay this replaces is kept in the site files first when it isn't there yet, and the original file of a
        // newly chosen plot plan is kept too, so a second plot plan no longer loses the first.
        SiteFilesStore.shared.keepReplacedOverlay(project: project)
        if let url, initialURL == nil {
            SiteFilesStore.shared.keep(project: project, kind: .plotPlan, url: url, summary: "Imported as the overlay")
        }
        edit("Import Plot Plan") { $0.background = bg }
        dismiss()
    }
}

struct DXFImportSheet: View {
    let project: Project
    let edit: (String, (inout Project) -> Void) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var url: URL?
    @State private var drawing: DXF.Drawing?
    @State private var units: DXF.ImportUnits = .feet
    @State private var asHardscape = false
    @State private var converter: URL?
    @State private var reading = false
    @State private var error = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Import CAD Drawing").font(.title2.bold())
            Text("Bring in CAD linework from a survey or another program. Lines, polylines, arcs, circles and text are imported; the drawing is centered on the site.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Choose DXF or DWG…", action: choose).disabled(reading)
                if let url { Text(url.lastPathComponent).lineLimit(1).truncationMode(.middle) }
            }
            if reading { ProgressView("Reading the drawing…") }
            if let d = drawing {
                Form {
                    LabeledContent("Found", value: "\(d.shapes.count) shapes, \(d.texts.count) text")
                    if let b = d.bounds {
                        LabeledContent("Drawing size", value: String(format: "%.1f × %.1f %@", b.width, b.height, units.rawValue))
                        LabeledContent("Real size", value: "\(LengthFormat.format(b.width * units.meters, units: project.units)) × \(LengthFormat.format(b.height * units.meters, units: project.units))")
                    }
                    Picker("Drawing units", selection: $units) {
                        ForEach(DXF.ImportUnits.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                    }
                    Toggle("Closed shapes become hardscape", isOn: $asHardscape)
                }
                .formStyle(.grouped)
                .frame(height: 200)
            }
            if !error.isEmpty { Text(error).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Import", action: place).keyboardShortcut(.defaultAction).disabled(drawing == nil)
            }
        }
        .padding(20)
        .frame(width: 500)
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = ["dxf", "dwg"].compactMap { UTType(filenameExtension: $0) }
        guard panel.runModal() == .OK, let u = panel.url else { return }
        url = u
        error = ""
        drawing = nil
        reading = true
        Task {
            defer { reading = false }
            do {
                let d: DXF.Drawing
                if u.pathExtension.lowercased() == "dwg" {
                    let known = ["/opt/homebrew/bin/dwg2dxf", "/usr/local/bin/dwg2dxf"].first { FileManager.default.isExecutableFile(atPath: $0) }
                    if converter == nil { converter = known.map { URL(fileURLWithPath: $0) } }
                    if converter == nil {
                        let executable = NSOpenPanel()
                        executable.message = "Choose the LibreDWG dwg2dxf executable to read this drawing."
                        if executable.runModal() == .OK { converter = executable.url }
                    }
                    guard let converter else { throw ToolError("DWG import needs LibreDWG’s dwg2dxf converter.") }
                    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("LandscapeLogics-CAD-" + UUID().uuidString)
                    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                    defer { try? FileManager.default.removeItem(at: dir) }
                    let output = dir.appendingPathComponent("drawing.dxf")
                    try await ExternalRenderProcess.run(converter, arguments: ["-o", output.path, u.path], logAt: dir.appendingPathComponent("converter.log"))
                    d = try readDXF(output)
                } else {
                    d = try readDXF(u)
                }
                drawing = d
                units = d.units ?? (project.units == .metric ? .meters : .feet)
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private func readDXF(_ file: URL) throws -> DXF.Drawing {
        let data = try Data(contentsOf: file)
        let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? ""
        return try DXF.parse(text)
    }

    private func place() {
        guard let d = drawing else { return }
        let s = project.site
        let objs = DXF.objects(d, units: units, center: Vec2(s.x + s.width / 2, s.y + s.depth / 2), asHardscape: asHardscape)
        edit("Import CAD Drawing") { $0.objects += objs }
        if let url {
            SiteFilesStore.shared.keep(project: project, kind: .dxf, url: url,
                                       summary: "\(objs.count) objects, \(units.rawValue)\(asHardscape ? ", closed shapes as hardscape" : "")")
        }
        dismiss()
    }
}

/// Asks for the real distance between two clicked points and rescales the background to match.
@MainActor
enum Calibration {
    static func ask(measured: Double, units: Units) -> Double? {
        let alert = NSAlert()
        alert.messageText = "Calibrate Scale"
        alert.informativeText = "The two points are \(LengthFormat.format(measured, units: units)) apart at the current scale. Enter the real distance between them."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 200, height: 24))
        field.placeholderString = units == .imperial ? "e.g. 85'" : "e.g. 25 m"
        alert.accessoryView = field
        alert.addButton(withTitle: "Calibrate")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn, let v = LengthFormat.parse(field.stringValue, units: units), v > 0 else { return nil }
        return v
    }
}

struct SurveyImportSheet: View {
    let project: Project
    let edit: (String, (inout Project) -> Void) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var source: String?
    @State private var workbookRows: [[String]]?
    @State private var loading = false
    @State private var name = ""
    @State private var fileURL: URL?
    @State private var units: DXF.ImportUnits = .feet
    @State private var fit = false
    @State private var center = true
    @State private var normalize = true
    @State private var points: SurveyPoints?
    @State private var error = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Import Survey Elevations").font(.title2.bold())
            Text("Choose an Excel workbook, a CSV file or a tab-delimited file with X, Y and Z columns. Headers can also use Easting, Northing and Elevation.").fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Choose File…", action: choose).disabled(loading)
                Text(name).lineLimit(1)
            }
            if loading { ProgressView("Reading the workbook…") }
            Form {
                Picker("Survey units", selection: $units) {
                    ForEach(DXF.ImportUnits.allCases, id: \.self) { unit in Text(unit.rawValue.capitalized).tag(unit) }
                }
                Toggle("Center survey on current site", isOn: $center)
                Toggle("Resize site to survey bounds", isOn: $fit)
                Toggle("Use lowest elevation as zero", isOn: $normalize)
            }.formStyle(.grouped)
            if let points {
                Text("\(points.points.count) points · \(LengthFormat.format(points.high - points.low, units: project.units)) elevation range")
                    .foregroundStyle(.secondary)
            }
            if !error.isEmpty { Text(error).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Apply Survey") {
                    guard let points else { return }
                    edit("Import Survey Elevations") { points.apply(to: &$0, fitSite: fit, centerSurvey: center, normalize: normalize) }
                    if let fileURL { SiteFilesStore.shared.keep(project: project, kind: .survey, url: fileURL, summary: "\(points.points.count) survey points") }
                    dismiss()
                }.disabled(points == nil).keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 480)
        .onAppear { units = project.units == .imperial ? .feet : .meters; fit = project.objects.isEmpty }
        .onChange(of: units) { parse() }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.commaSeparatedText, .tabSeparatedText, .plainText] + ["xlsx", "xlsm"].compactMap { UTType(filenameExtension: $0) }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        workbookRows = nil
        source = nil
        points = nil
        error = ""
        name = url.lastPathComponent
        fileURL = url
        if ["xlsx", "xlsm"].contains(url.pathExtension.lowercased()) {
            loading = true
            Task {
                defer { loading = false }
                do {
                    workbookRows = try await Task.detached(priority: .userInitiated) { try SurveyWorkbook.rows(url) }.value
                    parse()
                } catch { self.error = error.localizedDescription }
            }
            return
        }
        do {
            let content = try String(contentsOf: url, encoding: .utf8)
            source = content
            name = url.lastPathComponent
            parse()
        } catch { self.error = error.localizedDescription }
    }

    private func parse() {
        do {
            if let workbookRows { points = try SurveyPoints.parse(rows: workbookRows, metersPerUnit: units.meters) }
            else if let source { points = try SurveyPoints.parse(source, metersPerUnit: units.meters) }
            else { return }
            error = ""
        } catch {
            points = nil
            self.error = error.localizedDescription
        }
    }
}
