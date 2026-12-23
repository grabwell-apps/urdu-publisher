import CoreText
import Foundation
import Testing
@testable import Composer
@testable import InpFormat

/// Auto Kerning: the rule on our Nastaliq font, the carry stored at offset 30, the calibration's choice per font,
/// and kerned drawing.
@Suite struct AutoKernTests {
    static let text = "یہ ایک مثال ہے کہ اردو میں لکھا گیا متن کیسا نظر آتا ہے اور دوسری بات"
    static var font: CTFont { FontMapper.shared.font(for: "Noori Nastaliq", urdu: true, size: 12, bold: false, italic: false, widthPermille: 1000) }

    @Test func onlyTightensAndCarriesOn() {
        var carry: Double?
        let k = AutoKern.kerns(Array(Self.text.utf16), font: Self.font, carry: &carry)
        #expect(!k.isEmpty && k.values.allSatisfy { $0 < 0 })
        #expect(carry != nil)
        // Nothing to pull towards at the start: the first character is never kerned.
        #expect(k[0] == nil)
        // A row of spaces ends the carry.
        var c2: Double? = 1
        _ = AutoKern.kerns(Array("ب   ".utf16), font: Self.font, carry: &c2)
        #expect(c2 == nil)
        // Stored form at offset 30.
        #expect(AutoKern.stored(nil) == AutoKern.none && AutoKern.carry(stored: AutoKern.stored(0.5)) == 0.5)
        #expect(AutoKern.carry(stored: AutoKern.underlined) == nil)
        #expect(AutoKern.applies(toFontNamed: "Jameel Noori Nastaleeq") && !AutoKern.applies(toFontNamed: "Arial"))
    }

    @Test func measuringFollowsTheSetting() {
        let u = Array(Self.text.utf16)
        let m = TextMeasurer(units: u, runs: [TextRun(range: 0..<u.count, char: CharFormat(), para: ParaFormat())],
                             fontNames: ["Noori Nastaliq"])
        let off = m.width(0, u.count, calibrated: false)
        m.type.autoKerning = true
        let on = m.width(0, u.count, calibrated: false)
        var carry: Double?
        let sum = AutoKern.kerns(u, font: Self.font, carry: &carry).values.reduce(0, +)
        #expect(abs(on - (off + sum)) < 0.01 && on < off)
    }

    @Test func storedCarryAndKernedDrawing() throws {
        var file = try TypographyTests.newFile()
        let calib = FormattingTests.calibration(file.main)
        let at = file.main.firstPageTextStart
        try StoryComposer().edit(&file.main, replacing: at..<at, with: Array(Self.text.utf16), calibration: calib)
        let back = try InpFile(bytes: try file.bytes())
        let segs = back.main.storedStories.flatMap(\.frames).flatMap(\.lines).flatMap(\.segments)
        let urdu = segs.filter { $0.kind == SegmentKind.rtl }
        #expect(!urdu.isEmpty && urdu.allSatisfy { $0.carry != AutoKern.none })
        // The renderer draws them kerned; carets run right to left overall (a tucked-in letter group can put one
        // caret a little past the next) and clicks find them again.
        let r = PageRenderer(file: back)
        var kerned = 0
        for tl in r.textLines {
            for s in r.layouts(tl.placed) where s.kerned != nil {
                kerned += 1
                let xs = s.range.map { s.offset($0) }
                #expect(xs.first! > xs.last!)
                for i in s.range { #expect(abs(s.index(at: s.offset(i)) - i) <= 1) }
            }
        }
        #expect(kerned > 0)
        try FormattingTests.check(file)
    }

    @Test func calibrationChoosesPerFont() throws {
        guard let url = Samples.named("two-page-native.inp") else { return }
        let main = try ComposerTests.load(url).main
        let r = FormatResolver(main)
        let c = Calibration.learn(main: main, measurer: TextMeasurer(main, r))
        let noori = r.fontNames.firstIndex(of: "Noori Nastaliq")!
        #expect(c.kerns(font: noori, urdu: true))               // 99 of 103 lines with kerning, 90 without
        #expect(c.plainFit[.init(font: noori, urdu: true)] != nil)
    }
}
