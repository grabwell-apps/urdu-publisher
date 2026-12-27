import Foundation

/// One object (page, text box, shape, picture…): a 12-byte head, then formatting records.
public struct DocObject: Equatable {
    public var kind: UInt16
    /// Group number in the high half, index in the low half; 0xFFFFFFFF for the document object.
    public var id: UInt32
    public var flags: UInt16
    public var records: RecordList
    /// 4 bytes after the records of a text box linked to a story (record 0x0301): story id and a second link.
    public var link: [UInt8]?

    public init(kind: UInt16, id: UInt32, flags: UInt16 = 0, records: RecordList, link: [UInt8]? = nil) {
        self.kind = kind; self.id = id; self.flags = flags; self.records = records; self.link = link
    }

    static func read(_ r: inout ByteReader) throws -> DocObject {
        let kind = try r.u16(), id = try r.u32(), flags = try r.u16(), n = Int(try r.u32())
        let recs = try RecordList.read(&r, length: n)
        var o = DocObject(kind: kind, id: id, flags: flags, records: recs)
        if kind == 3 && recs.contains(0x0301) { o.link = try r.raw(4) }
        return o
    }

    func write(_ w: inout ByteWriter) {
        let body = records.encoded
        w.u16(kind); w.u32(id); w.u16(flags); w.u32(UInt32(body.count)); w.raw(body)
        if let link { w.raw(link) }
    }
}

public struct ObjectGroup: Equatable {
    public var id: [UInt8]
    public var objects: [DocObject]
}

/// One item of list A (a frame or column area): height used, two ids, a body (50 bytes in every sample).
public struct FrameEntry: Equatable {
    public var height: UInt32
    public var ids: UInt32
    public var body: [UInt8]
}

/// One item of list B: a composed line.
public struct LineRecord: Equatable {
    public var textLength: UInt32
    public var height: UInt32
    public var mark: UInt32
    public var body: [UInt8]

    public init(textLength: UInt32, height: UInt32, mark: UInt32, body: [UInt8]) {
        self.textLength = textLength; self.height = height; self.mark = mark; self.body = body
    }
}

public struct LineLists: Equatable {
    public var frames: [FrameEntry]
    public var framesEnd: (UInt32, UInt32)
    public var lines: [LineRecord]
    public var linesEnd: (UInt32, UInt32, UInt32)

    public static func == (a: LineLists, b: LineLists) -> Bool {
        a.frames == b.frames && a.framesEnd == b.framesEnd && a.lines == b.lines && a.linesEnd == b.linesEnd
    }

    static func read(_ r: inout ByteReader) throws -> LineLists {
        var frames: [FrameEntry] = [], lines: [LineRecord] = []
        var fEnd: (UInt32, UInt32) = (0, 0), lEnd: (UInt32, UInt32, UInt32) = (0, 0, 0)
        while true {
            let n = try r.u32(), h = try r.u32(), ids = try r.u32()
            if n == 0xFFFF_FFFF { fEnd = (h, ids); break }
            frames.append(FrameEntry(height: h, ids: ids, body: try r.raw(Int(n))))
        }
        while true {
            let len = try r.u32(), h = try r.u32(), m = try r.u32(), n = try r.u32()
            if len == 0xFFFF_FFFF { lEnd = (h, m, n); break }
            lines.append(LineRecord(textLength: len, height: h, mark: m, body: try r.raw(Int(n))))
        }
        return LineLists(frames: frames, framesEnd: fEnd, lines: lines, linesEnd: lEnd)
    }

    func write(_ w: inout ByteWriter) {
        for f in frames { w.u32(UInt32(f.body.count)); w.u32(f.height); w.u32(f.ids); w.raw(f.body) }
        w.u32(0xFFFF_FFFF); w.u32(framesEnd.0); w.u32(framesEnd.1)
        for l in lines { w.u32(l.textLength); w.u32(l.height); w.u32(l.mark); w.u32(UInt32(l.body.count)); w.raw(l.body) }
        w.u32(0xFFFF_FFFF); w.u32(linesEnd.0); w.u32(linesEnd.1); w.u32(linesEnd.2)
    }
}

public struct Story: Equatable {
    /// The 36-byte story table entry; its frame count (offset 4) is rewritten from `frames`.
    public var entry: [UInt8]
    public var frames: [[UInt8]]
    public var lists: LineLists
}

public struct FormatRun: Equatable {
    /// Bytes of text the run covers.
    public var textLength: UInt32
    public var records: RecordList

    public init(textLength: UInt32, records: RecordList) {
        self.textLength = textLength; self.records = records
    }
}

