import Foundation
import InpFormat

/// A change to character formatting: each field that is set is written to the selected
/// runs.
public struct CharChange: Equatable {
    public var size: Double?               // points
    public var bold: Bool?
    public var italic: Bool?
    public var outline: Bool?
    /// Hatch (0x7F0D): 0 none, 1–6 the six hatches.
    public var hatch: Int?
    /// Kashida (0x021C): 0 None, 1 Auto, 2 Always.
    public var kashida: Int?
    public var emphasis: Int?              // 0x7F04 value (PageRenderer.Emphasis)
    public var colourIndex: Int?
    public var urduFont: String?
    public var latinFont: String?
    public var spacingPercent: Double?     // % of the font size
    public var widthPercent: Double?       // horizontal scale
    public var baselineShift: Double?      // points, stored (InPage ignores it for Nastaliq)
    /// A character style sheet to name (record 0x0004; 0 = "None"). The run's own character values stay, as in
    /// InPage.
    public var charStyle: Int?
    /// SubLanguage (0x7F0E): 0 Urdu, 1 Arabic, 2 Persian (written by Format › Number Shapes).
    public var subLanguage: Int?
    /// Language (0x7F08): 0 Urdu, 1 English (InPage 4.1's Language list, C-10).
    public var language: Int?

    public init() {}

    public var isEmpty: Bool { self == CharChange() }

    /// Takes every field `o` sets.
    public mutating func merge(_ o: CharChange) {
        size = o.size ?? size; bold = o.bold ?? bold; italic = o.italic ?? italic; outline = o.outline ?? outline
        hatch = o.hatch ?? hatch; kashida = o.kashida ?? kashida
        emphasis = o.emphasis ?? emphasis; colourIndex = o.colourIndex ?? colourIndex
        urduFont = o.urduFont ?? urduFont; latinFont = o.latinFont ?? latinFont
        spacingPercent = o.spacingPercent ?? spacingPercent; widthPercent = o.widthPercent ?? widthPercent
        baselineShift = o.baselineShift ?? baselineShift
        charStyle = o.charStyle ?? charStyle
        subLanguage = o.subLanguage ?? subLanguage
        language = o.language ?? language
    }

    /// A format with this change on top (fonts, which are list indexes, are left as they are).
    public func applied(to c: CharFormat) -> CharFormat {
        var c = c
        if let size { c.size = size; if let pm = c.spacingPermille { c.spacing = size * pm / 1000 } }
        if let bold { c.weight = bold ? 700 : 400 }
        if let italic { c.italic = italic }
        if let outline { c.outline = outline; c.charOutline = outline }
        if let hatch { c.hatch = hatch }
        if let kashida { c.kashida = kashida }
        if let emphasis { c.underline = emphasis }
        if let colourIndex { c.colourIndex = colourIndex }
        if let spacingPercent { c.spacingPermille = spacingPercent * 10; c.spacing = c.size * spacingPercent / 100 }
        if let widthPercent { c.widthPermille = widthPercent * 10 }
        if let baselineShift { c.baselineShift = baselineShift }
        if let subLanguage { c.subLanguage = subLanguage }
        if let language { c.language = language }
        return c
    }

