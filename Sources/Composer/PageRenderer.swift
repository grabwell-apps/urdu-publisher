import CoreGraphics
import CoreText
import Foundation
import ImageIO
import InpFormat

/// A line placed on a page, ready to draw: its text, segments and position in page coordinates (points, origin at
/// the page's top-left, y down).
public struct PlacedLine {
    public var origin: CGPoint            // the column's left edge, the line's top
    public var line: StoredLine
    public var columnWidth: Double
    /// For a line inside a table cell: the cell's text area, which stands in for the column.
    public var cell: CGRect? = nil
}

/// A table cell's box on the page, with what is drawn around its text.
public struct TableBox {
    public var rect: CGRect
    public var format: TableFormat
}

public struct PlacedColumn {
    public var rect: CGRect
    public var lines: [PlacedLine]
    public var group: Int, object: Int, column: Int
    /// The story has text that no frame holds (shown with a red mark at the column's foot, as in InPage).
    public var overflows = false
    /// Table cells in the column: their fills go under the text, their borders over it.
    public var tables: [TableBox] = []
}

/// Lays out a document's pages from what InPage stored (list A frames, list B lines), and draws them.
public final class PageRenderer {
    public let main: MainPart
    public let container: CompoundFile
    public let setup: PageSetup
    public let pages: [PageInfo]
    public let units: [UInt16]
    public let runs: [TextRun]
    public let fontNames: [String]
    let resolver: FormatResolver
    /// Columns placed on each page, keyed by object group.
    public private(set) var columnsByGroup: [Int: [PlacedColumn]] = [:]
    private var pictureCache: [String: PictureData] = [:]
    /// Lines drawn on pages, in text order (for the caret, clicks and selection).
    public private(set) lazy var textLines: [TextLine] = buildTextLines()
    /// Turned text boxes: the turn of their text about the box's centre, by (group << 16) | object index.
    public private(set) lazy var textTurns: [Int: CGAffineTransform] = {
        var out: [Int: CGAffineTransform] = [:]
        for page in pages {
            for o in page.objects where o.kind == 3 && o.angle != 0 {
                out[page.group << 16 | o.index] = Self.turn(textBoxRect(o, group: page.group), degrees: o.angle)
            }
        }
        return out
    }()
    /// Bullet and number markers by the position of their U+0001.
    /// The document's kashida settings: where stored kashidas are drawn.
    public private(set) lazy var kashidaSettings = KashidaSettings(resolver.main)
    /// The composer's calibration, once the document has one: which fonts it measures with Auto Kerning. Until
    /// then text is drawn kerned whenever the document has the setting on.
    public var calibration: Calibration?
    /// Latin size reduction and the box gap (TypeSettings).
    public private(set) lazy var typeSettings = TypeSettings(resolver.main)
    /// Underline and box placement from the document's typography settings, as fractions of the font size.
    public private(set) lazy var emphasisGeometry = EmphasisGeometry(resolver.main.typography)
    public private(set) lazy var markers: [Int: String] =
        Numbering.markers(units: units, runs: runs, storyStarts: Set(storyRanges.map(\.lowerBound)))
    /// Stories' text ranges.
    public private(set) lazy var storyRanges: [Range<Int>] = main.storyIndexes.map(\.textRange).filter { !$0.isEmpty }

    /// Table cells by their text start, with their stored lines when the stored layout matches the text.
    lazy var tableCellIndex: [Int: (cell: TextTableCell, stored: StoredTableCell?)] = {
        let cells = main.textTableCells
        var out: [Int: (cell: TextTableCell, stored: StoredTableCell?)] = [:]
        for id in Set(cells.map(\.table)) {
            let mine = cells.filter { $0.table == id }
            let stored = main.tableEntryIndex(id: id).map { main.storedTableCells($0) } ?? []
            for (i, c) in mine.enumerated() { out[c.range.lowerBound] = (c, stored.count == mine.count ? stored[i] : nil) }
        }
        return out
    }()

    /// Whether `pages` lists the master pages (View › Master Page) rather than the document's pages.
    public let showsMasters: Bool

    public init(file: InpFile, masters: Bool = false) {
        main = file.main
        container = file.container
        setup = file.main.pageSetup
        showsMasters = masters
        pages = masters ? file.main.masterPages : file.main.pages
        units = file.main.textUnits
        resolver = FormatResolver(file.main)
        runs = resolver.runs
        fontNames = resolver.fontNames
        placeColumns()
    }

    public var pageSize: CGSize { CGSize(width: setup.width, height: setup.height) }

    /// The rectangle of a text box on its page: its own geometry, or the page's margin box.
    public func textBoxRect(_ o: PlacedObject?, group: Int) -> CGRect {
        if let f = o?.frame, f.width > 0, f.height > 0 { return CGRect(x: f.x, y: f.y, width: f.width, height: f.height) }
        let m = setup.marginBox(group: o?.group ?? group)
        return CGRect(x: m.x, y: m.y, width: m.width, height: m.height)
    }

    /// Each story's text range and the boxes of its chain (group, rectangle), in chain order.
    public private(set) lazy var storyChains: [(text: Range<Int>, boxes: [(group: Int, rect: CGRect)])] = {
        var objects: [Int: [PlacedObject]] = [:]
        return main.storedStories.map { story in
            var seen = Set<[Int]>(), boxes: [(group: Int, rect: CGRect)] = []
            for f in story.frames where seen.insert([f.group, f.object]).inserted {
                if objects[f.group] == nil { objects[f.group] = main.placedObjects(group: f.group) }
                let list = objects[f.group] ?? []
                if f.object < list.count && list[f.object].isHidden { continue }
                boxes.append((f.group, textBoxRect(f.object < list.count ? list[f.object] : nil, group: f.group)))
            }
            return (story.textRange, boxes)
        }
    }()

    /// The boxes of the chain holding text position `i`, by page index (InPage outlines them in text mode).
    public func chainBoxes(at i: Int) -> [(page: Int, rect: CGRect)] {
        // The story holding the position; at the very end of a story, that story.
        guard let chain = storyChains.first(where: { $0.text.contains(i) })
                ?? storyChains.last(where: { $0.text.upperBound == i }) else { return [] }
        var out: [(page: Int, rect: CGRect)] = []
        for b in chain.boxes {
            for (k, p) in pages.enumerated() where p.group == b.group { out.append((k, b.rect)) }
        }
        return out
    }

