import AppKit
import Composer
import InpFormat
import SwiftUI
import UniformTypeIdentifiers
import PDFKit

// MARK: print

/// What InPage's Print dialog offers beyond the Mac's own print panel: tiling, marks, mirror, print without images
/// and colour separations. Printer, copies, collate, page range, odd or even pages, scaling, paper and progress are the
/// Mac's (Print and Page Setup).
final class PrintChoices: ObservableObject {
    enum Tiling: Int, CaseIterable { case none, auto, manual }
    var changed: (() -> Void)?
    @Published var tiling = Tiling.none { didSet { changed?() } }
    /// How much auto tiles overlap, in points.
    @Published var overlap = 18.0 { didSet { changed?() } }
    @Published var cropMarks = false { didSet { changed?() } }
    @Published var registrationMarks = false { didSet { changed?() } }
    @Published var mirror = false { didSet { changed?() } }
    @Published var withoutImages = false { didSet { changed?() } }
    @Published var separations = false { didSet { changed?() } }

    var marks: Bool { cropMarks || registrationMarks }
}

/// One printed sheet: a page, or the part of it a tile takes, on one plate when separating.
struct PrintSheet {
    var page: Int
    /// The part of the page printed, in page points.
    var tile: CGRect
    /// The tile's column and row (from 1), when the page is tiled.
    var tileNumber: (across: Int, down: Int)?
    /// 0 cyan, 1 magenta, 2 yellow, 3 black, when separating.
    var plate: Int?

    static let plateNames = [String(localized: "Cyan"), String(localized: "Magenta"), String(localized: "Yellow"), String(localized: "Black")]
}

enum PrintLayout {
    /// The room marks take around the page: crop marks 6–24 points out, registration marks 15 out, the slug line 34
    /// below.
    static let marksMargin = 40.0

    /// The sheets for the pages, on paper of a size (in page points, after scaling).
    static func sheets(pages: [Int], pageSize: CGSize, paper: CGSize, choices: PrintChoices, rulerOrigin: CGPoint,
                       fromRight: Bool = false) -> [PrintSheet] {
        let m = choices.marks ? marksMargin : 0
        let room = CGSize(width: max(36, paper.width - 2 * m), height: max(36, paper.height - 2 * m))
        let whole = CGRect(origin: .zero, size: pageSize)
        var out: [PrintSheet] = []
        for p in pages {
            var tiles: [(CGRect, (Int, Int)?)] = []
            switch choices.tiling {
            case .none: tiles = [(whole, nil)]
            case .auto:
                if pageSize.width <= room.width + 0.5 && pageSize.height <= room.height + 0.5 { tiles = [(whole, nil)]; break }
                let overlap = max(0, min(choices.overlap, min(room.width, room.height) / 2))
                var y = 0.0, row = 1
                while y < pageSize.height - 0.5 {
                    var x = 0.0, col = 1
                    while x < pageSize.width - 0.5 {
                        tiles.append((CGRect(x: x, y: y, width: room.width, height: room.height).intersection(whole), (col, row)))
                        x += room.width - overlap; col += 1
                    }
                    y += room.height - overlap; row += 1
                }
            case .manual:
                // One sheet from the ruler origin: its top-left corner there, or its top-right in right-to-left
                // documents (whose origin counts from the right edge).
                let x = fromRight ? rulerOrigin.x - room.width : rulerOrigin.x
                let start = CGRect(origin: CGPoint(x: x, y: rulerOrigin.y), size: room).intersection(whole)
                tiles = [(start.isNull || start.isEmpty ? whole : start, (1, 1))]
            }
            for (tile, n) in tiles {
                if choices.separations {
                    for plate in 0..<4 { out.append(PrintSheet(page: p, tile: tile, tileNumber: n.map { (across: $0.0, down: $0.1) }, plate: plate)) }
                } else {
                    out.append(PrintSheet(page: p, tile: tile, tileNumber: n.map { (across: $0.0, down: $0.1) }))
                }
            }
        }
        return out
    }

