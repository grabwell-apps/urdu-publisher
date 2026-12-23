import Foundation
import CoreText
import InpFormat

/// The document's kashida settings. InPage keeps them as records of the first style ("Normal"): 0x021B Auto
/// Kashida, 0x0213 "justify with kashida", and the priorities of five kinds of place, 0x020B–0x020F (0x0210, also
/// named after Seen, isn't used here). A file without the records has them off.
public struct KashidaSettings: Equatable {
    public var auto = false
    public var connect = 12, raBa = 14, alef = 16, ha = 18, seen = 20

    public static let off = KashidaSettings()
    public init() {}

    public init(styleRecords recs: [Record]) {
        func v(_ c: UInt16) -> Int? { recs.first { $0.code == c }?.u16.map { Int($0) } }
        auto = v(0x021B) == 1 && (v(0x0213) ?? 1) != 0
        connect = v(0x020B) ?? connect; raBa = v(0x020C) ?? raBa; alef = v(0x020D) ?? alef
        ha = v(0x020E) ?? ha; seen = v(0x020F) ?? seen
    }

    public init(_ main: MainPart) {
        self.init(styleRecords: main.text.styles.first?.styleBody.records ?? [])
    }
}

/// Where kashidas (U+0640) may go in Arabic-script text, and how a number of them is spread over those places.
/// Our own rules: a place is a join between
/// two letters of one word, weighted by the document's priority for its kind.
public enum Kashida {
    public static let tatweel: UInt16 = 0x0640

    public enum Kind { case connect, raBa, alef, ha, seen }

    public struct Place: Equatable {
        /// The kashida goes before this text unit (the second letter of the join).
        public var before: Int
        public var kind: Kind
        public var weight: Int
    }

    static func isMark(_ u: UInt16) -> Bool {
        (0x0610...0x061A).contains(u) || (0x064B...0x065F).contains(u) || u == 0x0670 || (0x06D6...0x06DC).contains(u)
            || (0x06DF...0x06E4).contains(u) || u == 0x06E7 || u == 0x06E8 || (0x06EA...0x06ED).contains(u)
    }

    static func isLetter(_ u: UInt16) -> Bool {
        (0x0620...0x063F).contains(u) || (0x0641...0x064A).contains(u) || u == 0x066E || u == 0x066F
            || (0x0671...0x06D3).contains(u) || u == 0x06D5 || u == 0x06EE || u == 0x06EF || (0x06FA...0x06FC).contains(u)
            || u == 0x06FF || (0x0750...0x077F).contains(u)
    }

    /// Letters that join only to the letter before them (Unicode joining type R), and ones that don't join (U).
    static let rightJoining: Set<UInt16> = Set([0x0622, 0x0623, 0x0624, 0x0625, 0x0627, 0x0629, 0x062F, 0x0630, 0x0631,
        0x0632, 0x0648, 0x06C0, 0x06CD, 0x06CF, 0x06D2, 0x06D3, 0x06D5, 0x06EE, 0x06EF, 0x0759, 0x075A, 0x075B,
        0x076B, 0x076C, 0x0771, 0x0778, 0x0779] + Array(0x0671...0x0673) + Array(0x0675...0x0677)
        + Array(0x0688...0x0699) + Array(0x06C3...0x06CB))
    static let nonJoining: Set<UInt16> = [0x0621, 0x0674, 0x06DD]

    static func joinsBoth(_ u: UInt16) -> Bool { isLetter(u) && !rightJoining.contains(u) && !nonJoining.contains(u) }

    static let seenLetters: Set<UInt16> = [0x0633, 0x0634, 0x0635, 0x0636]
    static let haLetters: Set<UInt16> = [0x0647, 0x0629, 0x06C1, 0x06C3, 0x06BE, 0x06D5]
    static let alefLetters: Set<UInt16> = [0x0627, 0x0622, 0x0623, 0x0625, 0x0671]
    static let tallLetters: Set<UInt16> = [0x0637, 0x0638, 0x0644, 0x0643, 0x06A9, 0x06AF]
    static let raLetters: Set<UInt16> = [0x0631, 0x0632, 0x0691, 0x0698, 0x0648, 0x0624, 0x064A, 0x0649, 0x06CC, 0x06D2]

