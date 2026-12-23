import Foundation

/// The choices of the New Document dialog. Lengths in points.
public struct NewDocumentSettings: Codable, Equatable {
    public var width: Double = 595.2755
    public var height: Double = 841.8895
    public var pages = 1
    /// Left/right margins, or inside/outside when the document is double sided.
    public var marginLeft: Double = 36, marginRight: Double = 36, marginTop: Double = 36, marginBottom: Double = 36
    public var rightToLeft = true
    public var columns = 1
    public var gutter: Double = 12
    public var automaticTextBox = true
    public var doubleSided = false
    public var facingPages = false

    public init() {}

    /// Missing keys keep their defaults (settings saved by an older version, or partial debug input).
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = NewDocumentSettings()
        width = try c.decodeIfPresent(Double.self, forKey: .width) ?? d.width
        height = try c.decodeIfPresent(Double.self, forKey: .height) ?? d.height
        pages = try c.decodeIfPresent(Int.self, forKey: .pages) ?? d.pages
        marginLeft = try c.decodeIfPresent(Double.self, forKey: .marginLeft) ?? d.marginLeft
        marginRight = try c.decodeIfPresent(Double.self, forKey: .marginRight) ?? d.marginRight
        marginTop = try c.decodeIfPresent(Double.self, forKey: .marginTop) ?? d.marginTop
        marginBottom = try c.decodeIfPresent(Double.self, forKey: .marginBottom) ?? d.marginBottom
        rightToLeft = try c.decodeIfPresent(Bool.self, forKey: .rightToLeft) ?? d.rightToLeft
        columns = try c.decodeIfPresent(Int.self, forKey: .columns) ?? d.columns
        gutter = try c.decodeIfPresent(Double.self, forKey: .gutter) ?? d.gutter
        automaticTextBox = try c.decodeIfPresent(Bool.self, forKey: .automaticTextBox) ?? d.automaticTextBox
        doubleSided = try c.decodeIfPresent(Bool.self, forKey: .doubleSided) ?? d.doubleSided
        facingPages = try c.decodeIfPresent(Bool.self, forKey: .facingPages) ?? d.facingPages
    }

    public var landscape: Bool { width > height }

    /// The page presets of InPage's dialog, with their standard sizes in points (portrait).
    public static let presets: [(name: String, width: Double, height: Double)] = [
        ("Letter", 612, 792), ("Legal", 612, 1008), ("Statement", 396, 612), ("A4", 595.2755, 841.8895),
        ("Tabloid", 792, 1224), ("Executive", 522, 756), ("A2", 1190.5512, 1683.7795), ("A3", 841.8898, 1190.5512),
        ("A5", 419.5276, 595.2755), ("B4", 728.5039, 1031.8110), ("B5", 515.9055, 728.5039), ("Folio", 612, 936),
        ("Quarto", 609.4488, 779.5276),
    ]

    /// The preset these sizes match in either orientation (nil = Custom).
    public var preset: Int? {
        let a = min(width, height), b = max(width, height)
        return Self.presets.firstIndex { abs($0.width - a) < 0.5 && abs($0.height - b) < 0.5 }
    }

    /// What can't be made: a message for the dialog, or nil.
    public var problem: String? {
        if width < 72 || height < 72 || width > 3456 || height > 3456 { return "pageSize" }
        if pages < 1 || pages > 999 { return "pages" }
        if columns < 1 || columns > 20 { return "columns" }
        let textW = width - marginLeft - marginRight - gutter * Double(columns - 1)
        if marginLeft < 0 || marginRight < 0 || marginTop < 0 || marginBottom < 0 || gutter < 0 { return "negative" }
        if textW / Double(columns) < 12 || height - marginTop - marginBottom < 12 { return "margins" }
        return nil
    }
}