    /// Draws a sheet on paper of a size, in a context with y going down: the tile centred, then the marks.
    static func draw(_ sheet: PrintSheet, paper: CGSize, renderer r: PageRenderer, choices: PrintChoices, title: String,
                     date: Date, in ctx: CGContext) {
        let tile = sheet.tile
        let at = CGRect(x: ((paper.width - tile.width) / 2).rounded(), y: ((paper.height - tile.height) / 2).rounded(),
                        width: tile.width, height: tile.height)
        let options = OutputOptions(withoutImages: choices.withoutImages)
        ctx.saveGState()
        ctx.clip(to: at)
        if let plate = sheet.plate {
            if let img = plateImage(r, page: sheet.page, tile: tile, plate: plate, mirror: choices.mirror, options: options) {
                ctx.saveGState()
                ctx.translateBy(x: at.minX, y: at.maxY)
                ctx.scaleBy(x: 1, y: -1)
                ctx.draw(img, in: CGRect(origin: .zero, size: at.size))
                ctx.restoreGState()
            }
        } else {
            ctx.translateBy(x: at.minX, y: at.minY)
            if choices.mirror { ctx.translateBy(x: tile.width, y: 0); ctx.scaleBy(x: -1, y: 1) }
            ctx.translateBy(x: -tile.minX, y: -tile.minY)
            r.draw(pageIndex: sheet.page, in: ctx, showGuides: false, output: true, options: options)
        }
        ctx.restoreGState()
        guard choices.marks else { return }
        ctx.saveGState()
        ctx.setStrokeColor(CGColor(gray: 0, alpha: 1))
        ctx.setLineWidth(0.25)
        if choices.cropMarks {
            for x in [at.minX, at.maxX] {
                for y in [at.minY, at.maxY] {
                    let dx: Double = x == at.minX ? -1 : 1, dy: Double = y == at.minY ? -1 : 1
                    ctx.strokeLineSegments(between: [CGPoint(x: x + dx * 6, y: y), CGPoint(x: x + dx * 24, y: y),
                                                     CGPoint(x: x, y: y + dy * 6), CGPoint(x: x, y: y + dy * 24)])
                }
            }
        }
        if choices.registrationMarks {
            for c in [CGPoint(x: at.midX, y: at.minY - 15), CGPoint(x: at.midX, y: at.maxY + 15),
                      CGPoint(x: at.minX - 15, y: at.midY), CGPoint(x: at.maxX + 15, y: at.midY)] {
                ctx.strokeEllipse(in: CGRect(x: c.x - 5, y: c.y - 5, width: 10, height: 10))
                ctx.strokeLineSegments(between: [CGPoint(x: c.x - 8, y: c.y), CGPoint(x: c.x + 8, y: c.y),
                                                 CGPoint(x: c.x, y: c.y - 8), CGPoint(x: c.x, y: c.y + 8)])
            }
        }
        // The slug line: file, date, page, tile and plate.
        let df = DateFormatter()
        df.dateStyle = .medium; df.timeStyle = .short
        var slug = "\(title)   \(df.string(from: date))   " + String(localized: "PAGE \(r.pageNumberText(group: r.pages[sheet.page].group))")
        if let n = sheet.tileNumber { slug += " (\(n.across),\(n.down))" }
        if let plate = sheet.plate { slug += "   " + PrintSheet.plateNames[plate] }
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: slug, attributes: [
            .init(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica" as CFString, 7, nil)]))
        ctx.textMatrix = .identity
        ctx.translateBy(x: at.minX, y: at.maxY + 34)
        ctx.scaleBy(x: 1, y: -1)
        ctx.textPosition = .zero
        CTLineDraw(line, ctx)
        ctx.restoreGState()
    }

    /// One plate of a tile: the tile drawn in CMYK at up to 300 dots per inch, and the plate's ink shown as black on
    /// white.
    static func plateImage(_ r: PageRenderer, page: Int, tile: CGRect, plate: Int, mirror: Bool, options: OutputOptions) -> CGImage? {
        var scale = 300.0 / 72
        let longest = max(tile.width, tile.height) * scale
        if longest > 6000 { scale *= 6000 / longest }
        let w = max(1, Int((tile.width * scale).rounded())), h = max(1, Int((tile.height * scale).rounded()))
        guard let cmyk = CGColorSpace(name: CGColorSpace.genericCMYK),
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: cmyk,
                                  bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        ctx.translateBy(x: 0, y: Double(h))
        ctx.scaleBy(x: scale, y: -scale)
        if mirror { ctx.translateBy(x: tile.width, y: 0); ctx.scaleBy(x: -1, y: 1) }
        ctx.translateBy(x: -tile.minX, y: -tile.minY)
        r.draw(pageIndex: page, in: ctx, showGuides: false, output: true, options: options)
        guard let data = ctx.data else { return nil }
        let src = data.bindMemory(to: UInt8.self, capacity: ctx.bytesPerRow * h)
        var grey = [UInt8](repeating: 255, count: w * h)
        for y in 0..<h {
            let row = src + y * ctx.bytesPerRow
            for x in 0..<w { grey[y * w + x] = 255 - row[x * 4 + plate] }
        }
        guard let provider = CGDataProvider(data: Data(grey) as CFData) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue), provider: provider, decode: nil,
                       shouldInterpolate: true, intent: .defaultIntent)
    }
}

/// The view a document prints: one sheet per printed page, stacked.
final class PrintSheetsView: NSView {
    let renderer: PageRenderer
    let choices: PrintChoices
    let title: String
    let rulerOrigin: CGPoint
    let date = Date()
    private var sheets: [PrintSheet] = []
    private var paper = CGSize(width: 595, height: 842)

    init(renderer: PageRenderer, choices: PrintChoices, title: String, rulerOrigin: CGPoint) {
        self.renderer = renderer; self.choices = choices; self.title = title; self.rulerOrigin = rulerOrigin
        super.init(frame: CGRect(origin: .zero, size: renderer.pageSize))
    }
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    override func knowsPageRange(_ range: NSRangePointer) -> Bool {
        let info = NSPrintOperation.current?.printInfo ?? NSPrintInfo.shared
        let s = max(0.01, info.scalingFactor)
        paper = CGSize(width: info.paperSize.width / s, height: info.paperSize.height / s)
        sheets = PrintLayout.sheets(pages: Array(renderer.pages.indices), pageSize: renderer.pageSize, paper: paper,
                                    choices: choices, rulerOrigin: rulerOrigin, fromRight: renderer.setup.rightToLeft)
        setFrameSize(NSSize(width: paper.width, height: paper.height * Double(max(1, sheets.count))))
        range.pointee = NSRange(location: 1, length: max(1, sheets.count))
        return true
    }

    override func rectForPage(_ page: Int) -> NSRect {
        NSRect(x: 0, y: Double(page - 1) * paper.height, width: paper.width, height: paper.height)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        for (i, sheet) in sheets.enumerated() where rectForPage(i + 1).intersects(dirtyRect) {
            ctx.saveGState()
            ctx.translateBy(x: 0, y: Double(i) * paper.height)
            PrintLayout.draw(sheet, paper: paper, renderer: renderer, choices: choices, title: title, date: date, in: ctx)
            ctx.restoreGState()
        }
    }
}