    /// Every group's objects, merged with their master objects.
    public private(set) var objectsByGroup: [Int: [PlacedObject]] = [:]

    /// The pasteboard beside and between pages, at zoom 1 (Document Preferences): a share of the page's width
    /// or height in thousandths, or a distance.
    public private(set) lazy var pasteboardSize: CGSize = {
        let p = main.documentPreferences
        func size(_ l: DocumentPreferences.Length, _ page: CGFloat) -> CGFloat {
            switch l {
            case .points(let v): return CGFloat(v)
            case .share(let s): return page * CGFloat(s) / 1000
            }
        }
        return CGSize(width: max(0, size(p.pasteboardAcross, pageSize.width)),
                      height: max(0, size(p.pasteboardDown, pageSize.height)))
    }()

    /// What the arrow tool can pick on page `i`, back to front: every object but the page itself, guides and
    /// hidden master copies, with its rectangle on the page (a text box with no geometry fills the margins).
    public func pickableObjects(page i: Int) -> [(object: PlacedObject, rect: CGRect)] {
        guard pages.indices.contains(i) else { return [] }
        let page = pages[i]
        return page.objects.compactMap { o in
            guard o.kind != 1, o.kind != 6, !o.isHidden else { return nil }
            if o.kind == 3 { return (o, textBoxRect(o, group: page.group)) }
            return o.bounds.map { (o, $0) }
        }
    }

    /// The page-number style (record 0x0003; 0 = 1 2 3) and the group whose page is being drawn, for U+0002.
    public private(set) lazy var pageNumberStyle = Int(main.document.records.first(0x0003)?.u16 ?? 0)
    public private(set) lazy var guidesInFront = main.documentPreferences.guidesInFront
    /// Text units drawn as nothing: index fields. View › Show Index Entries flags them instead.
    public private(set) lazy var indexMarkers = IndexEntries.markers(in: units)
    public private(set) lazy var hiddenUnits = Set(indexMarkers.flatMap { Array($0.range) })

    /// Whether a line ending at e breaks a word with a hyphen (as the composer decides it).
    func isHyphenBreak(at e: Int) -> Bool {
        guard e > 0, e < units.count, TextMeasurer.isLatinLetter(units[e - 1]), TextMeasurer.isLatinLetter(units[e]) else { return false }
        return (run(at: e - 1)?.para.hyphenation ?? 0) > 0
    }
    var drawingGroup: Int?
    /// Screen-only drawing options while a page is drawn for the screen (nil in print and export).
    var drawingScreen: ScreenOptions?
    /// Print and export options while a page is drawn for output (nil on screen).
    var drawingOutput: OutputOptions?

    /// What U+0002 (the page number) shows on a group: "#" on a master page, the page's number on a page. In a
    /// file with a section table, Section paragraphs start new numbering sections (SectionNumbering; hypothesis).
    public func pageNumberText(group: Int?) -> String {
        guard let g = group, g >= main.firstPageGroup else { return "#" }
        let n = SectionNumbering.number(page: g, firstPage: main.firstPageGroup, sectionStarts: sectionStartGroups,
                                        table: main.sectionTable, base: (setup.firstPageNumber, pageNumberStyle))
        return Numbering.pageNumber(n.number, style: n.style)
    }

    /// The page groups of the paragraphs whose break is Section (0x7F89 = 5, their own or their style's), in text
    /// order; only for files with a section table (nothing else can number by section).
    public private(set) lazy var sectionStartGroups: [Int] = {
        guard main.sectionTable != nil else { return [] }
        var out: [Int] = []
        var i = 0
        while i < units.count {
            if run(at: i)?.para.startAt == ParagraphBreak.section, let c = caret(at: i), pages.indices.contains(c.page) {
                out.append(pages[c.page].group)
            }
            guard let e = units[i...].firstIndex(of: 0x0D) else { break }
            i = e + 1
        }
        return out
    }()

    /// Copies on a page of master text boxes that have no frames of their own there (title boxes, such as a page
    /// number box): the master's columns are drawn in the copy's place.
    func masterCopyColumns(_ page: PageInfo) -> [(column: PlacedColumn, offset: CGSize)] {
        guard page.group >= main.firstPageGroup else { return [] }
        let own = Set((columnsByGroup[page.group] ?? []).map(\.object))
        var out: [(PlacedColumn, CGSize)] = []
        for o in page.objects where o.kind == 3 && !o.isHidden && !own.contains(o.index) {
            guard let base = main.groups[page.group].objects[o.index].records.first(0x0080)?.u32, base != 0xFFFF_FFFF else { continue }
            let mg = Int(base >> 16), mi = Int(base & 0xFFFF)
            guard mg >= 1, mg < main.firstPageGroup, let mobj = objectsByGroup[mg].flatMap({ mi < $0.count ? $0[mi] : nil }) else { continue }
            let a = textBoxRect(mobj, group: mg), b = textBoxRect(o, group: page.group)
            for col in columnsByGroup[mg] ?? [] where col.object == mi {
                out.append((col, CGSize(width: b.minX - a.minX, height: b.minY - a.minY)))
            }
        }
        return out
    }