public enum ChunkLayout: Equatable {
    /// Every sample from InPage 3 and Lite: a 0, an optional pad byte, all lengths, -1, then the chunks.
    case sizesFirst(pad: UInt8?)
    /// Older files: length, chunk, … until -1. Chunks listed in `oneByteZero` were stated as length 0 but hold 1 byte.
    case chain(oneByteZero: Set<Int>)
}

/// Module 3: styles, fonts, text, formatting runs, stories and their composed lines.
public struct TextSection: Equatable {
    public var header: [UInt8]
    public var styles: [RecordList]
    /// The character style table (100 slots, from text version 0x30003; slot 0 is "None").
    public var secondStyles: [RecordList]?
    /// The 2 extra paragraph style slots of text version 0x30005 (paragraph styles 100 and 101), stored between
    /// the paragraph and character tables.
    public var extraStyles: [RecordList]? = nil
    public var fontEntrySize: Int
    public var fonts: [[UInt8]]
    public var layout: ChunkLayout
    public var chunks: [[UInt8]]
    public var runs: [FormatRun]
    public var runsEnd: UInt32
    public var documentLists: LineLists
    public var stories: [Story]
    public var tail: UInt16

    public var version: UInt32 { header.u32(at: 0) }

    static func read(_ r: inout ByteReader, mainVersion: UInt8) throws -> TextSection {
        let header = try r.raw(0x48)
        let ver = header.u32(at: 0)
        let nStyles = ver >= 0x30002 ? 100 : 32
        var styles: [RecordList] = []
        for _ in 0..<nStyles { styles.append(try RecordList.read(&r, length: Int(try r.u32()))) }
        var extra: [RecordList]?
        if ver >= 0x30005 {
            extra = []
            for _ in 0..<2 { extra!.append(try RecordList.read(&r, length: Int(try r.u32()))) }
        }
        var second: [RecordList]?
        if ver > 0x30002 {
            second = []
            for _ in 0..<100 { second!.append(try RecordList.read(&r, length: Int(try r.u32()))) }
        }
        let fontBytes = Int(try r.u32())
        let esz = ver == 0x10001 ? 33 : (mainVersion < 3 ? 54 : 0x56)
        guard fontBytes % esz == 0 else { throw InpError.malformed("font list") }
        var fonts: [[UInt8]] = []
        for _ in 0..<(fontBytes / esz) { fonts.append(try r.raw(esz)) }
        var chunks: [[UInt8]] = [], layout: ChunkLayout
        if try r.peekU32() == 0 {
            r.pos += 4
            let pad: UInt8? = r.pos & 1 == 1 ? try r.u8() : nil
            var sizes: [Int] = []
            while true { let k = try r.u32(); if k == 0xFFFF_FFFF { break }; sizes.append(Int(k)) }
            for k in sizes { chunks.append(try r.raw(k)) }
            layout = .sizesFirst(pad: pad)
        } else {
            var zeros = Set<Int>()
            while true {
                var k = try r.u32()
                if k == 0xFFFF_FFFF { break }
                if k == 0 && ver != 0x10000 { zeros.insert(chunks.count); k = 1 }
                chunks.append(try r.raw(Int(k)))
            }
            layout = .chain(oneByteZero: zeros)
        }
        var runs: [FormatRun] = [], runsEnd: UInt32 = 0
        while true {
            let len = try r.u32(), n = try r.u32()
            if n == 0xFFFF_FFFF { runsEnd = len; break }
            runs.append(FormatRun(textLength: len, records: try RecordList.read(&r, length: Int(n))))
        }
        let nStories = Int(try r.u16())
        let docLists = try LineLists.read(&r)
        var entries: [[UInt8]] = []
        for _ in 0..<nStories { entries.append(try r.raw(0x24)) }
        var stories: [Story] = []
        for e in entries {
            var frames: [[UInt8]] = []
            for _ in 0..<Int(e.u16(at: 4)) { frames.append(try r.raw(4)) }
            stories.append(Story(entry: e, frames: frames, lists: try LineLists.read(&r)))
        }
        let tail = try r.u16()
        return TextSection(header: header, styles: styles, secondStyles: second, extraStyles: extra, fontEntrySize: esz, fonts: fonts,
                           layout: layout, chunks: chunks, runs: runs, runsEnd: runsEnd, documentLists: docLists,
                           stories: stories, tail: tail)
    }

