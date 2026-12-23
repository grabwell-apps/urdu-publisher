import Foundation
import Testing
@testable import Composer
@testable import InpFormat

/// Character style sheets: the character table, how text names a style, how its values replace the
/// paragraph style's, editing, removing, importing and pasting.
@Suite struct CharStyleTests {
    static func format(_ main: MainPart, at i: Int) -> TextRun? { FormattingTests.format(main, at: i) }

    static func reread(_ f: InpFile) throws -> InpFile { try InpFile(bytes: try f.bytes()) }

    /// Takes the samples' own local character values off [range) so the style's show.
    static func clearLocal(_ range: Range<Int>, in main: inout MainPart) throws {
        try main.setRunRecords(range, set: [], remove: MainPart.characterCodes)
    }

    /// A document gets the table, holding "None", with its first character style, and is saved at a text version
    /// that stores it.
    @Test func firstStyleMakesTheTable() throws {
        guard let (f0, _) = try ParagraphExtrasTests.setup("two-page-native.inp") else { return }
        var f = f0
        #expect(f.main.text.secondStyles == nil && f.main.charStyleList.isEmpty)
        var c = CharChange(); c.size = 18; c.bold = true
        let slot = try f.main.setCharStyle(slot: nil, name: "Emphasis", key: "e", base: 0, set: c.records(&f.main))
        #expect(slot == 1)
        #expect(f.main.text.version == MainPart.characterStylesVersion)
        #expect(f.main.text.secondStyles?.count == 100)
        let list = f.main.charStyleList
        #expect(list.map(\.name) == ["None", "Emphasis"])
        #expect(list[0].base == nil && list[1].base == 0 && list[1].key == "E")
        // "None" holds InPage's default character values; the new style starts from them.
        let r = FormatResolver(f.main)
        #expect(r.charStyleRecords(0)[0x7F00]?.u32 == 24000 && r.charStyleRecords(0)[0x7F07]?.u16 == 2)
        #expect(r.charStyleRecords(1)[0x7F00]?.u32 == 36000 && r.charStyleRecords(1)[0x7F02]?.u16 == 700)
        #expect(r.charStyleRecords(1)[0x7F01]?.u16 == 1000)
        // Only the values set are its own; the rest come from "None".
        #expect(Set(f.main.text.secondStyles![1].styleBody.records.map(\.code)) == [0x0004, 0x7F00, 0x7F02, 0x7FE6])

        let back = try Self.reread(f)
        #expect(back.main.text.version == MainPart.characterStylesVersion)
        #expect(back.main.charStyleList == list)
        #expect(back.main.text.secondStyles == f.main.text.secondStyles)
        #expect(back.main.text.styles == f.main.text.styles)
        try FormattingTests.check(back)
    }

    /// A run names its character style in record 0x0004; the style's values replace the paragraph style's
    /// character values, the run's own records still apply on top, and "None" goes back to the paragraph style.
    @Test func styleReplacesParagraphCharacterValues() throws {
        guard let (f0, cal) = try ParagraphExtrasTests.setup("two-page-native.inp") else { return }
        var f = f0
        var c = CharChange(); c.size = 18; c.bold = true
        let slot = try f.main.setCharStyle(slot: nil, name: "Emphasis", key: nil, base: 0, set: c.records(&f.main))
        let units = f.main.textUnits
        let marks = units.indices.filter { units[$0] == 0x0D }
        let range = marks[0] + 2..<marks[0] + 6
        let before = Self.format(f.main, at: range.lowerBound)!
        let outside = Self.format(f.main, at: range.upperBound + 2)!
        // A local value first: it stays under the style, as in InPage.
        var italic = CharChange(); italic.italic = true
        try Formatter.apply(italic, to: range, in: &f.main, calibration: cal)
        var apply = CharChange(); apply.charStyle = slot
        // The sample's text has its own size (20 pt, not its paragraph style's): it stays over the style's 18.
        let localSize = before.char.size
        try Formatter.apply(apply, to: range, in: &f.main, calibration: cal)
        #expect(Self.format(f.main, at: range.lowerBound)?.char.size == localSize && localSize != 18)
        try Self.clearLocal(range, in: &f.main)
        try Formatter.apply(italic, to: range, in: &f.main, calibration: cal)

        let run = Self.format(f.main, at: range.lowerBound)!
        #expect(run.charStyle == slot && run.char.size == 18 && run.char.weight == 700 && run.char.italic)
        #expect(run.para == before.para && run.style == before.style)
        // Fonts come from Normal's.
        #expect(run.char.urduFont == FormatResolver(f.main).styleFormat(0).char.urduFont)
        #expect(Self.format(f.main, at: range.upperBound + 2)?.char == outside.char)
        // The record sits before the paragraph style's 0x0080.
        let body = f.main.runRecordsBody(at: range.lowerBound)!
        let i4 = body.firstIndex { $0.code == 0x0004 }, i80 = body.firstIndex { $0.code == 0x0080 }
        #expect(i4 != nil && i80 != nil && i4! < i80!)
        #expect(f.main.charStyleUsage[slot, default: 0] >= 1)
        try FormattingTests.check(f)
        // Saved and read back, the same.
        let back = try Self.reread(f)
        #expect(Self.format(back.main, at: range.lowerBound)?.char == run.char)

        var none = CharChange(); none.charStyle = 0
        try Formatter.apply(none, to: range, in: &f.main, calibration: cal)
        let plain = Self.format(f.main, at: range.lowerBound)!
        let para = FormatResolver(f.main).styleFormat(plain.style).char
        #expect(plain.charStyle == 0 && plain.char.size == para.size && plain.char.weight == para.weight && plain.char.italic)
        #expect(f.main.runRecordsBody(at: range.lowerBound)?.contains { $0.code == 0x0004 } == false)
    }