    /// The places in units[a..<b] (each a join between a letter that joins both ways and the next letter of the
    /// same word, marks in between skipped; never inside lam-alef).
    public static func places(_ units: [UInt16], _ a: Int, _ b: Int, settings s: KashidaSettings) -> [Place] {
        var out: [Place] = []
        var i = a
        while i < b {
            let x = units[i]
            guard joinsBoth(x) else { i += 1; continue }
            var j = i + 1
            while j < b && isMark(units[j]) { j += 1 }
            guard j < b, isLetter(units[j]), !nonJoining.contains(units[j]) else { i = j; continue }
            let y = units[j]
            if x == 0x0644 && alefLetters.contains(y) { i = j; continue }
            // Whether y is the word's last letter (its final form).
            var k = j + 1
            while k < b && isMark(units[k]) { k += 1 }
            let yFinal = rightJoining.contains(y) || k >= units.count || !isLetter(units[k])
            let kind: Kind
            if seenLetters.contains(x) { kind = .seen }
            else if yFinal && haLetters.contains(y) { kind = .ha }
            else if yFinal && (alefLetters.contains(y) || tallLetters.contains(y)) { kind = .alef }
            else if yFinal && raLetters.contains(y) { kind = .raBa }
            else { kind = .connect }
            let w: Int
            switch kind {
            case .connect: w = s.connect
            case .raBa: w = s.raBa
            case .alef: w = s.alef
            case .ha: w = s.ha
            case .seen: w = s.seen
            }
            if w > 0 { out.append(Place(before: j, kind: kind, weight: w)) }
            i = j
        }
        return out
    }

    /// How many kashidas each place takes when `count` are spread over `places`: each gets its weight's share,
    /// the fraction dropped (InPage's rule); the ones left over go one at a time to the places with the
    /// highest weight, in reading order (ours), round again if needed. Returns a count per place.
    public static func spread(_ count: Int, over places: [Place]) -> [Int] {
        guard count > 0, !places.isEmpty else { return places.map { _ in 0 } }
        let total = places.reduce(0) { $0 + $1.weight }
        guard total > 0 else { return places.map { _ in 0 } }
        var n = places.map { $0.weight * count / total }
        var left = count - n.reduce(0, +)
        let order = places.indices.sorted { places[$0].weight != places[$1].weight ? places[$0].weight > places[$1].weight : $0 < $1 }
        var k = 0
        while left > 0 { n[order[k % order.count]] += 1; left -= 1; k += 1 }
        return n
    }

    /// The text positions to put a tatweel before, in text order: `count` kashidas of `tatweels` tatweels each.
    public static func insertions(_ units: [UInt16], _ a: Int, _ b: Int, count: Int, settings: KashidaSettings,
                                  tatweels: Int = 1) -> [Int] {
        let p = places(units, a, b, settings: settings)
        let n = spread(count, over: p)
        return zip(p, n).flatMap { place, c in Array(repeating: place.before, count: c * tatweels) }
    }

    /// The smallest kashida, as a share of the font size. InPage's kashida is one glyph of its own font; ours
    /// is at least this wide, so it shows (the Mac's Naskh faces have tatweels from 0.02 to 0.21 em).
    public static let minimumEm = 0.2

    /// One kashida in a font: how many tatweels it is drawn with and its width; nil when the font takes none.
    public static func unit(_ font: CTFont) -> (tatweels: Int, width: Double)? {
        guard canStretch(font) else { return nil }
        let w = width(font)
        guard w > 0 else { return nil }
        let n = max(1, Int((minimumEm * CTFontGetSize(font) / w).rounded(.up)))
        return n <= 40 ? (n, Double(n) * w) : nil
    }

    /// Whether a font can take kashidas: not a Nastaliq face (InPage stretches only non-Nastaliq text; help), and
    /// it has a tatweel glyph.
    public static func canStretch(_ font: CTFont) -> Bool {
        let family = CTFontCopyFamilyName(font) as String
        if family == FontMapper.nastaliq || FontMapper.isNastaliqName(family) { return false }
        var ch = tatweel, glyph: CGGlyph = 0
        return CTFontGetGlyphsForCharacters(font, &ch, &glyph, 1) && glyph != 0
    }

    /// The width of one tatweel in a font (measured as text is, so a width setting applies).
    public static func width(_ font: CTFont) -> Double {
        let s = NSAttributedString(string: "\u{0640}", attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
        return CTLineGetTypographicBounds(CTLineCreateWithAttributedString(s), nil, nil, nil)
    }
}