/// Builds a blank document the way InPage's File › New does: a pasteboard, one master page (two when double sided),
/// one group per page, margin and column guides, and with Automatic Text Box a master text box with a copy on every
/// page, holding an empty master story and an empty page story.
public enum NewDocument {
    // Default record values, as every InPage 3 sample holds them (InPage's built-in defaults).
    static let documentDefaults = "0000=;0001=0400;0002=0200;0003=0000;0080=01000000;0100=4a2c0000;0101=9600ff3f;0102=a4290200;0103=0100;0104=0100;0105=0600;0106=972a1200;0107=43b11900;0108=40190100;0109=40190100;010a=40190100;010b=40190100;010c=0000;010d=0100;010e=01000000;010f=0000;0110=0000;0111=0100;0112=e803;0113=0100;0114=00000000;0115=00000000;0305=0100;0306=c05d0000;7e04=0000;7e05=d0070000;7e06=0200;7e07=0000;7e0d=0000;7e0e=0100;7e0f=0000;7e10=0100;7e11=a00f0000;7e12=d0070000;7e13=a00f0000;7e14=d0070000;7e15=0000;7e17=0000;7e18=0000;7e19=0000;7e1a=00000000"
    /// Style 0 ("Normal"); its two rule records (0x7F9A, 0x7F9B) are added from the document's own records.
    static let normalDefaults = "0200=0200;0201=0100;0202=0000;0203=6400;0204=9600;0206=4600;0207=9001;0208=4600;0209=0a00;020a=0a00;020b=0c00;020c=0e00;020d=1000;020e=1200;020f=1400;0210=1600;0211=0a00;0212=0000;0213=0100;0216=b400;0217=0100;0218=fa00;0219=0000;021a=0000;021b=0100;021c=0000;021d=0100;021e=c800;021f=ffff;0220=ee02;0221=fa00;7f00=c05d0000;7f01=e803;7f02=9001;7f03=0000;7f04=0000;7f05=00000000;7f06=0000ff3f;7f07=0200;7f08=0000;7f09=0000;7f0a=0000;7f0b=e803;7f0c=0000;7f0d=0000;7f0e=0000;7f20=0000;7f21=d0070000;7f22=0000;7f23=e803;7f24=0200;7f25=e803;7f42=0000;7f43=0000;7f44=0300;7f45=0200;7f48=00000000;7f49=fa00;7f4a=0000;7f80=0100;7f81=00000000;7f82=00000000;7f83=00000000;7f84=0100;7f85=0100;7f86=0100;7f87=0000;7f88=0000;7f89=0000;7f8a=00000000;7f8b=00000000;7f8c=2003;7f8d=40190100;7f8e=00000000;7f8f=00000000;7f90=0000;7f91=0000;7f92=0100;7f93=ff7fff3f000000000000000000000000;7f94=0100;7f95=fa00;7f96=f401;7f97=0000;7f98=0000;7f99=0000;7f9c=0100;7f9d=0300;7f9e=0000;7fe1=0000;7fe2=00000000;7fe3=401f0000;7fe5=00000000;7fe7=0100"
    /// The line settings inside each rule record, after the page-setup copy.
    static let ruleLine = "7e04=0000;7e05=d0070000;7e06=0200;7e07=0100;7e0d=0000;7e0e=0000;7e0f=0000;7e10=0100;7e11=a00f0000;7e12=d0070000;7e13=a00f0000;7e14=d0070000;7e15=0100;7e17=0000;7e18=0000;7e19=0000;7e1a=00000000;7f41=04000000fcff"
    /// The four other styles of a new document: name, size, weight, alignment, first-line indent.
    static let otherStyles: [(name: String, size: Double, weight: UInt16, alignment: UInt16, firstIndent: Int32)] = [
        ("Heading", 24, 700, 2, 0), ("Sub-Heading", 18, 700, 3, 0),
        ("Nastaliq-Text", 14, 400, 3, 71_999), ("Naskh-Text", 14, 400, 3, 71_999),
    ]
    static let fonts = ["Noori Nastaliq", "Arial Unicode MS"]

