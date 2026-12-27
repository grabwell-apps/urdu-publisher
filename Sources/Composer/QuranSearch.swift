import Foundation
import InpFormat

/// Quranic Search (InPage: Edit › Quranic Search, dialog 5363): finding a Sura and an Aya in a document.
/// How InPage's Quran Publishing System marks them isn't known (no .qps sample), so these are our own rules, from
/// what is visible in Quranic text:
/// - A Sura starts at a heading paragraph holding "سورة" (or سورۃ, سورہ) and the Sura's name.
/// - Inside a Sura, an Aya ends at an end-of-Aya sign: U+06DD or an ornate parenthesis ﴾ ﴿, with the Aya's number
///   after the sign or inside the parentheses; without a number, the signs are counted.
public enum QuranSearch {
    /// The Suras' names in Arabic, in order (public facts).
    public static let suraNames: [String] = """
    الفاتحة البقرة آل_عمران النساء المائدة الأنعام الأعراف الأنفال التوبة يونس هود يوسف الرعد إبراهيم الحجر النحل
    الإسراء الكهف مريم طه الأنبياء الحج المؤمنون النور الفرقان الشعراء النمل القصص العنكبوت الروم لقمان السجدة الأحزاب
    سبأ فاطر يس الصافات ص الزمر غافر فصلت الشورى الزخرف الدخان الجاثية الأحقاف محمد الفتح الحجرات ق الذاريات الطور
    النجم القمر الرحمن الواقعة الحديد المجادلة الحشر الممتحنة الصف الجمعة المنافقون التغابن الطلاق التحريم الملك القلم
    الحاقة المعارج نوح الجن المزمل المدثر القيامة الإنسان المرسلات النبأ النازعات عبس التكوير الانفطار المطففين الانشقاق
    البروج الطارق الأعلى الغاشية الفجر البلد الشمس الليل الضحى الشرح التين العلق القدر البينة الزلزلة العاديات القارعة
    التكاثر العصر الهمزة الفيل قريش الماعون الكوثر الكافرون النصر المسد الإخلاص الفلق الناس
    """.split(whereSeparator: \.isWhitespace).map { $0.replacingOccurrences(of: "_", with: " ") }

    /// How many Ayas each Sura has (the common Hafs count; 6236 in all).
    public static let ayaCounts: [Int] = [7, 286, 200, 176, 120, 165, 206, 75, 129, 109, 123, 111, 43, 52, 99, 128, 111, 110,
        98, 135, 112, 78, 118, 64, 77, 227, 93, 88, 69, 60, 34, 30, 73, 54, 45, 83, 182, 88, 75, 85, 54, 53, 89, 59, 37, 35, 38,
        29, 18, 45, 60, 49, 62, 55, 78, 96, 29, 22, 24, 13, 14, 11, 11, 18, 12, 12, 30, 52, 52, 44, 28, 28, 20, 56, 40, 31, 50,
        40, 46, 42, 29, 19, 36, 25, 22, 17, 19, 26, 30, 20, 15, 21, 11, 8, 8, 19, 5, 8, 8, 11, 11, 8, 3, 9, 5, 4, 7, 3, 6, 3,
        5, 4, 5, 6]

    public struct Aya: Equatable {
        public var number: Int
        public var range: Range<Int>
    }

    public struct Sura: Equatable {
        public var number: Int
        public var heading: Range<Int>
        public var ayas: [Aya]
    }

    /// Letters folded so that spellings match: no marks, one alef, one heh, one yeh.
    static func fold(_ s: String) -> String {
        var out = String.UnicodeScalarView()
        for c in s.unicodeScalars {
            let v = c.value
            if (0x064B...0x065F).contains(v) || v == 0x0670 || v == 0x0640 || (0x06D6...0x06ED).contains(v) || v == 0x200C || v == 0x200D { continue }
            switch v {
            case 0x0623, 0x0625, 0x0622, 0x0671: out.append("\u{0627}")
            case 0x0629, 0x06C3, 0x06C1, 0x0647, 0x06BE: out.append("\u{0647}")
            case 0x064A, 0x06CC, 0x0649, 0x06D2: out.append("\u{064A}")
            case 0x06A9: out.append("\u{0643}")
            default: out.append(c)
            }
        }
        return String(out)
    }

    static func digitValue(_ u: UInt16) -> Int? {
        switch u {
        case 0x30...0x39: return Int(u - 0x30)
        case 0x0660...0x0669: return Int(u - 0x0660)
        case 0x06F0...0x06F9: return Int(u - 0x06F0)
        default: return nil
        }
    }