/// Our part of the print panel.
final class PrintAccessory: NSViewController, NSPrintPanelAccessorizing {
    let choices: PrintChoices
    @objc dynamic var revision = 0

    init(choices: PrintChoices) {
        self.choices = choices
        super.init(nibName: nil, bundle: nil)
        title = String(localized: "Layout and Marks")
        choices.changed = { [weak self] in self?.revision += 1 }
    }
    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        let host = NSHostingView(rootView: PrintOptionsView(choices: choices))
        host.setFrameSize(host.fittingSize)
        view = host
    }

    func localizedSummaryItems() -> [[NSPrintPanel.AccessorySummaryKey: String]] {
        var on: [String] = []
        if choices.tiling != .none { on.append(PrintOptionsView.tilingTitle(choices.tiling)) }
        if choices.cropMarks { on.append(String(localized: "Crop marks")) }
        if choices.registrationMarks { on.append(String(localized: "Registration marks")) }
        if choices.mirror { on.append(String(localized: "Mirror")) }
        if choices.withoutImages { on.append(String(localized: "Without images")) }
        if choices.separations { on.append(String(localized: "Separations")) }
        return [[.itemName: title ?? "", .itemDescription: on.isEmpty ? String(localized: "None") : on.joined(separator: ", ")]]
    }

    func keyPathsForValuesAffectingPreview() -> Set<String> { ["revision"] }
}

struct PrintOptionsView: View {
    @ObservedObject var choices: PrintChoices

    static func tilingTitle(_ t: PrintChoices.Tiling) -> String {
        switch t {
        case .none: return String(localized: "Normal")
        case .auto: return String(localized: "Auto tiled")
        case .manual: return String(localized: "Manual tiled (from the ruler origin)")
        }
    }

    var body: some View {
        Form {
            Picker("Style:", selection: $choices.tiling) {
                ForEach(PrintChoices.Tiling.allCases, id: \.self) { Text(Self.tilingTitle($0)).tag($0) }
            }
            .pickerStyle(.radioGroup)
            MeasureField(title: "Overlap:", points: $choices.overlap).disabled(choices.tiling != .auto)
            Toggle("Crop marks", isOn: $choices.cropMarks)
            Toggle("Registration marks", isOn: $choices.registrationMarks)
            Toggle("Mirror", isOn: $choices.mirror)
            Toggle("Print without images", isOn: $choices.withoutImages)
            Toggle("Colour separations (cyan, magenta, yellow, black)", isOn: $choices.separations)
            Text("Marks and the slug line need paper larger than the page.").font(.caption).foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(width: 420)
    }
}

extension InpDocument {
    /// The ruler origin on the page, in page points from its top-left corner (manual tiling starts there).
    var rulerOriginOnPage: CGPoint {
        guard let r = renderer else { return .zero }
        let p = r.main.documentPreferences
        return CGPoint(x: r.setup.rightToLeft ? r.pageSize.width - p.originX : p.originX, y: p.originY)
    }

    func pagesPrintOperation(choices: PrintChoices = PrintChoices()) -> NSPrintOperation? {
        guard let renderer else { return nil }
        let info = (printInfo.copy() as? NSPrintInfo) ?? NSPrintInfo()
        info.topMargin = 0; info.bottomMargin = 0; info.leftMargin = 0; info.rightMargin = 0
        info.isHorizontallyCentered = false; info.isVerticallyCentered = false
        let title = (displayName as NSString).deletingPathExtension
        let view = PrintSheetsView(renderer: renderer, choices: choices, title: title, rulerOrigin: rulerOriginOnPage)
        let op = NSPrintOperation(view: view, printInfo: info)
        op.jobTitle = title
        op.printPanel.addAccessoryController(PrintAccessory(choices: choices))
        op.printPanel.options.formUnion([.showsPaperSize, .showsOrientation, .showsScaling, .showsPreview, .showsCopies, .showsPageRange])
        return op
    }

    override func printOperation(withSettings printSettings: [NSPrintInfo.AttributeKey: Any]) throws -> NSPrintOperation {
        guard let op = pagesPrintOperation() else { throw CocoaError(.featureUnsupported) }
        op.printInfo.dictionary().addEntries(from: printSettings)
        return op
    }

    /// : whether the pages fit the paper chosen in Page Setup, the same way round.
    func pageFitsPaper(_ info: NSPrintInfo) -> Bool {
        guard let page = renderer?.pageSize else { return true }
        let s = max(0.01, info.scalingFactor)
        let paper = CGSize(width: info.paperSize.width / s, height: info.paperSize.height / s)
        let pageWide = page.width > page.height + 0.5, paperWide = paper.width > paper.height + 0.5
        return pageWide == paperWide && page.width <= paper.width + 0.5 && page.height <= paper.height + 0.5
    }

    /// Set by self-tests only: print without panels to this file with these choices.
    nonisolated(unsafe) static var headlessPrint: (url: URL, choices: PrintChoices)?