    static func parse(_ table: String) -> [Record] {
        table.split(separator: ";").map { item in
            let kv = item.split(separator: "=", omittingEmptySubsequences: false)
            let hex = Array(kv[1])
            let value = stride(from: 0, to: hex.count, by: 2).map { UInt8(String(hex[$0..<$0 + 2]), radix: 16)! }
            return Record(code: UInt16(kv[0], radix: 16)!, value: value)
        }
    }

    static func units(_ pt: Double) -> UInt32 { UInt32(bitPattern: Int32((pt * unitsPerPoint).rounded())) }

    static func set(_ recs: inout [Record], _ r: Record) {
        if let i = recs.firstIndex(where: { $0.code == r.code }) { recs[i] = r } else { recs.append(r) }
    }

    /// The document object's records for these settings.
    static func documentRecords(_ s: NewDocumentSettings) -> [Record] {
        var r = parse(documentDefaults)
        set(&r, Record(code: 0x0105, u16: UInt16(s.preset ?? NewDocumentSettings.presets.count)))
        set(&r, Record(code: 0x0106, u32: units(s.width)))
        set(&r, Record(code: 0x0107, u32: units(s.height)))
        set(&r, Record(code: 0x0108, u32: units(s.marginLeft)))
        set(&r, Record(code: 0x0109, u32: units(s.marginTop)))
        set(&r, Record(code: 0x010A, u32: units(s.marginRight)))
        set(&r, Record(code: 0x010B, u32: units(s.marginBottom)))
        set(&r, Record(code: 0x010C, u16: s.doubleSided ? 1 : 0))
        set(&r, Record(code: 0x010D, u16: UInt16(s.pages)))
        set(&r, Record(code: 0x010E, u32: s.automaticTextBox ? 1 : 0))
        set(&r, Record(code: 0x010F, u16: s.doubleSided && s.facingPages ? 1 : 0))
        set(&r, Record(code: 0x0110, u16: s.landscape ? 1 : 0))
        set(&r, Record(code: 0x0111, u16: s.rightToLeft ? 1 : 0))
        set(&r, Record(code: 0x0305, u16: UInt16(s.columns)))
        set(&r, Record(code: 0x0306, u32: units(s.gutter)))
        return r
    }

    static func styles(_ s: NewDocumentSettings) -> [RecordList] {
        var normal = parse(normalDefaults)
        set(&normal, Record(code: 0x7F80, u16: s.rightToLeft ? 1 : 0))   // right-aligned Urdu, left-aligned Latin
        set(&normal, Record(code: 0x7F92, u16: s.rightToLeft ? 1 : 0))
        // Each rule record wraps the program's default page setup (not this document's: seen in every sample) and
        // the line's settings.
        let inner = parse(documentDefaults).filter { $0.code != 0x0000 && $0.code != 0x0080 && $0.code >> 8 != 0x7E } + parse(ruleLine)
        let rules = [UInt16(0x7F9A), 0x7F9B].flatMap { code in
            inner.map { Record(code: code, value: [UInt8($0.code & 0xFF), UInt8($0.code >> 8)] + $0.value) }
        }
        normal.append(contentsOf: rules)
        normal.sort { $0.code < $1.code }          // the order seen: by code, rules after 0x7F99
        normal.insert(MainPart.nameRecord("Normal"), at: normal.firstIndex { $0.code == 0x7FE7 } ?? normal.count)
        var out = [RecordList](repeating: .empty, count: 100)
        out[0] = .style(key: 0, slot: 0, body: normal)
        for (k, st) in otherStyles.enumerated() {
            var body = [Record(code: 0x0080, u32: 0),
                        Record(code: 0x7F00, u32: units(st.size)), Record(code: 0x7F02, u16: st.weight),
                        Record(code: 0x7F07, u16: 2), Record(code: 0x7F80, u16: st.alignment)]
            if st.firstIndent != 0 { body.append(Record(code: 0x7F83, u32: UInt32(bitPattern: st.firstIndent))) }
            body.append(MainPart.nameRecord(st.name))
            out[k + 1] = .style(key: 0, slot: UInt16(k + 1), body: body)
        }
        return out
    }

