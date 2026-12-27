import Foundation
import InpFormat

// Text formatting as InPage 4.1 offers it (M111), as recorded in the feature map and not yet checked on Windows. Only
// the behaviour is recorded there; the rules below are our own.

/// Type sizes (C-03) and the Story Editor's sizes (B-19).
public enum SizeList {
    /// The size list of the Character dialog and the formatting bar (4.1's dialog copies the ribbon's list).
    public static let sizes: [Double] = [7, 9, 10, 12, 14, 18, 24, 36, 48, 60, 72]
    /// Any size in this range can be typed (pt), in the Character dialog and in the Story Editor's settings.
    public static let range: ClosedRange<Double> = 1...1024

    /// The list entry marked for a size: the first at or above it (nil above 72 pt).
    public static func marked(for size: Double) -> Double? { sizes.first { $0 >= size - 0.0001 } }

    public static func clamped(_ size: Double) -> Double { min(range.upperBound, max(range.lowerBound, size)) }
}

/// The steps of the formatting keys and the ranges they stay in (C-08, C-17).
public enum FormatSteps {
    /// Character scaling (0x7F01, thousandths): 10%–2000%.
    public static let scaling: ClosedRange<Double> = 10...2000
    /// Narrower / Wider (InPage's Ctrl+Shift+F8 / F7) step 5%.
    public static let scalingStep: Double = 5

    public static func clampedScaling(_ percent: Double) -> Double { min(scaling.upperBound, max(scaling.lowerBound, percent)) }

    /// Scaling after one press: `wider` adds 5%, otherwise 5% comes off, within the range.
    public static func scaling(from permille: Double, wider: Bool) -> Double {
        clampedScaling((permille / 10).rounded() + (wider ? scalingStep : -scalingStep))
    }

    /// Line spacing keys (InPage's Ctrl+Shift+F5 / F6) step 1,000 units. Hypothesis: these are the file's length
    /// units, 1/2000 pt (seen for 0x7F8A and every other length), so one press is 0.5 pt; the unit of the step itself
    /// isn't confirmed.
    public static let lineSpacingStepUnits = 1000
    public static var lineSpacingStep: Double { Double(lineSpacingStepUnits) / 2000 }
    /// The Paragraph dialog's line height: 0–2,048 pt (our 0 is automatic, so a step stops at one step above it).
    public static let lineSpacingMax: Double = 2048

    /// Line height after one press, starting from the stored height, or from the font's own height when it was
    /// automatic (`automaticHeight`). The result is fixed (automatic is never stepped into).
    public static func lineSpacing(current: Double, automaticHeight: Double, looser: Bool) -> Double {
        let from = current > 0 ? current : automaticHeight
        // Kept on the half-point grid the steps walk on, in file units.
        let units = (from * 2000).rounded() + Double(looser ? lineSpacingStepUnits : -lineSpacingStepUnits)
        return min(lineSpacingMax, max(lineSpacingStep, units / 2000))
    }
}

/// Language of the text (C-10): InPage 4.1's list, Urdu or English, stored in 0x7F08 (strings 8032–8033 in list
/// order; single-byte text from older files gets 1, so 1 is English). What each value changes on the page wasn't
/// traced: our composer keeps drawing the text as before. The older SubLanguage record (0x7F0E: Urdu, Arabic,
/// Persian, a reading of a leftover tooltip, not a control) is still read for letter and digit shapes, and is still
/// written by Format › Number Shapes.
public enum TextLanguage {
    public static let names = ["Urdu", "English"]
    public static let urdu = 0, english = 1
}

/// Insert › Date & Time… (B-16): InPage 4.1's 15 formats, in its order, then our Urdu formats. The first is
/// selected when the dialog opens; the chosen text goes in as plain text, which never updates.
public enum DateTimeFormats {
    public enum Kind: Hashable {
        /// A fixed pattern (Unicode date pattern), in `Format.locale`.
        case pattern(String)
        /// The Mac's own short or long date, or its time with (medium) or without seconds (short): InPage uses
        /// Windows' settings for these.
        case date(DateFormatter.Style)
        case time(DateFormatter.Style)
        /// The Mac's time with seconds, without AM/PM.
        case timeWithoutDayPeriod
    }

    public struct Format: Identifiable, Hashable {
        public let id: String
        /// The locale of a pattern; nil = the Mac's own (the user's region).
        public let locale: String?
        public let kind: Kind
        /// One of InPage's 15 (false: ours).
        public let inPage: Bool
    }

    public static let urdu = "ur_PK@numbers=arabext"
    /// Urdu month and weekday names with Western digits (formats 2 and 3 use InPage's own name tables; that those
    /// names are Urdu is our hypothesis for an Urdu program).
    public static let urduNames = "ur_PK@numbers=latn"
    public static let english = "en_US_POSIX"

