import CoreText
import Foundation
import Testing
@testable import Composer
@testable import InpFormat

/// Typographic Preferences: reading and writing the Normal style's settings, the dialog's text forms, new
/// documents with saved defaults, and the settings our layout uses.
@Suite struct TypographyTests {
    static func newFile() throws -> InpFile { try InpFile(bytes: try NewDocument.make(NewDocumentSettings()).bytes()) }

    @Test func readsTheSamplesAndNewDocuments() throws {
        let t = try Self.newFile().main.typography
        for f in Typography.fields where ![0x0214, 0x0223, 0x0224].contains(f.code) {
            #expect(t.values[f.code] == f.defaultValue, "code \(String(f.code, radix: 16))")
        }
        // Not written by a new document: the dialog shows the built-in value.
        #expect(t.values[0x0223] == nil && t[0x0223] == 1 && t[0x0214] == 0)
        if let url = Samples.named("two-page-native.inp") {
            let s = try ComposerTests.load(url).main.typography
            #expect(s[0x0218] == 250 && s[0x7F96] == 500 && s[0x021B] == 1 && s[0x0203] == 100)
        }
        if let url = Samples.named("lite-sample-2.inp") {
            let s = try ComposerTests.load(url).main.typography
            #expect(s[0x021B] == 0 && s[0x7F96] == 400)        // seen
        }
        #expect(Typography(values: [:])[0x021B] == 0)          // a missing checkbox reads as off
    }

    @Test func textForms() {
        #expect(Typography.text(250, kind: .percent) == "25%")
        #expect(Typography.text(175, kind: .percent) == "17.5%")
        #expect(Typography.text(-50, kind: .percent) == "-5%")
        #expect(Typography.text(-5, kind: .percent) == "-0.5%")
        #expect(Typography.text(0, kind: .percent) == "0%")
        #expect(Typography.text(-250, kind: .number) == "-250")
        #expect(Typography.parse("25", kind: .percent) == 250)
        #expect(Typography.parse(" 17.5 % ", kind: .percent) == 175)
        #expect(Typography.parse("-0.5%", kind: .percent) == -5)
        #expect(Typography.parse("abc", kind: .percent) == nil)
        #expect(Typography.parse("", kind: .number) == nil)
        #expect(Typography.parse("12", kind: .number) == 12)
        #expect(Typography.parse("1.5", kind: .number) == nil)
        for f in Typography.fields where f.kind != .flag {
            #expect(f.range.contains(f.defaultValue))
            #expect(Typography.parse(Typography.text(f.defaultValue, kind: f.kind), kind: f.kind) == f.defaultValue)
        }
    }

    @Test func writesOnlyChangedSettings() throws {
        var file = try Self.newFile()
        let before = file.main.text.styles[0].styleBody.records
        var t = file.main.typography
        #expect(try file.main.setTypography(t).isEmpty)
        #expect(file.main.text.styles[0].styleBody.records == before)
        t[0x0203] = -50                       // a negative box extent
        t[0x0218] = 300
        t[0x0217] = 0
        let written = try file.main.setTypography(t)
        #expect(Set(written) == [0x0203, 0x0218, 0x0217])
        let back = try InpFile(bytes: try file.bytes()).main
        #expect(back.typography[0x0203] == -50 && back.typography[0x0218] == 300 && back.typography[0x0217] == 0)
        #expect(back.typography.values[0x0223] == nil)                 // unchanged and absent: still absent
        let recs = back.text.styles[0].styleBody.records
        #expect(recs.count == before.count)
        #expect(recs.last?.code == 0x7FE7 || recs.contains { $0.code == 0x7FE6 })
        // A setting the file lacks is added in code order.
        t[0x0224] = 600
        try file.main.setTypography(t)
        let codes = file.main.text.styles[0].styleBody.records.map(\.code).filter { $0 >> 8 == 0x02 }
        #expect(codes == codes.sorted() && codes.contains(0x0224))
    }

    @Test func newDocumentsTakeSavedDefaults() throws {
        var t = Typography.defaults
        t[0x0207] = 300; t[0x021B] = 0; t[0x7F96] = 600
        let main = try InpFile(bytes: try NewDocument.make(NewDocumentSettings(), typography: t).bytes()).main
        #expect(main.typography[0x0207] == 300 && main.typography[0x021B] == 0 && main.typography[0x7F96] == 600)
        #expect(!KashidaSettings(main).auto)
        // Built-in values that the new document doesn't store aren't added.
        #expect(main.typography.values[0x0214] == nil)
        // Saved settings round-trip through JSON (how the app keeps them).
        let back = try JSONDecoder().decode(Typography.self, from: try JSONEncoder().encode(t))
        #expect(back == t)
    }

    @Test func autoLineSpacingChangesLineHeight() throws {
        func baselines(_ extra: Int) throws -> [Double] {
            var file = try Self.newFile()
            let calib = FormattingTests.calibration(file.main)
            let at = file.main.firstPageTextStart
            let text = Array(repeating: "یہ ایک مثال ہے", count: 40).joined(separator: " ")
            try StoryComposer().edit(&file.main, replacing: at..<at, with: Array(text.utf16), calibration: calib)
            var t = file.main.typography; t[0x7F96] = extra
            try file.main.setTypography(t)
            StoryComposer.recompose(&file.main, storiesStartingAt: Set(file.main.storyIndexes.map(\.textRange.lowerBound)),
                                    calibration: calib)
            try FormattingTests.check(file)
            return file.main.storedStories.flatMap(\.frames).flatMap(\.lines).filter { !$0.isSpacer }.map(\.baseline)
        }
        let normal = try baselines(500), loose = try baselines(1000)
        #expect(normal.count >= 3 && loose.count >= 3)
        // A stored baseline is measured from its line's top: the extra goes above the letters (Leading style).
        #expect(loose[1] > normal[1])
    }

