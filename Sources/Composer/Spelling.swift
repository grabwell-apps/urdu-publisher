import Foundation
import InpFormat

/// Spelling: words of a story checked against an Urdu word list, an English speller (the Mac's,
/// supplied by the app) and the user's own dictionary. Our own rules; InPage's dictionaries are its own data and
/// aren't used.
///
/// - A word is a run of letters, digits, marks and joiners; an apostrophe between two Latin letters stays inside.
/// - Urdu words (any Arabic-script letter) are looked up without their aeraab, tatweels and joiners, with Arabic
///   letter forms folded to the Urdu ones (ي ى → ی, ك → ک, ه → ہ, ة → ۃ).
/// - English words: not found, a capitalisation error (london for London) or a case error (tHe).
public protocol EnglishSpeller: AnyObject {
    func isCorrect(_ word: String) -> Bool
    func guesses(_ word: String) -> [String]
    /// Words that start with `partial` (word completion).
    func completions(_ partial: String) -> [String]
}

public extension EnglishSpeller {
    func completions(_ partial: String) -> [String] { [] }
}

/// The Urdu word list: one word per line.
public final class UrduWordList {
    public let words: Set<String>
    /// The letters the list uses, most frequent first (the alphabet for suggestions).
    let alphabet: [Character]

    public init(text: String) {
        var set = Set<String>(), counts = [Character: Int]()
        for line in text.split(whereSeparator: \.isNewline) {
            let w = UrduWordList.normalize(String(line).trimmingCharacters(in: .whitespaces))
            guard !w.isEmpty, !w.contains("_"), !w.contains(" ") else { continue }
            set.insert(w)
            for c in w { counts[c, default: 0] += 1 }
        }
        words = set
        alphabet = counts.sorted { $0.value > $1.value }.map(\.key)
    }

    public convenience init(contentsOf url: URL) throws {
        self.init(text: try String(contentsOf: url, encoding: .utf8))
    }

    /// The word as looked up: no aeraab, tatweels or joiners; Arabic letter forms folded to the Urdu ones.
    public static func normalize(_ s: String) -> String {
        var out = String.UnicodeScalarView()
        var last: Unicode.Scalar?
        for c in s.unicodeScalars {
            let v = c.value
            if (0x064B...0x065F).contains(v) && v != 0x0653 && v != 0x0654 { continue }       // aeraab
            if v == 0x0670 || v == 0x0640 || v == 0x200C || v == 0x200D || v == 0x200B { continue }
            if (0x06D6...0x06ED).contains(v) && v != 0x06D5 { continue }                       // Quranic marks
            var m = c
            switch v {
            case 0x064A, 0x0649: m = "\u{06CC}"
            case 0x0643: m = "\u{06A9}"
            case 0x0647: m = "\u{06C1}"
            case 0x0629: m = "\u{06C3}"
            case 0x06C0: m = "\u{06C2}"
            case 0x0653:                                     // madda above: alef with madda
                if last == "\u{0627}" { out.removeLast(); m = "\u{0622}" } else { continue }
            case 0x0654:                                     // hamza above
                if last == "\u{06C1}" { out.removeLast(); m = "\u{06C2}" }
                else if last == "\u{06CC}" { out.removeLast(); m = "\u{0626}" }
                else if last == "\u{0648}" { out.removeLast(); m = "\u{0624}" }
                else { continue }
            default: break
            }
            out.append(m)
            last = m
        }
        return String(out)
    }

    public func contains(_ normalized: String) -> Bool { words.contains(normalized) }

    private lazy var sorted: [String] = words.sorted()

    /// Words that start with `prefix` (word completion): the shortest first, then in order.
    public func completions(_ prefix: String, limit: Int = 8) -> [String] {
        let p = UrduWordList.normalize(prefix)
        guard !p.isEmpty else { return [] }
        var lo = 0, hi = sorted.count
        while lo < hi { let mid = (lo + hi) / 2; if sorted[mid] < p { lo = mid + 1 } else { hi = mid } }
        var out: [String] = []
        var i = lo
        while i < sorted.count, sorted[i].hasPrefix(p), out.count < 400 {
            if sorted[i] != p { out.append(sorted[i]) }
            i += 1
        }
        return Array(out.sorted { ($0.count, $0) < ($1.count, $1) }.prefix(limit))
    }