    /// File › Print… (⌘P): the pages, after warning when they don't match Page Setup's paper.
    @IBAction func printPages(_ sender: Any?) {
        guard let window = windowControllers.first?.window else { return }
        let headless = Self.headlessPrint
        Self.headlessPrint = nil
        let go = { [self] in
            guard let op = pagesPrintOperation(choices: headless?.choices ?? PrintChoices()) else { return }
            if let to = headless?.url {
                // Self-tests: no panels; the sheets go to a PDF file.
                op.printInfo.jobDisposition = .save
                op.printInfo.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = to
                op.showsPrintPanel = false
                op.showsProgressPanel = false
                if op.run() { recordPrinted() }
                return
            }
            op.runModal(for: window, delegate: self, didRun: #selector(printOperationDidRun(_:success:contextInfo:)), contextInfo: nil)
        }
        // Missing or changed linked pictures are located first (F-30); Cancel there stops printing.
        locateMissingPictures { [self] in
            if pageFitsPaper(printInfo) { go(); return }
            let alert = NSAlert()
            alert.messageText = String(localized: "The size or orientation of the page being printed doesn't match the paper in Page Setup. Print anyway?")
            alert.informativeText = String(localized: "Pick tiling in the print panel to print a large page on several sheets.")
            alert.addButton(withTitle: String(localized: "Print"))
            alert.addButton(withTitle: String(localized: "Cancel"))
            Alerts.run(alert, for: window) { r in if r == .alertFirstButtonReturn || r.rawValue == 1000 { go() } }
        }
    }

    @objc func printOperationDidRun(_ op: NSPrintOperation, success: Bool, contextInfo: UnsafeMutableRawPointer?) {
        if success { recordPrinted() }
    }
}

extension DocumentWindowController {
    /// ⌘P prints the story in story mode (Print Story) and the pages otherwise.
    @IBAction func printAny(_ sender: Any?) {
        if storyMode != nil { printStory(sender) } else { inpDocument?.printPages(sender) }
    }
}

// MARK: Save as PDF and Export Page

/// Which pages Save as PDF and Export Page take.
enum OutputRange: Int, CaseIterable { case selection, all, pages }

enum PictureFormat: String, CaseIterable {
    case png, jpeg, tiff, gif, bmp
    var type: UTType { [.png, .jpeg, .tiff, .gif, .bmp][Self.allCases.firstIndex(of: self)!] }
    var title: String { ["PNG", "JPEG", "TIFF", "GIF", "BMP"][Self.allCases.firstIndex(of: self)!] }
    var hasAlpha: Bool { self == .png || self == .tiff || self == .gif }
}

final class ExportChoices: ObservableObject {
    @Published var range = OutputRange.all
    @Published var from = 1
    @Published var to = 1
    @Published var mirror = false
    @Published var textAsCurves = false
    @Published var showInFinder = false
    /// Export Page: size in percent, dots per inch and file kind.
    @Published var scale = 100.0
    @Published var dpi = 300.0
    @Published var format = PictureFormat.png
    var formatChanged: ((PictureFormat) -> Void)?
    var hasSelection = false
    var pageCount = 1
}

/// One piece of output: a page, or the part of one the picked objects take.
struct OutputPiece {
    var page: Int
    var rect: CGRect
    var only: Set<ObjectRef>?
}

extension ExportChoices {
    func pieces(renderer r: PageRenderer, picks: [PagesView.PickedObject]) -> [OutputPiece] {
        let whole = CGRect(origin: .zero, size: r.pageSize)
        switch range {
        case .all: return r.pages.indices.map { OutputPiece(page: $0, rect: whole) }
        case .pages:
            let a = max(1, min(from, to)), b = min(r.pages.count, max(from, to))
            return a <= b ? (a...b).map { OutputPiece(page: $0 - 1, rect: whole) } : []
        case .selection:
            return Dictionary(grouping: picks, by: \.page).sorted { $0.key < $1.key }.map { page, list in
                OutputPiece(page: page, rect: list.map(\.rect).reduce(CGRect.null) { $0.union($1) }.insetBy(dx: -1, dy: -1).integral,
                            only: Set(list.map(\.ref)))
            }
        }
    }
}

struct ExportOptionsView: View {
    @ObservedObject var choices: ExportChoices
    /// Export Page shows its size, resolution and kind; Save as PDF its mirror and curves.
    var pictures: Bool
    var searchable = false

    var body: some View {
        Form {
            Picker("Range:", selection: $choices.range) {
                // Offered only when objects are picked, as InPage greys it out otherwise.
                if choices.hasSelection { Text("Selected objects").tag(OutputRange.selection) }
                Text("All pages").tag(OutputRange.all)
                Text("Pages:").tag(OutputRange.pages)
            }
            .pickerStyle(.radioGroup)
            HStack {
                TextField("From", value: $choices.from, format: .number).frame(width: 50)
                Text("to")
                TextField("To", value: $choices.to, format: .number).frame(width: 50)
                Text("of \(choices.pageCount)").foregroundStyle(.secondary)
            }
            .labelsHidden()
            .disabled(choices.range != .pages)
            if pictures {
                Picker("Format:", selection: $choices.format) {
                    ForEach(PictureFormat.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .onChange(of: choices.format) { _, f in choices.formatChanged?(f) }
                .frame(width: 200)
                LabeledContent("Scaling:") {
                    TextField("", value: $choices.scale, format: .number).frame(width: 60)
                    Text("%")
                }
                LabeledContent("Resolution:") {
                    TextField("", value: $choices.dpi, format: .number).frame(width: 60)
                    Text("dots per inch (72–1200)")
                }
            } else {
                Toggle("Mirror", isOn: $choices.mirror)
                if !searchable { Toggle("Export all text as curves", isOn: $choices.textAsCurves) }
            }
            Toggle("Show in Finder", isOn: $choices.showInFinder)
        }
        .padding(12)
        .frame(width: 380)
    }
}

enum PDFExport {
    /// Every page, as the screen shows it less guides, with bookmarks and link areas.
    static func write(_ r: PageRenderer, to url: URL) throws {
        let whole = CGRect(origin: .zero, size: r.pageSize)
        try write(r, pieces: r.pages.indices.map { OutputPiece(page: $0, rect: whole) }, to: url)
    }

    static func write(_ r: PageRenderer, pieces: [OutputPiece], mirror: Bool = false, options: OutputOptions = OutputOptions(),
                      to url: URL) throws {
        guard !pieces.isEmpty, let data = pdfData(r, pieces: pieces, mirror: mirror, options: options) else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSURLErrorKey: url])
        }
        try data.write(to: url)
    }