    public static let all: [Format] = {
        func p(_ n: Int, _ pattern: String, _ locale: String = english) -> Format {
            Format(id: "inpage-\(n)", locale: locale, kind: .pattern(pattern), inPage: true)
        }
        func s(_ n: Int, _ kind: Kind) -> Format { Format(id: "inpage-\(n)", locale: nil, kind: kind, inPage: true) }
        func ours(_ id: String, _ pattern: String) -> Format { Format(id: id, locale: urdu, kind: .pattern(pattern), inPage: false) }
        return [
            p(1, "d/M/yyyy"),                       // day/month/year in numbers
            p(2, "d MMMM yyyy", urduNames),         // day, month name, year
            p(3, "EEEE، d MMMM yyyy", urduNames),   // weekday, then day, month name, year
            s(4, .date(.short)),                    // Windows' short date
            s(5, .date(.long)),                     // Windows' long date
            p(6, "d MMM,yyyy"),
            p(7, "MMM d,yyyy"),
            p(8, "d-MMM-yy"),
            p(9, "d-M-yy"),
            // InPage lists this one as seconds:minutes:hours but inserts hours:minutes:seconds; ours shows what goes in.
            p(10, "HH:mm:ss"),
            s(11, .time(.medium)),                  // Windows' time
            s(12, .time(.short)),                   // without seconds
            p(13, "hh:mm"),
            s(14, .timeWithoutDayPeriod),           // Windows' time without AM/PM
            p(15, "HH:mm"),                         // 24-hour time
            ours("ur-numeric", "d/M/yyyy"),
            ours("ur-long", "d MMMM yyyy"),
            ours("ur-full", "EEEE، d MMMM yyyy"),
            ours("ur-time", "H:mm"),
            ours("ur-datetime", "d MMMM yyyy، H:mm"),
        ]
    }()

    /// The dialog's first selection.
    public static var first: Format { all[0] }

    /// The text a format gives for `date`. `region` stands in for the Mac's own settings (tests pass a fixed one).
    public static func string(_ f: Format, _ date: Date = Date(), region: Locale = .current,
                              timeZone: TimeZone = .current) -> String {
        let df = DateFormatter()
        df.timeZone = timeZone
        df.locale = f.locale.map { Locale(identifier: $0) } ?? region
        switch f.kind {
        case .pattern(let s): df.dateFormat = s
        case .date(let style): df.dateStyle = style; df.timeStyle = .none
        case .time(let style): df.dateStyle = .none; df.timeStyle = style
        case .timeWithoutDayPeriod:
            let template = DateFormatter.dateFormat(fromTemplate: "jms", options: 0, locale: region) ?? "H:mm:ss"
            df.dateFormat = withoutDayPeriod(template)
        }
        return df.string(from: date)
    }

    /// A time pattern without its AM/PM field (a, b, B outside quotes) and the spaces it leaves.
    static func withoutDayPeriod(_ pattern: String) -> String {
        var out = "", quoted = false
        for ch in pattern {
            if ch == "'" { quoted.toggle(); out.append(ch); continue }
            if !quoted && "abB".contains(ch) { continue }
            out.append(ch)
        }
        return out.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "  ", with: " ")
    }
}

/// InPage 4.1's fixed symbol keys (B-17): Alt (⌥ here) and Ctrl+Alt (⌃⌥ here) with a digit, − or =.
public enum SymbolKeys {
    /// Alt + key.
    public static let option: [String: String] = [
        "1": "\u{2795}", "2": "\u{2796}", "3": "\u{2716}", "4": "\u{2797}", "5": "\u{207C}", "6": "\u{2030}",
        "7": "\u{2606}", "8": "\u{2044}", "9": "\u{FD3F}", "0": "\u{FD3E}", "-": "\u{2026}", "=": "\u{2731}",
    ]
    /// Ctrl+Alt + key.
    public static let controlOption: [String: String] = [
        "1": "\u{2713}", "2": "\u{2717}", "3": "\u{2714}", "4": "\u{2718}", "5": "\u{201D}", "6": "\u{201C}",
        "7": "\u{261C}", "8": "\u{270D}", "9": "\u{2709}", "0": "\u{2706}",
    ]
    static let order = ["1", "2", "3", "4", "5", "6", "7", "8", "9", "0", "-", "="]
    /// InPage's Symbols gallery (Ctrl+J in 4.1): the keys' symbols, then ™ and ©.
    public static let gallery: [String] = order.compactMap { option[$0] } + order.compactMap { controlOption[$0] }
        + ["\u{2122}", "\u{00A9}"]

    /// What a symbol key types after the character `previous` (nil at the start of a story): a space goes in first
    /// unless that character is a space, except before the curly double quotes.
    public static func text(for symbol: String, after previous: UInt16?) -> String {
        if symbol == "\u{201C}" || symbol == "\u{201D}" { return symbol }
        guard let previous, previous != 0x20 else { return symbol }
        return " " + symbol
    }
}

/// A symbol and the font it's inserted in (nil: the font at the cursor).
public struct SymbolChoice: Codable, Equatable, Hashable {
    public var text: String
    public var font: String?
    public init(text: String, font: String? = nil) { self.text = text; self.font = font }
    /// A user entry that takes a default key away.
    public static let cleared = SymbolChoice(text: "")
}

