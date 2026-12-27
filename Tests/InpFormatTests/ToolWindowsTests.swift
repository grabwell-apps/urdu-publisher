import Foundation
import Testing
@testable import Composer
@testable import InpFormat

/// M113 tool windows: key halves in the User Keyboard editor, the Spell Checker's Resume, Word Count's five rows,
/// Quranic Search's arrows, Auto Index's Tab lines and file encodings, markers never doubled, and Feedback's Submit.
@Suite struct ToolWindowsTests {
    @Test func keyHalves() {
        let key: [String?] = ["a", "A", "b", "B"]
        #expect(KeyHalves.index(optionLayer: false, upper: false) == 0 && KeyHalves.index(optionLayer: true, upper: true) == 3)
        // A double-click clears only the half clicked, in the layer shown.
        #expect(KeyHalves.clearing(key, optionLayer: false, upper: true) == ["a", nil, "b", "B"])
        #expect(KeyHalves.clearing(key, optionLayer: false, upper: false) == [nil, "A", "b", "B"])
        #expect(KeyHalves.clearing(key, optionLayer: true, upper: false) == ["a", "A", nil, "B"])
        // Right-click › Clear Key: both halves of the layer shown.
        #expect(KeyHalves.clearing(key, optionLayer: false, upper: nil) == [nil, nil, "b", "B"])
        #expect(KeyHalves.clearing(key, optionLayer: true, upper: nil) == ["a", "A", nil, nil])
        #expect(KeyHalves.clearing(["a"], optionLayer: false, upper: false) == [nil, nil, nil, nil])
    }

    @Test func spellCheckerResume() {
        // Working: Change, every button on.
        #expect(!SpellPanelButtons.changeIsResume(paused: false))
        #expect(SpellPanelButtons.Button.allCases.allSatisfy { SpellPanelButtons.enabled($0, paused: false) })
        // Paused after working in the document: Change reads Resume, the buttons that need a word are greyed.
        #expect(SpellPanelButtons.changeIsResume(paused: true))
        let on = SpellPanelButtons.Button.allCases.filter { SpellPanelButtons.enabled($0, paused: true) }
        #expect(on == [.change, .options, .close])
    }

    @Test func wordCountRows() throws {
        let (file, at) = try TextFormattingTests.document(pages: 2, text: "one two\rthree")
        let r = PageRenderer(file: file)
        let story = try #require(r.storyRange(at: at))
        let c = r.counts(story: story)
        let v = WordCountRows.values(c, pages: file.main.pages.count, changing: false)
        #expect(v == ["3", "\(c.lines)", "12", "2", "2"])
        #expect(c.lines == 2)
        #expect(WordCountRows.values(c, pages: 2, changing: true) == Array(repeating: "********", count: 5))
        #expect(WordCountRows.values(nil, pages: nil, changing: false) == ["", "", "", "", ""])
    }

    @Test func quranArrows() {
        // << and >>: the previous and next Sura, keeping the Aya where the Sura has it.
        #expect(QuranSearch.arrow(.nextSura, sura: 1, aya: 5)! == (2, 5))
        #expect(QuranSearch.arrow(.nextSura, sura: 2, aya: 200)! == (3, 200))
        #expect(QuranSearch.arrow(.nextSura, sura: 3, aya: 200)! == (4, 1))     // Sura 4 has 176 Ayas
        #expect(QuranSearch.arrow(.previousSura, sura: 2, aya: 9)! == (1, 1))   // Sura 1 has 7
        // < and >: the previous and next Aya of the Sura.
        #expect(QuranSearch.arrow(.nextAya, sura: 1, aya: 6)! == (1, 7))
        #expect(QuranSearch.arrow(.previousAya, sura: 2, aya: 2)! == (2, 1))
        // Each stops at the first and last entry.
        #expect(QuranSearch.arrow(.previousSura, sura: 1, aya: 1) == nil)
        #expect(QuranSearch.arrow(.nextSura, sura: 114, aya: 1) == nil)
        #expect(QuranSearch.arrow(.previousAya, sura: 5, aya: 1) == nil)
        #expect(QuranSearch.arrow(.nextAya, sura: 1, aya: 7) == nil)
        #expect(QuranSearch.aya(10, keptIn: 1) == 1 && QuranSearch.aya(10, keptIn: 2) == 10)
    }

