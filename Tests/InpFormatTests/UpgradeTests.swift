import Foundation
import Testing
@testable import Composer
@testable import InpFormat

/// InPage 1 and 2 files brought up to InPage 3 on opening.
@Suite struct UpgradeTests {
    static func old() throws -> InpFile? {
        guard let url = Samples.named("old-inpage.inp") else { return nil }
        return try InpFile(bytes: [UInt8](Data(contentsOf: url)))
    }

    @Test func textAndLengthsCarryOver() throws {
        guard var f = try Self.old() else { return }
        #expect(f.main.needsUpgrade)
        let text = f.main.textUnits
        #expect(text.count == 3381 && !text.contains(0))
        f.main.upgradeToInPage3()
        #expect(!f.main.needsUpgrade && f.main.version == 3)
        #expect(f.main.textUnits.count == text.count)     // the same length: hamza and digit changes are in place
        let bytes = 2 * text.count
        #expect(f.main.text.runs.reduce(0) { $0 + Int($1.textLength) } == bytes)
        #expect(f.main.text.documentLists.lines.reduce(0) { $0 + Int($1.textLength) } == bytes)
        // Every segment lies inside its line, in UTF-16 bytes, with the kerning carry InPage 3 keeps.
        for story in f.main.storedStories { for frame in story.frames { for l in frame.lines {
            for s in l.segments {
                #expect(s.start <= s.end && s.end <= 2 * l.textLength)
                #expect(s.carry == 0xC000_0001)
            }
        } } }
    }