    /// The records for this change. New font names are added to the document's font list.
    public func records(_ main: inout MainPart) -> [Record] {
        var out: [Record] = []
        if let size { out.append(Record(code: 0x7F00, u32: UInt32(bitPattern: Int32((size * 2000).rounded())))) }
        if let widthPercent { out.append(Record(code: 0x7F01, u16: UInt16(clamping: Int((widthPercent * 10).rounded())))) }
        if let bold { out.append(Record(code: 0x7F02, u16: bold ? 700 : 400)) }
        if let italic { out.append(Record(code: 0x7F03, u16: italic ? 1 : 0)) }
        if let emphasis { out.append(Record(code: 0x7F04, u16: UInt16(clamping: emphasis))) }
        if let baselineShift {
            out.append(Record(code: 0x7F05, u32: UInt32(bitPattern: Int32((baselineShift * 2000).rounded()))))
        }
        if let spacingPercent {
            let permille = Int16(clamping: Int((spacingPercent * 10).rounded()))
            out.append(Record(code: 0x7F06, u32: 0x3FFF_0000 | UInt32(UInt16(bitPattern: permille))))
        }
        if let colourIndex { out.append(Record(code: 0x7F07, u16: UInt16(clamping: colourIndex))) }
        if let outline {
            // Both flags: InPage reads 0x7F0A for Latin text and 0x7F0C (CharOutline) for Urdu glyphs.
            out.append(Record(code: 0x7F0A, u16: outline ? 1 : 0))
            out.append(Record(code: 0x7F0C, u16: outline ? 1 : 0))
        }
        if let hatch { out.append(Record(code: 0x7F0D, u16: UInt16(clamping: hatch))) }
        if let kashida { out.append(Record(code: 0x021C, u16: UInt16(clamping: kashida))) }
        if let subLanguage { out.append(Record(code: 0x7F0E, u16: UInt16(clamping: subLanguage))) }
        if let language { out.append(Record(code: 0x7F08, u16: UInt16(clamping: language))) }
        if let latinFont { out.append(Record(code: 0x0201, u16: UInt16(clamping: main.fontIndex(named: latinFont)))) }
        if let urduFont { out.append(Record(code: 0x0202, u16: UInt16(clamping: main.fontIndex(named: urduFont)))) }
        return out
    }
}

/// A change to paragraph formatting, written to every run of the paragraphs it applies to.
public struct ParaChange: Equatable {
    public var alignment: Int?             // 0 left, 1 right, 2 centre, 3 justify, 4 justify all lines
    public var startIndent: Double?
    public var endIndent: Double?
    public var firstIndent: Double?
    public var lineSpacing: Double?        // fixed line height in points; 0 = automatic
    public var interLineSpacing: Double?
    public var spaceBefore: Double?
    public var spaceAfter: Double?
    public var rightToLeft: Bool?
    public var keepTogether: Bool?
    public var keepWithNext: Bool?
    public var widows: Int?
    public var orphans: Int?
    public var defaultTab: Double?
    /// Rules above and below: extent (0x7F98, 0x7F99) and the line inside 0x7F9A / 0x7F9B, set as a whole.
    public var ruleAbove: RuleFormat?
    public var ruleBelow: RuleFormat?
    /// The list record (0x7F9F), set as a whole. Used by style sheets; paragraphs use the list commands, which
    /// also add or remove the marker.
    public var bullet: BulletFormat?
    /// Paragraph › Add to Table of Contents (0x7F9E; hypothesis).
    public var contentsEntry: Bool?
    /// Where the paragraph may start (0x7F89): 0 anywhere, 1 column, 2 page, 3 odd page, 4 even page.
    public var startAt: Int?
    /// Format › Hyphenation: 0 none, 1 light, 2 heavy (0x7F9C); most hyphenated lines in a row (0x7F9D).
    public var hyphenation: Int?
    public var maxHyphenLines: Int?

    public init() {}

    public var isEmpty: Bool { self == ParaChange() }

    /// Takes every field `o` sets.
    public mutating func merge(_ o: ParaChange) {
        alignment = o.alignment ?? alignment; startIndent = o.startIndent ?? startIndent
        endIndent = o.endIndent ?? endIndent; firstIndent = o.firstIndent ?? firstIndent
        lineSpacing = o.lineSpacing ?? lineSpacing; interLineSpacing = o.interLineSpacing ?? interLineSpacing
        spaceBefore = o.spaceBefore ?? spaceBefore; spaceAfter = o.spaceAfter ?? spaceAfter
        rightToLeft = o.rightToLeft ?? rightToLeft; keepTogether = o.keepTogether ?? keepTogether
        keepWithNext = o.keepWithNext ?? keepWithNext; widows = o.widows ?? widows; orphans = o.orphans ?? orphans
        defaultTab = o.defaultTab ?? defaultTab
        ruleAbove = o.ruleAbove ?? ruleAbove; ruleBelow = o.ruleBelow ?? ruleBelow
        bullet = o.bullet ?? bullet
        contentsEntry = o.contentsEntry ?? contentsEntry
        startAt = o.startAt ?? startAt
        hyphenation = o.hyphenation ?? hyphenation; maxHyphenLines = o.maxHyphenLines ?? maxHyphenLines
    }

