import Foundation
import InpFormat

/// Character formatting resolved for a run of text.
public struct CharFormat: Equatable {
    /// Font size in points (record 0x7F00, 1/2000 pt).
    public var size: Double = 12
    /// Horizontal scale in per-mille (0x7F01).
    public var widthPermille: Double = 1000
    /// 400 normal, 700 bold (0x7F02).
    public var weight: Int = 400
    public var italic = false
    public var underline = 0
    /// Colour list index (0x7F07).
    public var colourIndex = 2
    /// Font list index for Urdu/Arabic text (0x0202, seen) and for Latin text (0x0201, hypothesis).
    public var urduFont = 0
    public var latinFont = 1
    /// Character spacing (0x7F06). Values with 0x3FFF in the top half are per-mille of the font size.
    public var spacing: Double = 0
    /// Spacing as per-mille of the size, when stored that way (it follows the size of the run).
    public var spacingPermille: Double?
    /// Language (0x7F08): 0 Urdu, 1 English (InPage 4.1's Language list; what it changes on the page isn't known).
    public var language = 1
    /// SubLanguage (0x7F0E): 0 Urdu, 1 Arabic, 2 Persian (hypothesis from a leftover tooltip, "Type of sublanguage --
    /// Urdu, Arabic, Persian", and InPage 1 digits read as Urdu for 0 and 2). No InPage 4.1 control sets it; we read
    /// it for letter and digit shapes, and Format › Number Shapes writes it.
    public var subLanguage = 0
    /// Outline (0x7F0A) and baseline shift in points (0x7F05; stored absolute or as a per-mille of the size).
    public var outline = false
    public var baselineShift: Double = 0
    /// Hatch (WhichHatch, 0x7F0D): 0 solid; 1–6 the glyphs are filled with one of the six hatches in the text
    /// colour and outlined.
    public var hatch = 0
    /// Kashida (0x021C) from the Character dialog: 0 None, 1 Auto, 2 Always (what InPage does with each is
    /// open). Our engine: Always lets justified text take kashidas even with Auto Kashida off.
    public var kashida = 0
    /// CharOutline (0x7F0C): the outline flag InPage's Urdu glyph drawing reads (0x7F0A is the Latin one).
    public var charOutline = false
    /// Hyperlink address (0x7F4B) and bookmark name (0x7F47). InPage keeps both in one field, so a run has one or
    /// the other.
    public var link: String?
    public var bookmark: String?

    public init() {}
}

/// Paragraph formatting resolved for a run (records 0x7F80…).
public struct ParaFormat: Equatable {
    /// 0–4; 4 = justify all lines.
    public var alignment = 0
    public var startIndent: Double = 0, endIndent: Double = 0, firstIndent: Double = 0
    public var spaceBefore: Double = 0, spaceAfter: Double = 0
    /// Fixed line spacing in points; 0 = automatic (0x7F8A).
    public var lineSpacing: Double = 0
    /// Direction (0x7F92): 1 = right to left (hypothesis consistent with every Urdu sample).
    public var rightToLeft = true
    /// How many first lines take FirstIndent (0x7F84); the first line always does.
    public var firstIndentLines = 1
    /// Added below every line (0x7F8B).
    public var interLineSpacing: Double = 0
    /// Per-mille extra for automatic spacing, normal style (0x7F8C).
    public var autoLineExtra = 0
    /// Leading style (0x7F94) and its two per-mille values (0x7F95 baseline share, 0x7F96 automatic extra).
    public var leadingStyle = false
    public var leadingBaseline = 0
    public var autoBaselineExtra = 0
    /// When false, space before is dropped at the top of a column (0x7F90).
    public var spaceBeforeAtTop = false
    /// Widows, orphans (0x7F85, 0x7F86), keep together and keep with next (0x7F87, 0x7F88): applied at column
    /// ends.
    public var widows = 0, orphans = 0
    public var keepTogether = false, keepWithNext = false
    /// Where the paragraph starts (0x7F89): 0 anywhere, 1 new column, 2 new page, 3 odd page, 4 even page.
    public var startAt = 0
    /// Tab stops in position order, and the default tab interval (0x7F8D; 0 means 36pt).
    public var tabs: [TabStop] = []
    public var defaultTab: Double = 0
    /// Rules above and below (0x7F98, 0x7F99 on/off) and the room each takes: the 0x7E05 value inside 0x7F9A
    /// (above) or 0x7F9B (below), added to the space before or after. Rules above and below the paragraph.
    public var ruleAbove = RuleFormat(), ruleBelow = RuleFormat()
    /// Bullet or number (0x7F9F); type 0 = none.
    public var bullet = BulletFormat()
    /// Marked for the table of contents (0x7F9E, nonzero; hypothesis: Paragraph › Add to Table of Contents).
    public var contentsEntry = false
    /// Made by InPage's generators (0x7F97): 2 table of contents, 1 index, 0 neither.
    public var generated = 0
    /// Format › Hyphenation: 0 none, 1 light, 2 heavy (0x7F9C), and the most hyphenated lines in a row
    /// (0x7F9D; 0 = no limit). Only left-to-right text is hyphenated.
    public var hyphenation = 0
    public var maxHyphenLines = 0
    /// Table cell settings.
    public var table = TableFormat()