    @Test func recordsFontsColoursAndStyles() throws {
        guard var f = try Self.old() else { return }
        f.main.upgradeToInPage3()
        #expect(f.main.text.fontEntrySize == 86 && f.main.fontListNames.first == "Noori Nastaliq")
        #expect(f.main.colours?.allSatisfy { $0.count == DocColour.entrySize } == true)
        #expect(f.main.colourList.map(\.name).prefix(5) == ["None", "White", "Black", "Gray", "Red"])
        #expect(f.main.colourList[4].rgb == (255, 0, 0))
        #expect(f.main.text.styles.count == 100)
        // Normal reads as records, its tab stops widened to 16 bytes.
        let normal = f.main.text.styles[0].styleBody
        #expect(!normal.isRaw && normal.contains(0x7F96))
        #expect(normal.records.filter { $0.code == 0x7F93 }.allSatisfy { $0.value.count == 16 })
        for run in f.main.text.runs { #expect(!run.records.isRaw) }
    }

    @Test func savesAndReadsBackAsInPage3() throws {
        guard var f = try Self.old() else { return }
        f.main.upgradeToInPage3()
        let g = try InpFile(bytes: try f.bytes())
        #expect(g.openedMainName == "InPage300" && g.container["InPage100"] == nil)
        #expect(g.main == f.main)
        #expect(g.main.textUnits == f.main.textUnits)
    }

    @Test func editsAndRecomposes() throws {
        guard var f = try Self.old() else { return }
        f.main.upgradeToInPage3()
        let before = f.main.textUnits.count
        _ = try StoryComposer().edit(&f.main, replacing: 10..<10, with: Array("نیا متن ".utf16))
        #expect(f.main.textUnits.count == before + 8)
        // Lines stay as tall as InPage made the body text's (14 pt text, about 21 pt lines), not squashed.
        let heights = f.main.storedStories.flatMap { $0.frames.flatMap { $0.lines.map(\.height) } }
        let body = heights.dropFirst(5).prefix(10)
        #expect(body.allSatisfy { $0 > 15 })
    }

    @Test func legacyDecodingMapsEveryByte() {
        // Alef, beh, a space, alef with madda (two pairs), the paragraph mark.
        let b: [UInt8] = [0x04, 0x81, 0x04, 0x82, 0x20, 0x04, 0x81, 0x04, 0xB3, 0x0D]
        let d = LegacyText.decodeMapped(b)
        #expect(d.units.first == 0x0627 && d.units.last == 0x0D)
        #expect(d.unitAt[0] == 0 && d.unitAt[2] == 1 && d.unitAt[4] == 2 && d.unitAt[5] == 3)
        #expect(d.unitAt[9] == d.units.count - 1 && d.unitAt[10] == d.units.count)
        #expect(d.single == [false, false, true, false, true])
        #expect(LegacyText.latin(0x80) == 0x20AC && LegacyText.latin(0x41) == 0x41)
        #expect(LegacyText.arabic(0xC7) == 0x0627)
        // InPage's own table where it differs from the public one: the Urdu full stop, alef with hamza.
        #expect(LegacyText.decode([0x04, 0xFC, 0x04, 0xC9]) == [0x06D4, 0x0623])
    }

    @Test func hamzaAndYehJoinAndDigitsReverse() {
        // ن ء ی → ن ئ ی; ے before a letter → ی; ء at a word's end stays.
        var u: [UInt16] = [0x0646, 0x0621, 0x06CC, 0x0020, 0x06D2, 0x0628, 0x0020, 0x0627, 0x0621]
        MainPart.joinHamzaAndYeh(&u)
        #expect(u == [0x0646, 0x0626, 0x06CC, 0x0020, 0x06CC, 0x0628, 0x0020, 0x0627, 0x0621])
        var d: [UInt16] = [0x06F1, 0x06F9, 0x0020, 0x06F2, 0x06F0, 0x06F2, 0x06F6]
        MainPart.reverseDigitRuns(&d)
        #expect(d == [0x06F9, 0x06F1, 0x0020, 0x06F6, 0x06F2, 0x06F0, 0x06F2])
    }

    @Test func sampleConversionDetails() throws {
        guard var f = try Self.old() else { return }
        f.main.upgradeToInPage3()
        let text = String(decoding: f.main.textUnits, as: UTF16.self)
        #expect(text.contains("نئی") && !text.contains("نءی"))
        // Tab stops: 16 bytes, position and alignment as they were.
        let tabs = f.main.text.styles[0].styleBody.records.filter { $0.code == 0x7F93 }
        #expect(!tabs.isEmpty && tabs.allSatisfy { $0.value.count == 16 && $0.value[14] == 0 && $0.value[15] == 0 })
        #expect(tabs.first?.value.u32(at: 0) == 0x3FFF_7FFF)
        // SubLanguage is gone from the runs.
        for k in f.main.text.runs.indices { #expect(f.main.text.runs[k].records.runBody.first(0x7F0E) == nil) }
        // Paragraph marks were single bytes: they carry Language 1.
        #expect(f.main.runRecordsBody(at: 0)?.first { $0.code == 0x7F08 }?.u16 == 1)
    }

    @Test func fontRenamesAndOldColourTable() {
        var e = [UInt8](repeating: 0, count: 54)
        for (k, b) in Array("NASKH".utf8).enumerated() { e[k] = b }
        e[32] = 0x5F; e[34] = 1
        let f = MainPart.upgradedFont(e)
        #expect(String(decoding: stride(from: 0, to: 10, by: 2).map { f.u16(at: $0) }, as: UTF16.self) == "Nihal")
        #expect(f.count == 86 && f[64] == 0x5F && f[66] == 1)
        var t = [UInt8](repeating: 0, count: 864)
        for (k, b) in Array("None".utf8).enumerated() { t[k] = b }
        t[32] = 255; t[33] = 255; t[34] = 255
        for (k, b) in Array("Red".utf8).enumerated() { t[36 + k] = b }
        t[68] = 255
        let c = MainPart.coloursFromOldTable(t).map(DocColour.init(entry:))
        #expect(c.count == 2 && c[0].isNone && c[1].name == "Red" && c[1].red == 255 && c[1].magenta == 255)
    }
}
