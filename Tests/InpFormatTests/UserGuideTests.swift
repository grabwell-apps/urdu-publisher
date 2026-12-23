import Foundation
import Testing
@testable import Composer
@testable import InpFormat

/// User guides: kept as guide objects after the margin and column guides.
@Suite struct UserGuideTests {
    @Test func addMoveRemoveAndRoundTrip() throws {
        var s = NewDocumentSettings(); s.pages = 2; s.columns = 2
        var file = try InpFile(bytes: try NewDocument.make(s).bytes())
        let page = file.main.firstPageGroup
        let countBefore = file.main.groups[page].objects.count
        let g = file.main.addUserGuide(group: page, vertical: true, at: 100)
        #expect(g != nil)
        file.main.addUserGuide(group: page, vertical: false, at: 0)          // the page's edge: kept just past 0
        file.main.addUserGuide(group: 1, vertical: false, at: 200)           // on the master: shown on its pages
        #expect(file.main.groups[page].objects.count == countBefore + 2)
        var main = try InpFile(bytes: try file.bytes()).main
        #expect(main.userGuides(group: page).map(\.vertical) == [true, false])
        #expect(main.userGuides(group: page)[0].position == 100)
        #expect(main.userGuides(group: page)[1].position > 0 && main.userGuides(group: page)[1].position < 0.01)
        #expect(main.shownUserGuides(group: page).count == 3)
        // Numbers follow the other guides; ids follow the indexes.
        let numbers = main.groups[page].objects.filter { $0.kind == 6 }.compactMap { $0.records.first(0x0601)?.u16 }
        #expect(Set(numbers).count == numbers.count)
        #expect(main.groups[page].objects.enumerated().allSatisfy { i, o in o.id == UInt32(page) << 16 | UInt32(i) })

        main.moveUserGuide(main.userGuides(group: page)[0], to: 250)
        #expect(main.userGuides(group: page)[0].position == 250)
        main.removeUserGuides([main.userGuides(group: page)[0]])
        #expect(main.userGuides(group: page).count == 1)
        _ = g
    }

    @Test func columnGuidesLeaveUserGuidesAlone() throws {
        var s = NewDocumentSettings(); s.pages = 1; s.columns = 2
        var file = try InpFile(bytes: try NewDocument.make(s).bytes())
        file.main.addUserGuide(group: 1, vertical: true, at: 120)
        file.main.addUserGuide(group: 1, vertical: false, at: 300)
        var n = s; n.columns = 4
        let changed = file.main.changePageSetup(n)
        #expect(changed)
        let main = try InpFile(bytes: try file.bytes()).main
        #expect(main.userGuides(group: 1).map(\.position) == [120, 300])
        let columnGuides = main.groups[1].objects.filter { $0.kind == 6 && ($0.records.first(0x0601)?.u16 ?? 0) >= 5 && !MainPart.isUserGuide($0) }
        #expect(columnGuides.count == 6)
        let numbers = main.groups[1].objects.filter { $0.kind == 6 }.compactMap { $0.records.first(0x0601)?.u16 }
        #expect(Set(numbers).count == numbers.count)
    }
}