    static func pdfData(_ r: PageRenderer, pieces: [OutputPiece], mirror: Bool = false, options: OutputOptions = OutputOptions()) -> Data? {
        guard let w = Writer(r, mirror: mirror, options: options) else { return nil }
        for piece in pieces { w.add(piece) }
        return w.finish()
    }

    /// A PDF written a page at a time (so a long one can show its progress).
    final class Writer {
        let r: PageRenderer
        let mirror: Bool
        let options: OutputOptions
        private let data = NSMutableData()
        private let ctx: CGContext

        init?(_ r: PageRenderer, mirror: Bool = false, options: OutputOptions = OutputOptions()) {
            self.r = r; self.mirror = mirror; self.options = options
            var box = CGRect(origin: .zero, size: r.pageSize)
            guard let consumer = CGDataConsumer(data: data as CFMutableData),
                  let ctx = CGContext(consumer: consumer, mediaBox: &box, nil) else { return nil }
            self.ctx = ctx
        }

        func add(_ piece: OutputPiece) {
            guard r.pages.indices.contains(piece.page) else { return }
            var media = CGRect(origin: .zero, size: piece.rect.size)
            let info = [kCGPDFContextMediaBox as String: NSData(bytes: &media, length: MemoryLayout<CGRect>.size)] as CFDictionary
            ctx.beginPDFPage(info)
            ctx.translateBy(x: 0, y: piece.rect.height)
            ctx.scaleBy(x: 1, y: -1)
            if mirror { ctx.translateBy(x: piece.rect.width, y: 0); ctx.scaleBy(x: -1, y: 1) }
            ctx.translateBy(x: -piece.rect.minX, y: -piece.rect.minY)
            var o = options
            o.onlyObjects = piece.only
            r.draw(pageIndex: piece.page, in: ctx, showGuides: false, output: true, options: o)
            // Hyperlinks become link areas; bookmarks, places a "#name" link goes to (whole pages, unmirrored).
            if piece.only == nil && !mirror && piece.rect.origin == .zero {
                for b in r.bookmarks {
                    if let s = r.selectionRects(b.range).first, s.page == piece.page { ctx.addDestination(b.name as CFString, at: s.rect.origin) }
                }
                for (rect, address) in r.linkAreas(page: piece.page) {
                    if address.hasPrefix("#") { ctx.setDestination(String(address.dropFirst()) as CFString, for: rect) }
                    else if let url = LinkOpener.url(for: address) { ctx.setURL(url as CFURL, for: rect) }
                }
            }
            ctx.endPDFPage()
        }

        func finish() -> Data {
            ctx.closePDF()
            return data as Data
        }
    }
}

enum PageExport {
    /// A piece drawn as a picture at a size (percent) and resolution (dots per inch).
    static func image(_ r: PageRenderer, piece: OutputPiece, scale: Double, dpi: Double, opaque: Bool) -> CGImage? {
        let k = max(0.01, scale / 100) * max(1, dpi) / 72
        let w = Int((piece.rect.width * k).rounded()), h = Int((piece.rect.height * k).rounded())
        guard w > 0, h > 0, w * h <= 400_000_000,
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        if opaque { ctx.setFillColor(CGColor(gray: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h)) }
        ctx.translateBy(x: 0, y: Double(h))
        ctx.scaleBy(x: k, y: -k)
        ctx.translateBy(x: -piece.rect.minX, y: -piece.rect.minY)
        var o = OutputOptions()
        o.onlyObjects = piece.only
        r.draw(pageIndex: piece.page, in: ctx, showGuides: false, output: true, options: o)
        return ctx.makeImage()
    }

    /// Writes the pieces: one file, or one per page with its number added to the name.
    static func write(_ r: PageRenderer, pieces: [OutputPiece], choices: ExportChoices, to url: URL) throws -> [URL] {
        try pieces.indices.map { try write(r, pieces: pieces, index: $0, choices: choices, to: url) }
    }

    /// The file for one piece: the name chosen, or with the page number added when there are several.
    static func target(_ r: PageRenderer, pieces: [OutputPiece], index: Int, url: URL) -> URL {
        pieces.count == 1 ? url : URL(fileURLWithPath: url.deletingPathExtension().path
            + "-\(r.pageNumberText(group: r.pages[pieces[index].page].group))").appendingPathExtension(url.pathExtension)
    }

    static func write(_ r: PageRenderer, pieces: [OutputPiece], index: Int, choices: ExportChoices, to url: URL) throws -> URL {
        let piece = pieces[index]
        let target = target(r, pieces: pieces, index: index, url: url)
        guard let img = image(r, piece: piece, scale: choices.scale, dpi: choices.dpi, opaque: piece.only == nil || !choices.format.hasAlpha) else {
            throw NSError(domain: NSCocoaErrorDomain, code: CocoaError.fileWriteUnknown.rawValue, userInfo: [
                NSURLErrorKey: target, NSLocalizedDescriptionKey: String(localized: "The picture “\(target.lastPathComponent)” couldn't be made."),
                NSLocalizedRecoverySuggestionErrorKey: String(localized: "It would be too large: lower the scaling or the resolution.")])
        }
        guard let dest = CGImageDestinationCreateWithURL(target as CFURL, choices.format.type.identifier as CFString, 1, nil) else {
            throw CocoaError(.fileWriteNoPermission, userInfo: [NSURLErrorKey: target])
        }
        CGImageDestinationAddImage(dest, img, [kCGImagePropertyDPIWidth: choices.dpi, kCGImagePropertyDPIHeight: choices.dpi] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw CocoaError(.fileWriteOutOfSpace, userInfo: [NSURLErrorKey: target]) }
        return target
    }
}

extension InpDocument {
    var picksInView: [PagesView.PickedObject] {
        (windowControllers.first as? DocumentWindowController)?.pagesView.selectedObjectRects() ?? []
    }