    public init() {}
}

/// A table cell's settings, from paragraph records (Table Format's controls). The table-wide ones (alignment,
/// indent, gap, cell order, split rows) are read from its first cell.
public struct TableFormat: Equatable, Hashable {
    /// 0x7FE0: the table's id and the cell's (table 0: not in a table).
    public var table: UInt32 = 0, cell: UInt32 = 0
    /// 0x7F22 fill colour (0 none).
    public var fill = 0
    /// 0x7F24 border colour, 0x7F20 border style (0 none; RulePainter's styles), 0x7F21 border width.
    public var borderColour = 2, borderStyle = 0
    public var borderWidth: Double = 1
    /// 0x7F60 the cell's column width, when set on the cell.
    public var columnWidth: Double? = nil
    /// 0x7FE1 alignment: 0 left, 1 right, 2 centred; 0x7FE2 indent; 0x7FE3 gap between columns.
    public var alignment = 0
    public var indent: Double = 0, gap: Double = 0
    /// 0x7FE7 cell order: 1 right to left (the first cell on the right; hypothesis, seen on Urdu tables).
    public var rightToLeft = true
    /// 0x7FE8 Split Table Row.
    public var splitRows = false
    public init() {}

    public var isCell: Bool { table != 0 }
    /// How far the text sits inside the cell's box on each side: the border's width when it has one (seen).
    public var inset: Double { borderStyle != 0 ? borderWidth : 0 }
}

/// One tab stop (record 0x7F93): position in points from the column's start edge (the right edge in right-to-left
/// paragraphs), alignment 0 left/start, 1 right/end, 2 centre, 3 decimal, 4 comma, and a leader: free text of up to
/// four characters, repeated across the tab's room ("" = none; InPage 4.1, C-20).
public struct TabStop: Equatable, Hashable {
    public var position: Double
    public var alignment: Int
    public var leader: String { didSet { if leader != TabLeader.kept(leader) { leader = TabLeader.kept(leader) } } }
    public init(position: Double, alignment: Int = 0, leader: String = "") {
        self.position = position; self.alignment = alignment; self.leader = TabLeader.kept(leader)
    }
}

/// Record 0x7F9F (12 bytes): byte 0 level 1–5, bytes 2–3 type, byte 4 the marker's character style (its place in the
/// dialog's list), bytes 6–7 the start number, bytes 8–9 the bullet's code. Types: 1 a b c, 2 1 2 3, 3 i ii iii, 4
/// Urdu letters, 5 Urdu numbers, 6 Abjad, 7 A B C, 8 I II III, 9 multi-level decimal (1.2.3), 10 bullet. InPage
/// takes a paragraph as a list item only when the level is 1–5, the type 1–10 and a bullet's code one of its 40
/// bullets.
public struct BulletFormat: Equatable, Hashable {
    public var level = 1
    public var type = 0
    public var characterStyle = 0
    public var start = 0
    public var bullet: UInt16 = 0
    public init(level: Int = 1, type: Int = 0, characterStyle: Int = 0, start: Int = 0, bullet: UInt16 = 0) {
        self.level = level; self.type = type; self.characterStyle = characterStyle; self.start = start
        self.bullet = bullet
    }
    public static let bulletType = 10, multiLevelType = 9

