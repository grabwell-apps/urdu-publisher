import Foundation
import Testing
@testable import Composer
@testable import InpFormat

/// M111: text formatting as InPage 4.1 offers it (C-03, C-08, C-10, C-17, C-20, B-16, B-17, B-19, I-17).
@Suite struct TextFormattingTests {
    /// A new one-page document with "abc" in its text box; returns the file and where the text starts.
    static func document(pages: Int = 1, text: String = "abc") throws -> (InpFile, Int) {
        var s = NewDocumentSettings(); s.pages = pages
        var file = try InpFile(bytes: try NewDocument.make(s).bytes())
        let at = file.main.firstPageTextStart
        try StoryComposer().edit(&file.main, replacing: at..<at, with: Array(text.utf16),
                                 calibration: FormattingTests.calibration(file.main))
        return (file, at)
    }

    static func reopened(_ f: InpFile) throws -> InpFile { try InpFile(bytes: try f.bytes()) }

    static func run(_ main: MainPart, at i: Int) -> TextRun {
        FormatResolver(main).runs.first { $0.range.contains(i) }!
    }

    // C-03 and B-19
    @Test func sizeListAndTypedSizes() {
        #expect(SizeList.sizes == [7, 9, 10, 12, 14, 18, 24, 36, 48, 60, 72])
        #expect(SizeList.marked(for: 11) == 12 && SizeList.marked(for: 7) == 7 && SizeList.marked(for: 3) == 7)
        #expect(SizeList.marked(for: 72) == 72 && SizeList.marked(for: 100) == nil)
        #expect(SizeList.clamped(2000) == 1024 && SizeList.clamped(0) == 1 && SizeList.clamped(500) == 500)
    }

    // C-08
    @Test func scalingRangeAndSteps() throws {
        #expect(FormatSteps.scaling(from: 1000, wider: true) == 105)
        #expect(FormatSteps.scaling(from: 1000, wider: false) == 95)
        #expect(FormatSteps.scaling(from: 19_990, wider: true) == 2000)
        #expect(FormatSteps.scaling(from: 120, wider: false) == 10)
        #expect(FormatSteps.clampedScaling(5000) == 2000 && FormatSteps.clampedScaling(1) == 10)
        // 2000% is stored as 20,000 thousandths and survives a save.
        var (f, at) = try Self.document()
        var c = CharChange(); c.widthPercent = 2000
        try Formatter.apply(c, to: at..<at + 3, in: &f.main, calibration: FormattingTests.calibration(f.main))
        try FormattingTests.check(f)
        #expect(Self.run(try Self.reopened(f).main, at: at).char.widthPermille == 20_000)
    }

    // C-17
    @Test func lineSpacingStepsHalfAPoint() throws {
        #expect(FormatSteps.lineSpacingStepUnits == 1000 && FormatSteps.lineSpacingStep == 0.5)
        // From automatic: the font's own height, then one step.
        #expect(FormatSteps.lineSpacing(current: 0, automaticHeight: 17.25, looser: true) == 17.75)
        #expect(FormatSteps.lineSpacing(current: 21, automaticHeight: 99, looser: false) == 20.5)
        #expect(FormatSteps.lineSpacing(current: 0.5, automaticHeight: 9, looser: false) == 0.5)
        #expect(FormatSteps.lineSpacing(current: 2048, automaticHeight: 9, looser: true) == 2048)
        // Stored in the file's units: 20.5 pt = 41,000.
        var (f, at) = try Self.document()
        var p = ParaChange(); p.lineSpacing = FormatSteps.lineSpacing(current: 21, automaticHeight: 0, looser: false)
        try Formatter.apply(p, to: at..<at + 1, in: &f.main, calibration: FormattingTests.calibration(f.main))
        let recs = f.main.text.runs.flatMap { $0.records.records }.filter { $0.code == 0x7F8A }
        #expect(recs.contains { $0.i32 == 41_000 })
    }

    // C-10
    @Test func languageIsUrduOrEnglishIn7F08() throws {
        #expect(TextLanguage.names == ["Urdu", "English"])
        var (f, at) = try Self.document()
        var n = CharChange(); n.subLanguage = 2          // Number Shapes' record, kept apart
        try Formatter.apply(n, to: at..<at + 3, in: &f.main, calibration: FormattingTests.calibration(f.main))
        var c = CharChange(); c.language = TextLanguage.english
        try Formatter.apply(c, to: at..<at + 3, in: &f.main, calibration: FormattingTests.calibration(f.main))
        let again = try Self.reopened(f)
        let r = Self.run(again.main, at: at)
        #expect(r.char.language == 1 && r.char.subLanguage == 2)
        let own = again.main.text.runs.flatMap { $0.records.records }
        #expect(own.contains { $0.code == 0x7F08 && $0.u16 == 1 })
        // A new document's text is Urdu.
        let (g, gat) = try Self.document()
        #expect(Self.run(g.main, at: gat).char.language == 0)
    }