    /// A format with this change on top.
    public func applied(to p: ParaFormat) -> ParaFormat {
        var p = p
        if let alignment { p.alignment = alignment }
        if let startIndent { p.startIndent = startIndent }
        if let endIndent { p.endIndent = endIndent }
        if let firstIndent { p.firstIndent = firstIndent }
        if let lineSpacing { p.lineSpacing = lineSpacing }
        if let interLineSpacing { p.interLineSpacing = interLineSpacing }
        if let spaceBefore { p.spaceBefore = spaceBefore }
        if let spaceAfter { p.spaceAfter = spaceAfter }
        if let rightToLeft { p.rightToLeft = rightToLeft }
        if let keepTogether { p.keepTogether = keepTogether }
        if let keepWithNext { p.keepWithNext = keepWithNext }
        if let widows { p.widows = widows }
        if let orphans { p.orphans = orphans }
        if let defaultTab { p.defaultTab = defaultTab }
        if let ruleAbove { p.ruleAbove = ruleAbove }
        if let ruleBelow { p.ruleBelow = ruleBelow }
        if let bullet { p.bullet = bullet }
        if let contentsEntry { p.contentsEntry = contentsEntry }
        if let startAt { p.startAt = startAt }
        if let hyphenation { p.hyphenation = hyphenation }
        if let maxHyphenLines { p.maxHyphenLines = maxHyphenLines }
        return p
    }

    public var records: [Record] {
        func length(_ code: UInt16, _ v: Double?) -> Record? {
            v.map { Record(code: code, u32: UInt32(bitPattern: Int32(($0 * 2000).rounded()))) }
        }
        func flag(_ code: UInt16, _ v: Int?) -> Record? { v.map { Record(code: code, u16: UInt16(clamping: $0)) } }
        return [
            flag(0x7F80, alignment),
            length(0x7F81, startIndent), length(0x7F82, endIndent), length(0x7F83, firstIndent),
            flag(0x7F85, widows), flag(0x7F86, orphans),
            flag(0x7F87, keepTogether.map { $0 ? 1 : 0 }), flag(0x7F88, keepWithNext.map { $0 ? 1 : 0 }),
            length(0x7F8A, lineSpacing), length(0x7F8B, interLineSpacing),
            length(0x7F8E, spaceBefore), length(0x7F8F, spaceAfter),
            flag(0x7F92, rightToLeft.map { $0 ? 1 : 0 }),
            length(0x7F8D, defaultTab),
            flag(0x7F98, ruleAbove?.extent), flag(0x7F99, ruleBelow?.extent),
            flag(0x7F9E, contentsEntry.map { $0 ? 1 : 0 }),
            flag(0x7F89, startAt),
            flag(0x7F9C, hyphenation), flag(0x7F9D, maxHyphenLines),
        ].compactMap { $0 } + (ruleAbove.map { Self.ruleRecords(0x7F9A, $0) } ?? [])
            + (ruleBelow.map { Self.ruleRecords(0x7F9B, $0) } ?? []) + (bullet.map { [$0.record] } ?? [])
    }
}

extension ParaChange {
    /// A rule record: the outer code holding one inner 4-byte length record.
    static func nested(_ outer: UInt16, _ inner: UInt16, _ v: Double) -> Record {
        var value: [UInt8] = [UInt8(inner & 0xFF), UInt8(inner >> 8)]
        value += (0..<4).map { UInt8((UInt32(bitPattern: Int32((v * 2000).rounded())) >> (8 * UInt32($0))) & 0xFF) }
        return Record(code: outer, value: value)
    }

    /// The outer code holding one inner 2-byte record.
    static func nested(_ outer: UInt16, _ inner: UInt16, short v: Int) -> Record {
        let u = UInt16(clamping: v)
        return Record(code: outer, value: [UInt8(inner & 0xFF), UInt8(inner >> 8), UInt8(u & 0xFF), UInt8(u >> 8)])
    }