    public var isList: Bool {
        (1...5).contains(level) && (1...10).contains(type) && (type != Self.bulletType || Self.bullets.contains(bullet))
    }
    public var isBullet: Bool { isList && type == Self.bulletType }
    /// Types 1–8 (one number per level); type 9 is `isMultiLevel`.
    public var isNumbering: Bool { isList && (1...8).contains(type) }
    public var isMultiLevel: Bool { isList && type == Self.multiLevelType }

    /// The number formats in the order of InPage's Format list (types 1–8), then the multi-level type.
    public static let formatNames: [Int: String] = [1: "a, b, c", 2: "1, 2, 3", 3: "i, ii, iii", 4: "Urdu letters",
        5: "Urdu numbers", 6: "Arabic Abjad", 7: "A, B, C", 8: "I, II, III", 9: "Decimal (1.2.3)"]

    /// InPage's 40 bullets, in the order of its Bullet Collection: 28 Wingdings codes, then 12 codes InPage shows
    /// in its "B Symbol" font. The record stores the code only.
    public static let bullets: [UInt16] = [0xA4, 0x4A, 0xA1, 0xA5, 0x6C, 0x6E, 0x6F, 0x71, 0x75, 0x77, 0x5B, 0xAA, 0xAE,
        0xAF, 0xAB, 0xD7, 0xD8, 0xEF, 0xF0, 0xFC, 0xB5, 0x7A, 0x72, 0x73, 0x74, 0x76, 0x6D, 0x70,
        0x631, 0x632, 0x633, 0x634, 0x637, 0x638, 0x639, 0x63A, 0x641, 0x642, 0x643, 0x644]
    /// The default bullet of every level: a filled circle (index 4).
    public static let defaultBulletIndex = 4

    /// What we draw for a bullet code: the Unicode character that looks like its Wingdings glyph. The B Symbol
    /// codes are Arabic letters; their ornaments aren't known, so the letter itself is drawn.
    public static func bulletText(_ code: UInt16) -> String {
        let wingdings: [UInt16: UInt32] = [0xA4: 0x25C9, 0x4A: 0x263A, 0xA1: 0x25CB, 0xA5: 0x25CE, 0x6C: 0x25CF,
            0x6E: 0x25A0, 0x6F: 0x25A1, 0x71: 0x2751, 0x75: 0x25C6, 0x77: 0x2B25, 0x5B: 0x262F, 0xAA: 0x2726,
            0xAE: 0x2739, 0xAF: 0x2735, 0xAB: 0x2605, 0xEF: 0x21E6, 0xF0: 0x21E8,
            0xFC: 0x2714, 0xB5: 0x272A, 0x7A: 0x2318, 0x72: 0x2752, 0x73: 0x2B27, 0x74: 0x29EB, 0x76: 0x2756,
            0x6D: 0x274D, 0x70: 0x25FB]
        // Wingdings' 3-D arrowheads have no glyph in Mac fonts: solid triangles stand in (text, not emoji, style).
        if code == 0xD7 { return "\u{25C0}\u{FE0E}" }
        if code == 0xD8 { return "\u{25B6}\u{FE0E}" }
        if let u = wingdings[code], let sc = UnicodeScalar(u) { return String(Character(sc)) }
        return String(decoding: [code], as: UTF16.self)
    }

    public init(record v: [UInt8]) {
        guard v.count >= 10 else { return }
        level = Int(v[0])
        type = Int(v.u16(at: 2))
        characterStyle = Int(v[4])
        start = Int(v.u16(at: 6))
        bullet = v.u16(at: 8)
    }

    public var record: Record {
        var v = [UInt8](repeating: 0, count: 12)
        v[0] = UInt8(clamping: level)
        v.put16(UInt16(clamping: type), at: 2)
        v[4] = UInt8(clamping: characterStyle)
        v.put16(UInt16(clamping: start), at: 6)
        v.put16(bullet, at: 8)
        return Record(code: 0x7F9F, value: v)
    }
}

