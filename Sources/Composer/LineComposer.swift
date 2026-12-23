import CoreGraphics
import CoreText
import Foundation
import InpFormat

/// Our composition engine, implemented from our notes on how InPage lays out text. Widths come from the Mac fonts in use (InPage's
/// own font metrics are closed), everything else follows InPage's rules: where lines break, how segments form and
/// are ordered, how alignment and justification share space, and how line heights are made.
public enum SegmentKind {
    public static let rtl: UInt16 = 0x7F85, ltr: UInt16 = 0x7F80, digits: UInt16 = 0x7F89
    public static let tab: UInt16 = 0x7F00, paragraphEnd: UInt16 = 0x7F03, neutralRTL: UInt16 = 0x7F83
    /// Automatic text (U+0001: the bullet or number marker).
    public static let automatic: UInt16 = 0x7F05
}

/// A free horizontal stretch of a line band, in points from the column's left edge.
public struct Stretch: Equatable {
    public var left: Double, right: Double
    public var width: Double { right - left }
}

/// One composed line, ready to store as an InPage line record.
public struct ComposedLine: Equatable {
    public var start: Int                 // first text unit
    public var length: Int                // units
    public var height: Double             // stored height, points (with space above/below)
    public var baseline: Double           // from the line's top
    public var available: Double
    public var segments: [ComposedSegment]

    /// The line in InPage's record format.
    public var record: LineRecord {
        var w = [UInt8](repeating: 0, count: 16 + 34 * segments.count)
        w.putI32(Int32((baseline * unitsPerPoint).rounded()), at: 0)
        w.put16(UInt16(segments.count), at: 4)
        w.put16(1, at: 6)
        w.putI32(Int32((available * unitsPerPoint).rounded()), at: 12)
        for (k, s) in segments.enumerated() {
            let o = 16 + 34 * k
            w.put16(s.kind, at: o)
            w.put16(s.position, at: o + 2)
            w.put16(UInt16(2 * (s.start - start)), at: o + 4)
            w.put16(UInt16(2 * (s.end - start)), at: o + 6)
            w.putI32(Int32((s.left * unitsPerPoint).rounded()), at: o + 8)
            w.putI32(Int32((s.right * unitsPerPoint).rounded()), at: o + 12)
            w.put16(UInt16(min(0x7FFF, s.spaces)), at: o + 16)
            w.put16(UInt16(min(0x7FFF, s.kashidas)), at: o + 18)
            w.putI32(Int32((s.extra * unitsPerPoint).rounded(.down)), at: o + 22)
            w.put32(s.carry, at: o + 30)
        }
        return LineRecord(textLength: UInt32(2 * length), height: UInt32((height * unitsPerPoint).rounded()),
                          mark: 0, body: w)
    }
}

public struct ComposedSegment: Equatable {
    public var kind: UInt16
    public var position: UInt16           // 1 first in its stretch, 2 last, 3 only
    public var start: Int, end: Int       // text units
    public var left: Double, right: Double
    public var spaces: Int
    public var extra: Double              // width added to the segment's spaces by justification
    public var rtl: Bool
    /// Kashidas the segment is stretched by (stored at offset 18).
    public var kashidas = 0
    /// Auto Kerning's carry at the segment's end, as stored at offset 30 (AutoKern.stored).
    public var carry: UInt32 = AutoKern.none
}

/// Formatting and measuring for one story's text.
public final class TextMeasurer {
    public let units: [UInt16]
    public let runs: [TextRun]
    let fontNames: [String]
    private var fontCache: [String: CTFont] = [:]
    private var spaceCache: [String: Double] = [:]
    /// Metrics learned from the document's stored lines (see `Calibration`).
    public var calibration = Calibration()

    /// Marker text of bulleted and numbered paragraphs, by the position of their U+0001.
    public lazy var markers: [Int: String] = Numbering.markers(units: units, runs: runs, storyStarts: storyStarts)
    /// Where stories start (a list's count stops there).
    public var storyStarts: Set<Int> = []
    /// The document's kashida settings (off unless set from the file).
    public var kashida = KashidaSettings.off
    /// The document's typography settings the composer applies (none unless set from the file).
    public var type = TypeSettings.none

    /// One kashida in the Urdu font at text unit i (tatweels drawn, width), or nil when that font takes none
    /// (Nastaliq, or no tatweel glyph). The width is scaled by the width calibration as the font's letters are.
    public func kashidaUnit(at i: Int) -> (tatweels: Int, width: Double)? {
        let c = run(at: i).char
        guard var u = Kashida.unit(font(c, urdu: true)) else { return nil }
        if let k = calibration.fit(.init(font: c.urduFont, urdu: true), kerned: false) { u.width *= k.glyphs }
        return u
    }

    /// Index fields are measured as zero-width spaces: they take no room and give no place to break.
    public init(units: [UInt16], runs: [TextRun], fontNames: [String]) {
        self.units = IndexEntries.masked(units)
        self.runs = runs
        self.fontNames = fontNames
    }

    /// A measurer for a document's text, with its kashida and typography settings.
    public convenience init(_ main: MainPart, _ resolver: FormatResolver) {
        self.init(units: main.textUnits, runs: resolver.runs, fontNames: resolver.fontNames)
        kashida = KashidaSettings(main)
        type = TypeSettings(main)
    }

    /// The text drawn for units [a, b): control characters as spaces, a marker's U+0001 as its marker.
    public func shownText(_ a: Int, _ b: Int) -> [UInt16] {
        var out: [UInt16] = []
        for j in a..<b {
            if units[j] == 0x0001, let mk = markers[j] { out += Array(mk.utf16) }
            else if units[j] == 0x0002 { out.append(0x23) }      // the page number, measured as "#"
            else { out.append(units[j] < 0x20 ? 0x20 : units[j]) }
        }
        return out
    }