    /// A rule's line, one nested record per attribute, as InPage keeps them in a style.
    static func ruleRecords(_ outer: UInt16, _ r: RuleFormat) -> [Record] {
        [nested(outer, RuleFormat.widthCode, r.width),
         nested(outer, RuleFormat.colourCode, short: r.colour),
         nested(outer, RuleFormat.backgroundCode, short: r.background),
         nested(outer, RuleFormat.styleCode, short: r.style)]
    }
}

/// What Bullets… or Numbering… sets on the selected paragraphs.
public struct BulletChange: Equatable {
    /// 0 removes the list; 1–9 number types; 10 a bullet.
    public var type: Int
    public var bullet: UInt16 = 0
    /// The start number of level-1 items.
    public var start = 1
    public var characterStyle = 0
    /// The indent step: a new list item's start indent moves by it (and back again when the list is removed).
    public var indent = 36.0
    public init(type: Int, bullet: UInt16 = 0, start: Int = 1, characterStyle: Int = 0, indent: Double = 36) {
        self.type = type; self.bullet = bullet; self.start = start; self.characterStyle = characterStyle
        self.indent = indent
    }
}

/// The three kinds of list a toggle command turns on or off (InPage's paragraph palette buttons).
public enum ListKind {
    case bullet, number, multiLevel
    public func matches(_ b: BulletFormat) -> Bool {
        switch self {
        case .bullet: return b.isBullet
        case .number: return b.isNumbering
        case .multiLevel: return b.isMultiLevel
        }
    }
}

public enum Formatter {
    /// The paragraphs (whole, including their 0x0D) that text range [range) touches.
    public static func paragraphRange(_ units: [UInt16], _ range: Range<Int>) -> Range<Int> {
        var a = min(range.lowerBound, units.count), b = min(max(range.upperBound, a), units.count)
        while a > 0 && units[a - 1] != 0x0D { a -= 1 }
        if b == a || (b > 0 && units[b - 1] != 0x0D) { while b < units.count && units[b] != 0x0D { b += 1 } ; b = min(b + 1, units.count) }
        return a..<b
    }

    /// Applies a paragraph style to every paragraph [range) touches. Local paragraph formatting is cleared; local
    /// character formatting stays unless `clearCharacter`.
    /// Applies paragraph style `slot`. A paragraph whose new style makes it a list item gets the marker and tab at
    /// its start; one whose style has no list loses them (InPage does both). Returns the selection, moved with the
    /// text.
    @discardableResult
    public static func applyStyle(_ slot: Int, to range: Range<Int>, clearCharacter: Bool = false,
                                  in main: inout MainPart, calibration: Calibration) throws -> Range<Int> {
        let p = paragraphRange(main.textUnits, range)
        guard !p.isEmpty else { return range }
        let story = main.storyIndexes.first { $0.textRange.contains(p.lowerBound) }
        let clear = clearCharacter ? MainPart.paragraphCodes.union(MainPart.characterCodes) : MainPart.paragraphCodes
        try main.updateRuns(p) { recs in
            recs.removeAll { clear.contains($0.code) }
            let ref = Record(code: 0x0080, u32: UInt32(slot))
            if let j = recs.firstIndex(where: { $0.code == 0x0080 }) { recs[j] = ref } else { recs.insert(ref, at: 0) }
        }
        // Markers to add or take away, last paragraph first so earlier positions stay valid.
        let units = main.textUnits, runs = FormatResolver(main).runs
        var starts = [p.lowerBound]
        for i in p where i + 1 < p.upperBound && units[i] == 0x0D { starts.append(i + 1) }
        var delta = 0, before = 0, after = 0
        for s in starts.reversed() {
            let list = runs.first { $0.range.contains(s) }?.para.bullet.isList ?? false
            let has = units[s] == 0x0001 && s + 1 < units.count && units[s + 1] == 0x09
            if list && !has {
                let first = main.runRecordsBody(at: s)
                try main.replaceText(s..<s, with: [0x0001, 0x09])
                if let first { try main.updateRuns(s..<s + 2) { $0 = first } }
                delta += 2; after += 2
                if s < range.lowerBound { before += 2 }
            } else if !list && has {
                try main.replaceText(s..<s + 2, with: [])
                delta -= 2; after -= 2
                if s < range.lowerBound { before -= 2 }
            }
        }
        if delta == 0 || story == nil {
            StoryComposer().reflow(&main, range: p, calibration: calibration)
            return range
        }
        StoryComposer().recompose(&main, story: story!, from: p.lowerBound, to: story!.textRange.upperBound + delta,
                                  calibration: calibration, unchangedAfter: (p.upperBound, delta))
        let lo = max(p.lowerBound, range.lowerBound + before)
        return lo..<max(lo, range.upperBound + after)
    }