/// The five list levels' bullets and number formats, and the indent step, that new list items and level changes
/// take (InPage keeps them as program settings, not in documents).
public struct ListDefaults: Equatable, Codable {
    /// Per level 1–5: an index into `BulletFormat.bullets`.
    public var bullets = [Int](repeating: BulletFormat.defaultBulletIndex, count: 5)
    /// Per level 1–5: a number type 1–8 (InPage's default is 1, "a, b, c").
    public var numbers = [Int](repeating: 1, count: 5)
    /// The indent step, in points (InPage: 12.7 mm).
    public var indent = 36.0
    public init() {}

    public func bullet(level: Int) -> UInt16 {
        let i = bullets.indices.contains(level - 1) ? bullets[level - 1] : BulletFormat.defaultBulletIndex
        return BulletFormat.bullets.indices.contains(i) ? BulletFormat.bullets[i] : BulletFormat.bullets[4]
    }
    public func number(level: Int) -> Int {
        let t = numbers.indices.contains(level - 1) ? numbers[level - 1] : 1
        return (1...8).contains(t) ? t : 1
    }
}

/// Tab stop records (0x7F93, 16 bytes): position (4 bytes), alignment (2; 1000 removes the stop at that
/// position), then the leader's four 2-byte characters (bytes 6–13; code (4.1, not confirmed): the first four
/// characters of the free-text leader) and 2 zero bytes. A record at position 0x3FFF7FFF changes nothing (the
/// samples' placeholders hold leftover bytes there, never read).
public enum TabRecords {
    public static let remove = 1000
    public static let limit = 30

    public static func apply(_ recs: [Record], to tabs: inout [TabStop]) {
        for r in recs where r.code == 0x7F93 && r.value.count >= 6 {
            let raw = r.value.i32(at: 0)
            guard raw != 0x3FFF_7FFF, raw < 0x3FFF_FFFF else { continue }
            let pos = points(raw), align = Int(r.value.u16(at: 4))
            let leader = Self.leader(r.value)
            if let k = tabs.firstIndex(where: { abs($0.position - pos) < 0.0001 }) {
                if align == remove { tabs.remove(at: k) } else { tabs[k] = TabStop(position: pos, alignment: align, leader: leader) }
            } else if align != remove && tabs.count < limit {
                tabs.append(TabStop(position: pos, alignment: align, leader: leader))
                tabs.sort { $0.position < $1.position }
            }
        }
    }

    /// The leader in bytes 6–13: up to four 2-byte characters, ending at the first 0.
    static func leader(_ v: [UInt8]) -> String {
        var units: [UInt16] = []
        for o in stride(from: 6, to: min(14, v.count - 1), by: 2) {
            let u = v.u16(at: o)
            if u == 0 { break }
            units.append(u)
        }
        return TabLeader.kept(String(decoding: units, as: UTF16.self))
    }

    public static func record(_ t: TabStop) -> Record {
        var v = [UInt8](repeating: 0, count: 16)
        v.putI32(Int32((t.position * 2000).rounded()), at: 0)
        v.put16(UInt16(clamping: t.alignment), at: 4)
        for (k, u) in t.leader.utf16.prefix(TabLeader.limit).enumerated() { v.put16(u, at: 6 + 2 * k) }
        return Record(code: 0x7F93, value: v)
    }

    public static func removal(at position: Double) -> Record {
        record(TabStop(position: position, alignment: remove))
    }

    /// The run records that turn `base` (the style's stops) into `wanted`: removals for stops that go, then the
    /// stops wanted (each replaces or adds).
    public static func records(from base: [TabStop], to wanted: [TabStop]) -> [Record] {
        let gone = base.filter { b in !wanted.contains { abs($0.position - b.position) < 0.0001 } }
        let changed = wanted.filter { w in !base.contains(w) }
        return gone.map { removal(at: $0.position) } + changed.map(record)
    }
}