    private func placeColumns() {
        objectsByGroup = Dictionary(uniqueKeysWithValues: (0..<main.groups.count).map {
            ($0, main.placedObjects(group: $0))
        })
        for story in main.storedStories {
            for f in story.frames {
                let obj = objectsByGroup[f.group].flatMap { f.object < $0.count ? $0[f.object] : nil }
                var box = textBoxRect(obj, group: f.group)
                if let i = obj?.textInset {     // Format › Inset…
                    box = CGRect(x: box.minX + i.left, y: box.minY + i.top, width: max(1, box.width - i.left - i.right),
                                 height: max(1, box.height - i.top - i.bottom))
                }
                let cols = max(1, obj?.records[0x0305]?.u16.map(Int.init) ?? setup.columns)
                let gutter = obj?.points(0x0306) ?? setup.gutter
                let width = f.width > 0 ? f.width : (box.width - gutter * Double(cols - 1)) / Double(cols)
                // Urdu documents fill columns from the right (hypothesis: column 0 is the rightmost).
                let rtl = runs.first?.para.rightToLeft ?? true
                let index = rtl ? cols - 1 - min(f.column, cols - 1) : min(f.column, cols - 1)
                let x = box.minX + Double(index) * (width + gutter)
                var y = box.minY
                var placed: [PlacedLine] = []
                var boxes: [TableBox] = []
                let height = f.height > 0 ? f.height : box.height
                var overflows = false
                for l in f.lines {
                    // Lines below the column's foot are text no frame holds: not drawn.
                    if y - box.minY + l.height > height + 0.01 && !l.isSpacer { overflows = true; break }
                    if let row = tableRow(l, at: CGPoint(x: x, y: y)) {
                        placed += row.lines; boxes += row.boxes
                    } else {
                        placed.append(PlacedLine(origin: CGPoint(x: x, y: y), line: l, columnWidth: width))
                    }
                    y += l.height
                }
                columnsByGroup[f.group, default: []].append(
                    PlacedColumn(rect: CGRect(x: x, y: box.minY, width: width, height: height),
                                 lines: placed, group: f.group, object: f.object, column: f.column, overflows: overflows,
                                 tables: boxes))
            }
        }
    }

    // MARK: formatting lookups

    public func run(at i: Int) -> TextRun? {
        var lo = 0, hi = runs.count - 1
        while lo <= hi {
            let mid = (lo + hi) / 2
            if runs[mid].range.upperBound <= i { lo = mid + 1 } else if runs[mid].range.lowerBound > i { hi = mid - 1 } else { return runs[mid] }
        }
        return runs.last
    }

    /// RGB of colour list entry i (nil: none or black text).
    public func resolverColour(_ i: Int) -> (r: Double, g: Double, b: Double)? { resolver.colour(i) }

    func cgColour(_ c: CharFormat) -> CGColor {
        if let rgb = resolver.colour(c.colourIndex) { return CGColor(red: rgb.r, green: rgb.g, blue: rgb.b, alpha: 1) }
        return CGColor(red: 0, green: 0, blue: 0, alpha: 1)
    }

    func ctFont(_ c: CharFormat, urdu: Bool) -> CTFont {
        let idx = urdu ? c.urduFont : c.latinFont
        let name = idx >= 0 && idx < fontNames.count ? fontNames[idx] : ""
        return FontMapper.shared.font(for: name, urdu: urdu, size: urdu ? c.size : typeSettings.latinSize(c.size),
                                      bold: c.weight >= 600, italic: c.italic, widthPermille: c.widthPermille)
    }

    /// An attributed string for text units [a, b), with fonts and colours from the formatting runs.
    /// `kashidaBefore`: text positions to put a tatweel before (one entry per tatweel, sorted).
    public func attributed(_ a: Int, _ b: Int, kashidaBefore: [Int] = [], carry startCarry: Double? = nil) -> NSAttributedString {
        let s = NSMutableAttributedString()
        var carry = startCarry
        var i = a, k = 0
        while i < b {
            guard let r = run(at: i) else { break }
            let end = min(b, max(r.range.upperBound, i + 1))
            var piece: [UInt16] = []
            for j in i..<end {
                while k < kashidaBefore.count && kashidaBefore[k] <= j {
                    if kashidaBefore[k] == j { piece.append(Kashida.tatweel) }
                    k += 1
                }
                if units[j] == 0x0001, let mk = markers[j] { piece += Array(mk.utf16) }
                else if units[j] == 0x0002 { piece += Array(pageNumberText(group: drawingGroup).utf16) }
                else if hiddenUnits.contains(j) { piece.append(0x200B) }     // an index field
                else { piece.append(units[j] < 0x20 || units[j] == 0x2028 ? 0x20 : units[j]) }
            }
            let str = String(decoding: piece, as: UTF16.self)
            let urdu = piece.contains(where: isArabicScript)
            var attrs: [NSAttributedString.Key: Any] = [
                NSAttributedString.Key(kCTFontAttributeName as String): ctFont(r.char, urdu: urdu),
                NSAttributedString.Key(kCTForegroundColorAttributeName as String):
                    Emphasis.style(r.char.underline) == Emphasis.reverse ? CGColor(gray: 1, alpha: 1) : cgColour(r.char),
            ]
            if (1...6).contains(r.char.hatch) { attrs[PageRenderer.hatchKey] = r.char.hatch }
            else if r.char.outline || r.char.charOutline { attrs[NSAttributedString.Key(kCTStrokeWidthAttributeName as String)] = 100.0 / 75 }   // InPage: a pen 1/75 of the size
            if let lang = textLanguage(r.char, urdu: urdu) { attrs[NSAttributedString.Key(kCTLanguageAttributeName as String)] = lang }
            // Baseline shift (help: negative up, positive down); InPage leaves Nastaliq text where it is.
            if r.char.baselineShift != 0 {
                let fi = urdu ? r.char.urduFont : r.char.latinFont
                let name = fi >= 0 && fi < fontNames.count ? fontNames[fi] : ""
                let nastaliq = urdu && (FontMapper.isNastaliqName(name) || FontMapper.shared.family(for: name, urdu: true) == FontMapper.nastaliq)
                if !nastaliq { attrs[PageRenderer.baselineShiftKey] = r.char.baselineShift }
            }
            let part = NSMutableAttributedString(string: str, attributes: attrs)
            // Auto Kerning, as the composer measured it.
            let fi = urdu ? r.char.urduFont : r.char.latinFont
            AutoKern.apply(to: part, piece, font: ctFont(r.char, urdu: urdu), char: r.char, urdu: urdu,
                           fontName: fi >= 0 && fi < fontNames.count ? fontNames[fi] : "",
                           on: typeSettings.autoKerning && (calibration?.kerns(font: fi, urdu: urdu) ?? true),
                           carry: &carry)
            // Boxed Styles › Text: half the gap before a boxed run and half after it, as space after the
            // character before it and after its own last one (all after it when it starts the segment).
            if typeSettings.boxGap != 0 && TypeSettings.takesBoxGap(r.char.underline) && part.length > 0 {
                let ascent = urdu ? 0.75 * r.char.size
                    : Double(CTFontGetAscent(ctFont(r.char, urdu: false))) * r.char.size / max(0.01, typeSettings.latinSize(r.char.size))
                let gap = typeSettings.boxGap(ascent: ascent)
                let kern = NSAttributedString.Key(kCTKernAttributeName as String)
                func addKern(_ t: NSMutableAttributedString, _ v: Double) {
                    let at = t.length - 1
                    let old = (t.attribute(kern, at: at, effectiveRange: nil) as? Double) ?? 0
                    t.addAttribute(kern, value: old + v, range: NSRange(location: at, length: 1))
                }
                if s.length > 0 { addKern(s, gap / 2); addKern(part, gap / 2) } else { addKern(part, gap) }
            }
            s.append(part)
            i = end
        }
        return s
    }