    /// Hyphenated line ends of this composing pass, with how many hyphenated lines in a row end there.
    public var hyphenRuns: [Int: Int] = [:]

    /// A left-to-right letter (hyphenation works on these only).
    static func isLatinLetter(_ u: UInt16) -> Bool {
        guard let s = Unicode.Scalar(u), !isArabicScript(u) else { return false }
        return CharacterSet.letters.contains(s)
    }

    /// Whether a line ending at e breaks a word with a hyphen: hyphenation is on and letters stand on both sides.
    public func isHyphenBreak(at e: Int) -> Bool {
        guard e > 0, e < units.count, Self.isLatinLetter(units[e - 1]), Self.isLatinLetter(units[e]) else { return false }
        return run(at: e - 1).para.hyphenation > 0
    }

    /// The width of a hyphen in the Latin font at text unit i.
    public func hyphenWidth(at i: Int) -> Double {
        let f = font(run(at: i).char, urdu: false)
        var c: UniChar = 0x2D, g: CGGlyph = 0
        guard CTFontGetGlyphsForCharacters(f, &c, &g, 1) else { return 0 }
        var adv = CGSize.zero
        CTFontGetAdvancesForGlyphs(f, .horizontal, &g, &adv, 1)
        return Double(adv.width)
    }

    public func run(at i: Int) -> TextRun {
        var lo = 0, hi = runs.count - 1
        while lo <= hi {
            let mid = (lo + hi) / 2
            if runs[mid].range.upperBound <= i { lo = mid + 1 } else if runs[mid].range.lowerBound > i { hi = mid - 1 } else { return runs[mid] }
        }
        return runs.last ?? TextRun(range: 0..<units.count, char: CharFormat(), para: ParaFormat())
    }

    public func font(_ c: CharFormat, urdu: Bool) -> CTFont {
        let idx = urdu ? c.urduFont : c.latinFont
        let name = idx >= 0 && idx < fontNames.count ? fontNames[idx] : ""
        // Latin text is set smaller beside Urdu (Reduce Latin Fontsize), in width and drawing.
        let size = urdu ? c.size : type.latinSize(c.size)
        let key = "\(name)|\(urdu)|\(size)|\(c.weight)|\(c.italic)|\(c.widthPermille)"
        if let f = fontCache[key] { return f }
        let f = FontMapper.shared.font(for: name, urdu: urdu, size: size, bold: c.weight >= 600, italic: c.italic,
                                       widthPermille: c.widthPermille)
        fontCache[key] = f
        return f
    }

    /// One formatting run's share of a measured width, before calibration (`widthParts`).
    public struct WidthParts {
        /// Our font's glyph widths, without the spaces counted below.
        public var glyphs = 0.0
        /// Spaces whose width calibration learns, × their size (× Character Space Extra for Latin).
        public var spaceUnits = 0.0
        /// Our font's width for those spaces (× the same extra).
        public var rawSpaces = 0.0
        /// Widths set by InPage's rules alone: Nastaliq space widths, character spacing, the box gap.
        public var fixed = 0.0
        public var font = 0, urdu = false
        /// Measured with Auto Kerning.
        public var kerned = false
    }

    /// The pieces of the width of [a, b), one per formatting run.
    public func widthParts(_ a: Int, _ b: Int, kashidaBefore: [Int] = []) -> [WidthParts] {
        var carry: Double?
        return widthParts(a, b, kashidaBefore: kashidaBefore, carry: &carry)
    }

    /// The same, with the auto-kerning carry passed in from the text before and out to the text after.
    public func widthParts(_ a: Int, _ b: Int, kashidaBefore: [Int] = [], carry: inout Double?) -> [WidthParts] {
        var out: [WidthParts] = []
        var i = a
        while i < b {
            let r = run(at: i)
            let e = min(b, max(i + 1, r.range.upperBound))
            var piece = shownText(i, e)
            for p in kashidaBefore.reversed() where p >= i && p < e { piece.insert(Kashida.tatweel, at: p - i) }
            let urdu = piece.contains(where: isArabicScript)
            let c = r.char
            let fontIndex = urdu ? c.urduFont : c.latinFont
            let name = fontIndex >= 0 && fontIndex < fontNames.count ? fontNames[fontIndex] : ""
            var kerned = 0.0, kernOn = false
            let s = attributedPiece(piece, c, urdu: urdu, fontName: name, carry: &carry, sum: &kerned, on: &kernOn)
            let w = CTLineGetTypographicBounds(CTLineCreateWithAttributedString(s), nil, nil, nil) + kerned
            let sp = spaceWidth(c, urdu: urdu)
            var p = WidthParts(font: fontIndex, urdu: urdu, kerned: kernOn)
            let spaces = piece.indices.filter { piece[$0] == 0x20 }
            if urdu && FontMapper.isOwnNastaliq(name) {
                // InPage's Nastaliq engine: a space after a space (not among the piece's first two characters)
                // takes the later width, others the first width. Our stand-in font's words differ from InPage's,
                // so a word's ending space also keeps the allowance calibration learns for the font.
                let later = spaces.filter { $0 >= 2 && (piece[$0 - 1] == 0x20 || piece[$0 - 1] == 0xA0) }
                let first = spaces.count - later.count
                // Our "space" between words includes the letters' change of shape at a word end; a space after a
                // space is only the space glyph.
                p.glyphs = w - Double(first) * sp - Double(later.count) * spaceGlyphWidth(c, urdu: urdu)
                p.spaceUnits = Double(first) * c.size
                p.rawSpaces = Double(first) * sp
                p.fixed = Double(first) * type.nastaliqSpace(size: c.size, widthPermille: c.widthPermille, later: false)
                    + Double(later.count) * type.nastaliqSpace(size: c.size, widthPermille: c.widthPermille, later: true)
            } else {
                // Latin spaces are wider by Character Space Extra (hypothesis from one sample).
                let extra = urdu ? 1 : Double(1000 + type.latinSpaceExtra) / 1000
                let size = urdu ? c.size : type.latinSize(c.size)
                p.glyphs = w - Double(spaces.count) * sp
                p.spaceUnits = Double(spaces.count) * size * extra
                p.rawSpaces = Double(spaces.count) * sp * extra
            }
            // Character spacing (0x7F06).
            if c.spacing != 0 { p.fixed += c.spacing * Double(spacingSteps(piece, urdu: urdu)) }
            // Boxed Styles › Text: a gap once per measured piece of a boxed run, from the ascent (InPage's fixed
            // 0.75 × size for Urdu, the font's own at the full size for Latin).
            if type.boxGap != 0 && TypeSettings.takesBoxGap(c.underline) {
                let ascent = urdu ? 0.75 * c.size
                    : Double(CTFontGetAscent(font(c, urdu: false))) * c.size / max(0.01, type.latinSize(c.size))
                p.fixed += type.boxGap(ascent: ascent)
            }
            out.append(p)
            i = e
        }
        return out
    }

