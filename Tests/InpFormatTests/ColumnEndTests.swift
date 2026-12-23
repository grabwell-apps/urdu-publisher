import Foundation
import Testing
@testable import Composer
@testable import InpFormat

/// Widows, orphans, keep together and keep with next at column ends.
@Suite struct ColumnEndTests {
    /// A two-page document of short paragraphs that run past the first page.
    static func document() throws -> (file: InpFile, paras: [Range<Int>]) {
        var s = NewDocumentSettings(); s.pages = 2
        var file = try InpFile(bytes: try NewDocument.make(s).bytes())
        let calib = FormattingTests.calibration(file.main)
        let at = file.main.firstPageTextStart
        let sentence = "یہ ایک مثال ہے کہ اردو میں لکھا گیا متن کیسا نظر آتا ہے۔ "
        let para = String(repeating: sentence, count: 7)
        let text = Array(repeating: para, count: 14).joined(separator: "\r")
        try StoryComposer().edit(&file.main, replacing: at..<at, with: Array(text.utf16), calibration: calib)
        var paras: [Range<Int>] = [], p = at
        for chunk in text.split(separator: "\r", omittingEmptySubsequences: false) {
            let n = chunk.utf16.count + 1
            paras.append(p..<p + n); p += n
        }
        return (file, paras)
    }

    /// Text starts of each frame's lines, for the frames that hold text.
    static func frames(_ main: MainPart) -> [[Int]] {
        main.storedStories.flatMap(\.frames).map { $0.lines.filter { !$0.isSpacer && $0.textLength > 0 }.map(\.textStart) }
            .filter { !$0.isEmpty }
    }

    /// The paragraph split between the first and second frame, with its line count in each.
    static func split(_ main: MainPart, _ paras: [Range<Int>]) -> (index: Int, first: Int, second: Int)? {
        let f = frames(main)
        guard f.count >= 2 else { return nil }
        for (i, r) in paras.enumerated() {
            let a = f[0].filter { r.contains($0) }.count, b = f[1].filter { r.contains($0) }.count
            if a > 0 && b > 0 { return (i, a, b) }
        }
        return nil
    }

    static func apply(_ change: ParaChange, to r: Range<Int>, in file: inout InpFile) throws {
        try Formatter.apply(change, to: r.lowerBound..<r.lowerBound + 1, in: &file.main,
                            calibration: FormattingTests.calibration(file.main))
        try FormattingTests.check(file)
    }

    @Test func rulesMoveLinesToTheNextColumn() throws {
        let (base, paras) = try Self.document()
        guard let sp = Self.split(base.main, paras) else { Issue.record("no paragraph split by the column end"); return }
        let first0 = Self.frames(base.main)[0].count

        // Widows: more lines must stay than do, so the whole paragraph goes over.
        var w = base; var c = ParaChange(); c.widows = sp.first + 1
        try Self.apply(c, to: paras[sp.index], in: &w)
        #expect(Self.frames(w.main)[1].first == paras[sp.index].lowerBound)
        #expect(Self.frames(w.main)[0].count == first0 - sp.first)

        // Keep Together: the same.
        var t = base; c = ParaChange(); c.keepTogether = true
        try Self.apply(c, to: paras[sp.index], in: &t)
        #expect(Self.frames(t.main)[1].first == paras[sp.index].lowerBound)

        // Keep With Next on the paragraph before, with the split one kept together: its last line goes over too.
        c = ParaChange(); c.keepWithNext = true
        try Self.apply(c, to: paras[sp.index - 1], in: &t)
        let f = Self.frames(t.main)
        #expect(paras[sp.index - 1].contains(f[1].first!))
        #expect(f[0].count == first0 - sp.first - 1)

        // Orphans: at least one more line of the paragraph starts the next column.
        var o = base; c = ParaChange(); c.orphans = sp.second + 1
        try Self.apply(c, to: paras[sp.index], in: &o)
        let o2 = Self.split(o.main, paras)
        #expect(o2?.index == sp.index && o2?.second == sp.second + 1)

        // Widows of 1 (InPage's default) changes nothing.
        var n = base; c = ParaChange(); c.widows = 1; c.orphans = 1
        try Self.apply(c, to: paras[sp.index], in: &n)
        #expect(Self.frames(n.main) == Self.frames(base.main))
    }

    @Test func aParagraphLongerThanTheColumnStillBreaks() throws {
        var s = NewDocumentSettings(); s.pages = 2
        var file = try InpFile(bytes: try NewDocument.make(s).bytes())
        let at = file.main.firstPageTextStart
        let long = String(repeating: "یہ ایک مثال ہے کہ اردو میں لکھا گیا متن کیسا نظر آتا ہے۔ ", count: 150)
        try StoryComposer().edit(&file.main, replacing: at..<at, with: Array(long.utf16),
                                 calibration: FormattingTests.calibration(file.main))
        let before = Self.frames(file.main)
        var c = ParaChange(); c.keepTogether = true; c.keepWithNext = true; c.widows = 50
        try Self.apply(c, to: at..<at + 1, in: &file)
        #expect(Self.frames(file.main) == before)
        #expect(!before[0].isEmpty && before.count >= 2)
    }

    /// Paragraph › Start (0x7F89): new column, new page, odd or even page.
    @Test func startRulesMoveAParagraph() throws {
        let (base, paras) = try Self.document()
        // On the first, empty page nothing moves.
        var a = base; var c = ParaChange(); c.startAt = 2
        try Self.apply(c, to: paras[0], in: &a)
        #expect(Self.frames(a.main) == Self.frames(base.main))
        for rule in [1, 2, 4] {
            var f = base; c = ParaChange(); c.startAt = rule
            try Self.apply(c, to: paras[1], in: &f)
            let fr = Self.frames(f.main)
            #expect(fr[0].allSatisfy { paras[0].contains($0) }, "rule \(rule)")
            #expect(fr.count >= 2 && fr[1].first == paras[1].lowerBound, "rule \(rule)")
        }
        // Odd page: page 3 doesn't exist, so page 2 stays empty and the paragraph is left over (the story's end).
        var o = base; c = ParaChange(); c.startAt = 3
        try Self.apply(c, to: paras[1], in: &o)
        let fr = Self.frames(o.main)
        #expect(fr.count == 2 && fr[0].allSatisfy { paras[0].contains($0) } && fr[1].first == paras[1].lowerBound)
        let s = o.main.automaticChainStory!
        let owed = o.main.text.documentLists.lines[s.endLines].reduce(0) { $0 + Int($1.textLength) } / 2
        #expect(owed == s.textRange.upperBound - paras[1].lowerBound)
    }
}