    /// Words one edit away (a letter dropped, added, changed or two swapped), or the word split in two; letters
    /// that sound alike come first.
    public func suggestions(for word: String, limit: Int = 12) -> [String] {
        let w = Array(UrduWordList.normalize(word))
        guard !w.isEmpty else { return [] }
        var same: [String] = [], near: [String] = [], other: [String] = [], seen = Set<String>()
        func add(_ c: [Character], tier: Int) {
            let s = String(c)
            guard s != String(w), !seen.contains(s), words.contains(s) else { return }
            seen.insert(s)
            switch tier { case 0: same.append(s); case 1: near.append(s); default: other.append(s) }
        }
        // Letters that sound the same in Urdu, then pairs often typed for each other.
        let homophones: [Set<Character>] = [["ز", "ذ", "ض", "ظ"], ["س", "ص", "ث"], ["ت", "ط"], ["ہ", "ح"], ["ا", "ع"]]
        let pairs: [Set<Character>] = [["ی", "ے", "ئ"], ["ہ", "ھ", "ۂ", "ۃ"], ["ت", "ٹ"], ["د", "ڈ"], ["ر", "ڑ"], ["ن", "ں"],
                                       ["و", "ؤ"], ["ک", "ق"], ["آ", "ا"]]
        func tier(_ a: Character, _ b: Character) -> Int {
            if homophones.contains(where: { $0.contains(a) && $0.contains(b) }) { return 0 }
            return pairs.contains { $0.contains(a) && $0.contains(b) } ? 1 : 2
        }
        for i in w.indices {
            for c in alphabet where c != w[i] {
                var x = w; x[i] = c; add(x, tier: tier(c, w[i]))
            }
        }
        for i in w.indices { var x = w; x.remove(at: i); add(x, tier: 2) }
        for i in 0..<max(0, w.count - 1) { var x = w; x.swapAt(i, i + 1); add(x, tier: 2) }
        for i in 0...w.count { for c in alphabet { var x = w; x.insert(c, at: i); add(x, tier: 2) } }
        var out = same + near + other
        // A space left out between two words.
        if w.count >= 4 {
            for i in 2...(w.count - 2) {
                let a = String(w[..<i]), b = String(w[i...])
                if words.contains(a) && words.contains(b) { out.append(a + " " + b) }
            }
        }
        return Array(out.prefix(limit))
    }
}

public final class SpellChecker {
    public enum Languages: Int, CaseIterable { case english = 0, urdu = 1, both = 2 }

    /// Spelling Preferences.
    public struct Options: Equatable {
        public var ignoreUppercase = true
        public var ignoreNumbers = true
        public var british = false
        public var languages: Languages = .both
        public init() {}
    }

    /// The Spell Checker's Error line: Not Found, Capitalisation Error, Case Error (strings 7426, 7427, 7430).
    public enum ErrorKind: Equatable { case notFound, capitalisation, wrongCase }

    public struct Finding: Equatable {
        public var range: Range<Int>
        public var word: String
        public var kind: ErrorKind
        public var urdu: Bool
        public init(range: Range<Int>, word: String, kind: ErrorKind, urdu: Bool) {
            self.range = range; self.word = word; self.kind = kind; self.urdu = urdu
        }
    }

    public var options = Options() { didSet { if options != oldValue { cache = [:] } } }
    public let urdu: UrduWordList?
    public var english: EnglishSpeller? { didSet { cache = [:] } }
    /// The user's dictionary (Add): Urdu words normalized, English as typed.
    public private(set) var userWords = Set<String>()
    /// Ignore All, for this session.
    public private(set) var ignored = Set<String>()
    private var cache: [String: ErrorKind?] = [:]

    public init(urdu: UrduWordList?, english: EnglishSpeller? = nil, userWords: [String] = []) {
        self.urdu = urdu
        self.english = english
        for w in userWords { add(w) }
    }

    static func key(_ word: String) -> String {
        isUrdu(word) ? UrduWordList.normalize(word) : word
    }

    public func add(_ word: String) {
        let w = word.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !w.isEmpty else { return }
        userWords.insert(Self.key(w))
        cache[w] = nil
    }

    public func ignore(_ word: String) {
        ignored.insert(Self.key(word))
        cache[word] = nil
    }

    public func forgetIgnored() { ignored = []; cache = [:] }

    public static func isUrdu(_ s: String) -> Bool {
        s.unicodeScalars.contains { (0x0620...0x06FF).contains($0.value) && Kashida.isLetter(UInt16($0.value)) }
    }

    static func isLatinLetter(_ c: Unicode.Scalar) -> Bool {
        (0x41...0x5A).contains(c.value) || (0x61...0x7A).contains(c.value) || ((0xC0...0x24F).contains(c.value) && c.properties.isAlphabetic)
    }

    // MARK: words

    /// The words of [within) in story text: (range, word). Hidden fields (index entries) are left out.
    public static func words(in units: [UInt16], within: Range<Int>) -> [(range: Range<Int>, word: String)] {
        let u = IndexEntries.masked(units)
        var out: [(Range<Int>, String)] = []
        var i = within.lowerBound
        let end = min(within.upperBound, u.count)
        func latin(_ x: UInt16) -> Bool { Unicode.Scalar(x).map(isLatinLetter) ?? false }
        while i < end {
            guard TextSearch.isWordUnit(u[i]), u[i] != 0x200B else { i += 1; continue }
            var e = i
            // A change between Arabic-script and Latin letters also ends a word.
            func script(_ x: UInt16) -> Int { Kashida.isLetter(x) ? 1 : latin(x) ? 2 : 0 }
            var current = script(u[i])
            while e < end {
                let s = script(u[e])
                if s != 0 && current != 0 && s != current { break }
                if s != 0 { current = s }
                if TextSearch.isWordUnit(u[e]) && u[e] != 0x200B { e += 1; continue }
                // An apostrophe between two Latin letters (don't, it’s) belongs to the word.
                if (u[e] == 0x27 || u[e] == 0x2019), e > i, e + 1 < end, latin(u[e - 1]), latin(u[e + 1]) { e += 1; continue }
                break
            }
            // Tatweels and joiners at the ends aren't part of the word.
            var a = i, b = e
            while a < b && [0x0640, 0x200C, 0x200D].contains(u[a]) { a += 1 }
            while b > a && [0x0640, 0x200C, 0x200D].contains(u[b - 1]) { b -= 1 }
            if a < b { out.append((a..<b, String(decoding: units[a..<b], as: UTF16.self))) }
            i = e
        }
        return out
    }