    /// A piece of one run's text in its font, with Auto Kerning's amounts as kerning: Urdu text in a Nastaliq font
    /// when the setting is on; underlined text and rows of spaces end the carry, Latin text passes it on.
    func attributedPiece(_ piece: [UInt16], _ c: CharFormat, urdu: Bool, fontName: String,
                         carry: inout Double?, sum: inout Double, on: inout Bool) -> NSAttributedString {
        let f = font(c, urdu: urdu)
        let s = NSMutableAttributedString(string: String(decoding: piece, as: UTF16.self),
                                          attributes: [NSAttributedString.Key(kCTFontAttributeName as String): f])
        if let lang = textLanguage(c, urdu: urdu) {
            s.addAttribute(NSAttributedString.Key(kCTLanguageAttributeName as String), value: lang,
                           range: NSRange(location: 0, length: s.length))
        }
        let enabled = type.autoKerning && calibration.kerns(font: urdu ? c.urduFont : c.latinFont, urdu: urdu)
        on = enabled && urdu && c.underline == 0 && AutoKern.applies(toFontNamed: fontName)
        sum = AutoKern.apply(to: s, piece, font: f, char: c, urdu: urdu, fontName: fontName, on: enabled, carry: &carry)
        return s
    }

    /// Width of text units [a, b), each formatting run shaped as one piece, scaled by the calibration.
    /// `kashidaBefore`: text positions with a tatweel before them (sorted), measured as drawn.
    public func width(_ a: Int, _ b: Int, calibrated: Bool = true, kashidaBefore: [Int] = []) -> Double {
        var carry: Double?
        return width(a, b, calibrated: calibrated, kashidaBefore: kashidaBefore, carry: &carry)
    }

    /// The same, with the auto-kerning carry passed in and out.
    public func width(_ a: Int, _ b: Int, calibrated: Bool = true, kashidaBefore: [Int] = [], carry: inout Double?) -> Double {
        guard a < b else { return 0 }
        return widthParts(a, b, kashidaBefore: kashidaBefore, carry: &carry).reduce(0) { total, p in
            if calibrated, let k = calibration.fit(.init(font: p.font, urdu: p.urdu), kerned: p.kerned) {
                return total + k.glyphs * p.glyphs + k.spacePerPoint * p.spaceUnits + p.fixed
            }
            return total + p.glyphs + p.rawSpaces + p.fixed
        }
    }

    /// How many times character spacing applies in a piece of text. For Urdu it applies once per letter group
    /// (letters joined together), not per letter: joined letters can't be spaced apart. Hypothesis, chosen because
    /// it matches InPage's line breaks best on the samples (UMA: 239 of 412 lines, against 194 per letter).
    func spacingSteps(_ piece: [UInt16], urdu: Bool) -> Int {
        guard urdu else { return piece.count }
        return piece.enumerated().filter { k, u in
            u == 0x20 || k == piece.count - 1 || Self.rightJoinOnly.contains(u) || !isArabicScript(u)
        }.count
    }

    /// Letters that join only to the letter before them, so a letter group ends after them.
    static let rightJoinOnly: Set<UInt16> = [0x0622, 0x0623, 0x0624, 0x0625, 0x0627, 0x062F, 0x0630, 0x0631, 0x0632,
                                              0x0648, 0x0688, 0x0691, 0x0698, 0x06D2, 0x06D3, 0x0621, 0x0671, 0x06C0]