    /// Re-composes the text that uses any of `slots` (or styles based on them) after those styles changed.
    public static func restyled(_ slots: Set<Int>, in main: inout MainPart, calibration: Calibration) {
        var all = slots
        for s in slots { all.formUnion(main.styleDescendants(s)) }
        var lo = Int.max, hi = Int.min, pos = 0
        let bytesPerUnit = main.isUnicodeText ? 2 : 1
        for run in main.text.runs {
            let n = Int(run.textLength) / bytesPerUnit
            if let v = run.records.first(0x0080)?.u32, all.contains(Int(v)) { lo = min(lo, pos); hi = max(hi, pos + n) }
            pos += n
        }
        guard lo < hi else { return }
        StoryComposer().reflow(&main, range: lo..<hi, calibration: calibration)
    }

    /// Takes the local formatting at the start of [range) into its paragraph style, and removes the same local
    /// values from the paragraphs [range) touches (InPage's "redefine style sheet from the selected text").
    /// Returns the style's slot.
    @discardableResult
    public static func redefineStyle(from range: Range<Int>, in main: inout MainPart,
                                     calibration: Calibration) throws -> Int? {
        let units = main.textUnits
        guard !units.isEmpty else { return nil }
        var pos = 0, local: [Record] = [], slot = 0
        let at = min(range.lowerBound, units.count - 1)
        for run in main.text.runs {
            let n = Int(run.textLength) / 2
            if at < pos + n {
                slot = Int(run.records.first(0x0080)?.u32 ?? 0)
                local = run.records.runBody.records.filter {
                    MainPart.characterCodes.contains($0.code) || MainPart.paragraphCodes.contains($0.code)
                }
                break
            }
            pos += n
        }
        guard let st = main.styleList.first(where: { $0.slot == slot }) else { return nil }
        guard !local.isEmpty else { return slot }
        try main.setStyle(slot: slot, name: st.name, key: st.key, base: st.base, set: local)
        let p = paragraphRange(units, range)
        try main.updateRuns(p) { recs in recs.removeAll { r in local.contains(r) } }
        restyled([slot], in: &main, calibration: calibration)
        return slot
    }

    /// Applies a character change to [range) and re-composes the stories it touches.
    public static func apply(_ change: CharChange, to range: Range<Int>, in main: inout MainPart,
                             calibration: Calibration) throws {
        guard !change.isEmpty, !range.isEmpty else { return }
        let recs = change.records(&main)
        if !recs.isEmpty { try main.setRunRecords(range, set: recs) }
        if let cs = change.charStyle { try setCharStyle(cs, on: range, in: &main) }
        StoryComposer().reflow(&main, range: range, calibration: calibration)
    }

