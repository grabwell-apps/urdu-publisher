import Foundation
import CoreGraphics
import ImageIO
import Testing
@testable import Composer
@testable import InpFormat

/// Tabs, rules, bullets and numbering.
@Suite struct ParagraphExtrasTests {
    static func setup(_ name: String) throws -> (InpFile, Calibration)? {
        guard let url = Samples.named(name) else { return nil }
        let f = try ComposerTests.load(url)
        return (f, FormattingTests.calibration(f.main))
    }

    @Test func tabRecordsAddReplaceAndRemove() {
        var tabs: [TabStop] = []
        TabRecords.apply([TabRecords.record(TabStop(position: 72, alignment: 1)),
                          TabRecords.record(TabStop(position: 36)),
                          TabRecords.record(TabStop(position: 72, alignment: 2, leader: 0x2E))], to: &tabs)
        #expect(tabs == [TabStop(position: 36), TabStop(position: 72, alignment: 2, leader: 0x2E)])
        TabRecords.apply([TabRecords.removal(at: 36)], to: &tabs)
        #expect(tabs.map(\.position) == [72])
        // The placeholder seen in styles changes nothing.
        let placeholder = Record(code: 0x7F93, value: [0xff, 0x7f, 0xff, 0x3f] + [UInt8](repeating: 0, count: 12))
        TabRecords.apply([placeholder], to: &tabs)
        #expect(tabs.count == 1)
        // From a style's stops to the wanted ones: removals for the ones that go.
        let recs = TabRecords.records(from: [TabStop(position: 36), TabStop(position: 100)],
                                      to: [TabStop(position: 100), TabStop(position: 200, alignment: 1)])
        var t = [TabStop(position: 36), TabStop(position: 100)]
        TabRecords.apply(recs, to: &t)
        #expect(t == [TabStop(position: 100), TabStop(position: 200, alignment: 1)])
    }

    @Test func tabLayoutFollowsStops() throws {
        guard let (file, calib) = try Self.setup("two-page-native.inp") else { return }
        var main = file.main
        let units = main.textUnits
        let marks = units.indices.filter { units[$0] == 0x0D }
        // "word<TAB>word" at the start of the second paragraph, with a right stop at 200pt.
        let at = marks[0] + 1
        try main.replaceText(at..<at, with: Array("ab\tcd".utf16))
        try Formatter.setTabs([TabStop(position: 200, alignment: 1)], defaultTab: nil, on: at..<at, in: &main, calibration: calib)
        let r = FormatResolver(main)
        let m = TextMeasurer(main, r)
        m.calibration = calib
        let pc = ParagraphComposer(m)
        var para = m.run(at: at).para
        #expect(para.tabs == [TabStop(position: 200, alignment: 1)])
        para.startIndent = 0
        let lay = pc.tabLayout(at, at + 5, start: 0, para: para)
        // Right stop: "cd" ends at 200pt.
        #expect(abs(lay.advance - 200) < 0.01)
        #expect(lay.stops[at + 2] == 1)
        // Left default stops every 36pt when no stop is set.
        para.tabs = []
        let d = pc.tabLayout(at, at + 5, start: 0, para: para)
        #expect(abs(m.width(at, at + 2) + d.widths[at + 2]! - 36) < 0.01)
    }

    /// Marker text without its direction controls.
    static func plain(_ s: String?) -> String? { s.map { String($0.unicodeScalars.filter { !(0x202A...0x202E).contains($0.value) }) } }