    // C-20
    @Test func leadersOfUpToFourCharacters() throws {
        let rec = TabRecords.record(TabStop(position: 72, alignment: 1, leader: "*-+=x"))
        #expect(rec.value.count == 16)
        #expect((0..<4).map { rec.value.u16(at: 6 + 2 * $0) } == [0x2A, 0x2D, 0x2B, 0x3D])
        #expect(rec.value.u16(at: 14) == 0)
        // One character fills bytes 6–7 only, as before.
        let one = TabRecords.record(TabStop(position: 36, leader: "."))
        #expect(one.value.u16(at: 6) == 0x2E && one.value[8..<16].allSatisfy { $0 == 0 })
        var tabs: [TabStop] = []
        TabRecords.apply([rec, one], to: &tabs)
        #expect(tabs.map(\.leader) == [".", "*-+="])
        // Kept text: control characters dropped, four UTF-16 units, Urdu allowed.
        #expect(TabLeader.kept("a\tbcdef") == "abcd" && TabLeader.kept("۔۔") == "۔۔")
        var t = TabStop(position: 1); t.leader = "123456"
        #expect(t.leader == "1234")
        #expect(!TabLeader.draws("  ") && TabLeader.draws(" . "))
        #expect(TabLeader.offered.map(\.text) == ["", ".", "-", "_"])
        // Through a paragraph's stops and a save.
        var (f, at) = try Self.document()
        try Formatter.setTabs([TabStop(position: 100, alignment: 0, leader: "*-")], defaultTab: nil, on: at..<at + 1,
                              in: &f.main, calibration: FormattingTests.calibration(f.main))
        #expect(Self.run(try Self.reopened(f).main, at: at).para.tabs == [TabStop(position: 100, leader: "*-")])
    }