    func write(_ w: inout ByteWriter) {
        var h = header
        h.put16(UInt16(fonts.count), at: 20)    // bytes 20–21: the number of fonts (seen in every sample)
        w.raw(h)
        for s in styles + (extraStyles ?? []) + (secondStyles ?? []) { let b = s.encoded; w.u32(UInt32(b.count)); w.raw(b) }
        w.u32(UInt32(fontEntrySize * fonts.count))
        for f in fonts { w.raw(f) }
        switch layout {
        case .sizesFirst(let pad):
            w.u32(0)
            if w.count & 1 == 1 { w.u8(pad ?? 0) }
            for c in chunks { w.u32(UInt32(c.count)) }
            w.u32(0xFFFF_FFFF)
            for c in chunks { w.raw(c) }
        case .chain(let zeros):
            for (i, c) in chunks.enumerated() {
                w.u32(zeros.contains(i) && c.count == 1 ? 0 : UInt32(c.count))
                w.raw(c)
            }
            w.u32(0xFFFF_FFFF)
        }
        for run in runs {
            let b = run.records.encoded
            w.u32(run.textLength); w.u32(UInt32(b.count)); w.raw(b)
        }
        w.u32(runsEnd); w.u32(0xFFFF_FFFF)
        w.u16(UInt16(stories.count))
        documentLists.write(&w)
        for s in stories {
            var e = s.entry
            e.put16(UInt16(s.frames.count), at: 4)
            w.raw(e)
        }
        for s in stories {
            for f in s.frames { w.raw(f) }
            s.lists.write(&w)
        }
        w.u16(tail)
    }
}

/// Module 5: the picture section's fixed blocks (the pictures themselves are in PPicts… parts).
public enum PictureSection: Equatable {
    case blocks(block: [UInt8], value: [UInt8], countWord: UInt32, entries: [[UInt8]], tail: [UInt8])
    case short(tail: [UInt8])
    case objectID(UInt32)

    static func read(_ r: inout ByteReader) throws -> PictureSection {
        let m = try r.u32()
        switch m {
        case 0xFFFF_FFFE:
            let block = try r.raw(Int(try r.u32())), value = try r.raw(4), cw = try r.u32()
            var entries: [[UInt8]] = []
            for _ in 0..<Int(cw & 0xFFFF) { entries.append(try r.raw(64)) }
            return .blocks(block: block, value: value, countWord: cw, entries: entries, tail: try r.raw(40))
        case 0xFFFF_FFFD:
            return .short(tail: try r.raw(48))
        default:
            return .objectID(m)
        }
    }

    func write(_ w: inout ByteWriter) {
        switch self {
        case .blocks(let block, let value, let cw, let entries, let tail):
            w.u32(0xFFFF_FFFE); w.u32(UInt32(block.count)); w.raw(block); w.raw(value)
            w.u32((cw & 0xFFFF_0000) | UInt32(entries.count))
            for e in entries { w.raw(e) }
            w.raw(tail)
        case .short(let tail):
            w.u32(0xFFFF_FFFD); w.raw(tail)
        case .objectID(let m):
            w.u32(m)
        }
    }
}

/// The main part (`InPage300` / `InPage100`), read straight through in the order InPage reads it.
public struct MainPart: Equatable {
    /// First 16 bytes of the header: 100, version, flags, further flags.
    public var head: [UInt8]
    /// 208, or 212 for one old header value.
    public var headerSize: Int
    public var headerExtra: [UInt8]
    /// The 32 directory slots as read (module, offset); offsets are recomputed on writing.
    public var directory: [(module: UInt16, offset: UInt32)]
    public var document: DocObject
    public var block2: [UInt8]
    public var block200: [UInt8]
    public var block8: [UInt8]
    /// Versions below 2: 24 colours of 36 bytes (8-bit name in 32, then RGB) before the 178-byte block.
    public var oldColourTable: [UInt8]?
    public var settings: [UInt8]
    public var colourEscape: Bool
    public var colours: [[UInt8]]?
    public var block2b: [UInt8]
    /// Full-edition files (odd format versions from 13): three 2-byte values before the section table. Seen in two
    /// files: 0, then the number of object groups twice; their meaning isn't known, so they are kept as read.
    public var sectionValues: [UInt8]?
    /// Full-edition files (odd format versions from 11): the section table, 100 entries of 18 bytes.
    public var sectionTable: [UInt8]?
    public var groups: [ObjectGroup]
    public var extraFlag: UInt32
    public var extraObject: DocObject?
    public var references: [[UInt8]]
    public var arabicMarker: [UInt8]
    /// The marker every file of InPage's Urdu edition carries.
    public static let urduEditionMarker = Array("InPage Arabic Document".utf8)
    public var text: TextSection
    public var pictures: PictureSection