public struct TextRun: Equatable {
    public var range: Range<Int>
    public var char: CharFormat
    public var para: ParaFormat
    /// The paragraph style slot the run refers to (record 0x0080).
    public var style = 0
    /// The character style slot the run refers to (record 0x0004; 0 = "None").
    public var charStyle = 0
}

/// A value that is either absolute (1/2000 pt) or a per-mille of the font size (0x3FFF in the top half).
func lengthValue(_ r: Record, fontSize: Double) -> Double {
    guard let v = r.u32 else { return 0 }
    if v >> 16 == 0x3FFF || v >> 16 == 0xFF3F || (v & 0xFFFF_0000) == 0x3FFF_0000 {
        let low = Int16(bitPattern: UInt16(v & 0xFFFF))
        return fontSize * Double(low) / 1000
    }
    return points(Int32(bitPattern: v))
}

public struct FormatResolver {
    public let main: MainPart
    /// Paragraph styles 0–99, then the 2 extra slots of text version 0x30005 as styles 100 and 101.
    private let paraTable: [RecordList]
    private var styleCache: [Int: [UInt16: Record]] = [:]
    /// Character styles: each one's records with those of the styles it is based on underneath.
    private var charCache: [Int: [UInt16: Record]] = [:]
    /// Per style: its tab stops and its nested records (0x7F9A/0x7F9B, keyed by outer code << 16 | inner code),
    /// both built on its base's.
    private var tabCache: [Int: [TabStop]] = [:]
    private var nestedCache: [Int: [UInt32: Record]] = [:]

    public init(_ main: MainPart) {
        self.main = main
        paraTable = main.text.styles + (main.text.extraStyles ?? [])
        for i in paraTable.indices {
            styleCache[i] = resolveStyle(i, depth: 0)
            let (t, n) = resolveMulti(i, depth: 0)
            tabCache[i] = t; nestedCache[i] = n
        }
        for i in Set(main.charStyleList.map(\.slot)) {
            charCache[i] = resolveCharStyle(i, depth: 0)
        }
    }

    /// A character style's records: a copy of its base's (record 0x0004; "None", slot 0, has none), then its own.
    /// Only character values are taken from them.
    private func resolveCharStyle(_ i: Int, depth: Int) -> [UInt16: Record] {
        guard let table = main.text.secondStyles, i >= 0, i < table.count, depth < 16 else { return [:] }
        let own = table[i].styleBody.records
        var out: [UInt16: Record] = [:]
        if i != 0, let base = own.first(where: { $0.code == 0x0004 })?.u32, Int(base) != i {
            out = resolveCharStyle(Int(base), depth: depth + 1)
        }
        for r in own where r.code != 0x0004 { out[r.code] = r }
        return out
    }

    /// A character style's resolved records (empty when the document has no such style).
    public func charStyleRecords(_ i: Int) -> [UInt16: Record] { charCache[i] ?? [:] }

    private func resolveMulti(_ i: Int, depth: Int) -> ([TabStop], [UInt32: Record]) {
        guard i >= 0, i < paraTable.count, depth < 16 else { return ([], [:]) }
        let own = paraTable[i].styleBody.records
        var tabs: [TabStop] = [], nested: [UInt32: Record] = [:]
        if let base = own.first(where: { $0.code == 0x0080 })?.u32, base != 0xFFFF_FFFF, Int(base) != i {
            (tabs, nested) = resolveMulti(Int(base), depth: depth + 1)
        }
        TabRecords.apply(own, to: &tabs)
        Self.collectNested(own, into: &nested)
        return (tabs, nested)
    }

    static func collectNested(_ recs: [Record], into d: inout [UInt32: Record]) {
        for r in recs where r.code == 0x7F9A || r.code == 0x7F9B {
            if let inner = r.inner { d[UInt32(r.code) << 16 | UInt32(inner.code)] = inner }
        }
    }

    static func applyNested(_ d: [UInt32: Record], para p: inout ParaFormat) {
        RuleFormat.apply(d, outer: 0x7F9A, to: &p.ruleAbove)
        RuleFormat.apply(d, outer: 0x7F9B, to: &p.ruleBelow)
    }