    /// Our font's advance for the space character alone.
    func spaceGlyphWidth(_ c: CharFormat, urdu: Bool) -> Double {
        let key = "glyph|\(c.urduFont)|\(c.latinFont)|\(urdu)|\(c.size)|\(c.weight)|\(c.widthPermille)"
        if let w = spaceCache[key] { return w }
        let s = NSAttributedString(string: " ", attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font(c, urdu: urdu)])
        let w = CTLineGetTypographicBounds(CTLineCreateWithAttributedString(s), nil, nil, nil)
        spaceCache[key] = w
        return w
    }

    /// Our font's width of one word space.
    public func spaceWidth(_ c: CharFormat, urdu: Bool) -> Double {
        let key = "\(c.urduFont)|\(c.latinFont)|\(urdu)|\(c.size)|\(c.weight)|\(c.widthPermille)"
        if let w = spaceCache[key] { return w }
        let s = NSAttributedString(string: urdu ? "ب ب" : "n n",
                                   attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font(c, urdu: urdu)])
        let t = NSAttributedString(string: urdu ? "بب" : "nn",
                                   attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font(c, urdu: urdu)])
        let w = max(0, CTLineGetTypographicBounds(CTLineCreateWithAttributedString(s), nil, nil, nil)
                    - CTLineGetTypographicBounds(CTLineCreateWithAttributedString(t), nil, nil, nil))
        spaceCache[key] = w
        return w
    }

    /// The four heights InPage keeps for a line's text: above and below the baseline (A, D) and the largest
    /// upward/downward baseline shifts (E1, E2; not applied while Nastaliq is on, so 0 here).
    public func heights(_ a: Int, _ b: Int, calibrated: Bool = true) -> (a: Double, d: Double) {
        var asc = 0.0, desc = 0.0
        var i = a
        while i < max(b, a + 1) && i < units.count {
            let r = run(at: i)
            let e = min(max(b, a + 1), max(i + 1, r.range.upperBound))
            // A paragraph mark or other control character doesn't add height to a line that has text (seen:
            // AboutFaiz, where the mark sits in a taller Latin font and the stored line height ignores it).
            if units[i..<e].allSatisfy({ $0 < 0x20 }) && (a..<b).contains(where: { units[$0] >= 0x20 }) { i = e; continue }
            // InPage's own metrics for every font, from the run's own size (TypeSettings.lineMetrics).
            let h = TypeSettings.lineMetrics(size: r.char.size)
            asc = max(asc, h.a); desc = max(desc, h.d)
            i = e
        }
        if asc == 0 && desc == 0 {          // empty line: the size of the run there
            let h = TypeSettings.lineMetrics(size: run(at: min(a, max(0, units.count - 1))).char.size)
            asc = h.a; desc = h.d
        }
        return (asc, desc)
    }
}

/// The language Arabic-script text is shaped for, from its Language (SubLanguage): Arabic or Persian letter and
/// digit forms where the font has them. Urdu (0) sets none, so the fonts' own (Urdu) forms stay.
public func textLanguage(_ c: CharFormat, urdu: Bool) -> String? {
    guard urdu else { return nil }
    switch c.subLanguage { case 1: return "ar"; case 2: return "fa"; default: return nil }
}

/// Character types for segments.
public func segmentType(_ units: [UInt16], _ i: Int, rtlParagraph: Bool) -> UInt16? {
    let u = units[i]
    switch u {
    case 0x0D: return SegmentKind.paragraphEnd
    case 0x09: return SegmentKind.tab
    case 0x01: return SegmentKind.automatic
    case 0x0660...0x0669, 0x06F0...0x06F9, 0x060B, 0x2027: return SegmentKind.digits
    case 0x0600...0x065F, 0x066A...0x06EF, 0x06FA...0x06FF, 0xFD00...0xFDFF, 0xFB50...0xFCFF, 0xFE70...0xFEFF,
         0xE001...0xE10F, 0x2026:
        return SegmentKind.rtl
    case 0x30...0x39, 0x41...0x5A, 0x61...0x7A, 0x7F...0x9F, 0xA1...0xFF, 0x20A8, 0x0100...0x024F:
        return SegmentKind.ltr
    case 0x0590...0x05FF, 0x0700...0x08FF, 0xFB1D...0xFB4F:
        // Hebrew, Syriac, Thaana, N'Ko and the Arabic supplements: right to left (our engine's own choice).
        return SegmentKind.rtl
    default:
        // Other strong left-to-right characters: letters, marks and digits of Devanagari, Bengali, Telugu, Greek,
        // Cyrillic … (InPage takes them from the bidi pass). Everything else is neutral, decided from its
        // neighbours.
        if !(0xD800...0xDFFF).contains(u), let s = Unicode.Scalar(u) {
            switch s.properties.generalCategory {
            case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter,
                 .nonspacingMark, .spacingMark, .decimalNumber:
                return SegmentKind.ltr
            default: break
            }
        }
        return nil
    }
}

public struct ParagraphComposer {
    public let m: TextMeasurer

    public init(_ m: TextMeasurer) { self.m = m }

    /// Types for [a, b): neutrals take the type of the strong characters on both sides when they agree, otherwise
    /// the paragraph's direction. A space right after a digit, ':' or ',' joins the number.
    func types(_ a: Int, _ b: Int, rtl: Bool) -> [UInt16] {
        var t = (a..<b).map { segmentType(m.units, $0, rtlParagraph: rtl) }
        let paraType = rtl ? SegmentKind.rtl : SegmentKind.ltr
        // Numbers: % - / @ after an ASCII digit, or after one of those marks that follows one, stay in the number's
        // left-to-right run, so that 2500/- and 50% read the right way round in Urdu text (InPage 4.0's
        // "punctuation after Roman digits"). ". : ," between two digits or letters of one kind join them.
        var afterDigit = false
        for k in t.indices {
            let u = m.units[a + k]
            if (0x30...0x39).contains(u) { afterDigit = true; continue }
            if [0x25, 0x2D, 0x2F, 0x40].contains(u) {
                if afterDigit && t[k] == nil { t[k] = SegmentKind.ltr }
                continue
            }
            afterDigit = false
            if t[k] == nil && k > 0 && [0x2E, 0x3A, 0x2C].contains(u),
               t[k - 1] == SegmentKind.ltr || t[k - 1] == SegmentKind.digits,
               k + 1 < t.count, let n = t[k + 1], n == t[k - 1] { t[k] = n }
        }
        var k = 0
        while k < t.count {
            guard t[k] == nil else { k += 1; continue }
            var e = k
            while e < t.count && t[e] == nil { e += 1 }
            let before = k > 0 ? t[k - 1] : nil, after = e < t.count ? t[e] : nil
            func strong(_ x: UInt16?) -> UInt16? {
                guard let x else { return nil }
                if x == SegmentKind.rtl { return SegmentKind.rtl }
                if x == SegmentKind.ltr || x == SegmentKind.digits { return SegmentKind.ltr }
                return nil
            }
            let sb = strong(before), sa = strong(after)
            let fill = (sb != nil && sb == sa) ? sb! : paraType
            for j in k..<e { t[j] = fill }
            k = e
        }
        return t.map { $0! }
    }

