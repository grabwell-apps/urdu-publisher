import Foundation
import Testing
@testable import Composer
@testable import InpFormat

/// Insert › Page and Edit › Delete Page, and automatic page adding.
@Suite struct PageTests {
    static let words = Array(String(repeating: "The quick brown fox jumps over the lazy dog. ", count: 260).utf16)

    static func doc(pages: Int, columns: Int = 1, doubleSided: Bool = false) -> MainPart {
        var s = NewDocumentSettings(); s.pages = pages; s.columns = columns; s.doubleSided = doubleSided
        s.rightToLeft = false
        var m = NewDocument.make(s).main
        StoryComposer.composeAll(&m)
        return m
    }

    /// Every stored line belongs to a frame or a story end, and the lines cover the text exactly.
    static func checkLines(_ m: MainPart) {
        let total = m.text.documentLists.lines.reduce(0) { $0 + Int($1.textLength) } / 2
        #expect(total == m.textUnits.count)
        for s in m.storyIndexes { #expect(s.textRange.upperBound <= m.textUnits.count) }
    }

    /// (group, object, column) of the chain's frames, in list order.
    static func chain(_ m: MainPart) -> [[Int]] {
        guard let s = m.automaticChainStory else { return [] }
        return s.frames.map { f in
            let b = m.text.documentLists.frames[f.entry].body
            return [Int(b.u16(at: 18)), Int(b.u16(at: 16)), Int(b.u16(at: 32))]
        }
    }

    @Test(arguments: [0, 1, 2])
    func insertKeepsChainInPageOrder(at index: Int) throws {
        var m = Self.doc(pages: 2, columns: 2)
        let calib = Calibration.defaults(fontNames: FormatResolver(m).fontNames)
        let starts = m.insertPages(2, at: index)
        #expect(!starts.isEmpty)
        StoryComposer.recompose(&m, storiesStartingAt: starts, calibration: calib)
        #expect(m.pageCount == 4)
        #expect(Self.chain(m) == (2...5).flatMap { g in [[g, 7, 0], [g, 7, 1]] })
        for (g, grp) in m.groups.enumerated() {
            for (i, o) in grp.objects.enumerated() { #expect(o.id == UInt32(g) << 16 | UInt32(i)) }
        }
        let new = m.groups[2 + index]
        #expect(new.objects.count == 8)               // page, 4 margin guides, 2 column guide copies, text box copy
        #expect(new.objects[7].records.first(0x0080)?.u32 == 0x0001_0007)
        #expect(new.objects[0].records.first(0x7C07)?.u32 == 1)
        // Serial numbers go on from the header's counter.
        let serials = m.groups.flatMap { $0.objects }.compactMap { $0.records.first(0x0082)?.u32 }
        #expect(Set(serials.filter { $0 > 1 }).count == serials.filter { $0 > 1 }.count)
        #expect(m.text.header.u32(at: 22) > serials.max()!)
        let back = try InpFile(bytes: try InpFile(container: CompoundFile(parts: [("InPage300", m.bytes())]), main: m).bytes())
        #expect(back.main.bytes() == m.bytes())
        Self.checkLines(m)
    }

    @Test func doubleSidedMastersAlternate() {
        var m = Self.doc(pages: 2, doubleSided: true)
        m.insertPages(2, at: 1)
        let masters = m.pages.map { Int(m.groups[$0.group].objects[0].records.first(0x7C07)?.u32 ?? 0) }
        #expect(masters == [1, 2, 1, 2])
        #expect(Self.chain(m).map { $0[0] } == [3, 4, 5, 6])
    }

    @Test func textFlowsOnAndBack() throws {
        var m = Self.doc(pages: 1)
        let calib = Calibration.defaults(fontNames: FormatResolver(m).fontNames)
        let at = m.firstPageTextStart
        try StoryComposer().edit(&m, replacing: at..<at, with: Self.words, calibration: calib)
        #expect(m.automaticChainOverflows)
        let added = StoryComposer.addPagesForOverflow(&m, calibration: calib)
        #expect(added >= 2 && m.pageCount == 1 + added)
        #expect(!m.automaticChainOverflows)
        Self.checkLines(m)
        // Every page now holds text.
        let stories = m.storedStories
        for p in m.pages {
            #expect(stories.flatMap(\.frames).contains { $0.group == p.group && !$0.lines.isEmpty })
        }
        // Deleting a middle page: the text flows on; the chain is one page short, so it overflows again.
        let before = m.textUnits
        let starts = try m.deletePages(1..<2).stories
        StoryComposer.recompose(&m, storiesStartingAt: starts, calibration: calib)
        #expect(m.textUnits == before)
        #expect(m.pageCount == added)
        Self.checkLines(m)
        #expect(Self.chain(m).map { $0[0] } == Array(2..<(2 + added)))
        #expect(m.automaticChainOverflows)
        StoryComposer.addPagesForOverflow(&m, calibration: calib)
        #expect(!m.automaticChainOverflows && m.pageCount == 1 + added)
    }

    /// Deleting the last page of each sample: the file still reads back, every line is accounted for, and the
    /// pictures that only that page used are gone.
    @Test func deleteLastPageOfSamples() throws {
        func names(_ objects: [DocObject]) -> Set<String> {
            Set(objects.compactMap { o -> String? in
                guard let p = o.records.first(0x0500)?.payload else { return nil }
                let u = stride(from: 0, to: p.count - 1, by: 2).map { p.u16(at: $0) }
                return String(String(decoding: u.prefix { $0 != 0 }, as: UTF16.self).dropFirst())
            })
        }
        var checked = 0, removed = 0
        for url in Samples.all {
            guard var f = try? InpFile(contentsOf: url), f.main.isUnicodeText, f.main.pageCount > 1 else { continue }
            let pages = f.main.pageCount
            let last = f.main.groups[f.main.groups.count - 1].objects
            let others = f.main.groups.dropLast().flatMap { $0.objects }
            let partsBefore = Set(f.container.parts.map(\.name))
            let starts = try f.deletePages((pages - 1)..<pages)
            let calib = Calibration.defaults(fontNames: FormatResolver(f.main).fontNames)
            StoryComposer.recompose(&f.main, storiesStartingAt: starts, calibration: calib)
            #expect(f.main.pageCount == pages - 1, "\(url.lastPathComponent)")
            Self.checkLines(f.main)
            let back = try InpFile(bytes: try f.bytes())
            #expect(back.main.groups.count == f.main.groups.count)
            let gone = names(last).subtracting(names(others)).intersection(partsBefore)
            #expect(Set(f.container.parts.map(\.name)) == partsBefore.subtracting(gone), "\(url.lastPathComponent)")
            checked += 1; removed += gone.count
        }
        if Samples.present { #expect(checked >= 4) }
        print("deleteLastPageOfSamples: \(checked) samples, \(removed) picture parts removed")
    }

    @Test func rules() {
        #expect(PageRules.insertProblem(count: 1, pages: 3, doubleSided: false) == nil)
        #expect(PageRules.insertProblem(count: 1, pages: 3, doubleSided: true) == .pairs)
        #expect(PageRules.insertProblem(count: 0, pages: 3, doubleSided: false) != nil)
        #expect(PageRules.insertProblem(count: 998, pages: 3, doubleSided: false) == .tooMany(max: 999))
        #expect(PageRules.deleteProblem(from: 1, to: 3, firstNumber: 1, pages: 3, doubleSided: false) == .allPages)
        #expect(PageRules.deleteProblem(from: 2, to: 2, firstNumber: 1, pages: 4, doubleSided: true) == .pairs)
        #expect(PageRules.deleteProblem(from: 4, to: 4, firstNumber: 1, pages: 4, doubleSided: true) == nil)
        #expect(PageRules.deleteProblem(from: 3, to: 2, firstNumber: 1, pages: 4, doubleSided: false) == .range(lo: 3, hi: 4))
        #expect(PageRules.deleteProblem(from: 5, to: 5, firstNumber: 5, pages: 2, doubleSided: false) == nil)
    }
}