    // MARK: drawing

    /// Draws one page into a context whose origin is the page's top-left with y going down.
    /// `output`: for print or export, which leave out objects marked Don't Print (0x7E17).
    public func draw(pageIndex: Int, in ctx: CGContext, showGuides: Bool = true, output: Bool = false,
                     screen: ScreenOptions? = nil, options: OutputOptions = OutputOptions()) {
        let page = pages[pageIndex]
        drawingGroup = page.group
        drawingScreen = output ? nil : screen
        drawingOutput = output ? options : nil
        defer { drawingGroup = nil; drawingScreen = nil; drawingOutput = nil }
        let colours = screen ?? ScreenOptions()
        // The text matrix isn't part of the graphics state: whatever drew before may have left it flipped.
        ctx.textMatrix = .identity
        let only = output ? options.onlyObjects : nil
        // Picked objects alone have no paper behind them (they go onto someone else's page).
        if only == nil {
            ctx.setFillColor(CGColor(gray: 1, alpha: 1))
            ctx.fill(CGRect(origin: .zero, size: pageSize))
        }
        let columns = (columnsByGroup[page.group] ?? []).filter {
            !($0.object < page.objects.count && (page.objects[$0.object].isHidden || output && page.objects[$0.object].doesNotPrint))
                && (only?.contains(ObjectRef(group: $0.group, index: $0.object)) ?? true)
        }
        // Guides: the margin box and the text columns, behind the page's objects or in front of them (Document
        // Preferences › Guides, record 0x0103).
        func drawGuides() {
            ctx.setStrokeColor(colours.marginGuideColour)
            ctx.setLineWidth(0.5)
            ctx.stroke(textBoxRect(nil, group: page.group))
            // User guides: the page's own and its master's, across the whole page.
            ctx.setStrokeColor(colours.userGuideColour)
            ctx.setLineWidth(0.5)
            for g in userGuides(onPage: pageIndex) {
                if g.vertical { ctx.strokeLineSegments(between: [CGPoint(x: g.position, y: 0), CGPoint(x: g.position, y: pageSize.height)]) }
                else { ctx.strokeLineSegments(between: [CGPoint(x: 0, y: g.position), CGPoint(x: pageSize.width, y: g.position)]) }
            }
            ctx.setStrokeColor(colours.columnGuideColour)
            ctx.setLineWidth(0.4)
            for col in columns {
                // A turned text box's columns turn with it.
                if let t = textTurns[col.group << 16 | col.object] {
                    ctx.addPath(CGPath(rect: col.rect, transform: [t]))
                    ctx.strokePath()
                } else { ctx.stroke(col.rect) }
                // Table cells without a border show their box as a guide (it doesn't print).
                ctx.setLineDash(phase: 0, lengths: [2, 2])
                for b in col.tables where b.format.inset == 0 { ctx.stroke(b.rect.insetBy(dx: 0.2, dy: 0.2)) }
                ctx.setLineDash(phase: 0, lengths: [])
            }
        }
        if showGuides && !guidesInFront { drawGuides() }
        defer { if showGuides && guidesInFront { drawGuides() } }
        // Objects back to front: boxes' fills, pictures, borders and lines; then the text over them.
        // Top Most objects, and their own text, come after everything else.
        let shown = page.objects.filter { !$0.isHidden && !(output && $0.doesNotPrint) && (only?.contains($0.ref) ?? true) }
        let topMost = Set(shown.filter(\.isTopMost).map(\.index))
        for o in shown where !topMost.contains(o.index) { drawObject(o, group: page.group, in: ctx, output: output) }
        drawColumns(columns.filter { !topMost.contains($0.object) }, in: ctx)
        // Master title boxes' text, in each copy's place.
        for (col, off) in masterCopyColumns(page) where only == nil {
            ctx.saveGState()
            ctx.translateBy(x: off.width, y: off.height)
            for (k, pl) in col.lines.enumerated() { drawRules(pl, column: col.rect, atTop: k == 0, in: ctx); drawLine(pl, in: ctx); drawInvisibles(pl, in: ctx) }
            ctx.restoreGState()
        }
        if !topMost.isEmpty { drawTopMost(pageIndex: pageIndex, in: ctx, output: output, options: options) }
    }

    /// Draws only a page's Top Most objects and their text, in page coordinates: over the page itself, and over the
    /// facing page of a spread (whose own drawing covers what hangs onto it).
    public func drawTopMost(pageIndex: Int, in ctx: CGContext, output: Bool = false, screen: ScreenOptions? = nil,
                            options: OutputOptions = OutputOptions()) {
        let page = pages[pageIndex]
        let objects = page.objects.filter {
            $0.isTopMost && !$0.isHidden && !(output && $0.doesNotPrint) && (!output || options.onlyObjects?.contains($0.ref) != false)
        }
        guard !objects.isEmpty else { return }
        let previous = drawingGroup, previousScreen = drawingScreen, previousOutput = drawingOutput
        drawingGroup = page.group
        if let screen, !output { drawingScreen = screen }
        if output { drawingOutput = options }
        defer { drawingGroup = previous; drawingScreen = previousScreen; drawingOutput = previousOutput }
        for o in objects { drawObject(o, group: page.group, in: ctx, output: output) }
        let mine = Set(objects.map(\.index))
        drawColumns((columnsByGroup[page.group] ?? []).filter { mine.contains($0.object) }, in: ctx)
    }