    @Test func bulletsAndNumbersAddAndRemove() throws {
        guard let (file0, calib) = try Self.setup("two-page-native.inp") else { return }
        var file = file0
        let original = file.main.textUnits
        let firstIndent = FormatResolver(file.main).runs.first { $0.range.contains(original.firstIndex(of: 0x0D)! + 2) }!.para.firstIndent
        let marks = original.indices.filter { original[$0] == 0x0D }
        let range = marks[0] + 3..<marks[2] + 3          // touches paragraphs 2, 3 and 4
        try Formatter.setBullets(BulletChange(type: 2), on: range, in: &file.main, calibration: calib)
        let u = file.main.textUnits
        #expect(u.count == original.count + 6)
        let starts = [marks[0] + 1, marks[1] + 3, marks[2] + 5]
        for s in starts { #expect(u[s] == 0x0001 && u[s + 1] == 0x09) }
        func markers() -> (TextMeasurer, [String?]) {
            let r = FormatResolver(file.main)
            let m = TextMeasurer(file.main, r)
            return (m, starts.map { Self.plain(m.markers[$0]) })
        }
        var (m, mk) = markers()
        #expect(mk == [".1", ".2", ".3"])
        let p = m.run(at: starts[1] + 4).para
        // A selected range starts its new items at one indent step; the first-line indent is left alone.
        #expect(p.bullet.type == 2 && p.bullet.start == 1 && p.startIndent == 36 && p.firstIndent == firstIndent)
        try FormattingTests.check(file)
        // A deeper level counts on its own and takes that level's default format (a, b, c).
        try Formatter.changeLevel(by: 1, defaults: ListDefaults(), on: starts[1]..<starts[1], in: &file.main,
                                  calibration: calib)
        (m, mk) = markers()
        #expect(m.run(at: starts[1] + 4).para.startIndent == 72)
        #expect(mk == [".1", ".a", ".2"])
        // Multi-level numbering joins the parents' numbers.
        try Formatter.toggleList(.multiLevel, defaults: ListDefaults(), on: starts[0]..<starts[2] + 3, in: &file.main,
                                 calibration: calib)
        (m, mk) = markers()
        #expect(mk == [".1", ".1.1", ".2"])
        // The same toggle again takes the list away and gives the text back.
        try Formatter.toggleList(.multiLevel, defaults: ListDefaults(), on: starts[0]..<starts[2] + 3, in: &file.main,
                                 calibration: calib)
        #expect(file.main.textUnits == original)
        try FormattingTests.check(file)
    }

    @Test func listsCountByStartIndent() {
        // (start indent, type, level, start); type 0 = not a list item.
        let spec: [(Double, Int, Int, Int)] = [(36, 2, 1, 5), (72, 2, 2, 1), (72, 2, 2, 1), (36, 2, 1, 5), (36, 7, 1, 1),
                                               (36, 2, 1, 5), (36, 0, 1, 0), (36, 2, 1, 1), (72, 9, 2, 1), (108, 9, 3, 1)]
        var units: [UInt16] = [], runs: [TextRun] = [], starts: [Int] = []
        for (indent, type, level, start) in spec {
            let p0 = units.count
            starts.append(p0)
            units += type == 0 ? [0x41, 0x0D] : [0x0001, 0x09, 0x41, 0x0D]
            var para = ParaFormat()
            para.startIndent = indent
            para.bullet = BulletFormat(level: level, type: type, start: start)
            runs.append(TextRun(range: p0..<units.count, char: CharFormat(), para: para))
        }
        let mk = Numbering.markers(units: units, runs: runs)
        #expect(starts.map { Self.plain(mk[$0]) } ==
                [".5", ".1", ".2", ".6", ".A", ".7", nil, ".1", ".1.1", ".1.1.1"])
        // A story start ends the count.
        let split = Numbering.markers(units: units, runs: runs, storyStarts: [starts[3]])
        #expect(Self.plain(split[starts[3]]) == ".5")
    }

    @Test func numberFormats() {
        #expect(Self.plain(Numbering.text(4, format: 3)) == ".iv")
        #expect(Self.plain(Numbering.text(14, format: 8)) == ".XIV")
        #expect(Self.plain(Numbering.text(12, format: 5)) == "۔۱۲")
        #expect(Self.plain(Numbering.text(1, format: 4)) == "الف۔")
        #expect(Self.plain(Numbering.text(3, format: 4)) == "پ۔")
        #expect(Self.plain(Numbering.text(2, format: 6)) == "ب۔")
        #expect(Self.plain(Numbering.text(37, format: 4)) == " ا ا۔")
        #expect(Self.plain(Numbering.text(27, format: 1)) == ".aa")
        #expect(Self.plain(Numbering.text(28, format: 7)) == ".AB")
        #expect(Numbering.text(0, format: 1) == "")
        // Only InPage's 40 bullets make a list item.
        #expect(!BulletFormat(type: 10, bullet: 0x2022).isList && BulletFormat(type: 10, bullet: 0x6C).isList)
        #expect(BulletFormat(record: BulletFormat(level: 2, type: 2, characterStyle: 3, start: 7).record.value)
                == BulletFormat(level: 2, type: 2, characterStyle: 3, start: 7))
    }

    @Test func rulesAddRoomAndRead() throws {
        guard let (file0, calib) = try Self.setup("two-page-native.inp") else { return }
        var file = file0
        let units = file.main.textUnits
        let marks = units.indices.filter { units[$0] == 0x0D }
        let caret = marks[1] + 4
        var c = ParaChange()
        c.ruleAbove = RuleFormat(extent: 1, style: 7, width: 3, colour: 2, background: 0)
        c.ruleBelow = RuleFormat(extent: 2, style: 13, width: 2, colour: 3, background: 1)
        try Formatter.apply(c, to: caret..<caret, in: &file.main, calibration: calib)
        let p = FormatResolver(file.main).runs.first { $0.range.contains(caret) }!.para
        #expect(p.ruleAbove == c.ruleAbove && p.ruleBelow == c.ruleBelow)
        // The run carries one record per attribute and side (width, colour, background, style).
        let body = file.main.runRecordsBody(at: caret)!
        #expect(body.filter { $0.code == 0x7F9A }.count == 4 && body.filter { $0.code == 0x7F9B }.count == 4)
        #expect(body.first { $0.code == 0x7F99 }?.u16 == 2)
        // Changing one attribute again replaces its record instead of adding one.
        var c2 = ParaChange(); c2.ruleBelow = RuleFormat(extent: 2, style: 14, width: 2, colour: 3, background: 1)
        try Formatter.apply(c2, to: caret..<caret, in: &file.main, calibration: calib)
        let body2 = file.main.runRecordsBody(at: caret)!
        #expect(body2.filter { $0.code == 0x7F9B }.count == 4)
        #expect(FormatResolver(file.main).runs.first { $0.range.contains(caret) }!.para.ruleBelow.style == 14)
        // Every sample's first style gives the default rule: 1pt solid, colour 2, no background.
        let base = FormatResolver(file0.main).styleFormat(0).para
        #expect(base.ruleAbove == RuleFormat(extent: 0, style: 1, width: 1, colour: 2, background: 0))
        // The paragraph's first line is 3pt taller than before (spaces unchanged), its last 2pt.
        let lines = file.main.storedStories.flatMap { $0.frames.flatMap(\.lines) }
        let old = file0.main.storedStories.flatMap { $0.frames.flatMap(\.lines) }
        let a = try #require(lines.first { $0.textStart == marks[1] + 1 })
        let b = try #require(old.first { $0.textStart == marks[1] + 1 })
        #expect(a.height > b.height + 2.5)
        try FormattingTests.check(file)
    }
}