    /// Names character style `slot` on the runs of [range) (record 0x0004, placed before the paragraph style's
    /// 0x0080 as in InPage's runs); "None" takes the record away. The runs' own character values are kept, as in
    /// InPage, except those that only repeat their paragraph style's value: they change nothing without a
    /// character style but would hide the style's value (a decision of ours).
    static func setCharStyle(_ slot: Int, on range: Range<Int>, in main: inout MainPart) throws {
        if slot != 0 { main.ensureCharacterTable() }
        let resolver = FormatResolver(main)
        try main.updateRuns(range) { recs in
            recs.removeAll { $0.code == 0x0004 }
            guard slot != 0 else { return }
            let style = Int(recs.first { $0.code == 0x0080 }?.u32 ?? 0)
            let paragraph = resolver.styleRecords(style == 0xFFFF_FFFF ? 0 : style)
            recs.removeAll { MainPart.characterCodes.contains($0.code) && paragraph[$0.code]?.value == $0.value }
            recs.insert(Record(code: 0x0004, u32: UInt32(slot)), at: recs.firstIndex { $0.code == 0x0080 } ?? 0)
        }
    }

    /// Re-composes the text that uses any of character styles `slots` (or styles based on them) after those
    /// styles changed.
    public static func charRestyled(_ slots: Set<Int>, in main: inout MainPart, calibration: Calibration) {
        var all = slots
        for s in slots { all.formUnion(main.charStyleDescendants(s)) }
        all.remove(0)   // "None" only matters through the styles based on it; text naming it doesn't use it
        var lo = Int.max, hi = Int.min, pos = 0
        for run in main.text.runs {
            let n = Int(run.textLength) / 2
            if all.contains(MainPart.charStyleReference(run.records)) { lo = min(lo, pos); hi = max(hi, pos + n) }
            pos += n
        }
        guard lo < hi else { return }
        StoryComposer().reflow(&main, range: lo..<hi, calibration: calibration)
    }

    /// Applies a paragraph change to every paragraph [range) touches and re-composes.
    public static func apply(_ change: ParaChange, to range: Range<Int>, in main: inout MainPart,
                             calibration: Calibration) throws {
        guard !change.isEmpty else { return }
        let p = paragraphRange(main.textUnits, range)
        guard !p.isEmpty else { return }
        try setParagraphRecords(change.records, on: p, in: &main)
        StoryComposer().reflow(&main, range: p, calibration: calibration)
    }

    /// Writes paragraph records on [p): rule records (0x7F9A/0x7F9B) replace the run's record with the same inner
    /// code; the others replace by code.
    static func setParagraphRecords(_ recs: [Record], on p: Range<Int>, in main: inout MainPart) throws {
        let plain = recs.filter { $0.code != 0x7F9A && $0.code != 0x7F9B }
        let nested = recs.filter { $0.code == 0x7F9A || $0.code == 0x7F9B }
        try main.updateRuns(p) { run in
            for r in plain {
                if let j = run.firstIndex(where: { $0.code == r.code }) { run[j] = r } else { run.append(r) }
            }
            for r in nested {
                run.removeAll { $0.code == r.code && $0.inner?.code == r.inner?.code }
                run.append(r)
            }
        }
    }

    /// Sets the tab stops (and optionally the default interval) of every paragraph [range) touches: each run gets
    /// the records that turn its style's stops into `tabs`.
    public static func setTabs(_ tabs: [TabStop], defaultTab: Double?, on range: Range<Int>, in main: inout MainPart,
                               calibration: Calibration) throws {
        let p = paragraphRange(main.textUnits, range)
        guard !p.isEmpty else { return }
        let r = FormatResolver(main)
        let wanted = Array(tabs.sorted { $0.position < $1.position }.prefix(TabRecords.limit))
        try main.updateRuns(p) { run in
            let style = Int(run.first { $0.code == 0x0080 }?.u32 ?? 0)
            run.removeAll { $0.code == 0x7F93 }
            run += TabRecords.records(from: r.styleTabs(style == 0xFFFF_FFFF ? 0 : style), to: wanted)
            if let d = defaultTab {
                let rec = Record(code: 0x7F8D, u32: UInt32(bitPattern: Int32((d * 2000).rounded())))
                if let j = run.firstIndex(where: { $0.code == 0x7F8D }) { run[j] = rec } else { run.append(rec) }
            }
        }
        StoryComposer().reflow(&main, range: p, calibration: calibration)
    }

    /// A paragraph as list commands see it.
    struct ListPara {
        var range: Range<Int>          // the whole paragraph, with its 0x0D
        var format: BulletFormat
        var inList: Bool
        var startIndent: Double
    }