    // B-16
    @Test func inPagesDateFormatsComeFirst() {
        let ids = DateTimeFormats.all.map(\.id)
        #expect(ids.prefix(15) == ArraySlice((1...15).map { "inpage-\($0)" }))
        #expect(ids.dropFirst(15) == ["ur-numeric", "ur-long", "ur-full", "ur-time", "ur-datetime"])
        #expect(DateTimeFormats.first.id == "inpage-1")
        #expect(DateTimeFormats.all.prefix(15).allSatisfy(\.inPage) && !DateTimeFormats.all.dropFirst(15).contains(where: \.inPage))
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "GMT")!
        let date = cal.date(from: DateComponents(year: 2026, month: 12, day: 6, hour: 14, minute: 5, second: 9))!
        let region = Locale(identifier: "en_US"), gmt = TimeZone(identifier: "GMT")!
        func text(_ id: String) -> String {
            DateTimeFormats.string(DateTimeFormats.all.first { $0.id == id }!, date, region: region, timeZone: gmt)
        }
        #expect(text("inpage-1") == "6/12/2026")
        #expect(text("inpage-6") == "6 Dec,2026" && text("inpage-7") == "Dec 6,2026")
        #expect(text("inpage-8") == "6-Dec-26" && text("inpage-9") == "6-12-26")
        #expect(text("inpage-10") == "14:05:09" && text("inpage-13") == "02:05" && text("inpage-15") == "14:05")
        #expect(text("inpage-4") == "12/6/26")
        #expect(text("inpage-14") == "2:05:09")
        #expect(text("inpage-2").hasPrefix("6 ") && text("inpage-2").hasSuffix(" 2026") && !text("inpage-2").contains("Dec"))
        #expect(text("ur-numeric") == "۶/۱۲/۲۰۲۶")
        #expect(DateTimeFormats.withoutDayPeriod("h:mm:ss a") == "h:mm:ss" && DateTimeFormats.withoutDayPeriod("a h:mm") == "h:mm")
    }

    // B-17
    @Test func inPagesSymbolKeys() {
        #expect(SymbolKeys.option.count == 12 && SymbolKeys.controlOption.count == 10)
        #expect(SymbolKeys.option["1"] == "\u{2795}" && SymbolKeys.option["-"] == "\u{2026}" && SymbolKeys.option["="] == "\u{2731}")
        #expect(SymbolKeys.controlOption["1"] == "\u{2713}" && SymbolKeys.controlOption["0"] == "\u{2706}")
        #expect(SymbolKeys.gallery.count == 24 && SymbolKeys.gallery.suffix(2) == ["\u{2122}", "\u{00A9}"])
        // The space rule.
        #expect(SymbolKeys.text(for: "\u{2713}", after: 0x0627) == " \u{2713}")
        #expect(SymbolKeys.text(for: "\u{2713}", after: 0x20) == "\u{2713}")
        #expect(SymbolKeys.text(for: "\u{2713}", after: nil) == "\u{2713}")
        #expect(SymbolKeys.text(for: "\u{201D}", after: 0x61) == "\u{201D}" && SymbolKeys.text(for: "\u{201C}", after: 0x61) == "\u{201C}")
    }

    @Test func usersOwnSymbolKeysWinOverInPages() {
        let tick = SymbolChoice(text: "\u{2713}"), saw = SymbolChoice(text: "\u{FDFA}"), boxed = SymbolChoice(text: "\u{2605}", font: "Apple Symbols")
        #expect(SymbolShortcutTable.effective(user: [:]).count == 10)
        #expect(SymbolShortcutTable.effective(user: [:])["1"] == tick && SymbolShortcutTable.isDefault("1", user: [:]))
        // The user's own key 1 wins.
        var u = SymbolShortcutTable.assigning("1", to: saw, user: [:])
        #expect(SymbolShortcutTable.effective(user: u)["1"] == saw && !SymbolShortcutTable.isDefault("1", user: u))
        // ✓ moved to A: its default key gives it up (a symbol has one key).
        u = SymbolShortcutTable.assigning("A", to: tick, user: [:])
        let e = SymbolShortcutTable.effective(user: u)
        #expect(e["A"] == tick && e["1"] == nil)
        // Back to 1: nothing differs from the defaults any more.
        #expect(SymbolShortcutTable.assigning("1", to: tick, user: u).isEmpty)
        // No key for a default symbol: cleared.
        u = SymbolShortcutTable.assigning(nil, to: tick, user: [:])
        #expect(u["1"] == .cleared && SymbolShortcutTable.effective(user: u)["1"] == nil)
        // A key moved from one user symbol to another.
        u = SymbolShortcutTable.assigning("B", to: boxed, user: [:])
        u = SymbolShortcutTable.assigning("B", to: saw, user: u)
        #expect(SymbolShortcutTable.effective(user: u)["B"] == saw && !SymbolShortcutTable.effective(user: u).values.contains(boxed))
    }

    // I-17
    @Test func sectionAndChapterBreaks() throws {
        #expect(ParagraphBreak.names.count == 7 && ParagraphBreak.section == 5 && ParagraphBreak.chapter == 6)
        let text = "پہلا پیراگراف\rدوسرا پیراگراف\rتیسرا پیراگراف"
        let (base, at) = try Self.document(pages: 3, text: text)
        let second = at + "پہلا پیراگراف\r".utf16.count, third = second + "دوسرا پیراگراف\r".utf16.count
        var f = base
        var c = ParaChange(); c.startAt = ParagraphBreak.section
        try Formatter.apply(c, to: second..<second + 1, in: &f.main, calibration: FormattingTests.calibration(f.main))
        c.startAt = ParagraphBreak.chapter
        try Formatter.apply(c, to: third..<third + 1, in: &f.main, calibration: FormattingTests.calibration(f.main))
        try FormattingTests.check(f)
        // Neither moves its paragraph.
        #expect(ColumnEndTests.frames(f.main) == ColumnEndTests.frames(base.main))
        // Both are stored and read back.
        let again = try Self.reopened(f)
        #expect(Self.run(again.main, at: second).para.startAt == 5 && Self.run(again.main, at: third).para.startAt == 6)
        // Without a section table (Lite's files) the pages number as before.
        var r = PageRenderer(file: again)
        #expect(r.pages.map { r.pageNumberText(group: $0.group) } == ["1", "2", "3"])
        // With one (full-edition files): section 2 starts on the Section paragraph's page, from its entry.
        var withTable = again
        var table = MainPart.defaultSectionTable
        table.replaceSubrange(18..<24, with: [2, 0, 1, 0, 1, 0])     // section 2: from 1, style i ii iii
        withTable.main.sectionTable = table
        r = PageRenderer(file: withTable)
        #expect(r.sectionStartGroups == [r.pages[0].group])
        #expect(r.pages.map { r.pageNumberText(group: $0.group) } == ["i", "ii", "iii"])
    }

    @Test func sectionNumberingRule() {
        var table = MainPart.defaultSectionTable
        table.replaceSubrange(18..<24, with: [2, 0, 10, 0, 2, 0])    // section 2: from 10, I II III
        // Section 3's entry is unused: its pages go on with section 2's numbers.
        let n = { (p: Int) in SectionNumbering.number(page: p, firstPage: 3, sectionStarts: [5, 7], table: table, base: (1, 0)) }
        #expect(n(3) == (1, 0) && n(4) == (2, 0))
        #expect(n(5) == (10, 2) && n(6) == (11, 2) && n(8) == (13, 2))
        #expect(SectionNumbering.number(page: 6, firstPage: 3, sectionStarts: [5], table: nil, base: (1, 0)) == (4, 0))
        #expect(SectionNumbering.entry(1, in: table) == .init(number: 2, start: 10, style: 2))
    }
}