    /// A style's resolved character and paragraph values (base, then its own records), tabs and rules included.
    public func styleFormat(_ i: Int) -> (char: CharFormat, para: ParaFormat) {
        var c = CharFormat(), p = ParaFormat()
        FormatResolver.apply(styleRecords(i), char: &c, para: &p)
        p.tabs = tabCache[i] ?? []
        FormatResolver.applyNested(nestedCache[i] ?? [:], para: &p)
        return (c, p)
    }

    /// A style's tab stops (base's, then its own records).
    public func styleTabs(_ i: Int) -> [TabStop] { tabCache[i] ?? [] }

    /// A style's records with those of the styles it is based on underneath (record 0x0080 = based-on slot).
    private func resolveStyle(_ i: Int, depth: Int) -> [UInt16: Record] {
        guard i >= 0, i < paraTable.count, depth < 16 else { return [:] }
        let own = paraTable[i].styleBody.records
        var out: [UInt16: Record] = [:]
        if let base = own.first(where: { $0.code == 0x0080 })?.u32, base != 0xFFFF_FFFF, Int(base) != i {
            out = resolveStyle(Int(base), depth: depth + 1)
        }
        for r in own { out[r.code] = r }
        return out
    }

    public func styleRecords(_ i: Int) -> [UInt16: Record] { styleCache[i] ?? [:] }

    public func styleName(_ i: Int) -> String? {
        guard i >= 0, i < main.text.styles.count, let p = main.text.styles[i].styleBody.first(0x7FE6)?.payload else { return nil }
        let units = stride(from: 0, to: p.count - 1, by: 2).map { p.u16(at: $0) }
        return String(decoding: units.prefix { $0 != 0 }, as: UTF16.self)
    }