    private func drawColumns(_ columns: [PlacedColumn], in ctx: CGContext) {
        for col in columns {
            // A turned text box's text turns with it.
            let turn = textTurns[col.group << 16 | col.object]
            if let turn { ctx.saveGState(); ctx.concatenate(turn) }
            defer { if turn != nil { ctx.restoreGState() } }
            for b in col.tables { drawCellFill(b, in: ctx) }
            for (k, pl) in col.lines.enumerated() {
                drawRules(pl, column: pl.cell ?? col.rect, atTop: k == 0, in: ctx); drawLine(pl, in: ctx); drawInvisibles(pl, in: ctx)
            }
            for b in col.tables { drawCellBorder(b, in: ctx) }
            if col.overflows {
                let mark = CGRect(x: col.rect.minX + 2, y: col.rect.maxY - 9, width: 7, height: 7)
                ctx.setFillColor(CGColor(red: 0.85, green: 0.1, blue: 0.1, alpha: 1))
                ctx.fill(mark)
                ctx.setStrokeColor(CGColor(gray: 1, alpha: 1))
                ctx.setLineWidth(1)
                ctx.strokeLineSegments(between: [CGPoint(x: mark.midX, y: mark.minY + 1.5), CGPoint(x: mark.midX, y: mark.maxY - 1.5),
                                                 CGPoint(x: mark.minX + 1.5, y: mark.midY), CGPoint(x: mark.maxX - 1.5, y: mark.midY)])
            }
        }
    }

    /// The text position (UTF-16 units) of the line under a point on a page, in page coordinates.
    public func textPosition(page pageIndex: Int, at p: CGPoint) -> Int? {
        guard pages.indices.contains(pageIndex) else { return nil }
        let cols = columnsByGroup[pages[pageIndex].group] ?? []
        guard let col = cols.first(where: { $0.rect.insetBy(dx: -4, dy: -4).contains(p) }) else { return nil }
        let text = col.lines.filter { !$0.line.isSpacer || $0.line.textLength > 0 }
        if let hit = text.first(where: { p.y >= $0.origin.y && p.y < $0.origin.y + $0.line.height }) {
            return hit.line.textStart
        }
        return (p.y < col.rect.midY ? text.first : text.last)?.line.textStart
    }

    /// How one stored segment is drawn: its text, shaped line and placement on the page. Drawing, the caret,
    /// clicks and selection all use this, so they always agree.
    public struct SegmentLayout {
        /// Text units drawn (the segment less trailing control characters).
        public var range: Range<Int>
        public var line: CTLine
        /// Page x of the shaped line's origin, and its horizontal scale.
        public var x: Double, scaleX: Double
        public var baselineY: Double
        /// The stored segment's edges on the page.
        public var left: Double, right: Double
        /// A bullet or number marker: one text unit drawn as several characters.
        public var isMarker = false
        /// Kashidas drawn: the text position each one stands before, sorted. String indexes in `line` are shifted by
        /// them.
        public var kashidas: [Int] = []
        /// Auto Kerning's glyph positions, when the segment is kerned (drawn instead of `line`).
        public var kerned: KernedLine?

        /// The index in the drawn string of text unit i (after the kashidas before it).
        func stringIndex(_ i: Int) -> Int {
            let i = max(range.lowerBound, min(i, range.upperBound))
            return i - range.lowerBound + kashidas.filter { $0 <= i }.count
        }

        /// The text unit at string index k (a kashida counts as the letter after it).
        func unitIndex(_ k: Int) -> Int {
            var n = 0
            for (t, p) in kashidas.enumerated() where p - range.lowerBound + t < k { n = t + 1 }
            return min(range.upperBound, range.lowerBound + max(0, k - n))
        }

        /// Page x of the caret before text unit i (i may equal range.upperBound).
        public func offset(_ i: Int) -> Double {
            if isMarker {
                let w = CTLineGetTypographicBounds(line, nil, nil, nil) * scaleX
                let after = i > range.lowerBound
                return x + (after != rtlMarker ? w : 0)
            }
            if let kerned { return x + kerned.offset(stringIndex(i)) * scaleX }
            return x + Double(CTLineGetOffsetForStringIndex(line, stringIndex(i), nil)) * scaleX
        }

        /// The text unit nearest page x.
        /// A marker in a right-to-left paragraph: the caret before it is at its right edge.
        public var rtlMarker = false

        public func index(at px: Double) -> Int {
            if isMarker {
                let w = CTLineGetTypographicBounds(line, nil, nil, nil) * scaleX
                return (px > x + w / 2) != rtlMarker ? range.upperBound : range.lowerBound
            }
            if let kerned {
                return unitIndex(kerned.index(at: (px - x) / max(0.01, scaleX), count: stringIndex(range.upperBound)))
            }
            let k = CTLineGetStringIndexForPosition(line, CGPoint(x: (px - x) / max(0.01, scaleX), y: 0))
            return k == kCFNotFound ? range.lowerBound : unitIndex(k)
        }
    }

