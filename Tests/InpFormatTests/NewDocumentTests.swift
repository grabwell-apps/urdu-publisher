import Foundation
import Testing
@testable import InpFormat
@testable import Composer

@Suite struct NewDocumentTests {
    /// A new document's main part reads back to the same model, with every record list parsed.
    @Test(arguments: [NewDocumentSettings(), {
        var s = NewDocumentSettings(); s.pages = 3; s.columns = 2; s.doubleSided = true; s.facingPages = true
        s.rightToLeft = false; s.width = 612; s.height = 792; return s }(), {
        var s = NewDocumentSettings(); s.automaticTextBox = false; return s }()])
    func newDocumentReadsBack(_ s: NewDocumentSettings) throws {
        let f = NewDocument.make(s)
        let back = try InpFile(bytes: try f.bytes())
        #expect(back.main.bytes() == f.main.bytes())
        #expect(!back.main.document.records.isRaw)
        for g in back.main.groups { for o in g.objects { #expect(!o.records.isRaw) } }
        for st in back.main.text.styles where !st.encoded.isEmpty { #expect(!st.styleBody.isRaw) }
        let groups = 1 + (s.doubleSided ? 2 : 1) + s.pages
        #expect(back.main.groups.count == groups)
        #expect(back.main.styleList.map(\.name) == ["Normal", "Heading", "Sub-Heading", "Nastaliq-Text", "Naskh-Text"])
        #expect(back.main.textUnits == (s.automaticTextBox ? [0x0D, 0x0D] : []))
        let setup = PageSetup(back.main.document.records)
        #expect(abs(setup.width - s.width) < 0.01 && setup.columns == s.columns)
    }

    /// Our document defaults are the values every InPage 3 sample holds (page setup aside).
    @Test func defaultsMatchSamples() throws {
        guard let url = Samples.named("two-page-native.inp") else { return }
        let m = try InpFile(contentsOf: url).main
        var s = NewDocumentSettings(); s.columns = 2; s.pages = 2
        let ours = NewDocument.documentRecords(s)
        let theirs = m.document.records.records
        // 0x0105 is the preset's place in the dialog's list, which InPage works out again from the size.
        for (a, b) in zip(ours, theirs) where a != b && a.code != 0x0105 { Issue.record("document \(a) vs \(b)") }
        #expect(ours.count == theirs.count)
        let normal = NewDocument.styles(s)[0].styleBody.records.filter { $0.code != 0x7F93 }
        let theirNormal = m.text.styles[0].styleBody.records.filter { $0.code != 0x7F93 }
        for (a, b) in zip(normal, theirNormal) where a != b { Issue.record("style 0 \(a) vs \(b)") }
        #expect(normal.count == theirNormal.count)
    }

    /// Double-sided pages mirror their margins: inside (0x0108) toward the spine. Page 1 is a right-hand page in a
    /// left-to-right book and a left-hand page in a right-to-left one (by group parity and direction).
    @Test(arguments: [false, true])
    func mirroredMargins(rightToLeft: Bool) throws {
        var s = NewDocumentSettings()
        s.doubleSided = true; s.pages = 3; s.rightToLeft = rightToLeft; s.columns = 2
        s.marginLeft = 72; s.marginRight = 18          // inside, outside
        let f = try InpFile(bytes: try NewDocument.make(s).bytes())
        let m = f.main
        #expect(m.firstPageGroup == 3)
        #expect(m.pages.map(\.group) == [3, 4, 5])
        let setup = m.pageSetup
        #expect(setup.rightToLeft == rightToLeft)
        func pt(_ r: Record?) -> Double? { r?.i32.map { points($0) } }
        for g in 0..<m.groups.count {
            let left = PageSetup.isLeftHand(group: g, rightToLeft: rightToLeft)
            #expect(left == (rightToLeft ? g % 2 == 1 : g % 2 == 0))
            if g >= 1 { #expect(setup.marginBox(group: g).x == (left ? 18 : 72)) }
            // Stored the way InPage's New Document stores it: swapped page margins and guides 1 and 3.
            let page = m.groups[g].objects[0].records
            #expect(pt(page.first(0x7C03)) == (left ? 18 : 72) && pt(page.first(0x7C05)) == (left ? 72 : 18))
            if g >= 1 {
                #expect(pt(m.groups[g].objects[1].records.first(0x7E00)) == (left ? 18 : 72))
                #expect(pt(m.groups[g].objects[3].records.first(0x7E00)) == s.width - (left ? 72 : 18))
            }
        }
        // Page 1 (group 3) is a left-hand page only in a right-to-left book.
        #expect(PageSetup.isLeftHand(group: 3, rightToLeft: rightToLeft) == rightToLeft)
        // Text boxes fill their own page's mirrored margin box.
        let r = PageRenderer(file: f)
        for g in 3...5 {
            let cols = r.columnsByGroup[g] ?? []
            #expect(cols.count == 2)
            #expect(abs((cols.map(\.rect.minX).min() ?? 0) - setup.marginBox(group: g).x) < 0.01)
            #expect(abs((cols.map(\.rect.maxX).max() ?? 0) - (s.width - (setup.marginBox(group: g).x == 18 ? 72 : 18))) < 0.01)
        }
        // Single sided: stored values still alternate, but layout uses left and right as given.
        s.doubleSided = false
        let single = NewDocument.make(s).main
        #expect((1..<single.groups.count).allSatisfy { single.pageSetup.marginBox(group: $0).x == 72 })
    }

    /// Facing pages: page 1 alone, then 2–3, 4–5 …; a last even page alone. The setting is the document's 0x010F
    /// and survives a save.
    @Test func facingPagesSpreads() throws {
        #expect(MainPart.spreads(pageCount: 1, firstNumber: 1) == [[0]])
        #expect(MainPart.spreads(pageCount: 4, firstNumber: 1) == [[0], [1, 2], [3]])
        #expect(MainPart.spreads(pageCount: 5, firstNumber: 1) == [[0], [1, 2], [3, 4]])
        #expect(MainPart.spreads(pageCount: 3, firstNumber: 2) == [[0, 1], [2]])
        var s = NewDocumentSettings(); s.doubleSided = true; s.pages = 2
        var m = NewDocument.make(s).main
        #expect(!m.pageSetup.facingPages)
        m.setFacingPages(true)
        let back = try InpFile(bytes: try InpFile(container: CompoundFile(parts: [("InPage300", m.bytes())]), main: m).bytes())
        #expect(back.main.pageSetup.facingPages)
        let codes = back.main.document.records.records.map(\.code)
        #expect(codes == codes.sorted() && codes.filter { $0 == 0x010F }.count == 1)
    }
}