    /// Composes the line that starts at `pos` in the paragraph [paraStart, paraEnd), with its top at `y` in a
    /// column. `stretches(top, height)` gives the free stretches of a band of the column (wrap around objects).
    public func line(at pos: Int, paragraph paraStart: Int, _ paraEnd: Int, lineIndexInParagraph: Int? = nil,
                     y: Double, atColumnTop: Bool, forceFirstWord: Bool = true,
                     stretches: (Double, Double) -> [Stretch]) -> ComposedLine {
        let para = m.run(at: paraStart).para
        let rtl = para.rightToLeft
        let isFirst = pos == paraStart
        // Space above: only on a paragraph's first line, and not at the top of a column (SpaceBeforeAtFrameTop off).
        let spaceAbove = (isFirst && (!atColumnTop || para.spaceBeforeAtTop) ? para.spaceBefore : 0)
            + (isFirst && para.ruleAbove.isOn ? para.ruleAbove.width : 0)     // a rule above adds its room
        let lineIndex = lineIndexInParagraph ?? (isFirst ? 0 : 1)
        var bandHeight: Double = {
            let e = m.heights(pos, min(paraEnd, pos + 1)); return lineHeight(a: e.a, d: e.d, para: para).0
        }()
        var result: ComposedLine?
        // Ask for the space, fill, and ask again if the line came out taller than the band asked about.
        for _ in 0..<3 {
            var free = stretches(y + spaceAbove, bandHeight)
            if free.isEmpty { free = [Stretch(left: 0, right: 0)] }
            // Indents: the start and end sides swap in right-to-left paragraphs; at least 3pt stays.
            let startIndent = para.startIndent + (isFirst || lineIndex < para.firstIndentLines ? para.firstIndent : 0)
            let leftIndent = rtl ? para.endIndent : startIndent, rightIndent = rtl ? startIndent : para.endIndent
            let n = free.count
            let colLeft = free.first!.left, colRight = free.last!.right
            free = free.enumerated().map { k, s in
                var s = s
                if k == 0 { s.left = min(s.right - 3, s.left + max(0, leftIndent)) }
                if k == n - 1 { s.right = max(s.left + 3, s.right - max(0, rightIndent)) }
                return s
            }
            let order = rtl ? Array(free.reversed()) : free
            var segs: [ComposedSegment] = []
            var p = pos
            // Where each stretch starts, measured from the column's start edge (tab stops count from there).
            func origin(_ st: Stretch) -> Double { rtl ? colRight - st.right : st.left - colLeft }
            for (k, st) in order.enumerated() where p < paraEnd {
                let end = fill(p, paraEnd, width: st.width, start: origin(st), para: para)
                // A stretch too narrow for the next word is skipped unless it is the last one.
                if end == p || (advance(p, wordEnd(p, end), start: origin(st), para: para) > st.width
                                && (k < order.count - 1 || !forceFirstWord)) { continue }
                segs += place(p, end, in: st, rtl: rtl, alignment: para.alignment, lastLine: end >= paraEnd,
                              start: origin(st), para: para)
                p = end
            }
            if p == pos && !forceFirstWord {  // beside an object: the stretches stay empty, the caller moves down
                return ComposedLine(start: pos, length: 0, height: 0, baseline: 0, available: 0, segments: [])
            }
            if p == pos {                    // nothing fitted anywhere: one word overflows the first stretch
                let st = order.first!
                let end = fill(pos, paraEnd, width: .greatestFiniteMagnitude, limitOneWord: true, start: origin(st), para: para)
                segs = place(pos, end, in: st, rtl: rtl, alignment: para.alignment, lastLine: end >= paraEnd,
                             start: origin(st), para: para)
                p = end
            }
            segs.sort { $0.left < $1.left }
            let h = m.heights(pos, p)
            var (height, baseline) = lineHeight(a: h.a, d: h.d, para: para)
            let below = para.interLineSpacing + (p >= paraEnd ? para.spaceAfter : 0)
                + (p >= paraEnd && para.ruleBelow.isOn ? para.ruleBelow.width : 0)
            let tall = height > bandHeight + 0.01
            baseline += spaceAbove
            height += spaceAbove + below
            result = ComposedLine(start: pos, length: p - pos, height: height, baseline: baseline,
                                  available: free.reduce(0) { $0 + $1.width }, segments: segs)
            if !tall { break }
            bandHeight = height - spaceAbove - below
        }
        return result!
    }

    /// The height of the band a line starting at `pos` first asks about (its first character's line height).
    public func bandHeight(at pos: Int, paragraph paraStart: Int, _ paraEnd: Int) -> Double {
        let e = m.heights(pos, min(paraEnd, pos + 1))
        return lineHeight(a: e.a, d: e.d, para: m.run(at: paraStart).para).0
    }