    /// InPage 4.1's emphasis list and the values it stores (not yet checked on Windows); the spell checker's +8
    /// mark never changes the style or the box gap.
    @Test func emphasisValues() {
        typealias E = PageRenderer.Emphasis
        #expect(E.names.count == E.values.count && E.values == [0, 1, 2, 7, 3, 4, 5])
        #expect(E.style(E.single + 8) == E.single && E.style(E.overline) == E.overline)
        #expect(TypeSettings.takesBoxGap(E.overline) && TypeSettings.takesBoxGap(E.box))
        #expect(!TypeSettings.takesBoxGap(E.single) && !TypeSettings.takesBoxGap(E.single + 8))
    }

    @Test func underlineAndBoxGeometry() throws {
        let g = EmphasisGeometry(Typography.defaults)
        #expect(g.underlineShift == 0.4 && g.underlineWidth == 0.07 && g.boxAbove == 0.1 && g.boxBelow == 0.15)
        var file = try Self.newFile()
        var t = file.main.typography; t[0x0207] = 200
        try file.main.setTypography(t)
        #expect(PageRenderer(file: try InpFile(bytes: try file.bytes())).emphasisGeometry.underlineShift == 0.2)
    }

    // MARK: what the composer applies

    @Test func ruleValues() {
        var t = TypeSettings()
        t.latinReduction = 180; t.firstSpace = 0; t.subsequentSpace = 250; t.boxGap = 70
        #expect(t.latinSize(12) == 9.84)                                          // 24000 × 0.82 units
        #expect(t.nastaliqSpace(size: 14, widthPermille: 1000, later: false) == 0)
        #expect(t.nastaliqSpace(size: 14, widthPermille: 1000, later: true) == 3.5)   // seen: 7000 units at 14pt
        #expect(t.nastaliqSpace(size: 13, widthPermille: 950, later: true) == 3.0875) // seen: 6175 units
        #expect(t.boxGap(ascent: 9) == 0.63)
        let m = TypeSettings.lineMetrics(size: 12)
        #expect(m.a == 9 && m.d == 4.2185)                                        // seen: 12pt lines everywhere
        #expect(TypeSettings.none.latinSize(12) == 12)
        #expect(FontMapper.isOwnNastaliq("Noori Nastaliq") && FontMapper.isOwnNastaliq(""))
        #expect(!FontMapper.isOwnNastaliq("Jameel Noori Nastaleeq") && !FontMapper.isOwnNastaliq("Arial"))
        // A file without the records gets none of them (InPage reads a missing record as 0).
        #expect(TypeSettings(try! Self.newFile().main).latinReduction == 180)
    }

    static func measurer(_ text: String, underline: Int = 0, _ type: TypeSettings) -> TextMeasurer {
        let u = Array(text.utf16)
        var c = CharFormat(); c.urduFont = 0; c.latinFont = 1; c.underline = underline
        let m = TextMeasurer(units: u, runs: [TextRun(range: 0..<u.count, char: c, para: ParaFormat())],
                             fontNames: ["Noori Nastaliq", "Arial"])
        m.type = type
        return m
    }

    @Test func settingsChangeWidths() {
        var t = TypeSettings(); t.subsequentSpace = 250
        // Nastaliq: spaces after a space take the later width (12pt × 25% = 3pt each); the first keeps our font's.
        let one = Self.measurer("ب ب", t), four = Self.measurer("ب    ب", t)
        #expect(abs(four.width(0, 6, calibrated: false) - one.width(0, 3, calibrated: false) - 9) < 0.05)
        // Latin: 18% smaller.
        var r = TypeSettings(); r.latinReduction = 180
        let full = Self.measurer("Hello", .none).width(0, 5), small = Self.measurer("Hello", r).width(0, 5)
        #expect(abs(small / full - 0.82) < 0.01)
        // Latin spaces 20% wider with Character Space Extra.
        var x = TypeSettings(); x.latinSpaceExtra = 200
        let plain = Self.measurer("a b", .none), wide = Self.measurer("a b", x)
        #expect(abs(wide.width(0, 3) - plain.width(0, 3) - 0.2 * plain.spaceWidth(CharFormat(), urdu: false)) < 0.01)
        // A boxed Urdu run gains 7% of its 9pt ascent; a plain one doesn't.
        var b = TypeSettings(); b.boxGap = 70
        #expect(abs(Self.measurer("بب", underline: 4, b).width(0, 2) - Self.measurer("بب", b).width(0, 2) - 0.63) < 0.001)
        #expect(Self.measurer("بب", underline: 1, b).width(0, 2) == Self.measurer("بب", b).width(0, 2))
        // Line heights: InPage's metrics for any font.
        let h = Self.measurer("Hello", r).heights(0, 5)
        #expect(h.a == 9 && h.d == 4.2185)
    }

    @Test func rendererDrawsLatinSmaller() throws {
        var file = try Self.newFile()
        let calib = FormattingTests.calibration(file.main)
        let at = file.main.firstPageTextStart
        try StoryComposer().edit(&file.main, replacing: at..<at, with: Array("یہ Hello ہے".utf16), calibration: calib)
        let r = PageRenderer(file: try InpFile(bytes: try file.bytes()))
        let s = r.attributed(at + 3, at + 8)
        let font = s.attribute(NSAttributedString.Key(kCTFontAttributeName as String), at: 0, effectiveRange: nil) as! CTFont
        let size = r.run(at: at + 3)!.char.size
        #expect(abs(CTFontGetSize(font) - size * 0.82) < 0.01)
    }
}