    public func layouts(_ pl: PlacedLine) -> [SegmentLayout] {
        let l = pl.line
        var out: [SegmentLayout] = []
        for seg in l.segments {
            // Paragraph marks, tabs and inline objects draw no text.
            if seg.kind == 0x7F03 || seg.kind == 0x7F00 || seg.kind == 0x7F02 { continue }
            let a = l.textStart + seg.start / 2, b = min(units.count, l.textStart + seg.end / 2)
            guard a < b else { continue }
            var end = b
            while end > a && (units[end - 1] == 0x0D || (units[end - 1] < 0x20 && units[end - 1] != 0x0002 && markers[end - 1] == nil)) { end -= 1 }
            guard a < end else { continue }
            // Stored kashidas (offset 18) are drawn as tatweels at our places, in a font that takes them.
            var tatweels: [Int] = []
            if seg.kind == SegmentKind.rtl && seg.kashidas > 0, let r = run(at: a), let unit = Kashida.unit(ctFont(r.char, urdu: true)) {
                tatweels = Kashida.insertions(units, a, end, count: Int(seg.kashidas), settings: kashidaSettings,
                                              tatweels: unit.tatweels)
            }
            // Auto Kerning starts from the carry stored by the Urdu segment just before this one.
            let before = l.segments.first { $0.end == seg.start && $0.kind == SegmentKind.rtl && $0.end > $0.start }
            var text = attributed(a, end, kashidaBefore: tatweels, carry: before.flatMap { AutoKern.carry(stored: $0.carry) })
            // A word broken at the line's end shows its hyphen.
            if end == l.textStart + l.textLength, end == b, isHyphenBreak(at: end), text.length > 0 {
                let t = NSMutableAttributedString(attributedString: text)
                t.append(NSAttributedString(string: "-", attributes: text.attributes(at: text.length - 1, effectiveRange: nil)))
                text = t
            }
            var ctLine = CTLineCreateWithAttributedString(text)
            let box = seg.right - seg.left
            var kerned = KernedLine(ctLine, text)
            let kern = kerned?.total ?? 0
            let natural = CTLineGetTypographicBounds(ctLine, nil, nil, nil) + kern
            let rtl = units[a..<end].contains(where: isArabicScript)
            var x = pl.origin.x + seg.left, scaleX = 1.0
            if seg.justification > 0 && box > natural, let j = CTLineCreateJustifiedLine(ctLine, 1.0, box - kern) {
                ctLine = j
                if kerned != nil { kerned = KernedLine(j, text) }
            } else if box > 0 && (natural > box * 1.01 || (!tatweels.isEmpty && natural > box)) {
                scaleX = box / natural            // our font is wider than InPage's: keep InPage's line
            } else if rtl {
                x = pl.origin.x + seg.right - natural
            }
            var layout = SegmentLayout(range: a..<end, line: ctLine, x: x, scaleX: scaleX,
                                       baselineY: pl.origin.y + l.baseline,
                                       left: pl.origin.x + seg.left, right: pl.origin.x + seg.right)
            layout.kashidas = tatweels
            layout.kerned = kerned
            if end - a == 1 && units[a] == 0x0001 && markers[a] != nil {
                layout.isMarker = true
                layout.rtlMarker = run(at: a)?.para.rightToLeft ?? true
                if layout.rtlMarker { layout.x = pl.origin.x + seg.right - min(natural, box > 0 ? box : natural) }
            }
            out.append(layout)
        }
        return out
    }

    /// Points a run of drawn text moves down (negative: up), from its baseline shift.
    public static let baselineShiftKey = NSAttributedString.Key("InpBaselineShift")

    /// Draws a line run by run, each moved by its baseline shift.
    static func drawShifted(_ line: CTLine, in ctx: CGContext, curves: Bool = false) {
        for run in CTLineGetGlyphRuns(line) as? [CTRun] ?? [] {
            let attrs = CTRunGetAttributes(run) as NSDictionary
            let shift = attrs[baselineShiftKey.rawValue] as? Double ?? 0
            ctx.saveGState()
            ctx.translateBy(x: 0, y: -shift)
            if let style = attrs[hatchKey.rawValue] as? Int, let font = attrs[kCTFontAttributeName as String] {
                let n = CTRunGetGlyphCount(run)
                var pts = [CGPoint](repeating: .zero, count: n)
                CTRunGetPositions(run, CFRange(location: 0, length: 0), &pts)
                let colour = attrs[kCTForegroundColorAttributeName as String].map { $0 as! CGColor } ?? CGColor(gray: 0, alpha: 1)
                var glyphs = [CGGlyph](repeating: 0, count: n)
                CTRunGetGlyphs(run, CFRange(location: 0, length: 0), &glyphs)
                let path = curves ? glyphPath(font as! CTFont, glyphs, pts, in: ctx, matrix: CTRunGetTextMatrix(run)) : nil
                drawHatched(style, font: font as! CTFont, positions: pts, colour: colour, in: ctx, path: path) {
                    CTRunDraw(run, ctx, CFRange(location: 0, length: 0))
                }
            } else {
                drawRun(run, in: ctx, curves: curves)
            }
            ctx.restoreGState()
        }
    }

    /// A run with a hatch (0x7F0D 1–6).
    public static let hatchKey = NSAttributedString.Key("InpHatch")

    /// Hatched text: the glyphs, drawn by `glyphs` in text space (y up), are filled with hatch lines in the text
    /// colour, then outlined with a stroke 1/75 of the font size wide. Our hatch lines are 1/8 of the size apart,
    /// so they show at any size (InPage's are 8 device pixels).
    public static func drawHatched(_ style: Int, font: CTFont, positions: [CGPoint], colour: CGColor, in ctx: CGContext,
                                   path: CGPath? = nil, glyphs: () -> Void) {
        let size = Double(CTFontGetSize(font))
        let xs = positions.map(\.x)
        let box = CGRect(x: (xs.min() ?? 0) - size, y: -size, width: (xs.max() ?? 0) - (xs.min() ?? 0) + 3 * size,
                         height: 3 * size)
        ctx.saveGState()
        // Text as curves passes the glyphs' outlines instead.
        if let path { ctx.addPath(path); ctx.clip() } else { ctx.setTextDrawingMode(.clip); glyphs() }
        // Text space has y going up: the two diagonals swap.
        let flipped = style == 3 ? 4 : style == 4 ? 3 : style
        hatch(flipped, in: box, step: max(0.75, size / 8), lineWidth: max(0.2, size / 75),
                            colour: colour, ctx: ctx)
        ctx.restoreGState()
        ctx.saveGState()
        ctx.setTextDrawingMode(.stroke)
        ctx.setStrokeColor(colour)
        ctx.setLineWidth(size / 75)
        if let path { ctx.addPath(path); ctx.strokePath() } else { glyphs() }
        ctx.restoreGState()
    }

    func drawLine(_ pl: PlacedLine, in ctx: CGContext) {
        drawLeaders(pl, in: ctx)
        for s in layouts(pl) {
            if isGreeked(s) { drawGreeked(s, in: ctx); continue }
            drawEmphasis(s, in: ctx, behindText: true)
            defer { drawEmphasis(s, in: ctx, behindText: false) }
            ctx.saveGState()
            ctx.translateBy(x: s.x, y: s.baselineY)
            ctx.scaleBy(x: s.scaleX, y: -1)
            ctx.textPosition = .zero
            let curves = drawingOutput?.textAsCurves == true
            if let k = s.kerned { k.draw(in: ctx, curves: curves) } else { PageRenderer.drawShifted(s.line, in: ctx, curves: curves) }
            ctx.restoreGState()
            if drawingOutput?.searchableText == true { drawSearchableText(s, in: ctx) }
        }
    }