    /// Line height and baseline, without space above/below. Values are worked in file units, per-mille
    /// scalings drop the fraction as InPage does.
    func lineHeight(a: Double, d: Double, para: ParaFormat) -> (Double, Double) {
        let A = (a * unitsPerPoint).rounded(), D = (d * unitsPerPoint).rounded()
        func permille(_ v: Double, _ k: Int) -> Double { k == 1000 ? v : (v * Double(k) / 1000).rounded(.towardZero) }
        let fixed = (para.lineSpacing * unitsPerPoint).rounded()
        var h: Double, base: Double
        if para.leadingStyle {
            if fixed != 0 {
                h = fixed; base = permille(fixed, 1000 - para.leadingBaseline)
            } else {
                let extra = permille(A + D, para.autoBaselineExtra)
                base = A + extra; h = extra + A + D
            }
        } else if fixed != 0 {
            h = fixed; base = (fixed / 2).rounded(.towardZero)
        } else {
            let spacing = permille(A + D, para.autoLineExtra)
            base = ((spacing + A + D) / 2).rounded(.towardZero); h = spacing + A + D
        }
        return (h / unitsPerPoint, base / unitsPerPoint)
    }

    struct Piece { var a: Int, b: Int, type: UInt16, width: Double, spaces: Int, carry: UInt32 = AutoKern.none }

    /// Width of [a, b) on a line whose text starts `start` points from the column's start edge: tabs take the
    /// room up to their stop.
    func advance(_ a: Int, _ b: Int, start: Double, para: ParaFormat?) -> Double {
        guard let para, a < b, m.units[a..<b].contains(0x09) else { return m.width(a, b) }
        return tabLayout(a, b, start: start, para: para).advance
    }

    /// How the tabs of [a, b) are laid out: each tab goes to the first stop past where it starts, else the next
    /// multiple of the default interval (36pt when 0); the start indent works as a left stop when it comes first.
    /// The text after a tab, up to the next tab or the line's end, starts at a left stop, ends at a right stop, is
    /// centred on a centre stop, or puts its first `.` (decimal) or `,` (comma) on the stop; it never moves back
    /// past the tab's start. Returns each tab's width and stop number (1-based, 0 for a default stop), and the
    /// total width.
    func tabLayout(_ a: Int, _ b: Int, start: Double, para: ParaFormat) -> (widths: [Int: Double], stops: [Int: Int], advance: Double) {
        let u = m.units
        var widths: [Int: Double] = [:], stops: [Int: Int] = [:]
        var cur = start
        var pending: (index: Int, from: Double, stop: Double, align: Int)?
        var i = a
        func settle(_ chunkA: Int, _ chunkB: Int) {
            guard let t = pending else { return }
            let textEnd = wordEnd(chunkA, chunkB)
            var tw: Double
            switch t.align {
            case 1: tw = t.stop - t.from - m.width(chunkA, textEnd)
            case 2: tw = t.stop - t.from - m.width(chunkA, textEnd) / 2
            case 3, 4:
                let mark: UInt8 = t.align == 3 ? 0x2E : 0x2C
                // InPage looks at single bytes of the text, so a letter with that byte in either half counts too.
                if let k = (chunkA..<textEnd).first(where: { UInt8(u[$0] & 0xFF) == mark || UInt8(u[$0] >> 8) == mark }) {
                    tw = t.stop - t.from - m.width(chunkA, k)
                } else {
                    tw = t.stop - t.from - m.width(chunkA, textEnd)
                }
            default: tw = t.stop - t.from
            }
            tw = max(0, min(tw, t.stop - t.from))
            widths[t.index] = tw
            cur = t.from + tw
            pending = nil
        }
        while i < b {
            var e = i
            while e < b && u[e] != 0x09 { e += 1 }
            settle(i, e)
            cur += m.width(i, e)
            guard e < b else { break }
            // A tab at e: find its stop.
            var stop: Double, align = 0, number = 0
            if let k = para.tabs.firstIndex(where: { $0.position > cur + 0.001 }) {
                stop = para.tabs[k].position; align = para.tabs[k].alignment; number = k + 1
            } else {
                let interval = para.defaultTab > 0 ? para.defaultTab : 36
                stop = ((cur / interval).rounded(.down) + 1) * interval
            }
            if para.startIndent > cur + 0.001 && para.startIndent < stop { stop = para.startIndent; align = 0; number = 0 }
            stops[e] = number
            pending = (e, cur, stop, align)
            i = e + 1
            if i >= b { settle(i, i) }
        }
        return (widths, stops, cur - start)
    }

    /// End of [p, e) without its trailing spaces and control characters.
    func wordEnd(_ p: Int, _ e: Int) -> Int {
        var e = e
        while e > p && (m.units[e - 1] == 0x20 || m.units[e - 1] < 0x20) { e -= 1 }
        return e
    }

    /// Greedy fill of [p, b) into `width`: breaks only after spaces; spaces after a word always fit (they hang
    /// past the edge); a paragraph mark ends the line; a word wider than the whole stretch is placed alone.
    /// Returns the end of the line's text.
    func fill(_ p: Int, _ b: Int, width: Double, limitOneWord: Bool = false, start: Double = 0,
              para: ParaFormat? = nil) -> Int {
        let u = m.units
        var accepted = p, i = p
        while i < b {
            if u[i] == 0x0D { return i + 1 }
            var e = i
            while e < b && u[e] != 0x20 && u[e] != 0x0D && u[e] != 0x09 { e += 1 }
            if e < b && u[e] == 0x09 { e += 1 }
            if e > i && advance(p, e, start: start, para: para) > width + 0.001 {
                if !limitOneWord, let para, para.hyphenation > 0,
                   let h = hyphenPoint(p, i, e, width: width, start: start, para: para) { return h }
                return accepted > p ? accepted : (limitOneWord ? e : p)
            }
            while e < b && u[e] == 0x20 { e += 1 }
            if e < b && u[e] == 0x0D { return e + 1 }
            accepted = max(e, i + 1)
            i = accepted
            if limitOneWord { return accepted }
        }
        return accepted
    }