    /// The Suras found in [within): their headings and Ayas.
    public static func suras(in units: [UInt16], within: Range<Int>) -> [Sura] {
        let names = suraNames.map { fold($0) }
        let word = fold("سورة")
        // Headings: paragraphs (short ones) holding the word for Sura and a Sura's name.
        var heads: [(Int, Range<Int>)] = []
        var a = within.lowerBound
        while a < within.upperBound {
            var b = a
            while b < within.upperBound && units[b] != 0x0D { b += 1 }
            if b - a <= 120 {
                let text = fold(String(decoding: units[a..<b], as: UTF16.self))
                if let w = text.range(of: word) {
                    let rest = text[w.upperBound...].trimmingCharacters(in: .whitespaces.union(.punctuationCharacters))
                    let restNoAl = rest.hasPrefix("ال") ? String(rest.dropFirst(2)) : rest
                    // The longest name that the rest starts with (so آل عمران beats shorter ones).
                    let match = names.enumerated()
                        .filter { _, n in
                            let nn = n.hasPrefix("ال") ? String(n.dropFirst(2)) : n
                            return rest.hasPrefix(n) || restNoAl.hasPrefix(nn) && !nn.isEmpty
                        }
                        .filter { _, n in
                            // The name must end the word: a following letter means another name.
                            let nn = n.hasPrefix("ال") ? String(n.dropFirst(2)) : n
                            let tail = rest.hasPrefix(n) ? rest.dropFirst(n.count) : restNoAl.dropFirst(nn.count)
                            return tail.first.map { !$0.isLetter } ?? true
                        }
                        .max { $0.element.count < $1.element.count }
                    if let (k, _) = match { heads.append((k + 1, a..<b)) }
                }
            }
            a = b + 1
        }
        var out: [Sura] = []
        for (i, h) in heads.enumerated() {
            let end = i + 1 < heads.count ? heads[i + 1].1.lowerBound : within.upperBound
            out.append(Sura(number: h.0, heading: h.1, ayas: ayas(in: units, h.1.upperBound..<end)))
        }
        return out
    }

    /// The Ayas of one Sura's text [r): each runs from after the previous end sign to the end of its own sign.
    static func ayas(in units: [UInt16], _ r: Range<Int>) -> [Aya] {
        var out: [Aya] = []
        var start = r.lowerBound
        // Skip the paragraph mark and spaces after the heading.
        while start < r.upperBound && (units[start] == 0x0D || units[start] == 0x20) { start += 1 }
        var i = start
        while i < r.upperBound {
            let u = units[i]
            var end: Int?, number: Int?
            if u == 0x06DD {
                var j = i + 1, n = 0, any = false
                while j < r.upperBound, let d = digitValue(units[j]) { n = n * 10 + d; any = true; j += 1 }
                end = j; number = any ? n : nil
            } else if u == 0xFD3F || u == 0xFD3E {
                // ﴿ number ﴾ (either way round).
                let close: UInt16 = u == 0xFD3F ? 0xFD3E : 0xFD3F
                var j = i + 1, n = 0, any = false
                while j < r.upperBound, units[j] == 0x20 { j += 1 }
                while j < r.upperBound, let d = digitValue(units[j]) { n = n * 10 + d; any = true; j += 1 }
                while j < r.upperBound, units[j] == 0x20 { j += 1 }
                if any, j < r.upperBound, units[j] == close { end = j + 1; number = n }
            }
            if let e = end {
                out.append(Aya(number: number ?? (out.last.map { $0.number + 1 } ?? 1), range: start..<e))
                start = e
                while start < r.upperBound && (units[start] == 0x20 || units[start] == 0x0D) { start += 1 }
                i = max(e, start)
                continue
            }
            i += 1
        }
        return out
    }

    public enum Result: Equatable {
        case found(Range<Int>, sura: Int, aya: Int)
        case suraMissing
        case ayaMissing
    }

    /// Find: Aya `aya` of Sura `sura` (the first one at or after `from`, or from the start).
    public static func find(sura: Int, aya: Int, in units: [UInt16], within: Range<Int>, from: Int? = nil) -> Result {
        let all = suras(in: units, within: within).filter { $0.number == sura }
        guard !all.isEmpty else { return .suraMissing }
        let ordered = from.map { f in all.filter { $0.heading.lowerBound >= f } + all.filter { $0.heading.lowerBound < f } } ?? all
        for s in ordered {
            if let a = s.ayas.first(where: { $0.number == aya }) { return .found(a.range, sura: sura, aya: aya) }
        }
        return .ayaMissing
    }

    /// Quranic Search's four arrows (QPS 4.1): << and >> the previous and next Sura, < and > the previous and next
    /// Aya of the Sura chosen. Each moves the choice in the lists, then searches at once.
    public enum Arrow: String, CaseIterable { case previousSura, previousAya, nextAya, nextSura }

    /// The Aya kept when the Sura changes: the same number when the new Sura has it, else the first.
    public static func aya(_ aya: Int, keptIn sura: Int) -> Int {
        (1...ayaCounts[max(1, min(114, sura)) - 1]).contains(aya) ? aya : 1
    }

    /// The Sura and Aya an arrow chooses from these, or nil at the first or last entry (the arrow stops there).
    public static func arrow(_ a: Arrow, sura: Int, aya: Int) -> (sura: Int, aya: Int)? {
        guard (1...114).contains(sura) else { return nil }
        switch a {
        case .previousSura: return sura > 1 ? (sura - 1, Self.aya(aya, keptIn: sura - 1)) : nil
        case .nextSura: return sura < 114 ? (sura + 1, Self.aya(aya, keptIn: sura + 1)) : nil
        case .previousAya: return aya > 1 ? (sura, aya - 1) : nil
        case .nextAya: return aya < ayaCounts[sura - 1] ? (sura, aya + 1) : nil
        }
    }
}