    /// Paragraph rules: above a paragraph's first line, inside the room it adds (just above the text, below the space
    /// before), and below its last line (just below the text, above the space after). Extent 1 runs across the column
    /// within the paragraph's indents; extent 2 only as far as the line's text. Drawn in the rule's own line style
    /// and colours (RulePainter).
    func drawRules(_ pl: PlacedLine, column: CGRect, atTop: Bool, in ctx: CGContext) {
        let l = pl.line
        guard l.textLength > 0, let r = run(at: l.textStart) else { return }
        let p = r.para
        let start = l.textStart, end = l.textStart + l.textLength
        let first = start == 0 || units[start - 1] == 0x0D
        let last = end > 0 && end <= units.count && units[end - 1] == 0x0D
        let above = first && p.ruleAbove.isDrawn, below = last && p.ruleBelow.isDrawn
        guard above || below else { return }
        func span(_ rule: RuleFormat) -> (Double, Double) {
            if rule.extent == RuleFormat.toText {
                let text = l.segments.filter { $0.kind != 0x7F03 && $0.right > $0.left }
                if let a = text.map(\.left).min(), let b = text.map(\.right).max() {
                    return (pl.origin.x + a, pl.origin.x + b)
                }
            }
            return (column.minX + (p.rightToLeft ? p.endIndent : p.startIndent),
                    column.maxX - (p.rightToLeft ? p.startIndent : p.endIndent))
        }
        func colour(_ i: Int) -> CGColor? {
            resolver.colour(i).map { CGColor(red: $0.r, green: $0.g, blue: $0.b, alpha: 1) }
        }
        func draw(_ rule: RuleFormat, top: Double) {
            let (x0, x1) = span(rule)
            RulePainter.draw(style: rule.style, from: x0, to: x1, top: top, width: rule.width,
                             colour: colour(rule.colour) ?? cgColour(r.char),
                             background: rule.background == 0 ? nil : colour(rule.background), in: ctx)
        }
        if above {
            let before = atTop && !p.spaceBeforeAtTop ? 0 : p.spaceBefore
            draw(p.ruleAbove, top: pl.origin.y + before)
        }
        if below {
            draw(p.ruleBelow, top: pl.origin.y + l.height - p.spaceAfter - p.ruleBelow.width)
        }
    }