extension ParagraphExtrasTests {
    /// Our tab widths against InPage's stored tab segments, on lines that start at the same text (lite-sample-2 has
    /// 245 tabs, all on default stops).
    @Test func tabWidthsAgainstStoredLines() throws {
        guard let (file, calib) = try Self.setup("lite-sample-2.inp") else { return }
        var main = file.main
        let old = main.storedStories.flatMap { $0.frames.flatMap(\.lines) }
        for story in main.storyIndexes.reversed() where !story.textRange.isEmpty {
            StoryComposer().recompose(&main, story: story, from: story.textRange.lowerBound,
                                      to: story.textRange.upperBound, calibration: calib)
        }
        let new = main.storedStories.flatMap { $0.frames.flatMap(\.lines) }
        var byStart: [Int: StoredLine] = [:]
        for l in new { byStart[l.textStart] = l }
        var compared = 0, close = 0, diffs: [Double] = []
        for l in old {
            guard let n = byStart[l.textStart], n.textLength == l.textLength else { continue }
            let a = l.segments.filter { $0.kind == 0x7F00 }, b = n.segments.filter { $0.kind == 0x7F00 }
            // Where each tab ends, measured from the line's start edge (right edge in right-to-left lines).
            let rtl = FormatResolver(file.main).runs.first { $0.range.contains(l.textStart) }?.para.rightToLeft ?? true
            func edge(_ line: StoredLine) -> Double {
                let text = line.segments.filter { $0.kind != 0x7F03 }
                return rtl ? (text.map(\.right).max() ?? 0) : (text.map(\.left).min() ?? 0)
            }
            for (x, y) in zip(a, b) where x.start == y.start {
                compared += 1
                let ex = rtl ? edge(l) - x.left : x.right - edge(l)
                let ey = rtl ? edge(n) - y.left : y.right - edge(n)
                let d = ey - ex
                diffs.append(d)
                if abs(d) < 1 { close += 1 }
            }
        }
        print("TABS lite-2: \(close)/\(compared) tab ends within 1pt of InPage's; median diff \(diffs.sorted()[diffs.count / 2])")
        #expect(compared > 0)
        #expect(close * 10 >= compared * 8)       // floor: 80% (raise, never lower)
    }
}

extension ParagraphExtrasTests {
    /// Every pattern style ends on a copy of its first element, exactly at the rule's end.
    @Test func rulePatternsFitTheirLength() {
        for (style, pattern) in RulePainter.patterns {
            for length in [40.0, 123.4, 500] {
                let (lengths, n) = RulePainter.fit(pattern, length: length, width: 3)
                guard n > 0 else { continue }
                let drawn = Double(n) * lengths.reduce(0, +) + lengths[0]
                #expect(abs(drawn - length) < 0.001, "style \(style) at \(length): \(drawn)")
            }
        }
        // A single stretchable element (the hatched styles) fills the line.
        let hatch = RulePainter.fit(RulePainter.patterns[20]!, length: 90, width: 4)
        #expect(hatch.repeats == 0 && hatch.lengths == [90])
    }

    /// RULESHEET=path.png draws every style at two widths (diagnostic).
    @Test func ruleSheet() throws {
        guard let out = ProcessInfo.processInfo.environment["RULESHEET"] else { return }
        let styles = RulePainter.styles.filter { $0 != 0 }
        let w = 900, h = styles.count * 30 + 20
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(gray: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.translateBy(x: 0, y: Double(h)); ctx.scaleBy(x: 1, y: -1)
        let black = CGColor(gray: 0, alpha: 1), tint = CGColor(red: 1, green: 0.9, blue: 0.6, alpha: 1)
        for (i, s) in styles.enumerated() {
            let y = 10 + Double(i) * 30
            RulePainter.draw(style: s, from: 20, to: 300, top: y + 9, width: 3, colour: black, background: nil, in: ctx)
            RulePainter.draw(style: s, from: 330, to: 880, top: y + 2, width: 16, colour: black,
                             background: s == 3 ? tint : nil, in: ctx)
        }
        let img = ctx.makeImage()!
        let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: out) as CFURL, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, img, nil)
        #expect(CGImageDestinationFinalize(dest))
    }
}
