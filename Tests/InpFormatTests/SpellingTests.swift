import Foundation
import Testing
@testable import Composer
@testable import InpFormat

/// : the spell checker's words, Urdu and English checks, suggestions and the user's dictionary.
@Suite struct SpellingTests {
    final class FakeEnglish: EnglishSpeller {
        let known: Set<String> = ["this", "is", "a", "book", "London", "the", "don't", "sentence"]
        func isCorrect(_ word: String) -> Bool { known.contains(word) || known.contains(word.lowercased()) && word.first!.isUppercase && word.dropFirst().allSatisfy(\.isLowercase) }
        func guesses(_ word: String) -> [String] { word == "sentnce" ? ["sentence"] : [] }
    }

    static let packaged = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("Packaging/Dictionaries/urdu-words.txt")
    static let list = try! UrduWordList(contentsOf: packaged)

    static func checker() -> SpellChecker { SpellChecker(urdu: list, english: FakeEnglish()) }

    @Test func wordsAreFound() {
        let text = "یہ کتاب، don't stop 2500 { XE \"کتاب\" }اچھی"
        let words = SpellChecker.words(in: Array(text.utf16), within: 0..<text.utf16.count).map(\.word)
        #expect(words == ["یہ", "کتاب", "don't", "stop", "2500", "اچھی"])
        #expect(SpellChecker.words(in: Array("ارThis".utf16), within: 0..<6).map(\.word) == ["ار", "This"])
    }

    @Test func urduWordsAreChecked() {
        let c = Self.checker()
        #expect(Self.list.words.count > 90_000)
        for w in ["یہ", "کتاب", "اچھی", "پاکستان", "کِتاب", "كتاب", "اشاعت"] { #expect(c.check(w) == nil, "\(w)") }
        #expect(c.check("کتابظ") == .notFound)
        // Sound-alike letters come first among the suggestions.
        #expect(c.suggestions(for: "غلتی").first == "غلطی")
        // A missing space.
        #expect(c.suggestions(for: "کتاباچھی").contains("کتاب اچھی"))
        c.add("کتابظ")
        #expect(c.check("کتابظ") == nil)
    }

    @Test func englishErrorKinds() {
        let c = Self.checker()
        #expect(c.check("book") == nil)
        #expect(c.check("london") == .capitalisation)
        #expect(c.check("bOok") == .wrongCase)
        #expect(c.check("sentnce") == .notFound)
        #expect(c.suggestions(for: "sentnce") == ["sentence"])
        // UPPERCASE words and words with numbers are skipped by default.
        #expect(c.check("NASA") == nil)
        #expect(c.check("abc123") == nil)
        c.options.ignoreUppercase = false
        c.options.ignoreNumbers = false
        #expect(c.check("NASA") == .notFound)
        #expect(c.check("abc123") == .notFound)
        // One language only.
        c.options.languages = .urdu
        #expect(c.check("sentnce") == nil)
        #expect(c.check("کتابظ") == .notFound)
        c.options.languages = .english
        #expect(c.check("کتابظ") == nil)
    }

    @Test func nextErrorAndIgnore() {
        let c = Self.checker()
        let text = "this is a bokk and the کتابظ is a bokk"
        let u = Array(text.utf16)
        let first = c.nextError(in: u, within: 0..<u.count, from: 0)
        #expect(first?.word == "bokk")
        let second = c.nextError(in: u, within: 0..<u.count, from: first!.range.upperBound)
        #expect(second?.word == "and")
        c.ignore("bokk"); c.ignore("and")
        #expect(c.nextError(in: u, within: 0..<u.count, from: 0)?.word == "کتابظ")
        #expect(c.errors(in: u, within: 0..<u.count).map(\.word) == ["کتابظ"])
        #expect(SpellChecker.dictionaryWords(fromText: "one two\none") == ["one", "two"])
    }
}

extension SpellingTests {
    @Test func wordCompletion() {
        let c = Self.checker()
        let k = c.completions(for: "کتا")
        #expect(k.contains("کتاب"))
        #expect(k.first.map { $0.count <= 4 } == true)
        #expect(c.completions(for: "کتاب").allSatisfy { $0.hasPrefix("کتاب") && $0 != "کتاب" })
        c.add("کتابظظ")
        #expect(c.completions(for: "کتابظ").first == "کتابظظ")
        #expect(c.completions(for: "").isEmpty)
    }
}

extension SpellingTests {
    @Test func wordCount() {
        let text = "یہ کتاب ہے۔\r\r  \rThis is 2 words { XE \"x\" }\r"
        let c = TextCounts(units: Array(text.utf16), story: 0..<text.utf16.count, lines: 3)
        #expect(c.words == 7)
        #expect(c.paragraphs == 2)
        #expect(c.lines == 3)
        #expect(c.characters == 11 + 2 + 16)
    }
}

/// : Sort Text.
@Suite struct SortTextTests {
    @Test func keysAndOrder() {
        #expect(TextSort.key(Array("کِتاب: ایک چیز\r".utf16), delimiter: .urduColon, ignoreAeraab: true) == "کتاب")
        #expect(TextSort.key(Array("کِتاب: ایک\r".utf16), delimiter: .none, ignoreAeraab: false) == "کِتاب: ایک")
        let keys = ["ج", "ب", "آ", "پ", "ا"]
        #expect(TextSort.order(keys).map { keys[$0] } == ["ا", "آ", "ب", "پ", "ج"])
        let u = Array("aa\rbb\rcc".utf16)
        #expect(TextSort.paragraphs(around: 4..<4, in: u, story: 0..<u.count) == 3..<6)
        #expect(TextSort.paragraphs(around: 1..<4, in: u, story: 0..<u.count) == 0..<6)
        #expect(TextSort.paragraphs(around: 7..<7, in: u, story: 0..<u.count) == 6..<8)
    }