    /// Tab leaders: the stop's leader (up to four characters) repeated across the tab's room as a whole, ending at
    /// the room's right edge, in the colour of the text before the tab. How InPage repeats a leader of several
    /// characters wasn't traced; ours repeats the whole string and leaves any part that doesn't fit empty.
    func drawLeaders(_ pl: PlacedLine, in ctx: CGContext) {
        let l = pl.line
        for seg in l.segments where seg.kind == 0x7F00 && seg.count > 0 && seg.right - seg.left > 2 {
            let i = l.textStart + seg.start / 2
            guard let r = run(at: i), r.para.tabs.indices.contains(Int(seg.count) - 1) else { continue }
            let leader = r.para.tabs[Int(seg.count) - 1].leader
            guard TabLeader.draws(leader) else { continue }
            // An Urdu leader (such as ۔) in the Urdu font, others in the Latin one.
            let font = ctFont(r.char, urdu: leader.unicodeScalars.contains { (0x0600...0x06FF).contains($0.value) || $0.value >= 0xFB50 && $0.value <= 0xFEFF })
            let one = NSAttributedString(string: leader, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): cgColour(r.char)])
            let unit = CTLineGetTypographicBounds(CTLineCreateWithAttributedString(one), nil, nil, nil)
            let x0 = pl.origin.x + seg.left + 1, x1 = pl.origin.x + seg.right - 1
            guard unit > 0.1, x1 > x0 + unit else { continue }
            let n = Int(((x1 - x0) / unit).rounded(.down))
            let text = NSAttributedString(string: String(repeating: leader, count: n),
                                          attributes: one.attributes(at: 0, effectiveRange: nil))
            ctx.saveGState()
            ctx.translateBy(x: x1 - Double(n) * unit, y: pl.origin.y + l.baseline)
            ctx.scaleBy(x: 1, y: -1)
            ctx.textPosition = .zero
            let leaderLine = CTLineCreateWithAttributedString(text)
            if drawingOutput?.textAsCurves == true { PageRenderer.drawShifted(leaderLine, in: ctx, curves: true) }
            else { CTLineDraw(leaderLine, ctx) }
            ctx.restoreGState()
        }
    }

    /// Emphasis styles of 0x7F04. 1 = single underline is seen; the others come from InPage 4.1's Character dialog,
    /// which lists None, Single, Double, Overline, Box, Pattern, Reverse and stores 0, 1, 2, 7, 3, 4, 5 (not yet
    /// checked on Windows). 4.1 also adds 8 to a word its spell checker marks, so only the low three bits are a style.
    public enum Emphasis {
        public static let single = 1, double = 2, box = 3, pattern = 4, reverse = 5, overline = 7
        /// The list as InPage shows it, with the value each entry stores.
        public static let names = ["None", "Single Underline", "Double Underline", "Overline", "Box", "Pattern",
                                   "Reverse"]
        public static let values = [0, single, double, overline, box, pattern, reverse]
        /// The style part of a stored value.
        public static func style(_ stored: Int) -> Int { stored & 7 }
    }

    /// Lines, boxes and the reverse background for the runs of a segment that carry an emphasis style.
    func drawEmphasis(_ s: SegmentLayout, in ctx: CGContext, behindText: Bool) {
        var i = s.range.lowerBound
        while i < s.range.upperBound {
            guard let r = run(at: i) else { return }
            let end = min(s.range.upperBound, max(r.range.upperBound, i + 1))
            defer { i = end }
            let e = Emphasis.style(r.char.underline)
            guard e != 0, (e == Emphasis.reverse || e == Emphasis.pattern) == behindText else { continue }
            let x0 = min(s.offset(i), s.offset(end)), x1 = max(s.offset(i), s.offset(end))
            let size = r.char.size, y = s.baselineY, g = emphasisGeometry
            // Typographic Preferences (help): the underline sits Shift below the baseline and is Width thick; a box
            // reaches Above over the letters' top and Below under their bottom; all as fractions of the font size.
            // The letters' top and bottom are ours: 0.85 and 0.15 of the size from the baseline.
            let weight = max(0.5, size * g.underlineWidth), under = y + size * g.underlineShift
            let top = y - size * (0.85 + g.boxAbove), bottom = y + size * (0.15 + g.boxBelow)
            ctx.saveGState()
            ctx.setStrokeColor(cgColour(r.char)); ctx.setFillColor(cgColour(r.char))
            ctx.setLineWidth(weight)
            switch e {
            case Emphasis.single:
                ctx.strokeLineSegments(between: [CGPoint(x: x0, y: under), CGPoint(x: x1, y: under)])
            case Emphasis.double:
                ctx.strokeLineSegments(between: [CGPoint(x: x0, y: under), CGPoint(x: x1, y: under),
                                                 CGPoint(x: x0, y: under + 2.5 * weight),
                                                 CGPoint(x: x1, y: under + 2.5 * weight)])
            case Emphasis.overline:
                ctx.strokeLineSegments(between: [CGPoint(x: x0, y: top), CGPoint(x: x1, y: top)])
            case Emphasis.box:
                ctx.setLineWidth(max(0.5, size * 0.05))
                ctx.stroke(CGRect(x: x0 - 1, y: top, width: x1 - x0 + 2, height: bottom - top))
            case Emphasis.reverse:
                ctx.setFillColor(CGColor(gray: 0, alpha: 1))
                ctx.fill(CGRect(x: x0, y: top, width: x1 - x0, height: bottom - top))
            case Emphasis.pattern:
                ctx.setFillColor(CGColor(gray: 0.8, alpha: 1))
                ctx.fill(CGRect(x: x0, y: top, width: x1 - x0, height: bottom - top))
            default: break
            }
            ctx.restoreGState()
        }
    }

    /// A picture frame's picture (InPage's rule). Bitmaps sit at their recorded size, offset, rotation and
    /// mirroring; metafiles fill the whole frame (InPage plays them into the frame and applies none of those).
    /// The frame's shape clips them.
    func drawPicture(_ o: PlacedObject, in ctx: CGContext, offsets: (across: Double, down: Double)? = nil) {
        guard let f = o.frame, !o.frameOnly, let name = o.pictureName else { return }
        let rect = CGRect(x: f.x, y: f.y, width: f.width, height: f.height)
        // Print Without Images: the box prints, its picture doesn't.
        if drawingOutput?.withoutImages == true { return }
        // Greek Pictures: a grey box on screen, the picture isn't read.
        if drawingScreen?.greekPictures == true {
            ctx.saveGState()
            ctx.addPath(shapePath(o, rect: rect))
            ctx.setFillColor(CGColor(gray: 0.78, alpha: 1))
            ctx.fillPath()
            ctx.restoreGState()
            return
        }
        guard let pic = picture(named: name, whiteTransparent: o.records[0x0507].map { ($0.u16 ?? 0) != 0 } ?? false,
                                brightness: o.pictureBrightness, contrast: o.pictureContrast) else {
            // A picture we can't read: a placeholder, so the user sees something is there.
            ctx.setFillColor(CGColor(gray: 0.93, alpha: 1))
            ctx.fill(rect)
            ctx.setStrokeColor(CGColor(gray: 0.7, alpha: 1))
            ctx.stroke(rect)
            return
        }
        ctx.saveGState()
        ctx.addPath(shapePath(o, rect: rect))
        ctx.clip()
        if case .metafile = pic {
            pic.draw(in: ctx, rect: rect)
        } else {
            var b = o.pictureBox(rightToLeft: setup.rightToLeft).map { CGRect(x: $0.x, y: $0.y, width: $0.width, height: $0.height) } ?? rect
            // A picture being dragged inside its box is drawn at the offsets it has reached.
            if let offsets {
                b.origin.x = setup.rightToLeft ? f.x + f.width - offsets.across - b.width : f.x + offsets.across
                b.origin.y = f.y + offsets.down
            }
            let mirror = o.pictureMirror, angle = o.pictureRotation
            if mirror.across || mirror.down || angle != 0 {
                ctx.translateBy(x: b.midX, y: b.midY)
                if angle != 0 { ctx.rotate(by: -angle * .pi / 180) }
                ctx.scaleBy(x: mirror.across ? -1 : 1, y: mirror.down ? -1 : 1)
                ctx.translateBy(x: -b.midX, y: -b.midY)
            }
            pic.draw(in: ctx, rect: b)
        }
        ctx.restoreGState()
    }

    /// A picture part ("*" in front of the name is dropped): an image macOS reads, a bare DIB, or a WMF.
    public func picture(named name: String, whiteTransparent: Bool = false, brightness: Double = 0, contrast: Double = 0) -> PictureData? {
        if brightness != 0 || contrast != 0 {
            let key = "\u{2}\(brightness),\(contrast),\(whiteTransparent)" + name
            if let c = pictureCache[key] { return c }
            guard let plain = picture(named: name) else { return nil }
            let adjusted = plain.adjusted(brightness: brightness, contrast: contrast)
            let pic = whiteTransparent ? adjusted.whiteTransparent : adjusted
            pictureCache[key] = pic
            return pic
        }
        if whiteTransparent {
            if let c = pictureCache["\u{1}" + name] { return c }
            guard let pic = picture(named: name)?.whiteTransparent else { return nil }
            pictureCache["\u{1}" + name] = pic
            return pic
        }
        if let c = pictureCache[name] { return c }
        let part = name.hasPrefix("*") ? String(name.dropFirst()) : name
        guard let bytes = container[part], let pic = PictureData.read(bytes) else { return nil }
        pictureCache[name] = pic
        return pic
    }
}

/// Where underlines and boxes go (Typographic Preferences › Underlines and Boxed Styles), as fractions of the font
/// size. Stored in tenths of a percent.
public struct EmphasisGeometry: Equatable {
    public var underlineShift: Double, underlineWidth: Double, boxAbove: Double, boxBelow: Double

    public init(_ t: Typography) {
        underlineShift = Double(t[0x0207]) / 1000; underlineWidth = Double(t[0x0208]) / 1000
        boxAbove = Double(t[0x0203]) / 1000; boxBelow = Double(t[0x0204]) / 1000
    }
}