    /// Based-on chains, refusals, re-composing after a change, and removing.
    @Test func basesChangesAndRemoval() throws {
        guard let (f0, cal) = try ParagraphExtrasTests.setup("two-page-native.inp") else { return }
        var f = f0
        var big = CharChange(); big.size = 20
        let a = try f.main.setCharStyle(slot: nil, name: "A", key: nil, base: 0, set: big.records(&f.main))
        var bold = CharChange(); bold.bold = true
        let b = try f.main.setCharStyle(slot: nil, name: "B", key: "b", base: a, set: bold.records(&f.main))
        #expect(f.main.charStyleTree.map { "\($0.style.name)\($0.depth)" } == ["None0", "A1", "B2"])
        #expect(f.main.charStyleDescendants(a) == [b])
        #expect(throws: StyleError.basedOnItself) { try f.main.setCharStyle(slot: a, name: "A", key: nil, base: a) }
        #expect(throws: StyleError.basedOnDescendant) { try f.main.setCharStyle(slot: a, name: "A", key: nil, base: b) }
        #expect(throws: StyleError.nameUsed("a")) { try f.main.setCharStyle(slot: nil, name: "a", key: nil, base: 0) }
        #expect(throws: StyleError.keyUsed("B", "B")) { try f.main.setCharStyle(slot: nil, name: "C", key: "b", base: 0) }
        // Keys are shared with paragraph styles both ways.
        #expect(throws: StyleError.keyUsed("B", "B")) { try f.main.setStyle(slot: nil, name: "P", key: "b", base: 0) }
        _ = try f.main.setStyle(slot: nil, name: "Para", key: "p", base: 0)
        #expect(throws: StyleError.keyUsed("P", "Para")) { try f.main.setCharStyle(slot: nil, name: "D", key: "p", base: 0) }

        // B inherits A's size; changing A changes text in B after re-composing.
        let at = f.main.firstPageTextStart + 3
        try Self.clearLocal(at..<at + 3, in: &f.main)
        var apply = CharChange(); apply.charStyle = b
        try Formatter.apply(apply, to: at..<at + 3, in: &f.main, calibration: cal)
        #expect(Self.format(f.main, at: at)?.char.size == 20 && Self.format(f.main, at: at)?.char.weight == 700)
        var bigger = CharChange(); bigger.size = 26
        try f.main.setCharStyle(slot: a, name: "A", key: nil, base: 0, set: bigger.records(&f.main))
        Formatter.charRestyled([a], in: &f.main, calibration: cal)
        #expect(Self.format(f.main, at: at)?.char.size == 26)
        try FormattingTests.check(f)

        #expect(throws: StyleError.noneStyle) { try f.main.removeCharStyle(0) }
        #expect(throws: StyleError.inUse("B")) { try f.main.removeCharStyle(b) }
        #expect(throws: StyleError.isBase("A", of: "B")) { try f.main.removeCharStyle(a) }
        var none = CharChange(); none.charStyle = 0
        try Formatter.apply(none, to: at..<at + 3, in: &f.main, calibration: cal)
        try f.main.removeCharStyle(b)
        try f.main.removeCharStyle(a)
        #expect(f.main.charStyleList.map(\.name) == ["None"])
    }