    static func le16(_ v: Int) -> [UInt8] { [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF)] }

    /// A list A entry for one column of a text box (the fields seen in every InPage 3 sample).
    static func frameBody(height: UInt32, width: UInt32, object: Int, group: Int, master: Bool, column: Int) -> [UInt8] {
        var b = [UInt8](repeating: 0, count: 50)
        b.put32(height, at: 0); b.put32(width, at: 4)
        b.put16(UInt16(object), at: 16); b.put16(UInt16(group), at: 18)
        b.put16(1, at: 22); b.put16(master ? 0 : 1, at: 24); b.put16(master ? 1 : 0, at: 26)
        b.put16(UInt16(column), at: 32); b.put16(1000, at: 40)
        return b
    }

    public static func make(_ s: NewDocumentSettings) -> InpFile {
        let docRecs = documentRecords(s)
        let masters = s.doubleSided ? 2 : 1
        let firstPage = masters + 1
        let columns = max(1, s.columns)
        var serial = 0                      // the running object number (0x0082)
        var handle: UInt32 = 0x100          // in-memory handle numbers InPage stores (0x0301, 0x0302, 0x0308)
        func next() -> UInt32 { handle += 1; return handle }

        // InPage stores each group's left and right margins swapped when the group would be a left-hand page
        // (by group parity and direction), whether or not the document is double sided. Layout works the
        // mirroring out again from the document's margins, and only for double-sided documents.
        func edges(_ g: Int) -> (left: Double, right: Double) {
            PageSetup.isLeftHand(group: g, rightToLeft: s.rightToLeft) ? (s.marginRight, s.marginLeft)
                                                                       : (s.marginLeft, s.marginRight)
        }
        func pageObject(group: Int, master: Int?) -> DocObject {
            let e = edges(group)
            var r = [Record(code: 0x0080, u32: 0xFFFF_FFFF), Record(code: 0x0082, u32: UInt32(serial)),
                     Record(code: 0x7C03, u32: units(e.left)), Record(code: 0x7C04, u32: units(s.marginTop)),
                     Record(code: 0x7C05, u32: units(e.right)), Record(code: 0x7C06, u32: units(s.marginBottom))]
            if let master { r.append(Record(code: 0x7C07, u32: UInt32(master))) }
            r += (0x7E00...0x7E03).map { Record(code: UInt16($0), u32: 0) }
            serial += 1
            return DocObject(kind: 1, id: UInt32(group) << 16, records: .parsed(r))
        }
        func guide(group: Int, index: Int, vertical: Bool, number: Int, at pt: Double) -> DocObject {
            let r = [Record(code: 0x0080, u32: 0xFFFF_FFFF), Record(code: 0x0082, u32: UInt32(serial)),
                     Record(code: 0x0600, u16: vertical ? 2 : 1), Record(code: 0x0601, u16: UInt16(number)),
                     Record(code: 0x7E00, u32: vertical ? units(pt) : 0), Record(code: 0x7E01, u32: vertical ? 0 : units(pt)),
                     Record(code: 0x7E02, u32: 0), Record(code: 0x7E03, u32: 0)]
            serial += 1
            return DocObject(kind: 6, id: UInt32(group) << 16 | UInt32(index), records: .parsed(r))
        }
        func marginGuides(_ g: Int) -> [DocObject] {
            let e = edges(g)
            return [guide(group: g, index: 1, vertical: true, number: 1, at: e.left),
                    guide(group: g, index: 2, vertical: false, number: 2, at: s.marginTop),
                    guide(group: g, index: 3, vertical: true, number: 3, at: s.width - e.right),
                    guide(group: g, index: 4, vertical: false, number: 4, at: s.height - s.marginBottom)]
        }

        var groups: [ObjectGroup] = []
        func groupID(_ g: Int) -> [UInt8] { le16(0x700 - g) + [0, 0] }   // a handle; InPage replaces it on reading

        // Pasteboard.
        groups.append(ObjectGroup(id: groupID(0), objects: [pageObject(group: 0, master: nil)]))
        // Master pages: page, margin guides, then (after every page's) column guides and the text box.
        var masterObjects: [[DocObject]] = []
        for m in 1...masters {
            masterObjects.append([pageObject(group: m, master: nil)] + marginGuides(m))
        }
        // Pages.
        var pageObjects: [[DocObject]] = []
        for p in 0..<s.pages {
            let g = firstPage + p
            pageObjects.append([pageObject(group: g, master: p % masters + 1)] + marginGuides(g))
        }
        // Column guides: two per gutter, on each master; pages carry copies.
        let guideCount = columns > 1 ? 2 * (columns - 1) : 0
        for m in 0..<masters {
            for k in 0..<guideCount {
                masterObjects[m].append(guide(group: m + 1, index: 5 + k, vertical: true, number: 5 + k, at: 0))
            }
        }
        // The automatic text box: one per master (records 0x0301/0x0302 mark its flow, 0x0308 its frame), and a copy
        // on every page. The 4 bytes after it: the flow's start and end marker numbers (seen 0 and 1).
        let boxIndex = 5 + guideCount
        var textBoxSerial = 1
        let flowStart = next(), flowEnd = next()
        if s.automaticTextBox {
            for m in 0..<masters {
                let r = [Record(code: 0x0080, u32: 0xFFFF_FFFF), Record(code: 0x0082, u32: UInt32(textBoxSerial)),
                         Record(code: 0x0301, u32: flowStart), Record(code: 0x0302, u32: flowEnd),
                         Record(code: 0x0305, u16: UInt16(columns)), Record(code: 0x0308, u32: next())]
                textBoxSerial += 1
                masterObjects[m].append(DocObject(kind: 3, id: UInt32(m + 1) << 16 | UInt32(boxIndex),
                                                  records: .parsed(r), link: le16(0) + le16(1)))
            }
        }
        for p in 0..<s.pages {
            let g = firstPage + p, m = p % masters + 1
            for k in 0..<guideCount {
                pageObjects[p].append(DocObject(kind: 6, id: UInt32(g) << 16 | UInt32(5 + k), records: .parsed([
                    Record(code: 0x0080, u32: UInt32(m) << 16 | UInt32(5 + k)), Record(code: 0x7E10, u16: 1)])))
            }
            if s.automaticTextBox {
                pageObjects[p].append(DocObject(kind: 3, id: UInt32(g) << 16 | UInt32(boxIndex), records: .parsed([
                    Record(code: 0x0080, u32: UInt32(m) << 16 | UInt32(boxIndex)), Record(code: 0x0308, u32: next()),
                    Record(code: 0x7E04, u16: 1), Record(code: 0x7E10, u16: 1)])))
            }
        }
        for m in 0..<masters { groups.append(ObjectGroup(id: groupID(m + 1), objects: masterObjects[m])) }
        for p in 0..<s.pages { groups.append(ObjectGroup(id: groupID(firstPage + p), objects: pageObjects[p])) }

        // The 178-byte block of document state.
        var settings = [UInt8](repeating: 0, count: 0xB2)
        settings.put16(s.automaticTextBox ? 1 : 5, at: 0)
        settings.put16(1000, at: 40); settings.put16(1, at: 44)
        settings.put16(UInt16(firstPage), at: 48); settings.put16(1, at: 52); settings.put16(UInt16(firstPage + 1), at: 54)
        settings.put16(1, at: 78)

        // Text: with Automatic Text Box, a paragraph mark for the master story and one for the page story. Each
        // story's lists hold one frame per column of its boxes, then a story-end entry.
        let colW = units((s.width - s.marginLeft - s.marginRight - s.gutter * Double(columns - 1)) / Double(columns))
        let colH = units(s.height - s.marginTop - s.marginBottom)
        var frames: [FrameEntry] = [], lines: [LineRecord] = []
        var chunks: [[UInt8]] = [], runs: [FormatRun] = []
        if s.automaticTextBox {
            let placeholder = LineRecord(textLength: 2, height: 24_000, mark: 0, body: [UInt8](repeating: 0, count: 8))
            for (story, groupsOfStory) in [(0, Array(1...masters)), (1, (0..<s.pages).map { firstPage + $0 })] {
                var first = true
                for g in groupsOfStory {
                    for c in 0..<columns {
                        frames.append(FrameEntry(height: first ? placeholder.height : 0, ids: 0,
                                                 body: frameBody(height: colH, width: colW, object: boxIndex, group: g,
                                                                 master: story == 0, column: c)))
                        if first { lines.append(placeholder); first = false }
                    }
                }
                var end = [UInt8](repeating: 0, count: 50)
                end.put16(1, at: 22)
                if story == 1 { end.put16(1, at: 24); end.put16(1, at: 44) }
                frames.append(FrameEntry(height: 0, ids: 0x0001_0001, body: end))
            }
            chunks = [[0x0D, 0], [], [0x0D, 0]]
            let run = RecordList.run(body: [Record(code: 0x0080, u32: 0)])
            runs = [FormatRun(textLength: 2, records: run), FormatRun(textLength: 2, records: run)]
        }
        var header = [UInt8](repeating: 0, count: 0x48)
        header.put32(0x30002, at: 0)
        header.put32(2, at: 8); header.put32(2, at: 12)            // caret: start of the page story
        header.put16(0xFFFF, at: 16)
        header.put32(UInt32(max(serial, textBoxSerial) + 1), at: 22)  // next object number
        let fontEntries: [[UInt8]] = fonts.map { name in
            var e = [UInt8](repeating: 0, count: 0x56)
            for (i, u) in name.utf16.prefix(31).enumerated() { e.put16(u, at: 2 * i) }
            e[64] = 0x5F; e[66] = 1
            return e
        }
        let text = TextSection(
            header: header, styles: styles(s), secondStyles: nil, fontEntrySize: 0x56,
            fonts: fontEntries, layout: .sizesFirst(pad: nil), chunks: chunks, runs: runs, runsEnd: 0,
            documentLists: LineLists(frames: frames, framesEnd: (0, 0xFFFF_FFFE), lines: lines,
                                     linesEnd: (0, 0xFFFF_FFFF, 0)),
            stories: [], tail: 0xFFFF)

        let main = MainPart(
            head: [100, 0, 3, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0], headerSize: 0xD0, headerExtra: [],
            directory: (0..<32).map { (module: UInt16($0 < 7 ? $0 : 0), offset: 0) },
            document: DocObject(kind: 1, id: 0xFFFF_FFFF, records: .parsed(docRecs)),
            block2: le16(1000), block200: [UInt8](repeating: 0, count: 200), block8: [UInt8](repeating: 0, count: 8),
            oldColourTable: nil, settings: settings, colourEscape: false, colours: DocColour.newDocumentEntries,
            block2b: le16(1200), groups: groups, extraFlag: 0, extraObject: nil, references: [],
            arabicMarker: Array("InPage Arabic Document".utf8), text: text,
            pictures: .short(tail: [UInt8](repeating: 0, count: 44) + [0xFF, 0xFF, 0xFF, 0xFF]))
        return InpFile(container: CompoundFile(parts: [("InPage300", main.bytes()),
                                                       ("DocumentInfo", DocumentInfo().bytes)]), main: main)
    }
}

extension NewDocument {
    /// A new document whose typography settings are `t` (the ones saved with Typographic Preferences › Save as
    /// Default) rather than the built-in ones.
    public static func make(_ s: NewDocumentSettings, typography t: Typography?) -> InpFile {
        var f = make(s)
        if let t { try? f.main.setTypography(t) }
        return f
    }
}