    @Test func sortsParagraphsKeepingFormatting() throws {
        guard var (main, cal) = try TableTests.setUp("two-page-native.inp") else { return }
        let u = main.textUnits
        // The first three paragraphs of the second story or the first: put them out of order by hand, then sort.
        let story = main.storyIndexes.map(\.textRange).first { !$0.isEmpty }!
        let a = story.lowerBound
        try main.replaceText(a..<a, with: Array("ج\rب\rا\r".utf16), atStoryStart: true)
        _ = u
        let block = TextSort.paragraphs(around: a..<(a + 5), in: main.textUnits, story: a..<(a + 6))
        #expect(block == a..<(a + 6))
        let clip = try #require(try TextSort.sortedClip(block, in: main, delimiter: .none, ignoreAeraab: true))
        #expect(String(decoding: clip.units, as: UTF16.self) == "ا\rب\rج\r")
        try Formatter.paste(clip, over: block, in: &main, calibration: cal)
        #expect(String(decoding: main.textUnits[a..<(a + 6)], as: UTF16.self) == "ا\rب\rج\r")
        // Sorted already: nothing to do.
        #expect(try TextSort.sortedClip(block, in: main, delimiter: .none, ignoreAeraab: true) == nil)
    }
}

/// : Quranic Search.
@Suite struct QuranSearchTests {
    static let text = "سورة الفاتحة\rبسم الله ۝1 الحمد لله ۝٢ الرحمن الرحيم ﴿3﴾\rسُورَۃ آل عمران\rالم ۝١ الله ۝٢\rسورہ البقرة\rالم ۝ ذلك الكتاب ۝\r"
    static let u = Array(text.utf16)

    @Test func listsAreRight() {
        #expect(QuranSearch.suraNames.count == 114 && QuranSearch.ayaCounts.count == 114)
        #expect(QuranSearch.ayaCounts.reduce(0, +) == 6236)
        #expect(QuranSearch.suraNames[2] == "آل عمران")
    }

    @Test func surasAndAyas() {
        let s = QuranSearch.suras(in: Self.u, within: 0..<Self.u.count)
        #expect(s.map(\.number) == [1, 3, 2])
        #expect(s.map { $0.ayas.map(\.number) } == [[1, 2, 3], [1, 2], [1, 2]])
        guard case .found(let r, 1, 2) = QuranSearch.find(sura: 1, aya: 2, in: Self.u, within: 0..<Self.u.count) else {
            Issue.record("not found"); return
        }
        #expect(String(decoding: Self.u[r], as: UTF16.self) == "الحمد لله ۝٢")
        #expect(QuranSearch.find(sura: 4, aya: 1, in: Self.u, within: 0..<Self.u.count) == .suraMissing)
        #expect(QuranSearch.find(sura: 1, aya: 9, in: Self.u, within: 0..<Self.u.count) == .ayaMissing)
        // From inside Aya 2, Aya 3 is found after it and Aya 1 (before it) by going round to the Sura's heading.
        guard case .found(let r3, 1, 3) = QuranSearch.find(sura: 1, aya: 3, in: Self.u, within: 0..<Self.u.count, from: r.upperBound),
              case .found(let r1, 1, 1) = QuranSearch.find(sura: 1, aya: 1, in: Self.u, within: 0..<Self.u.count, from: r.upperBound) else {
            Issue.record("not found"); return
        }
        #expect(r3.lowerBound > r.lowerBound && r1.upperBound <= r.lowerBound)
    }
}