    func exportChoices() -> ExportChoices {
        let c = ExportChoices()
        let picks = picksInView
        c.hasSelection = !picks.isEmpty
        c.pageCount = renderer?.pages.count ?? 1
        c.to = c.pageCount
        if let v = (windowControllers.first as? DocumentWindowController)?.pagesView { c.from = v.currentPage + 1; c.to = max(c.from, c.to) }
        return c
    }

    /// File › Save as PDF… and Save as Searchable PDF….
    @IBAction func exportPDF(_ sender: Any?) { savePDF(searchable: false) }
    @IBAction func exportSearchablePDF(_ sender: Any?) { savePDF(searchable: true) }

    func savePDF(searchable: Bool) {
        guard renderer != nil, windowControllers.first?.window != nil else { return }
        // Missing or changed linked pictures are located first (F-30); Cancel there stops the export.
        locateMissingPictures { [self] in askForPDF(searchable: searchable) }
    }

    private func askForPDF(searchable: Bool) {
        guard let renderer, let window = windowControllers.first?.window else { return }
        let choices = exportChoices()
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = (displayName as NSString).deletingPathExtension + ".pdf"
        panel.accessoryView = NSHostingView(rootView: ExportOptionsView(choices: choices, pictures: false, searchable: searchable))
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            self.writePDF(renderer, choices: choices, searchable: searchable, to: url)
        }
    }

    func writePDF(_ renderer: PageRenderer, choices: ExportChoices, searchable: Bool, to url: URL) {
        let options = OutputOptions(textAsCurves: choices.textAsCurves || searchable, searchableText: searchable)
        let window = windowControllers.first?.window
        let pieces = choices.pieces(renderer: renderer, picks: picksInView)
        guard !pieces.isEmpty, let writer = PDFExport.Writer(renderer, mirror: choices.mirror, options: options) else {
            Alerts.present(CocoaError(.fileWriteUnknown, userInfo: [NSURLErrorKey: url]), for: window); return
        }
        // : a progress sheet with Cancel while the pages are drawn.
        LongJob.run(title: String(localized: "Saving page"), count: pieces.count, in: window, step: { writer.add(pieces[$0]) }) { r in
            do {
                guard try r.get() else { return }
                try writer.finish().write(to: url)
                self.recordPrinted()
                if choices.showInFinder && !Alerts.headless { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            } catch { Alerts.present(error, for: window) }
        }
    }

    /// File › Export Page…: the pages, or the picked objects, as pictures.
    @IBAction func exportPage(_ sender: Any?) {
        guard let renderer, let window = windowControllers.first?.window else { return }
        let choices = exportChoices()
        if choices.hasSelection { choices.range = .selection }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [choices.format.type]
        panel.nameFieldStringValue = (displayName as NSString).deletingPathExtension
        choices.formatChanged = { panel.allowedContentTypes = [$0.type] }
        panel.accessoryView = NSHostingView(rootView: ExportOptionsView(choices: choices, pictures: true))
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            self.writePages(renderer, choices: choices, to: url)
        }
    }

    @discardableResult
    func writePages(_ renderer: PageRenderer, choices: ExportChoices, to url: URL) -> [URL] {
        let window = windowControllers.first?.window
        guard (72...1200).contains(choices.dpi), (1...1000).contains(choices.scale) else {
            let alert = NSAlert()
            alert.messageText = String(localized: "Value not typed properly.")
            alert.informativeText = String(localized: "The resolution goes from 72 to 1200 dots per inch, and the scaling from 1% to 1000%.")
            Alerts.run(alert, for: window) { _ in }
            return []
        }
        let pieces = choices.pieces(renderer: renderer, picks: picksInView)
        var files: [URL] = []
        // : a progress sheet with Cancel while the pages are drawn (self-tests: at once).
        LongJob.run(title: String(localized: "Exporting page"), count: pieces.count, in: window, step: {
            files.append(try PageExport.write(renderer, pieces: pieces, index: $0, choices: choices, to: url))
        }) { r in
            do {
                guard try r.get() else { return }
                if choices.showInFinder && !Alerts.headless { NSWorkspace.shared.activateFileViewerSelecting(files) }
            } catch { Alerts.present(error, for: window) }
        }
        return files
    }
}

// MARK: Export Picture and copying as vector

extension PagesView {
    /// The picked picture box's picture: its name and stored bytes.
    var pickedPicture: (name: String, bytes: Data)? {
        guard selectedObjects.count == 1, let s = selectedObjectRects().first, s.object.isPictureBox,
              let name = s.object.pictureName, let part = document?.file?.container[String(name.drop { $0 == "*" })] else { return nil }
        // Bitmaps are stored bare: they go out as .bmp files.
        let d = Data(part)
        return (name, Self.pictureExtension(d) == "dib" ? Self.bmpFile(fromDIB: d) ?? d : d)
    }