    /// Text version 0x30005 (full edition): 2 more paragraph slots, styles 100 and 101, before the character table.
    @Test func extraParagraphSlotsRead() throws {
        guard let (f0, cal) = try ParagraphExtrasTests.setup("two-page-native.inp") else { return }
        var f = f0
        var c = CharChange(); c.size = 15
        _ = try f.main.setCharStyle(slot: nil, name: "Small", key: nil, base: 0, set: c.records(&f.main))
        f.main.text.header.put32(0x30005, at: 0)
        var big = CharChange(); big.size = 40
        f.main.text.extraStyles = [.style(key: 0, slot: 0, body: [Record(code: 0x0080, u32: 0)] + big.records(&f.main)), .empty]
        let back = try Self.reread(f)
        #expect(back.main.text.extraStyles == f.main.text.extraStyles)
        #expect(back.main.charStyleList.map(\.name) == ["None", "Small"])
        var main = back.main
        let at = main.firstPageTextStart + 2
        try Self.clearLocal(at..<at + 2, in: &main)
        try main.updateRuns(at..<at + 2) { recs in
            recs.removeAll { $0.code == 0x0080 }
            recs.insert(Record(code: 0x0080, u32: 100), at: 0)
        }
        #expect(Self.format(main, at: at)?.char.size == 40)
        _ = cal
    }

    /// Lite writes 0x0004 = 0 in some runs (seen in lite-sample-1): "None", nothing changes.
    @Test func liteRunsNamingNone() throws {
        guard let url = Samples.named("lite-sample-1.inp") else { return }
        let f = try ComposerTests.load(url)
        let runs = f.main.text.runs.filter { $0.records.first(0x0004) != nil }
        #expect(!runs.isEmpty)
        #expect(runs.allSatisfy { MainPart.charStyleReference($0.records) == 0 })
        #expect(FormatResolver(f.main).runs.allSatisfy { $0.charStyle == 0 })
        #expect(f.main.charStyleUsage.isEmpty)
    }

    /// Pasted into another document, text keeps its character style (copied in by name).
    @Test func pasteCarriesCharacterStyles() throws {
        guard let (f0, scal) = try ParagraphExtrasTests.setup("two-page-native.inp") else { return }
        var source = f0
        var c = CharChange(); c.size = 22; c.bold = true
        let slot = try source.main.setCharStyle(slot: nil, name: "Quote", key: "q", base: 0, set: c.records(&source.main))
        let at = source.main.firstPageTextStart
        try Self.clearLocal(at + 2..<at + 6, in: &source.main)
        var apply = CharChange(); apply.charStyle = slot
        try Formatter.apply(apply, to: at + 2..<at + 6, in: &source.main, calibration: scal)
        let clip = source.main.textClip(at..<at + 10)
        #expect(clip.charStyles?.map(\.name) == ["Quote"])
        // It survives the clipboard's JSON.
        let decoded = try JSONDecoder().decode(TextClip.self, from: try JSONEncoder().encode(clip))
        #expect(decoded == clip)

        var dest = try InpFile(bytes: try NewDocument.make(NewDocumentSettings()).bytes())
        let calib = FormattingTests.calibration(dest.main)
        let d = dest.main.firstPageTextStart
        _ = try Formatter.paste(decoded, over: d..<d, in: &dest.main, calibration: calib)
        #expect(dest.main.charStyleList.map(\.name) == ["None", "Quote"])
        let run = Self.format(dest.main, at: d + 3)
        #expect(run?.charStyle == 1 && run?.char.size == 22 && run?.char.weight == 700)
        #expect(Self.format(dest.main, at: d + 8)?.charStyle == 0)
        try FormattingTests.check(dest)

        // A clip without character styles (older clipboard data) still decodes.
        var old = try JSONSerialization.jsonObject(with: try JSONEncoder().encode(clip)) as! [String: Any]
        old["charStyles"] = nil
        let oldClip = try JSONDecoder().decode(TextClip.self, from: try JSONSerialization.data(withJSONObject: old))
        #expect(oldClip.charStyles == nil)
    }

    @Test func importByName() throws {
        guard let (f0, _) = try ParagraphExtrasTests.setup("two-page-native.inp") else { return }
        var other = f0
        var c = CharChange(); c.size = 30
        let a = try other.main.setCharStyle(slot: nil, name: "Big", key: "g", base: 0, set: c.records(&other.main))
        _ = try other.main.setCharStyle(slot: nil, name: "Bigger", key: nil, base: a)
        var mine = try InpFile(bytes: try NewDocument.make(NewDocumentSettings()).bytes())
        _ = try mine.main.setCharStyle(slot: nil, name: "big", key: nil, base: 0)
        let copied = try mine.main.importCharStyles(from: other.main)
        #expect(copied == ["Bigger"])
        let list = mine.main.charStyleList
        #expect(list.map(\.name) == ["None", "big", "Bigger"])
        #expect(list[2].base == list[1].slot)
        #expect(try mine.main.importCharStyles(from: mine.main).isEmpty)
    }
}
