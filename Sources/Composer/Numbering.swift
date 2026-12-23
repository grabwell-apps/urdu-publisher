import Foundation

/// Bullet and number markers. A list paragraph starts with U+0001 and a tab; the U+0001 is drawn as its marker.
/// Counting follows InPage's rule, which goes by start indent, not by level: from a paragraph, look back through
/// the paragraphs before it, stopping at one that isn't a list item, at the story's start, or at one with a
/// smaller start indent; skip those with a larger start indent; count those with the same start indent and type.
/// A level-1 item adds its start number less one.
public enum Numbering {
    /// Marker text for every list paragraph's U+0001. Story starts end a count.
    public static func markers(units: [UInt16], runs: [TextRun], storyStarts: Set<Int> = []) -> [Int: String] {
        struct Para { var start: Int; var format: BulletFormat; var indent: Double; var inList: Bool }
        var paras: [Para] = []
        var k = 0, p = 0
        while p < units.count {
            while k < runs.count - 1 && runs[k].range.upperBound <= p { k += 1 }
            let para = runs.isEmpty ? ParaFormat() : runs[k].para
            let inList = para.bullet.isList && units[p] == 0x0001
            paras.append(Para(start: p, format: para.bullet, indent: para.startIndent, inList: inList))
            while p < units.count && units[p] != 0x0D { p += 1 }
            p += 1
        }
        func same(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 0.01 }
        // Each item's count among the items before it, and the item it sits under (smaller indent), if any.
        var count = [Int](repeating: 0, count: paras.count)
        var parent = [Int?](repeating: nil, count: paras.count)
        for i in paras.indices where paras[i].inList {
            var n = 1, j = i
            while j > 0 && !storyStarts.contains(paras[j].start) {
                j -= 1
                let q = paras[j]
                guard q.inList else { break }
                if q.indent < paras[i].indent - 0.01 { parent[i] = j; break }
                if same(q.indent, paras[i].indent) && q.format.type == paras[i].format.type { n += 1 }
            }
            count[i] = n
        }
        var out: [Int: String] = [:]
        for i in paras.indices where paras[i].inList {
            let f = paras[i].format
            if f.type == BulletFormat.bulletType {
                out[paras[i].start] = BulletFormat.bulletText(f.bullet)
            } else if f.type == BulletFormat.multiLevelType {
                var chain = [count[i]], up = parent[i]
                while let u = up { chain.insert(count[u], at: 0); up = parent[u] }
                out[paras[i].start] = ltr(chain.map { ".\($0)" }.joined())
            } else {
                let n = f.level == 1 ? count[i] + f.start - 1 : count[i]
                out[paras[i].start] = text(n, format: f.type)
            }
        }
        return out
    }

    /// Left-to-right override: the marker shows in stored order, as InPage draws it (".1" reads "1." from the
    /// right in an Urdu line).
    static func ltr(_ s: String) -> String { "\u{202D}" + s + "\u{202C}" }
    /// Right-to-left embedding for markers made of Urdu or Arabic letters.
    static func rtl(_ s: String) -> String { "\u{202B}" + s + "\u{202C}" }

    /// 36 Urdu letters (type 4) and the 28 Abjad letters in their traditional order (type 6).
    static let urduLetters = Array("ابپتٹثجچحخدڈذرڑژسشصضطظعغفقکگلمنوہھیے").map(String.init)
    static let abjadLetters = Array("ابجدہوزحطيکلمنسعفصقرشتثخذضظغ").map(String.init)

    /// Marker text of number n in type 1–8. Latin formats and Urdu numbers put their full stop first in stored
    /// order; Urdu letters and Abjad put it after the letter. Letter formats give nothing below 1.
    public static func text(_ n: Int, format: Int) -> String {
        switch format {
        case 1, 7:
            guard n >= 1 else { return "" }
            let set = (0..<26).map { String(UnicodeScalar((format == 1 ? 0x61 : 0x41) + $0)!) }
            return ltr("." + letters(n, set).joined())
        case 3, 8:
            guard n >= 1 else { return "" }
            let r = roman(n)
            return ltr("." + (format == 3 ? r.lowercased() : r))
        case 5:
            let digits = String(String(n).unicodeScalars.map {
                $0 == "-" ? "-" : Character(UnicodeScalar(0x06F0 + ($0.value - 0x30))!)
            })
            return ltr("۔" + digits)
        case 4, 6:
            guard n >= 1 else { return "" }
            let set = format == 4 ? urduLetters : abjadLetters
            // Past the alphabet's end: several letters, each with a space before it.
            let l = letters(n, set)
            let body = n == 1 ? "الف" : l.count == 1 ? l[0] : l.map { " " + $0 }.joined()
            return rtl(body + "۔")
        default:
            return ltr(".\(n)")
        }
    }

    /// A page number in one of InPage's eight page-number styles (record 0x0003, in the order of the Document
    /// Preferences list: 1 2 3, i ii iii, I II III, Urdu numbers, Urdu letters, Arabic Abjad, a b c, A B C). With no
    /// letter for a number below 1, the number shows in digits.
    public static func pageNumber(_ n: Int, style: Int) -> String {
        switch style {
        case 1, 2:
            guard n >= 1 else { return String(n) }
            return style == 1 ? roman(n).lowercased() : roman(n)
        case 3:
            return String(String(n).unicodeScalars.map { $0 == "-" ? "-" : Character(UnicodeScalar(0x06F0 + ($0.value - 0x30))!) })
        case 4, 5:
            guard n >= 1 else { return String(n) }
            let l = letters(n, style == 4 ? urduLetters : abjadLetters)
            return n == 1 && style == 4 ? "الف" : l.joined()
        case 6, 7:
            guard n >= 1 else { return String(n) }
            return letters(n, (0..<26).map { String(UnicodeScalar((style == 6 ? 0x61 : 0x41) + $0)!) }).joined()
        default:
            return String(n)
        }
    }

    /// n written with the letters of `set` as digits, most significant first (a … z, aa, ab …).
    static func letters(_ n: Int, _ set: [String]) -> [String] {
        var n = n, out: [String] = []
        while n > 0 { n -= 1; out.insert(set[n % set.count], at: 0); n /= set.count }
        return out
    }

    /// Roman numeral; each thousand adds one M.
    static func roman(_ n: Int) -> String {
        let table: [(Int, String)] = [(1000, "M"), (900, "CM"), (500, "D"), (400, "CD"), (100, "C"), (90, "XC"),
                                      (50, "L"), (40, "XL"), (10, "X"), (9, "IX"), (5, "V"), (4, "IV"), (1, "I")]
        var rest = n, s = ""
        for (v, r) in table { while rest >= v { s += r; rest -= v } }
        return s
    }
}
