import Foundation

/// Finding text in a story (Find and Replace): plain matching on UTF-16 units, optionally ignoring the case of Latin
/// letters and only at whole words. Urdu has no case; marks and joiners count as parts of words.
public enum TextSearch {
    public struct Options: Equatable {
        public var matchCase = false
        public var wholeWord = false
        public init(matchCase: Bool = false, wholeWord: Bool = false) { self.matchCase = matchCase; self.wholeWord = wholeWord }
    }

    static func fold(_ u: UInt16) -> UInt16 {
        if u >= 0x41 && u <= 0x5A { return u + 0x20 }
        if u >= 0xC0 && u <= 0xDE && u != 0xD7 { return u + 0x20 }
        if u >= 0x391 && u <= 0x3A9 { return u + 0x20 }
        if u >= 0x410 && u <= 0x42F { return u + 0x20 }
        return u
    }

    /// Letters, digits, marks and the joiners: the parts of a word.
    public static func isWordUnit(_ u: UInt16) -> Bool {
        if u == 0x200C || u == 0x200D || u == 0x0640 { return true }
        guard let s = UnicodeScalar(u) else { return true }   // a surrogate: part of a word
        return CharacterSet.alphanumerics.contains(s)
    }

    static func matches(_ needle: [UInt16], _ units: [UInt16], at i: Int, _ o: Options, within: Range<Int>) -> Bool {
        guard i >= within.lowerBound, i + needle.count <= within.upperBound else { return false }
        for k in needle.indices {
            let a = units[i + k], b = needle[k]
            if a != b && (o.matchCase || fold(a) != fold(b)) { return false }
        }
        if o.wholeWord {
            if i > within.lowerBound, isWordUnit(units[i - 1]) { return false }
            let e = i + needle.count
            if e < within.upperBound, isWordUnit(units[e]) { return false }
        }
        return true
    }

    /// The first match at or after `from` (or, backwards, the last one ending at or before it) inside `within`.
    public static func find(_ needle: [UInt16], in units: [UInt16], within: Range<Int>, from: Int,
                            options: Options = Options(), backwards: Bool = false) -> Range<Int>? {
        guard !needle.isEmpty, within.upperBound <= units.count else { return nil }
        if backwards {
            var i = min(from, within.upperBound) - needle.count
            while i >= within.lowerBound {
                if matches(needle, units, at: i, options, within: within) { return i..<i + needle.count }
                i -= 1
            }
            return nil
        }
        var i = max(from, within.lowerBound)
        while i + needle.count <= within.upperBound {
            if matches(needle, units, at: i, options, within: within) { return i..<i + needle.count }
            i += 1
        }
        return nil
    }

    /// Every match from `from` to the end of `within`, not overlapping.
    public static func all(_ needle: [UInt16], in units: [UInt16], within: Range<Int>, from: Int? = nil,
                           options: Options = Options()) -> [Range<Int>] {
        var out: [Range<Int>] = [], at = from ?? within.lowerBound
        while let r = find(needle, in: units, within: within, from: at, options: options) {
            out.append(r)
            at = r.upperBound
        }
        return out
    }

    /// The sentence around a match, for the Context box: back to the previous sentence end and on to the next, at
    /// most `limit` units each way.
    public static func context(of r: Range<Int>, in units: [UInt16], within: Range<Int>, limit: Int = 80) -> String {
        let ends: Set<UInt16> = [0x2E, 0x06D4, 0x061F, 0x3F, 0x21, 0x0D]
        var a = r.lowerBound
        while a > within.lowerBound, r.lowerBound - a < limit, !ends.contains(units[a - 1]) { a -= 1 }
        var b = r.upperBound
        while b < within.upperBound, b - r.upperBound < limit, !ends.contains(units[b]) { b += 1 }
        if b < within.upperBound, units[b] != 0x0D { b += 1 }
        let text = units[a..<b].map { $0 == 0x0D || $0 < 0x20 ? 0x20 : $0 }
        return String(decoding: text, as: UTF16.self).trimmingCharacters(in: .whitespaces)
    }
}