    /// The kind of picture stored bytes hold, as a file name extension.
    static func pictureExtension(_ d: Data) -> String {
        let b = [UInt8](d.prefix(8))
        func starts(_ p: [UInt8]) -> Bool { b.count >= p.count && Array(b[0..<p.count]) == p }
        if starts([0xFF, 0xD8]) { return "jpg" }
        if starts([0x89, 0x50, 0x4E, 0x47]) { return "png" }
        if starts([0x47, 0x49, 0x46]) { return "gif" }
        if starts([0x49, 0x49, 0x2A, 0x00]) || starts([0x4D, 0x4D, 0x00, 0x2A]) { return "tif" }
        if starts([0x42, 0x4D]) { return "bmp" }
        if starts([0xD7, 0xCD, 0xC6, 0x9A]) || starts([0x01, 0x00, 0x09, 0x00]) || starts([0x02, 0x00, 0x09, 0x00]) { return "wmf" }
        if starts([0x01, 0x00, 0x00, 0x00]) { return "emf" }
        if starts([0x25, 0x50, 0x44, 0x46]) { return "pdf" }
        if starts([0x25, 0x21]) || starts([0xC5, 0xD0, 0xD3, 0xC6]) { return "eps" }
        if starts([0x28, 0x00, 0x00, 0x00]) || starts([0x0C, 0x00, 0x00, 0x00]) || starts([0x7C, 0x00, 0x00, 0x00]) { return "dib" }
        return "dat"
    }

    /// A bare Windows bitmap (as pictures are stored) with the 14-byte file header a .bmp file has in front.
    static func bmpFile(fromDIB d: Data) -> Data? {
        let b = [UInt8](d)
        guard b.count >= 16 else { return nil }
        func u32(_ i: Int) -> Int { Int(b[i]) | Int(b[i + 1]) << 8 | Int(b[i + 2]) << 16 | Int(b[i + 3]) << 24 }
        func u16(_ i: Int) -> Int { Int(b[i]) | Int(b[i + 1]) << 8 }
        let header = u32(0)
        var palette = 0
        if header == 12 {
            let bits = u16(10)
            palette = bits <= 8 ? (1 << bits) * 3 : 0
        } else if b.count >= 40 {
            let bits = u16(14), compression = u32(16), used = u32(32)
            palette = (used > 0 ? used : bits <= 8 ? 1 << bits : 0) * 4
            if header == 40 && (compression == 3 || compression == 6) { palette += compression == 3 ? 12 : 16 }
        }
        let offset = 14 + header + palette, size = 14 + b.count
        guard offset <= size else { return nil }
        func le(_ v: Int) -> [UInt8] { [UInt8(v & 0xFF), UInt8(v >> 8 & 0xFF), UInt8(v >> 16 & 0xFF), UInt8(v >> 24 & 0xFF)] }
        return Data([0x42, 0x4D] + le(size) + [0, 0, 0, 0] + le(offset) + b)
    }

    /// File › Export Picture… (⌥⌘Y): the picked box's picture, saved as the file it was placed from.
    @IBAction func exportPicture(_ sender: Any?) {
        guard let pic = pickedPicture, let window else { NSSound.beep(); return }
        let ext = Self.pictureExtension(pic.bytes)
        let panel = NSSavePanel()
        if let t = UTType(filenameExtension: ext) { panel.allowedContentTypes = [t] }
        let stem = (pic.name.drop { $0 == "*" } as Substring).split(separator: "/").last.map(String.init) ?? "Picture"
        panel.nameFieldStringValue = ((stem as NSString).deletingPathExtension.isEmpty ? "Picture" : (stem as NSString).deletingPathExtension) + "." + ext
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            self.writePicture(pic.bytes, to: url)
        }
    }

    func writePicture(_ bytes: Data, to url: URL) {
        do { try bytes.write(to: url) } catch {
            let e = NSError(domain: NSCocoaErrorDomain, code: CocoaError.fileWriteOutOfSpace.rawValue, userInfo: [
                NSLocalizedDescriptionKey: String(localized: "The picture couldn't be exported."),
                NSLocalizedRecoverySuggestionErrorKey: String(localized: "The disk may be full or locked. \(error.localizedDescription)")])
            Alerts.present(e, for: window)
        }
    }

    /// The picked objects as a PDF, so a drawing app pastes them as outlines.
    func pickedObjectsPDF() -> Data? {
        guard let r = renderer else { return nil }
        let picks = selectedObjectRects()
        guard let page = picks.first?.page else { return nil }
        let mine = picks.filter { $0.page == page }
        let rect = mine.map(\.rect).reduce(CGRect.null) { $0.union($1) }.insetBy(dx: -1, dy: -1).integral
        return PDFExport.pdfData(r, pieces: [OutputPiece(page: page, rect: rect, only: Set(mine.map(\.ref)))],
                                 options: OutputOptions(textAsCurves: true))
    }
}

// MARK: self-tests

