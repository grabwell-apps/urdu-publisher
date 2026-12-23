import Foundation
import InpFormat

/// Format › Sort Text… (InPage's Sort Text dialog): the paragraphs the selection touches are put in Urdu
/// alphabetical order, each by its text up to the delimiter (None: the whole paragraph; Urdu colon: up to the first
/// ":"), optionally ignoring aeraab. Each paragraph keeps its formatting. Our own rules: the order is ICU's Urdu
/// collation, Latin case is ignored, and equal keys keep their order.
public enum TextSort {
    public enum Delimiter: Int, CaseIterable { case none = 0, urduColon = 1 }

    public enum SortError: Error, Equatable { case nothingToSort, holdsObjects, holdsTables }

    /// The whole paragraphs [a, b) that `range` touches, within its story.
    public static func paragraphs(around range: Range<Int>, in units: [UInt16], story: Range<Int>) -> Range<Int> {
        var a = max(story.lowerBound, min(range.lowerBound, story.upperBound))
        while a > story.lowerBound && units[a - 1] != 0x0D { a -= 1 }
        var b = max(a, min(range.upperBound, story.upperBound))
        if b > a && range.upperBound > range.lowerBound && units[b - 1] == 0x0D { return a..<b }
        while b < story.upperBound && units[b] != 0x0D { b += 1 }
        if b < story.upperBound { b += 1 }
        return a..<b
    }

    /// The sorting key of one paragraph's text.
    public static func key(_ text: [UInt16], delimiter: Delimiter, ignoreAeraab: Bool) -> String {
        var t = text.filter { $0 != 0x0D }
        if delimiter == .urduColon, let c = t.firstIndex(of: 0x3A) { t = Array(t[..<c]) }
        // List markers and other marks aren't part of the text.
        t = t.filter { $0 >= 0x20 || $0 == 0x09 }
        var s = String(decoding: t, as: UTF16.self).trimmingCharacters(in: .whitespaces)
        if ignoreAeraab {
            s = String(String.UnicodeScalarView(s.unicodeScalars.filter {
                !((0x064B...0x065F).contains($0.value) || $0.value == 0x0670)
            }))
        }
        return s
    }

    /// The new order of `keys` (stable).
    public static func order(_ keys: [String]) -> [Int] {
        let locale = Locale(identifier: "ur")
        return keys.indices.sorted { i, j in
            let c = keys[i].compare(keys[j], options: [.caseInsensitive], range: nil, locale: locale)
            return c == .orderedSame ? i < j : c == .orderedAscending
        }
    }

    /// The sorted paragraphs as a clip to paste over `block` (whole paragraphs), or nil when already in order.
    public static func sortedClip(_ block: Range<Int>, in main: MainPart, delimiter: Delimiter,
                                  ignoreAeraab: Bool) throws -> TextClip? {
        let units = main.textUnits
        let text = Array(units[block])
        if text.contains(where: { $0 < 0x20 && $0 != 0x09 && $0 != 0x0D && $0 != 0x01 }) { throw SortError.holdsObjects }
        if main.textTableCells.contains(where: { $0.range.overlaps(block) }) { throw SortError.holdsTables }
        let clip = main.textClip(block)
        // Paragraphs of the clip (list markers are already out of it).
        var paras: [Range<Int>] = [], a = 0
        for (i, u) in clip.units.enumerated() where u == 0x0D { paras.append(a..<i + 1); a = i + 1 }
        if a < clip.units.count { paras.append(a..<clip.units.count) }
        guard paras.count > 1 else { throw SortError.nothingToSort }
        let keys = paras.map { key(Array(clip.units[$0]), delimiter: delimiter, ignoreAeraab: ignoreAeraab) }
        let order = order(keys)
        if order == Array(paras.indices) { return nil }
        // Each unit's run, then the paragraphs in the new order; the last one ends as the block did.
        var runOf: [Int] = []
        for (k, r) in clip.runs.enumerated() { runOf += Array(repeating: k, count: r.length) }
        let endsWithMark = clip.units.last == 0x0D
        var units2: [UInt16] = [], runs2: [Int] = []
        for (n, p) in order.enumerated() {
            var r = paras[p]
            let last = n == order.count - 1
            if clip.units[r.upperBound - 1] == 0x0D { r = r.lowerBound..<r.upperBound - 1 }
            units2 += clip.units[r]; runs2 += runOf[r]
            if !last || endsWithMark {
                // The mark keeps its own paragraph's formatting; one added to the old last paragraph takes its text's.
                let markRun = paras[p].upperBound - 1 < clip.units.count && clip.units[paras[p].upperBound - 1] == 0x0D
                    ? runOf[paras[p].upperBound - 1] : (r.isEmpty ? runOf[max(0, r.lowerBound - 1)] : runOf[r.upperBound - 1])
                units2.append(0x0D); runs2.append(markRun)
            }
        }
        var out = clip
        out.units = units2
        out.runs = []
        for k in runs2 {
            if let last = out.runs.indices.last, runs2.count > 0, out.runs[last].records == clip.runs[k].records {
                out.runs[last].length += 1
            } else {
                out.runs.append(TextClip.Run(length: 1, records: clip.runs[k].records))
            }
        }
        return out
    }
}