/// Control-Option symbol shortcuts (B-17): InPage's Ctrl+Alt set is the default; the user's own assignments win
/// over it. A key holds one symbol and a symbol has one key; the user's table holds only what differs from the
/// defaults (an empty choice clears a default key).
public enum SymbolShortcutTable {
    public static let defaults: [String: SymbolChoice] = SymbolKeys.controlOption.mapValues { SymbolChoice(text: $0) }

    /// The keys in force.
    public static func effective(user: [String: SymbolChoice]) -> [String: SymbolChoice] {
        var out = defaults
        for (k, v) in user { if v.text.isEmpty { out.removeValue(forKey: k) } else { out[k] = v } }
        return out
    }

    /// Whether `key` types InPage's own default (so InPage's space rule applies).
    public static func isDefault(_ key: String, user: [String: SymbolChoice]) -> Bool {
        user[key] == nil && defaults[key] != nil
    }

    /// The user's table after giving `choice` the shortcut `key` (nil: none).
    public static func assigning(_ key: String?, to choice: SymbolChoice, user: [String: SymbolChoice]) -> [String: SymbolChoice] {
        var u = user.filter { $0.value != choice }
        // A default key still holding this symbol gives it up.
        for (k, v) in defaults where v == choice && k != key && u[k] == nil { u[k] = .cleared }
        if let key { u[key] = choice }
        // Only differences from the defaults are kept.
        return u.filter { defaults[$0.key] != $0.value }
    }
}

/// Tab leaders (C-20): free text, of which the first four characters are kept (0x7F93 bytes 6–13, one 2-byte
/// character per field).
public enum TabLeader {
    public static let limit = 4
    /// The list the leader field offers: none, dots, dashes, underline (InPage's list).
    public static let offered: [(name: String, text: String)] = [("None", ""), ("Dotted", "."), ("Dashed", "-"), ("Underline", "_")]

    /// The text as a stop keeps it: control characters dropped, at most four UTF-16 units.
    public static func kept(_ s: String) -> String {
        let units = s.utf16.filter { $0 >= 0x20 && $0 != 0xFFFF }
        return String(decoding: units.prefix(limit), as: UTF16.self)
    }

    /// Whether a leader draws anything (spaces alone don't).
    public static func draws(_ s: String) -> Bool { s.contains { !$0.isWhitespace } }
}

/// Paragraph › Breaks (I-17): 4.1's seven entries. 0–4 place the paragraph (COMPOSITION-NOTES, "Where a paragraph
/// starts"); 5 Section and 6 Chapter are new in 4.1. Whether those two also move the paragraph wasn't traced, so
/// ours places them anywhere.
public enum ParagraphBreak {
    public static let names = ["None", "Column", "Page", "Odd Page", "Even Page", "Section", "Chapter"]
    public static let section = 5, chapter = 6
}

/// Page numbers in sections (E-10, from I-17; a hypothesis, not yet checked on Windows): a section starts at a paragraph whose
/// break is Section (on the paragraph or its style). Counting those paragraphs in text order up to a page gives the
/// page's section and the page where it starts; the section's entry in the section table (full-edition files only)
/// gives the first number and the style. Pages before the first Section paragraph are section 1, numbered from the
/// document's own start and style (updating section 1 sets those). What InPage does with the count is
/// licence-dependent and wasn't followed, so the numbering rule itself is ours.
public enum SectionNumbering {
    public struct Entry: Equatable {
        public var number: Int, start: Int, style: Int
        public var used: Bool { number != 0 }
    }

    /// Entry `k` (0 = section 1) of an 18-byte-per-entry section table.
    public static func entry(_ k: Int, in table: [UInt8]) -> Entry? {
        let o = k * 18
        guard k >= 0, o + 6 <= table.count else { return nil }
        return Entry(number: Int(table.u16(at: o)), start: Int(table.u16(at: o + 2)), style: Int(table.u16(at: o + 4)))
    }

    /// The number and style a page shows. `sectionStarts` are the pages (any increasing count) of the Section
    /// paragraphs in text order; `page` and `firstPage` count the same way. `base` is the document's own start and
    /// style.
    public static func number(page: Int, firstPage: Int, sectionStarts: [Int], table: [UInt8]?,
                              base: (start: Int, style: Int)) -> (number: Int, style: Int) {
        var start = base.start, from = firstPage, style = base.style
        guard let table else { return (start + page - from, style) }
        // Section paragraphs up to this page, in text order: the k-th starts section k + 1. An unused entry (our
        // choice) keeps the numbering of the section before it.
        for (k, p) in sectionStarts.filter({ $0 <= page }).prefix(99).enumerated() {
            guard let e = entry(k + 1, in: table), e.used else { continue }
            start = e.start; from = p
            if (0...7).contains(e.style) { style = e.style }
        }
        return (start + page - from, style)
    }
}
