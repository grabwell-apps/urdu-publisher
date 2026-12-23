import Foundation
import Testing
@testable import Composer
@testable import InpFormat

/// Edit Style Sheet's Border… and Tabs…: a style keeps a set of tab stops and all four records of a rule.
@Suite struct StyleExtrasTests {
    @Test func stylesKeepTabsAndRules() throws {
        var main = try InpFile(bytes: try NewDocument.make(NewDocumentSettings()).bytes()).main
        let base = FormatResolver(main).styleTabs(0)
        let wanted = [TabStop(position: 72, alignment: 1), TabStop(position: 144, alignment: 0, leader: 0x2E)]
        var p = ParaChange()
        p.ruleAbove = RuleFormat(extent: 1, style: 3, width: 2.5, colour: 4, background: 1)
        let s = try main.setStyle(slot: nil, name: "Ruled", key: nil, base: 0,
                                  set: p.records + TabRecords.records(from: base, to: wanted))
        var f = FormatResolver(main).styleFormat(s).para
        #expect(f.tabs == wanted)
        #expect(f.ruleAbove == p.ruleAbove)

        // Changed again: one stop left, a thinner rule; the old stops and rule values don't linger.
        p.ruleAbove!.width = 0.5
        let fewer = [TabStop(position: 100, alignment: 2)]
        try main.setStyle(slot: s, name: "Ruled", key: nil, base: 0,
                          set: p.records + TabRecords.records(from: base, to: fewer))
        f = FormatResolver(main).styleFormat(s).para
        #expect(f.tabs == fewer)
        #expect(f.ruleAbove == p.ruleAbove)
        let own = main.text.styles[s].styleBody.records
        #expect(own.filter { $0.code == 0x7F9A }.count == 4)
        #expect(own.filter { $0.code == 0x7F93 }.count == TabRecords.records(from: base, to: fewer).count)
    }
}
