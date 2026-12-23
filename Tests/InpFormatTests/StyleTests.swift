import Foundation
import Testing
@testable import Composer
@testable import InpFormat

/// Paragraph style sheets: reading every slot, creating, changing, applying, removing and importing styles.
@Suite struct StyleTests {
    @Test func everyStyleSlotReads() throws {
        for url in Samples.all where url.lastPathComponent != "old-inpage.inp" {
            let f = try ComposerTests.load(url)
            for st in f.main.styleList {
                #expect(f.main.text.styles[st.slot].styleBody.isRaw == false, "\(url.lastPathComponent) slot \(st.slot)")
            }
        }
        guard let url = Samples.named("lite-sample-2.inp") else { return }
        let list = try ComposerTests.load(url).main.styleList
        #expect(list.map(\.name) == ["Normal", "Heading"])
        #expect(list[1].key == "H" && list[1].base == 0 && list[0].base == nil)
    }

    @Test func newStyleAppliesAndChanges() throws {
        guard let url = Samples.named("two-page-native.inp") else { return }
        var file = try ComposerTests.load(url)
        let calib = FormattingTests.calibration(file.main)
        var c = CharChange(); c.size = 20; c.bold = false
        var p = ParaChange(); p.alignment = 2; p.spaceAfter = 4
        let slot = try file.main.setStyle(slot: nil, name: "عنوان", key: "u", base: 0,
                                          set: c.records(&file.main) + p.records)
        #expect(slot == 1)
        #expect(file.main.styleList.last == StyleInfo(slot: 1, name: "عنوان", key: "U", base: 0))
        let units = file.main.textUnits
        let marks = units.indices.filter { units[$0] == 0x0D }
        let caret = marks[1] + 5
        // A local paragraph change first: applying the style clears it.
        var local = ParaChange(); local.alignment = 3
        try Formatter.apply(local, to: caret..<caret, in: &file.main, calibration: calib)
        try Formatter.applyStyle(slot, to: caret..<caret, in: &file.main, calibration: calib)
        let para = Formatter.paragraphRange(units, caret..<caret)
        for run in FormatResolver(file.main).runs where run.range.overlaps(para) {
            #expect(run.char.size == 20 && run.para.alignment == 2 && run.para.spaceAfter == 4)
        }
        // Changing the style changes the text that uses it.
        var bigger = CharChange(); bigger.size = 24
        try file.main.setStyle(slot: slot, name: "عنوان", key: "U", base: 0, set: bigger.records(&file.main))
        Formatter.restyled([slot], in: &file.main, calibration: calib)
        #expect(FormatResolver(file.main).runs.first { $0.range.contains(caret) }?.char.size == 24)
        #expect(FormatResolver(file.main).runs.first { $0.range.contains(caret) }?.para.alignment == 2)
        try FormattingTests.check(file)
    }

    /// A style with a list adds the marker and tab when applied; a style without one takes them away.
    @Test func listStyleAddsAndRemovesMarkers() throws {
        guard let url = Samples.named("two-page-native.inp") else { return }
        var file = try ComposerTests.load(url)
        let calib = FormattingTests.calibration(file.main)
        var p = ParaChange(); p.bullet = BulletFormat(level: 1, type: 2, start: 3)
        let slot = try file.main.setStyle(slot: nil, name: "List", key: nil, base: 0, set: p.records)
        let original = file.main.textUnits
        let marks = original.indices.filter { original[$0] == 0x0D }
        let caret = marks[1] + 5
        let sel = try Formatter.applyStyle(slot, to: caret..<caret, in: &file.main, calibration: calib)
        let u = file.main.textUnits
        #expect(u.count == original.count + 2 && u[marks[1] + 1] == 0x0001 && u[marks[1] + 2] == 0x09)
        #expect(sel == caret + 2..<caret + 2)
        let r = FormatResolver(file.main)
        let m = TextMeasurer(units: u, runs: r.runs, fontNames: r.fontNames)
        #expect(ParagraphExtrasTests.plain(m.markers[marks[1] + 1]) == ".3")
        try FormattingTests.check(file)
        try Formatter.applyStyle(0, to: sel, in: &file.main, calibration: calib)
        #expect(file.main.textUnits == original)
        try FormattingTests.check(file)
    }

    @Test func styleRules() throws {
        guard let url = Samples.named("lite-sample-2.inp") else { return }
        var m = try ComposerTests.load(url).main
        #expect(throws: StyleError.nameUsed("heading")) { try m.setStyle(slot: nil, name: "heading", key: nil, base: 0) }
        #expect(throws: StyleError.keyUsed("H", "Heading")) { try m.setStyle(slot: nil, name: "Other", key: "h", base: 0) }
        let sub = try m.setStyle(slot: nil, name: "Sub", key: nil, base: 1)
        #expect(throws: StyleError.basedOnItself) { try m.setStyle(slot: 1, name: "Heading", key: "H", base: 1) }
        #expect(throws: StyleError.basedOnDescendant) { try m.setStyle(slot: 1, name: "Heading", key: "H", base: sub) }
        #expect(throws: StyleError.inUse("Heading")) { try m.removeStyle(1) }
        #expect(throws: StyleError.normalStyle) { try m.removeStyle(0) }
        try m.removeStyle(sub)
        #expect(m.styleList.count == 2)
        let back = try InpFile(bytes: try InpFile(bytes: try ComposerTests.load(url).bytes()).bytes())
        _ = back
    }

    @Test func importCopiesNewStyles() throws {
        guard let a = Samples.named("two-page-native.inp"), let b = Samples.named("lite-sample-1.inp") else { return }
        var file = try ComposerTests.load(a)
        let other = try ComposerTests.load(b).main
        let names = try file.main.importStyles(from: other)
        #expect(names.count == other.styleList.count - 1)       // all but Normal
        let fonts = file.main.fontListNames, otherFonts = other.fontListNames
        let r = FormatResolver(file.main), ro = FormatResolver(other)
        for st in other.styleList.dropFirst() {
            guard let mine = file.main.styleList.first(where: { $0.name == st.name }) else { Issue.record("missing \(st.name)"); continue }
            #expect(mine.base == 0)
            let x = ro.styleRecords(st.slot), y = r.styleRecords(mine.slot)
            if let fi = x[0x0202]?.u16, let fj = y[0x0202]?.u16 { #expect(otherFonts[Int(fi)] == fonts[Int(fj)]) }
            #expect(x[0x7F00] == y[0x7F00])
        }
        try FormattingTests.check(file)
    }
}