    public static func apply(_ recs: [UInt16: Record], char c: inout CharFormat, para p: inout ParaFormat) {
        if let v = recs[0x7F00]?.i32 { c.size = points(v) }
        if let v = recs[0x7F01]?.u16 { c.widthPermille = Double(v) }
        if let v = recs[0x7F02]?.u16 { c.weight = Int(v) }
        if let v = recs[0x7F03]?.u16 { c.italic = v != 0 }
        if let v = recs[0x7F04]?.u16 { c.underline = Int(v) }
        if let v = recs[0x7F07]?.u16 { c.colourIndex = Int(v) }
        if let v = recs[0x7F08]?.u16 { c.language = Int(v) }
        if let v = recs[0x7F0E]?.u16 { c.subLanguage = Int(v) }
        if let v = recs[0x0202]?.u16 { c.urduFont = Int(v) }
        if let v = recs[0x0201]?.u16 { c.latinFont = Int(v) }
        if let v = recs[0x7F0A]?.u16 { c.outline = v != 0 }
        if let v = recs[0x7F0D]?.u16 { c.hatch = Int(v) }
        if let v = recs[0x021C]?.u16 { c.kashida = Int(v) }
        if let v = recs[0x7F0C]?.u16 { c.charOutline = v != 0 }
        // A bookmark name, then a hyperlink, which also gives its text single underline, colour 8 and no break
        // (InPage's loader).
        if let r = recs[0x7F47] { c.bookmark = LinkText.decode(r); c.link = nil }
        if let r = recs[0x7F4B] { c.link = LinkText.decode(r); c.bookmark = nil; c.underline = 1; c.colourIndex = 8 }
        // Absolute, or a per-mille of the size (0x3FFF in the top half; most runs hold 0x3FFF0000, no shift).
        if let r = recs[0x7F05] { c.baselineShift = lengthValue(r, fontSize: c.size) }
        if let r = recs[0x7F06], let v = r.u32 {
            if v >> 16 == 0x3FFF { c.spacingPermille = Double(Int16(bitPattern: UInt16(v & 0xFFFF))) }
            else { c.spacingPermille = nil; c.spacing = lengthValue(r, fontSize: c.size) }
        }
        if let pm = c.spacingPermille { c.spacing = c.size * pm / 1000 }
        if let v = recs[0x7F8D]?.i32 { p.defaultTab = points(v) }
        if let v = recs[0x7F98]?.u16 { p.ruleAbove.extent = Int(v) }
        if let v = recs[0x7F99]?.u16 { p.ruleBelow.extent = Int(v) }
        if let r = recs[0x7F9F] { p.bullet = BulletFormat(record: r.value) }
        if let v = recs[0x7F85]?.u16 { p.widows = Int(v) }
        if let v = recs[0x7F86]?.u16 { p.orphans = Int(v) }
        if let v = recs[0x7F87]?.u16 { p.keepTogether = v != 0 }
        if let v = recs[0x7F88]?.u16 { p.keepWithNext = v != 0 }
        if let v = recs[0x7F89]?.u16 { p.startAt = Int(v) }
        if let v = recs[0x7F80]?.u16 { p.alignment = Int(v) }
        if let v = recs[0x7F81]?.i32 { p.startIndent = points(v) }
        if let v = recs[0x7F82]?.i32 { p.endIndent = points(v) }
        if let v = recs[0x7F83]?.i32 { p.firstIndent = points(v) }
        if let v = recs[0x7F8E]?.i32 { p.spaceBefore = points(v) }
        if let v = recs[0x7F8F]?.i32 { p.spaceAfter = points(v) }
        if let v = recs[0x7F8A]?.i32 { p.lineSpacing = points(v) }
        if let v = recs[0x7F92]?.u16 { p.rightToLeft = v != 0 }
        if let v = recs[0x7F84]?.u16 { p.firstIndentLines = Int(v) }
        if let v = recs[0x7F8B]?.i32 { p.interLineSpacing = points(v) }
        if let v = recs[0x7F8C]?.u16 { p.autoLineExtra = Int(Int16(bitPattern: v)) }
        if let v = recs[0x7F94]?.u16 { p.leadingStyle = v != 0 }
        if let v = recs[0x7F95]?.u16 { p.leadingBaseline = Int(Int16(bitPattern: v)) }
        if let v = recs[0x7F96]?.u16 { p.autoBaselineExtra = Int(Int16(bitPattern: v)) }
        if let v = recs[0x7F90]?.u16 { p.spaceBeforeAtTop = v != 0 }
        if let v = recs[0x7F9E]?.u16 { p.contentsEntry = v != 0 }
        if let v = recs[0x7F97]?.u16 { p.generated = Int(v) }
        if let v = recs[0x7F9C]?.u16 { p.hyphenation = Int(v) }
        if let v = recs[0x7F9D]?.u16 { p.maxHyphenLines = Int(v) }
        if let r = recs[0x7FE0], r.value.count >= 8 { p.table.table = r.value.u32(at: 0); p.table.cell = r.value.u32(at: 4) }
        if let v = recs[0x7F22]?.u16 { p.table.fill = Int(v) }
        if let v = recs[0x7F24]?.u16 { p.table.borderColour = Int(v) }
        if let v = recs[0x7F20]?.u16 { p.table.borderStyle = Int(v) }
        if let v = recs[0x7F21]?.i32 { p.table.borderWidth = points(v) }
        if let v = recs[0x7F60]?.i32 { p.table.columnWidth = points(v) }
        if let v = recs[0x7FE1]?.u16 { p.table.alignment = Int(v) }
        if let v = recs[0x7FE2]?.i32 { p.table.indent = points(v) }
        if let v = recs[0x7FE3]?.i32 { p.table.gap = points(v) }
        if let v = recs[0x7FE7]?.u16 { p.table.rightToLeft = v != 0 }
        if let v = recs[0x7FE8]?.u16 { p.table.splitRows = v != 0 }
    }