    public static func == (a: MainPart, b: MainPart) -> Bool {
        a.head == b.head && a.document == b.document && a.groups == b.groups && a.text == b.text
            && a.settings == b.settings && a.colours == b.colours && a.pictures == b.pictures
            && a.sectionValues == b.sectionValues && a.sectionTable == b.sectionTable
    }

    /// Whether this format version carries the section table (and, from 13, the three values before it): the full
    /// edition writes odd versions; Lite (20) and InPage 3 (3) don't.
    static func hasSectionTable(_ v: UInt8) -> Bool { v & 1 == 1 && v >= 11 }
    static func hasSectionValues(_ v: UInt8) -> Bool { v & 1 == 1 && v >= 13 }

    /// One section (section 1 from page 1, style 0) and 99 empty entries, for a file that needs a table and has none.
    static let defaultSectionTable: [UInt8] = {
        func entry(_ n: UInt16, _ start: UInt16, _ style: UInt16) -> [UInt8] {
            [n, start, style].flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] } + [UInt8](repeating: 0xFF, count: 8)
                + [0, 0, 0, 0]
        }
        return entry(1, 1, 0) + (1..<100).flatMap { _ in entry(0, 0, 0xFFFF) }
    }()

    /// Format version (header byte 2): 3 for InPage 3, 20 for Lite, 2 for the InPage 1 sample.
    public var version: UInt8 {
        get { head[2] }
        set { head[2] = newValue }
    }
    /// Lite's own mark (0x20 in header byte 3).
    public var isLite: Bool { head[3] & 0x20 != 0 }

    /// A main part built in memory (a new document).
    init(head: [UInt8], headerSize: Int, headerExtra: [UInt8], directory: [(module: UInt16, offset: UInt32)],
         document: DocObject, block2: [UInt8], block200: [UInt8], block8: [UInt8], oldColourTable: [UInt8]?,
         settings: [UInt8], colourEscape: Bool, colours: [[UInt8]]?, block2b: [UInt8], groups: [ObjectGroup],
         extraFlag: UInt32, extraObject: DocObject?, references: [[UInt8]], arabicMarker: [UInt8], text: TextSection,
         pictures: PictureSection, sectionValues: [UInt8]? = nil, sectionTable: [UInt8]? = nil) {
        self.sectionValues = sectionValues; self.sectionTable = sectionTable
        self.head = head; self.headerSize = headerSize; self.headerExtra = headerExtra; self.directory = directory
        self.document = document; self.block2 = block2; self.block200 = block200; self.block8 = block8
        self.oldColourTable = oldColourTable; self.settings = settings; self.colourEscape = colourEscape
        self.colours = colours; self.block2b = block2b; self.groups = groups; self.extraFlag = extraFlag
        self.extraObject = extraObject; self.references = references; self.arabicMarker = arabicMarker
        self.text = text; self.pictures = pictures
    }

    public init(bytes d: [UInt8]) throws {
        var notes: [String] = []
        try self.init(bytes: d, lenient: false, notes: &notes)
    }

    /// The picture section InPage writes for a document without pictures (as a new document has).
    static let emptyPictures = PictureSection.short(tail: [UInt8](repeating: 0, count: 44) + [0xFF, 0xFF, 0xFF, 0xFF])

    /// Recovery mode: a picture section that can't be read is replaced by an empty one, and bytes left over at the
    /// end are ignored; each repair is described in `notes`.
    public init(salvaging d: [UInt8], notes: inout [String]) throws {
        try self.init(bytes: d, lenient: true, notes: &notes)
    }

    init(bytes d: [UInt8], lenient: Bool, notes: inout [String]) throws {
        guard d.count >= 208 else { throw InpError.malformed("main part shorter than its header") }
        guard d[3] & 0x80 == 0 else { throw InpError.unsupported("big-endian (Mac edition) file") }
        var r = ByteReader(d)
        head = Array(d[0..<16])
        headerSize = d.u32(at: 0) & 0x0FFF_FFFF == 0x10005 ? 0xD4 : 0xD0
        headerExtra = Array(d[0xD0..<headerSize])
        directory = (0..<32).map { (d.u16(at: 16 + 6 * $0), d.u32(at: 18 + 6 * $0)) }
        let ver = d[2]
        r.pos = headerSize
        document = try DocObject.read(&r)
        block2 = try r.raw(2); block200 = try r.raw(200); block8 = try r.raw(8)
        oldColourTable = ver < 2 ? try r.raw(0x360) : nil
        settings = try r.raw(0xB2)
        let nGroups = Int(settings.u16(at: 0x63E - 0x60C)), nRefs = Int(settings.u16(at: 0x644 - 0x60C))
        colourEscape = false
        colours = nil
        if ver > 1 {
            var n = try r.u32()
            if n == 99_999_999 { colourEscape = true; n = try r.u32() }
            let esz = ver < 3 ? 0x2E : 0x4E
            var c: [[UInt8]] = []
            for _ in 0..<Int(n) { c.append(try r.raw(esz)) }
            colours = c
        }
        block2b = try r.raw(2)
        sectionValues = MainPart.hasSectionValues(ver) ? try r.raw(6) : nil
        sectionTable = MainPart.hasSectionTable(ver) ? try r.raw(100 * 18) : nil
        groups = []
        for _ in 0..<nGroups {
            let n = Int(try r.u16()), gid = try r.raw(4)
            var objs: [DocObject] = []
            for _ in 0..<n { objs.append(try DocObject.read(&r)) }
            groups.append(ObjectGroup(id: gid, objects: objs))
        }
        extraFlag = try r.u32()
        extraObject = extraFlag != 0 ? try DocObject.read(&r) : nil
        references = []
        for _ in 0..<nRefs { references.append(try r.raw(4)) }
        arabicMarker = try r.raw(22)
        // InPage refuses a file whose marker differs: it was made by another language edition.
        guard arabicMarker == MainPart.urduEditionMarker else { throw InpError.otherEdition }
        text = try TextSection.read(&r, mainVersion: ver)
        if lenient {
            let at = r.pos
            if let p = try? PictureSection.read(&r) { pictures = p } else {
                pictures = MainPart.emptyPictures
                r.pos = at
                notes.append("the list of pictures can't be read")
            }
            if r.pos != d.count { notes.append("\(d.count - r.pos) bytes at the end of the main part are ignored") }
            return
        }
        pictures = try PictureSection.read(&r)
        guard r.pos == d.count else { throw InpError.malformed("\(d.count - r.pos) unexplained bytes at the end") }
    }

    public func bytes() -> [UInt8] {
        // Tables: row keys follow the text, unused tables go (as InPage saves them).
        if !text.stories.isEmpty {
            var m = self
            m.tidyTables()
            if m.text.stories != text.stories { return m.bytes() }
        }
        var w = ByteWriter()
        w.raw([UInt8](repeating: 0, count: headerSize))
        document.write(&w)
        w.raw(block2); w.raw(block200); w.raw(block8)
        if let oldColourTable { w.raw(oldColourTable) }
        var s = settings
        s.put16(UInt16(groups.count), at: 0x63E - 0x60C)
        s.put16(UInt16(references.count), at: 0x644 - 0x60C)
        w.raw(s)
        if let colours {
            if colourEscape { w.u32(99_999_999) }
            w.u32(UInt32(colours.count))
            for c in colours { w.raw(c) }
        }
        w.raw(block2b)
        if MainPart.hasSectionValues(version) { w.raw(sectionValues ?? [0, 0, 0, 0, 0, 0]) }
        if MainPart.hasSectionTable(version) { w.raw(sectionTable ?? MainPart.defaultSectionTable) }
        for g in groups {
            w.u16(UInt16(g.objects.count)); w.raw(g.id)
            for o in g.objects { o.write(&w) }
        }
        w.u32(extraObject == nil ? 0 : (extraFlag == 0 ? 1 : extraFlag))
        extraObject?.write(&w)
        for x in references { w.raw(x) }
        // Module sections in module order; each directory slot gets where its module's section starts.
        var starts = [Int](repeating: 0, count: 7)
        for module in 0..<7 {
            starts[module] = w.count
            switch module {
            case 2: w.raw(arabicMarker)
            case 3: text.write(&w)
            case 5: pictures.write(&w)
            default: break
            }
        }
        var out = w.bytes
        var head = self.head + [UInt8](repeating: 0, count: 0xD0 - 16)
        for (i, slot) in directory.enumerated() {
            var off = slot.offset
            if i < 7 || slot != (0, 0) { off = UInt32(slot.module < 7 ? starts[Int(slot.module)] : out.count) }
            head.put16(slot.module, at: 16 + 6 * i)
            head.put32(off, at: 18 + 6 * i)
        }
        out.replaceSubrange(0..<0xD0, with: head)
        if headerSize > 0xD0 { out.replaceSubrange(0xD0..<headerSize, with: headerExtra) }
        return out
    }
}
