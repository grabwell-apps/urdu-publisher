import Foundation
import Testing
@testable import Composer
@testable import InpFormat

/// Format › Document…: page size, margins and column guides of an open document.
@Suite struct DocumentSetupTests {
    @Test func changingThePageSetupKeepsTheFileWhole() throws {
        var s = NewDocumentSettings(); s.pages = 3; s.columns = 2
        var file = try InpFile(bytes: try NewDocument.make(s).bytes())
        let calib = FormattingTests.calibration(file.main)
        let at = file.main.firstPageTextStart
        let text = String(repeating: "یہ ایک مثال ہے کہ اردو میں لکھا گیا متن کیسا نظر آتا ہے۔ ", count: 60)
        try StoryComposer().edit(&file.main, replacing: at..<at, with: Array(text.utf16), calibration: calib)

        var n = s
        n.width = 419.5276; n.height = 595.2755; n.marginLeft = 50; n.marginRight = 30; n.marginTop = 60
        n.marginBottom = 40; n.columns = 4; n.gutter = 18
        let changed = file.main.changePageSetup(n)
        #expect(changed)
        StoryComposer.recompose(&file.main, storiesStartingAt: Set(file.main.storyIndexes.map(\.textRange.lowerBound)),
                                calibration: calib)
        // Round trip through bytes.
        let main = try InpFile(bytes: try file.bytes()).main
        let p = main.pageSetup
        #expect(abs(p.width - 419.5276) < 0.01 && abs(p.height - 595.2755) < 0.01)
        #expect(p.marginLeft == 50 && p.marginRight == 30 && p.marginTop == 60 && p.marginBottom == 40)
        #expect(p.columns == 4 && p.gutter == 18)
        #expect(main.document.records.first(0x0105)?.u16 == 8)       // A5

        for g in 1..<main.groups.count {
            let objs = main.groups[g].objects
            // Ids follow the indexes.
            #expect(objs.enumerated().allSatisfy { i, o in o.id == UInt32(g) << 16 | UInt32(i) })
            let placed = main.placedObjects(group: g)
            // 2 × (4 − 1) column guides, numbered from 5; pages' copies name the master's.
            let guides = placed.filter { $0.kind == 6 && ($0.records[0x0601]?.u16 ?? 0) >= 5 }
            #expect(guides.map { Int($0.records[0x0601]!.u16!) } == Array(5...10), "group \(g)")
            // The text box (a copy on pages) still resolves to a text box.
            #expect(placed.filter { $0.kind == 3 }.count == 1, "group \(g)")
            // Margin guides moved.
            let left = PageSetup.isLeftHand(group: g, rightToLeft: true)
            let g1 = placed.first { $0.records[0x0601]?.u16 == 1 }
            #expect(g1?.points(0x7E00) == (left ? 30 : 50))
        }
        // Every frame entry names a text box, and the page columns fill the new margin box (2 columns of the box).
        for st in main.storyIndexes {
            for f in st.frames {
                let b = main.text.documentLists.frames[f.entry].body
                let o = main.placedObjects(group: Int(b.u16(at: 18)))[Int(b.u16(at: 16))]
                #expect(o.kind == 3)
                #expect(abs(points(b.i32(at: 4)) - (339.5276 - 18) / 2) < 0.01)
                #expect(abs(points(b.i32(at: 0)) - 495.2755) < 0.01)
            }
        }
        #expect(main.textUnits.count == file.main.textUnits.count)
    }

    /// View › Master Page: the master's linked text box refuses text; the pages' story doesn't.
    @Test func masterTextBoxesTakeNoText() throws {
        let main = try InpFile(bytes: try NewDocument.make(NewDocumentSettings()).bytes()).main
        #expect(main.masterTextStart == 0)
        #expect(main.isMasterTextBoxStory(at: 0))
        #expect(!main.isMasterTextBoxStory(at: main.firstPageTextStart))
        #expect(main.masterPages.map(\.group) == [1])
        var s = NewDocumentSettings(); s.doubleSided = true; s.pages = 2
        let two = try InpFile(bytes: try NewDocument.make(s).bytes()).main
        #expect(two.masterPages.map(\.group) == [1, 2])
    }

    /// Format › Master Page Objects…: hide, show, restore the master's copies on a range of pages.
    @Test func masterObjectsHideShowRestore() throws {
        var s = NewDocumentSettings(); s.pages = 3; s.columns = 2
        var main = try InpFile(bytes: try NewDocument.make(s).bytes()).main
        func hidden() -> [Int] { main.pages.map { $0.objects.filter(\.isHidden).count } }
        let copies = main.pages[0].objects.filter { ($0.records[0x0080]?.u32 ?? 0xFFFF_FFFF) != 0xFFFF_FFFF }.count
        #expect(main.formatMasterObjects(pages: 0..<2, .hide) == 2 * copies)
        #expect(hidden() == [copies, copies, 0])
        main.formatMasterObjects(pages: 1..<2, .show)
        #expect(hidden() == [copies, 0, 0])
        // A local change on page 1's text box copy, then Restore drops it.
        let g = main.firstPageGroup, box = main.groups[g].objects.firstIndex { $0.kind == 3 }!
        if case .parsed(var r) = main.groups[g].objects[box].records {
            r.append(Record(code: 0x0305, u16: 3)); main.groups[g].objects[box].records = .parsed(r)
        }
        main.formatMasterObjects(pages: 0..<3, .restore)
        #expect(hidden() == [0, 0, 0])
        let own = main.groups[g].objects[box].records.records.map(\.code).sorted()
        #expect(own == [0x0080, 0x0308, 0x7E04, 0x7E10])
    }
}