    /// The paragraphs of the story holding `range`, and which of them `range` touches.
    static func listParagraphs(_ main: MainPart, _ range: Range<Int>) -> (all: [ListPara], selected: Range<Int>, story: StoryIndex)? {
        guard let story = main.storyIndexes.first(where: { $0.textRange.contains(range.lowerBound) })
                ?? main.storyIndexes.first(where: { $0.textRange.upperBound == range.lowerBound && !$0.textRange.isEmpty })
        else { return nil }
        let units = main.textUnits
        let runs = FormatResolver(main).runs
        var all: [ListPara] = []
        var p = story.textRange.lowerBound, k = 0
        while p < story.textRange.upperBound {
            var e = p
            while e < story.textRange.upperBound && units[e] != 0x0D { e += 1 }
            e = min(e + 1, story.textRange.upperBound)
            while k < runs.count - 1 && runs[k].range.upperBound <= p { k += 1 }
            let para = runs.isEmpty ? ParaFormat() : runs[k].para
            all.append(ListPara(range: p..<e, format: para.bullet, inList: para.bullet.isList && units[p] == 0x0001,
                                startIndent: para.startIndent))
            p = e
        }
        let lo = all.firstIndex { $0.range.contains(range.lowerBound) } ?? max(0, all.count - 1)
        let hi = range.isEmpty ? lo : (all.lastIndex { $0.range.lowerBound < range.upperBound } ?? lo)
        return (all, lo..<(max(lo, hi) + 1), story)
    }

    /// The type and bullet of the nearest list item of the same kind at `level`: looking back, then forward,
    /// through the list items next to paragraph i (InPage does the same before using its defaults).
    static func neighbour(_ kind: ListKind, level: Int, at i: Int, in all: [ListPara]) -> BulletFormat? {
        var j = i - 1
        while j >= 0 && all[j].inList {
            if kind.matches(all[j].format) && all[j].format.level == level { return all[j].format }
            j -= 1
        }
        j = i + 1
        while j < all.count && all[j].inList {
            if kind.matches(all[j].format) && all[j].format.level == level { return all[j].format }
            j += 1
        }
        return nil
    }

    /// Rewrites the list state of the selected paragraphs. `target` gives each one's new format (nil = not a
    /// list) and start indent. Paragraphs that join a list get U+0001 and a tab at their start (InPage does the
    /// same); those that leave lose them and get an empty 0x7F9F. Returns the selection, moved with the text.
    static func rewriteLists(on range: Range<Int>, in main: inout MainPart, calibration: Calibration,
                             _ target: (Int, ListPara, [ListPara]) -> (BulletFormat?, Double)?) throws -> Range<Int> {
        guard let (all, selected, story) = listParagraphs(main, range) else { return range }
        var delta = 0, shiftBefore = 0, shiftAfter = 0
        for i in selected.reversed() {
            let para = all[i]
            guard let (format, indent) = target(i, para, all) else { continue }
            let s = para.range.lowerBound
            var end = para.range.upperBound
            if format != nil, !para.inList {
                let first = main.runRecordsBody(at: s)
                try main.replaceText(s..<s, with: [0x0001, 0x09])
                if let first { try main.updateRuns(s..<s + 2) { $0 = first } }
                delta += 2; end += 2
                if s < range.lowerBound { shiftBefore += 2 }
                shiftAfter += 2
            } else if format == nil && para.inList {
                try main.replaceText(s..<s + 2, with: [])
                delta -= 2; end -= 2
                if s < range.lowerBound { shiftBefore -= 2 }
                shiftAfter -= 2
            }
            var p = ParaChange()
            p.startIndent = max(0, indent)
            try setParagraphRecords([(format ?? BulletFormat()).record] + p.records, on: s..<end, in: &main)
        }
        let first = all[selected.lowerBound].range.lowerBound, last = all[selected.upperBound - 1].range.upperBound
        StoryComposer().recompose(&main, story: story, from: first, to: story.textRange.upperBound + delta,
                                  calibration: calibration, unchangedAfter: (last, delta))
        let lo = max(first, range.lowerBound + shiftBefore)
        return lo..<max(lo, range.upperBound + shiftAfter)
    }