    // MARK: checking

    /// What's wrong with a word, or nil when it's fine or not checked.
    public func check(_ word: String) -> ErrorKind? {
        if let c = cache[word] { return c }
        let r = uncachedCheck(word)
        cache[word] = r
        return r
    }

    func uncachedCheck(_ word: String) -> ErrorKind? {
        let scalars = word.unicodeScalars
        let hasDigit = scalars.contains { $0.properties.numericType != nil }
        let urduWord = Self.isUrdu(word)
        let latinWord = !urduWord && scalars.contains(where: Self.isLatinLetter)
        if !urduWord && !latinWord { return nil }                       // numbers, other scripts
        if hasDigit && options.ignoreNumbers { return nil }
        if urduWord {
            guard options.languages != .english, let urdu else { return nil }
            let n = UrduWordList.normalize(word)
            if n.isEmpty || urdu.contains(n) || userWords.contains(n) || ignored.contains(n) { return nil }
            return .notFound
        }
        guard options.languages != .urdu, let english else { return nil }
        let letters = scalars.filter(Self.isLatinLetter)
        let upper = letters.allSatisfy { $0.properties.isUppercase }
        if upper && letters.count > 1 && options.ignoreUppercase { return nil }
        if userWords.contains(word) || ignored.contains(word) || userWords.contains(word.lowercased()) { return nil }
        if english.isCorrect(word) { return nil }
        let lower = word.lowercased()
        let capital = lower.prefix(1).uppercased() + lower.dropFirst()
        let first = scalars.first.map { $0.properties.isLowercase } ?? false
        if first && word == lower && english.isCorrect(capital) { return .capitalisation }
        let mixed = !upper && word != lower && word != capital
        if mixed && (english.isCorrect(lower) || english.isCorrect(capital)) { return .wrongCase }
        return .notFound
    }

    /// The first word in [from, within.upperBound) that isn't right.
    public func nextError(in units: [UInt16], within: Range<Int>, from: Int) -> Finding? {
        let scope = max(within.lowerBound, from)..<within.upperBound
        guard !scope.isEmpty else { return nil }
        // Start at the beginning of the word holding `from`.
        var a = scope.lowerBound
        while a > within.lowerBound && TextSearch.isWordUnit(units[a - 1]) { a -= 1 }
        for (r, w) in Self.words(in: units, within: a..<within.upperBound) where r.upperBound > scope.lowerBound {
            if let k = check(w) { return Finding(range: r, word: w, kind: k, urdu: Self.isUrdu(w)) }
        }
        return nil
    }

    /// Every word in [within) that isn't right.
    public func errors(in units: [UInt16], within: Range<Int>) -> [Finding] {
        Self.words(in: units, within: within).compactMap { r, w in
            check(w).map { Finding(range: r, word: w, kind: $0, urdu: Self.isUrdu(w)) }
        }
    }

    /// Suggestions for a word (the Suggestions list).
    public func suggestions(for word: String) -> [String] {
        if Self.isUrdu(word) { return urdu?.suggestions(for: word) ?? [] }
        guard let english else { return [] }
        var out = english.guesses(word)
        let lower = word.lowercased()
        let capital = lower.prefix(1).uppercased() + lower.dropFirst()
        for c in [capital, lower] where c != word && english.isCorrect(c) && !out.contains(c) { out.insert(c, at: 0) }
        return out
    }

    /// Word completion: the user's words first, then the Urdu list's or the English speller's.
    public func completions(for partial: String, limit: Int = 8) -> [String] {
        guard !partial.isEmpty else { return [] }
        let urduWord = Self.isUrdu(partial)
        let key = Self.key(partial)
        var out = userWords.filter { $0 != key && $0.hasPrefix(key) && Self.isUrdu($0) == urduWord }.sorted()
        if urduWord { out += urdu?.completions(partial, limit: limit) ?? [] }
        else if partial.unicodeScalars.contains(where: Self.isLatinLetter) { out += english?.completions(partial) ?? [] }
        var seen = Set<String>()
        return Array(out.filter { seen.insert($0).inserted }.prefix(limit))
    }

    /// Words of a text file for Text to Dictionary: every word not already right.
    public static func dictionaryWords(fromText text: String) -> [String] {
        let units = Array(text.utf16)
        var seen = Set<String>(), out: [String] = []
        for (_, w) in words(in: units, within: 0..<units.count) where !seen.contains(w) {
            seen.insert(w); out.append(w)
        }
        return out
    }
}