extension PagesView {
    /// -DebugObjects steps for print and export (see DebugSnapshot):
    /// printto=PATH[,crop][,reg][,mirror][,noimages][,sep][,auto|manual][,paper=WxH] prints through File › Print to a PDF;
    /// pdfto=PATH[,sel][,pages=A-B][,mirror][,curves][,searchable] is Save as PDF; pageto=PATH[,sel][,pages=A-B]
    /// [,scale=N][,dpi=N] is Export Page (the kind from the extension); pictureto=PATH is Export Picture; copyvector
    /// copies the picked objects and logs the clipboard; printsheet / pdfsheet / pagesheet picture the options.
    func outputDebugStep(_ key: String, _ value: String) {
        guard let doc = document, let r = renderer else { return }
        let parts = value.split(separator: ",").map(String.init)
        let path = parts.first ?? "/tmp/out"
        let flags = Set(parts.dropFirst())
        func opt(_ name: String) -> String? { parts.first { $0.hasPrefix(name + "=") }.map { String($0.dropFirst(name.count + 1)) } }
        func describe(_ url: URL) {
            guard let pdf = PDFDocument(url: url) else { NSLog("output: %@ not a PDF", url.path); return }
            let first = pdf.page(at: 0)?.bounds(for: .mediaBox) ?? .zero
            let text = (pdf.string ?? "").replacingOccurrences(of: "\n", with: " ")
            NSLog("output: %@ pages %d first %.0fx%.0f text %d chars '%@'", url.lastPathComponent, pdf.pageCount,
                  first.width, first.height, text.count, String(text.prefix(60)))
        }
        func exportChoices() -> ExportChoices {
            let c = doc.exportChoices()
            if flags.contains("sel") { c.range = .selection }
            if let p = opt("pages") {
                let ab = p.split(separator: "-").compactMap { Int($0) }
                c.range = .pages; c.from = ab.first ?? 1; c.to = ab.last ?? c.from
            }
            c.mirror = flags.contains("mirror"); c.textAsCurves = flags.contains("curves")
            if let n = opt("scale").flatMap(Double.init) { c.scale = n }
            if let n = opt("dpi").flatMap(Double.init) { c.dpi = n }
            return c
        }
        switch key {
        case "printto":
            let c = PrintChoices()
            c.cropMarks = flags.contains("crop"); c.registrationMarks = flags.contains("reg"); c.mirror = flags.contains("mirror")
            c.withoutImages = flags.contains("noimages"); c.separations = flags.contains("sep")
            c.tiling = flags.contains("auto") ? .auto : flags.contains("manual") ? .manual : .none
            if let p = opt("paper") {
                let wh = p.split(separator: "x").compactMap { Double($0) }
                if wh.count == 2 { doc.printInfo.paperSize = NSSize(width: wh[0], height: wh[1]) }
            }
            NSLog("output: page fits paper %@", doc.pageFitsPaper(doc.printInfo) ? "yes" : "no")
            let url = URL(fileURLWithPath: path)
            InpDocument.headlessPrint = (url, c)
            doc.printPages(nil)
            // After a mismatch alert the printing waits for the alert's answer: pdfinfo=PATH later describes it.
            if FileManager.default.fileExists(atPath: path) { describe(url) }
        case "pdfinfo": describe(URL(fileURLWithPath: path))
        case "pdfto":
            // As Save as PDF: missing or changed pictures are located first (-DebugLocateMissing answers).
            let url = URL(fileURLWithPath: path)
            let choices = exportChoices()
            doc.locateMissingPictures {
                guard let r = doc.renderer else { return }
                doc.writePDF(r, choices: choices, searchable: flags.contains("searchable"), to: url)
                describe(url)
            }
        case "pageto":
            let c = exportChoices()
            let ext = URL(fileURLWithPath: path).pathExtension.lowercased()
            c.format = PictureFormat.allCases.first { $0.type.preferredFilenameExtension == ext || $0.rawValue == ext } ?? .png
            let files = doc.writePages(r, choices: c, to: URL(fileURLWithPath: path))
            for f in files {
                let img = NSImageRep(contentsOf: f) as? NSBitmapImageRep
                NSLog("output: %@ %dx%d", f.lastPathComponent, img?.pixelsWide ?? 0, img?.pixelsHigh ?? 0)
            }
        case "pictureto":
            if let pic = pickedPicture {
                let url = URL(fileURLWithPath: path)
                writePicture(pic.bytes, to: url)
                NSLog("output: picture %@ (%@, %d bytes)", url.lastPathComponent, Self.pictureExtension(pic.bytes), pic.bytes.count)
            } else { NSLog("output: no picture picked") }
        case "copyvector":
            _ = copyObjects()
            let pb = Self.clipboard
            NSLog("output: clipboard %@ pdf %d bytes", pb.types?.map(\.rawValue).joined(separator: ", ") ?? "", pb.data(forType: .pdf)?.count ?? 0)
            if let d = pb.data(forType: .pdf), let pdf = PDFDocument(data: d) {
                NSLog("output: clipboard pdf %.0fx%.0f text %d chars", pdf.page(at: 0)?.bounds(for: .mediaBox).width ?? 0,
                      pdf.page(at: 0)?.bounds(for: .mediaBox).height ?? 0, pdf.string?.count ?? 0)
            }
        case "pdfpng":
            // pdfpng=PATH,N: page N of a PDF as PATH.png, for looking at.
            if let pdf = PDFDocument(url: URL(fileURLWithPath: path)), let page = pdf.page(at: max(0, (Int(parts.dropFirst().first ?? "") ?? 1) - 1)) {
                let b = page.bounds(for: .mediaBox)
                let img = page.thumbnail(of: NSSize(width: b.width, height: b.height), for: .mediaBox)
                if let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) {
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path + "-\(parts.dropFirst().first ?? "1").png"))
                }
            }
        case "printsheet": debugPicture(AnyView(PrintOptionsView(choices: PrintChoices())), suffix: "print")
        case "pdfsheet": debugPicture(AnyView(ExportOptionsView(choices: doc.exportChoices(), pictures: false)), suffix: "pdf")
        case "pagesheet": debugPicture(AnyView(ExportOptionsView(choices: doc.exportChoices(), pictures: true)), suffix: "page")
        default: break
        }
    }
}
