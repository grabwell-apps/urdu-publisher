import Foundation
import Testing
@testable import Composer
@testable import InpFormat

/// The page-number character and page-number styles.
@Suite struct PageNumberTests {
    @Test func styles() {
        #expect((1...4).map { Numbering.pageNumber($0, style: 0) } == ["1", "2", "3", "4"])
        #expect(Numbering.pageNumber(14, style: 1) == "xiv" && Numbering.pageNumber(14, style: 2) == "XIV")
        #expect(Numbering.pageNumber(120, style: 3) == "۱۲۰")
        #expect(Numbering.pageNumber(1, style: 4) == "الف" && Numbering.pageNumber(2, style: 4) == "ب")
        #expect(Numbering.pageNumber(3, style: 5) == "ج")
        #expect(Numbering.pageNumber(28, style: 6) == "ab" && Numbering.pageNumber(2, style: 7) == "B")
    }

    /// UMA-Vision's master has a title box holding only U+0002; each page shows its copy (hidden on the first
    /// eight pages, 0x7E10 = 0) with that page's number.
    @Test func masterTitleBoxShowsEachPagesNumber() throws {
        guard let url = Samples.named("UMA-Vision-native.inp") else { return }
        let r = PageRenderer(file: try InpFile(bytes: [UInt8](try Data(contentsOf: url))))
        #expect(r.units[0] == 0x0002)
        #expect(r.pageNumberText(group: 1) == "#")
        let shown = r.pages.indices.filter { !r.masterCopyColumns(r.pages[$0]).isEmpty }
        #expect(shown.first == 8)
        #expect(r.pageNumberText(group: r.pages[8].group) == "9")
        let col = r.masterCopyColumns(r.pages[8])[0].column
        #expect(r.layouts(col.lines[0]).count == 1)
    }

    /// Document Preferences: the values survive a save, and the start and style change what pages show.
    @Test func documentPreferencesRoundTrip() throws {
        var s = NewDocumentSettings(); s.pages = 3
        var f = NewDocument.make(s)
        let before = f.main.documentPreferences
        #expect(before.generalUnits == 4 && before.firstPageNumber == 1 && before.pasteboardAcross == .share(150))
        let same = f.main.setDocumentPreferences(before)
        #expect(!same)
        var p = before
        p.firstPageNumber = 12; p.pageNumberStyle = 2; p.guidesInFront = false; p.viewPermille = 1500
        p.pasteboardAcross = .points(36); p.pasteboardDown = .share(250); p.originX = 18; p.snapDistance = 9
        let changed = f.main.setDocumentPreferences(p)
        #expect(changed)
        let again = try InpFile(bytes: try f.bytes())
        #expect(again.main.documentPreferences == p)
        #expect(again.main.pageSetup.firstPageNumber == 12)
        let r = PageRenderer(file: again)
        #expect(r.pages.map { r.pageNumberText(group: $0.group) } == ["XII", "XIII", "XIV"])
    }
}