    /// Hyphenation: where the word [i, e) that doesn't fit may break, with a hyphen, so that the line from p still fits. Left-to-right words
    /// only, of at least 5 letters (9 for Light); at least 2 letters stay on each side (4 for Light). Light is every InPage paragraph's
    /// default, and InPage kept 7-letter words whole under it (lite-sample-1), so Light only breaks long words. The break points are the Mac's
    /// for English (InPage's own list of points isn't known); the last one that fits is taken. None once the paragraph's limit of hyphenated
    /// lines in a row is reached.
    func hyphenPoint(_ p: Int, _ i: Int, _ e: Int, width: Double, start: Double, para: ParaFormat) -> Int? {
        let u = m.units
        // The word's letters, without punctuation at its ends.
        var a = i, b = e
        while a < b && !TextMeasurer.isLatinLetter(u[a]) { a += 1 }
        while b > a && !TextMeasurer.isLatinLetter(u[b - 1]) { b -= 1 }
        let light = para.hyphenation == 1
        let minWord = light ? 9 : 5, minSide = light ? 4 : 2
        guard b - a >= minWord, (a..<b).allSatisfy({ TextMeasurer.isLatinLetter(u[$0]) }) else { return nil }
        if para.maxHyphenLines > 0, (m.hyphenRuns[p] ?? 0) >= para.maxHyphenLines { return nil }
        let word = String(decoding: u[a..<b], as: UTF16.self) as CFString
        let locale = Locale(identifier: "en_US") as CFLocale
        guard CFStringIsHyphenationAvailableForLocale(locale) else { return nil }
        let len = CFStringGetLength(word)
        var before = len - minSide + 1
        while before > minSide {
            let loc = CFStringGetHyphenationLocationBeforeIndex(word, before, CFRange(location: 0, length: len), 0, locale, nil)
            guard loc != kCFNotFound, loc >= minSide else { return nil }
            let h = a + loc
            if len - loc >= minSide, advance(p, h, start: start, para: para) + m.hyphenWidth(at: h - 1) <= width + 0.001 {
                m.hyphenRuns[h] = (m.hyphenRuns[p] ?? 0) + 1
                return h
            }
            before = loc
        }
        return nil
    }