    /// Formatting runs over the text, in UTF-16 units: the run's style (record 0x0080), then its own records.
    public var runs: [TextRun] {
        var out: [TextRun] = [], pos = 0
        let bytesPerUnit = main.isUnicodeText ? 2 : 1
        for run in main.text.runs {
            var c = CharFormat(), p = ParaFormat()
            let recs = run.records.records
            let style = Int(recs.first { $0.code == 0x0080 }?.u32 ?? 0)
            FormatResolver.apply(styleRecords(style == 0xFFFF_FFFF ? 0 : style), char: &c, para: &p)
            // A character style other than "None" replaces all the paragraph style's character values.
            let cs = MainPart.charStyleReference(run.records)
            if cs != 0, let recs = charCache[cs] {
                var unused = ParaFormat()
                c = CharFormat()
                FormatResolver.apply(recs.filter { MainPart.characterCodes.contains($0.key) }, char: &c, para: &unused)
            }
            var own: [UInt16: Record] = [:]
            for r in recs where r.code != 0x0080 { own[r.code] = r }
            FormatResolver.apply(own, char: &c, para: &p)
            let st = style == 0xFFFF_FFFF ? 0 : style
            p.tabs = tabCache[st] ?? []
            TabRecords.apply(recs, to: &p.tabs)
            var nested = nestedCache[st] ?? [:]
            FormatResolver.collectNested(recs, into: &nested)
            FormatResolver.applyNested(nested, para: &p)
            let n = Int(run.textLength) / bytesPerUnit
            out.append(TextRun(range: pos..<pos + n, char: c, para: p, style: style == 0xFFFF_FFFF ? 0 : style,
                               charStyle: cs != 0 && charCache[cs] != nil ? cs : 0))
            pos += n
        }
        return out
    }

    /// Font names from the font list (86-byte entries hold the name as UTF-16 in their first 64 bytes; older
    /// entries hold an 8-bit name in their first 32 bytes).
    public var fontNames: [String] {
        main.text.fonts.map { e in
            if main.text.fontEntrySize == 0x56 {
                let units = stride(from: 0, to: 64, by: 2).map { e.u16(at: $0) }
                return String(decoding: units.prefix { $0 != 0 }, as: UTF16.self)
            }
            return String(decoding: e.prefix(32).prefix { $0 != 0 }, as: UTF8.self)
        }
    }

    /// RGB of colour list entry i (bytes 70–72; seen: "Red" = 218, 37, 29). Black if missing.
    public func colour(_ i: Int) -> (r: Double, g: Double, b: Double)? {
        guard let list = main.colours, i >= 0, i < list.count, list[i].count >= 73 else { return nil }
        let e = list[i]
        if i == 0 { return nil }                      // "None"
        return (Double(e[70]) / 255, Double(e[71]) / 255, Double(e[72]) / 255)
    }
}

/// A paragraph rule: how far it runs (0x7F98 / 0x7F99: 0 none, 1 to the indents, 2 only as far as the text), and the line
/// inside 0x7F9A / 0x7F9B, kept like a line object's: width (0x7E05), line style (0x7E15: 0 none, 1 solid, 2–23 and 1000
/// patterns), foreground (0x7E06) and background (0x7E0E, 0 none) colour numbers in the document's colour list. The
/// defaults are those of a new document's first style.
public struct RuleFormat: Equatable {
    public var extent = 0
    public var style = 1
    public var width: Double = 1
    public var colour = 2
    public var background = 0
    public init(extent: Int = 0, style: Int = 1, width: Double = 1, colour: Int = 2, background: Int = 0) {
        self.extent = extent; self.style = style; self.width = width; self.colour = colour; self.background = background
    }
    /// The rule takes room (its width is added to the space before or after) whenever its extent isn't none.
    public var isOn: Bool { extent != 0 }
    /// It is drawn when on, with a line style and a width.
    public var isDrawn: Bool { extent != 0 && style != 0 && width > 0 }

    public static let none = 0, toIndents = 1, toText = 2
    /// Inner codes of the line attributes a rule keeps.
    public static let widthCode: UInt16 = 0x7E05, colourCode: UInt16 = 0x7E06, backgroundCode: UInt16 = 0x7E0E,
                      styleCode: UInt16 = 0x7E15

    static func apply(_ d: [UInt32: Record], outer: UInt32, to r: inout RuleFormat) {
        func inner(_ c: UInt16) -> Record? { d[outer << 16 | UInt32(c)] }
        if let v = inner(widthCode)?.i32 { r.width = points(v) }
        if let v = inner(colourCode)?.u16 { r.colour = Int(v) }
        if let v = inner(backgroundCode)?.u16 { r.background = Int(v) }
        if let v = inner(styleCode)?.u16 { r.style = Int(v) }
    }
}