    @Test func autoIndexLines() {
        let lines = IndexEntries.autoIndexLines("Lahore\nKarachi:Port\nPunjab\tProvinces:Punjab\n\nRavi\t\n\tlost\n")
        #expect(lines == [
            .init(find: "Lahore", main: "Lahore", sub: ""),
            .init(find: "Karachi", main: "Karachi", sub: "Port"),
            .init(find: "Punjab", main: "Provinces", sub: "Punjab"),
            .init(find: "Ravi", main: "Ravi", sub: ""),
            .init(find: "lost", main: "lost", sub: ""),
        ])
    }

    @Test func autoIndexMarksTabEntriesOnce() throws {
        var (file, at) = try TextFormattingTests.document(text: "Lahore and Ravi; Lahore again")
        let cal = FormattingTests.calibration(file.main)
        let n = try IndexEntries.autoIndex(terms: "Lahore\tCities:Lahore\nRavi", in: &file.main, calibration: cal)
        #expect(n == 3)
        let m = IndexEntries.markers(in: file.main.textUnits)
        #expect(m.map(\.main) == ["Cities", "Ravi", "Cities"] && m.map(\.sub) == ["Lahore", "", "Lahore"])
        // The first marker follows "Lahore" itself.
        #expect(m[0].range.lowerBound == at + 6)
        // Running it again adds nothing: an identical marker is never put twice in one place.
        #expect(try IndexEntries.autoIndex(terms: "Lahore\tCities:Lahore\nRavi", in: &file.main, calibration: cal) == 0)
        // Nor does Mark where the same marker already follows; another entry still goes in.
        let count = file.main.textUnits.count
        let r = try IndexEntries.mark(main: "Ravi", sub: "", after: m[1].range.lowerBound, in: &file.main, calibration: cal)
        #expect(r == m[1].range && file.main.textUnits.count == count)
        try IndexEntries.mark(main: "Rivers", sub: "", after: m[1].range.lowerBound, in: &file.main, calibration: cal)
        #expect(IndexEntries.markers(in: file.main.textUnits).count == 4)
    }

    @Test func indexTermsInAnyEncoding() throws {
        let text = "لاہور\tشہر\n"
        #expect(IndexTermsFile.decode(Data([0xFF, 0xFE]) + text.data(using: .utf16LittleEndian)!) == text)
        #expect(IndexTermsFile.decode(Data([0xFE, 0xFF]) + text.data(using: .utf16BigEndian)!) == text)
        #expect(IndexTermsFile.decode(Data([0xEF, 0xBB, 0xBF]) + text.data(using: .utf8)!) == text)
        #expect(IndexTermsFile.decode(text.data(using: .utf8)!) == text)
        #expect(IndexTermsFile.decode("Lahore\n".data(using: .utf16LittleEndian)!) == "Lahore\n")
        // Windows Arabic (1256): 0xE1 0xC7 is "لا".
        #expect(IndexTermsFile.decode(Data([0xE1, 0xC7])) == "لا")
    }

    @Test func feedbackSubmit() {
        #expect(!FeedbackRules.canSubmit(name: "", email: "a@b.pk", text: "Hello"))
        #expect(!FeedbackRules.canSubmit(name: "Ali", email: "a@b.pk", text: "  \n"))
        #expect(!FeedbackRules.canSubmit(name: "Ali", email: "", text: "Hello"))
        #expect(FeedbackRules.canSubmit(name: "Ali", email: "not an address", text: "Hello"))
        // Our address check still runs on Submit.
        #expect(FeedbackRules.validEmail("a@b.pk") && !FeedbackRules.validEmail("not an address") && !FeedbackRules.validEmail("a@b"))
    }
}