    /// Splits [a, b) into typed segments, puts them in visual order and applies alignment and justification.
    func place(_ a: Int, _ b: Int, in st: Stretch, rtl: Bool, alignment: Int, lastLine: Bool, start: Double = 0,
               para: ParaFormat? = nil) -> [ComposedSegment] {
        guard a < b else { return [] }
        let types = types(a, b, rtl: rtl)
        let tabs = para.flatMap { p in m.units[a..<b].contains(0x09) ? tabLayout(a, b, start: start, para: p) : nil }
        var pieces: [Piece] = []
        var k = 0
        var carry: Double?                    // Auto Kerning's carry, through the line's segments in reading order
        while k < types.count {
            var e = k
            while e < types.count && types[e] == types[k] { e += 1 }
            let pa = a + k, pb = a + e
            let spaces = (pa..<pb).filter { m.units[$0] == 0x20 || m.units[$0] == 0xA0 }.count  // tab: stop number
            var wd = types[k] == SegmentKind.paragraphEnd ? 0 : m.width(pa, pb, carry: &carry)
            let stored = !m.type.autoKerning ? AutoKern.none
                : m.run(at: pa).char.underline != 0 ? AutoKern.underlined : AutoKern.stored(carry)
            var count = spaces
            if types[k] == SegmentKind.tab, let tabs {
                wd = (pa..<pb).reduce(0) { $0 + (tabs.widths[$1] ?? 0) }
                count = tabs.stops[pa] ?? 0                 // a tab segment stores its stop's number
            }
            pieces.append(Piece(a: pa, b: pb, type: types[k], width: wd, spaces: count, carry: stored))
            k = e
        }
        func isLTR(_ t: UInt16) -> Bool { t == SegmentKind.ltr || t == SegmentKind.digits }
        // A word broken with a hyphen at the line's end: its piece takes the hyphen's width.
        if m.isHyphenBreak(at: b), let li = pieces.lastIndex(where: { $0.b == b && isLTR($0.type) }) {
            pieces[li].width += m.hyphenWidth(at: b - 1)
        }
        var visual = pieces
        if rtl {
            visual.reverse()
            var s = 0
            while s < visual.count {
                if isLTR(visual[s].type) {
                    var e = s
                    while e < visual.count && isLTR(visual[e].type) { e += 1 }
                    visual[s..<e].reverse()
                    s = e
                } else { s += 1 }
            }
        }
        // The last text piece in reading order: its trailing spaces hang and take no width.
        let lastText = pieces.lastIndex { $0.type != SegmentKind.paragraphEnd }
        var trailing = 0.0, trailingSpaces = 0
        // A line-final tab keeps its width (seen: all 4 in lite-sample-2).
        if let li = lastText, pieces[li].type != SegmentKind.tab {
            let p = pieces[li], e = wordEnd(p.a, p.b)
            trailingSpaces = (e..<p.b).filter { m.units[$0] == 0x20 }.count
            if e < p.b { trailing = p.width - m.width(p.a, e) }
        }
        let natural = pieces.reduce(0) { $0 + $1.width } - trailing
        let slack = max(0, st.width - natural)
        var align = alignment
        if align == 3 && lastLine { align = rtl ? 1 : 0 }
        var extras = [Double](repeating: 0, count: visual.count)
        var added = [Double](repeating: 0, count: visual.count)       // width each segment grows by
        var kashidas = [Int](repeating: 0, count: visual.count)
        var kashidaMode = false
        // Text set to Kashida "Always" (0x021C = 2) takes kashidas even with the document's Auto Kashida off (our
        // choice; what InPage does with the setting is open).
        let always = { (p: Int) in m.run(at: p).char.kashida == 2 }
        if (align == 3 || align == 4) && (m.kashida.auto || visual.contains { $0.type == SegmentKind.rtl && always($0.a) }) {
            // Kashida justification: once any Urdu segment of the line can take kashidas, only such segments
            // stretch, each by its places' weights; a share becomes whole kashidas and the rest goes to the
            // segment's spaces (or is lost when it has none).
            let lastTab = pieces.lastIndex { $0.type == SegmentKind.tab }.map { pieces[$0].a } ?? Int.min
            var weights = [Int](repeating: 0, count: visual.count)
            var kw = [Double](repeating: 0, count: visual.count), reps = [Int](repeating: 1, count: visual.count)
            for (i, p) in visual.enumerated() where p.type == SegmentKind.rtl && p.a >= lastTab {
                guard m.kashida.auto || always(p.a), let unit = m.kashidaUnit(at: p.a) else { continue }
                let places = Kashida.places(m.units, p.a, p.b, settings: m.kashida)
                weights[i] = places.reduce(0) { $0 + $1.weight }
                kw[i] = unit.width; reps[i] = unit.tatweels
            }
            let total = weights.reduce(0, +)
            if total > 0 {
                kashidaMode = true
                for i in visual.indices where weights[i] > 0 {
                    let share = ((slack * Double(weights[i]) / Double(total)) * unitsPerPoint).rounded(.down) / unitsPerPoint
                    // Whole kashidas within the share, measured as drawn: a kashida can break a ligature and so
                    // widen its letters, so the count drops until the stretched text fits.
                    let p = visual[i]
                    var n = Int((share / kw[i]).rounded(.down)), grown = 0.0
                    while n > 0 {
                        let at = Kashida.insertions(m.units, p.a, p.b, count: n, settings: m.kashida, tatweels: reps[i])
                        grown = m.width(p.a, p.b, kashidaBefore: at) - m.width(p.a, p.b)
                        if grown <= share { break }
                        n = max(0, min(n - 1, Int((Double(n) * share / grown).rounded(.down))))
                        grown = 0
                    }
                    let rest = share - grown
                    var spaces = visual[i].spaces
                    if let li = lastText, visual[i].a == pieces[li].a { spaces -= trailingSpaces }
                    kashidas[i] = n
                    if spaces > 0 { extras[i] = (rest * unitsPerPoint).rounded(.down) / unitsPerPoint; added[i] = grown + extras[i] }
                    else { added[i] = grown }
                }
            }
        }
        if (align == 3 || align == 4) && !kashidaMode {
            // Share of the slack: word spaces x font size x factor (1 Latin, 1/5 Urdu), fraction dropped.
            // Only the text after the line's last tab stretches.
            let lastTab = pieces.lastIndex { $0.type == SegmentKind.tab }.map { pieces[$0].a } ?? Int.min
            var weights = visual.map { p -> Double in
                if p.a < lastTab || p.type == SegmentKind.tab { return 0 }
                let f = p.type == SegmentKind.ltr ? 1.0 : 0.2
                var n = p.spaces
                if let li = lastText, p.a == pieces[li].a { n -= trailingSpaces }
                return Double(max(0, n)) * m.run(at: p.a).char.size * f
            }
            let total = weights.reduce(0, +)
            if total > 0 {
                for i in visual.indices {
                    extras[i] = ((slack * weights[i] / total) * unitsPerPoint).rounded(.down) / unitsPerPoint
                    added[i] = extras[i]
                }
            } else {
                align = rtl ? 1 : 0
            }
            weights.removeAll()
        }
        var x: Double
        switch align {
        case 1: x = st.left + slack
        case 2: x = st.left + ((slack / 2) * unitsPerPoint).rounded(.down) / unitsPerPoint
        case 3, 4: x = st.left
        default: x = rtl && alignment == 0 ? st.left : st.left
        }
        var out: [ComposedSegment] = []
        for (i, p) in visual.enumerated() {
            var w = p.width + added[i]
            if let li = lastText, p.a == pieces[li].a { w = max(0, w - trailing) }
            out.append(ComposedSegment(kind: p.type, position: 0, start: p.a, end: p.b, left: x, right: x + w,
                                       spaces: p.spaces, extra: extras[i], rtl: p.type == SegmentKind.rtl,
                                       kashidas: kashidas[i], carry: p.carry))
            x += w
        }
        // Width kashidas couldn't take: the line's last segment moves to the far edge, so both edges stay flush
        // (InPage moves its last segment by what it couldn't use).
        if kashidaMode, let last = out.indices.last, x < st.right {
            let gap = ((st.right - x) * unitsPerPoint).rounded(.down) / unitsPerPoint
            out[last].left += gap; out[last].right += gap
        }
        // Position flags within the stretch (seen): 1 first, 2 last, 3 only, 0 in between.
        for i in out.indices {
            out[i].position = (i == 0 ? 1 : 0) | (i == out.count - 1 ? 2 : 0)
        }
        return out
    }
}