    /// Bullets… / Numbering… on the selection: list items keep their level and indent and take the new type;
    /// other paragraphs become level-1 items whose start indent moves by the indent step (to the step itself when a
    /// range is selected). Type 0 takes the selected items out of their list, moving their indent back.
    @discardableResult
    public static func setBullets(_ change: BulletChange, on range: Range<Int>, in main: inout MainPart,
                                  calibration: Calibration) throws -> Range<Int> {
        try rewriteLists(on: range, in: &main, calibration: calibration) { _, para, _ in
            if change.type == 0 {
                return para.inList ? (nil, para.startIndent - change.indent) : nil
            }
            var f = BulletFormat(level: para.inList ? para.format.level : 1, type: change.type,
                                 characterStyle: change.characterStyle)
            if change.type == BulletFormat.bulletType { f.bullet = change.bullet } else { f.start = change.start }
            if para.inList { return (f, para.startIndent) }
            return (f, range.isEmpty ? para.startIndent + change.indent : change.indent)
        }
    }

    /// The paragraph palette's list buttons: when every selected paragraph is already a list of this kind, the
    /// list is removed; otherwise each paragraph becomes one, at its own level (1 for new items), with the type and
    /// bullet of a neighbour at that level or else the defaults for the level.
    @discardableResult
    public static func toggleList(_ kind: ListKind, defaults: ListDefaults, on range: Range<Int>,
                                  in main: inout MainPart, calibration: Calibration) throws -> Range<Int> {
        guard let (all, selected, _) = listParagraphs(main, range) else { return range }
        let on = selected.allSatisfy { all[$0].inList && kind.matches(all[$0].format) }
        if on { return try setBullets(BulletChange(type: 0, indent: defaults.indent), on: range, in: &main,
                                      calibration: calibration) }
        return try rewriteLists(on: range, in: &main, calibration: calibration) { i, para, all in
            let level = para.inList ? para.format.level : 1
            var f = BulletFormat(level: level, type: 0, start: 1)
            switch kind {
            case .bullet:
                f.type = BulletFormat.bulletType
                f.bullet = neighbour(.bullet, level: level, at: i, in: all)?.bullet ?? defaults.bullet(level: level)
                f.start = 0
            case .number:
                f.type = neighbour(.number, level: level, at: i, in: all)?.type ?? defaults.number(level: level)
            case .multiLevel:
                // As InPage does it: a level-1 bullet, Urdu-letter, Urdu-number or Abjad item gets 1, 2, 3.
                f.type = level == 1 && para.inList && [10, 4, 5, 6].contains(para.format.type) ? 2 : BulletFormat.multiLevelType
            }
            if para.inList { return (f, para.startIndent) }
            return (f, range.isEmpty ? para.startIndent + defaults.indent : defaults.indent)
        }
    }

    /// Raises or lowers the level (1–5) of the selected list items by one: the start indent moves by the indent
    /// step, and the type and bullet come from a neighbour at the new level or else the defaults for it.
    public static func changeLevel(by step: Int, defaults: ListDefaults, on range: Range<Int>, in main: inout MainPart,
                                   calibration: Calibration) throws {
        _ = try rewriteLists(on: range, in: &main, calibration: calibration) { i, para, all in
            guard para.inList else { return nil }
            let level = max(1, min(5, para.format.level + step))
            guard level != para.format.level else { return nil }
            var f = para.format
            f.level = level
            if f.type == BulletFormat.bulletType {
                f.bullet = neighbour(.bullet, level: level, at: i, in: all)?.bullet ?? defaults.bullet(level: level)
            } else if f.type != BulletFormat.multiLevelType {
                f.type = neighbour(.number, level: level, at: i, in: all)?.type ?? defaults.number(level: level)
            }
            return (f, para.startIndent + Double(level - para.format.level) * defaults.indent)
        }
    }
}
