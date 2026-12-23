import Foundation
import Testing
@testable import Composer
@testable import InpFormat

/// Our composer against what InPage stored. Widths come from Mac fonts (calibrated to the document), so exact
/// agreement isn't expected everywhere; these tests report the agreement and guard against it falling.
@Suite struct ComposerTests {
    static let unicodeSamples = Samples.all.filter { $0.lastPathComponent != "old-inpage.inp" }

    static func load(_ url: URL) throws -> InpFile { try InpFile(bytes: [UInt8](try Data(contentsOf: url))) }

    struct Agreement: CustomStringConvertible {
        var lines = 0, sameBreak = 0, sameHeight = 0, newLines = 0
        var description: String {
            "\(sameBreak)/\(lines) breaks, \(sameHeight)/\(lines) heights (±0.05pt), \(newLines) lines composed"
        }
    }

    /// Re-composes every story whole, unchanged, and compares line starts and heights with the stored ones.
    static func agreement(_ url: URL) throws -> Agreement {
        let file = try load(url)
        var main = file.main
        let resolver = FormatResolver(main)
        let measurer = TextMeasurer(main, resolver)
        let calib = Calibration.learn(main: main, measurer: measurer)
        let old = main.storedStories
        for story in main.storyIndexes.reversed() where !story.textRange.isEmpty {
            StoryComposer().recompose(&main, story: story, from: story.textRange.lowerBound,
                                      to: story.textRange.upperBound, calibration: calib)
        }
        let new = main.storedStories
        func textLines(_ s: [StoredStory]) -> [StoredLine] {
            s.flatMap { $0.frames.flatMap { $0.lines } }.filter { !$0.isSpacer }
        }
        let a = textLines(old), b = textLines(new)
        var ag = Agreement(lines: a.count, newLines: b.count)
        let newStarts = Dictionary(b.map { ($0.textStart, $0) }, uniquingKeysWith: { x, _ in x })
        for l in a {
            if let m = newStarts[l.textStart], m.textLength == l.textLength {
                ag.sameBreak += 1
                if abs(m.height - l.height) < 0.05 { ag.sameHeight += 1 }
            }
        }
        // Whatever we compose, the lines must cover the whole text, in order.
        let total = main.text.documentLists.lines.reduce(0) { $0 + Int($1.textLength) }
        #expect(total == main.text.chunks.reduce(0) { $0 + $1.count }, "\(url.lastPathComponent): line text total")
        return ag
    }

    /// Per line: starting where InPage's line starts, in a stretch as wide as InPage had, do we end where it ends?
    @Test(arguments: unicodeSamples)
    func lineByLineAgreement(_ url: URL) throws {
        let file = try ComposerTests.load(url)
        let main = file.main
        let resolver = FormatResolver(main)
        let m = TextMeasurer(main, resolver)
        m.calibration = Calibration.learn(main: main, measurer: m)
        let c = ParagraphComposer(m)
        let u = m.units
        var n = 0, same = 0, longer = 0, shorter = 0, height = 0, shown = 0
        for s in main.storedStories { for f in s.frames { for l in f.lines where !l.isSpacer && l.textLength > 0 {
            var ps = l.textStart
            while ps > 0 && u[ps - 1] != 0x0D { ps -= 1 }
            var pe = l.textStart
            while pe < u.count && u[pe] != 0x0D { pe += 1 }
            pe = min(u.count, pe + 1)
            // InPage's free stretches for this line: from its segments' extent when there's one stretch.
            let segs = l.segments.filter { $0.kind != SegmentKind.paragraphEnd }
            guard !segs.isEmpty, l.segments.filter({ $0.position & 1 != 0 }).count <= 1 else { continue }
            let stretch = Stretch(left: 0, right: l.available > 0 ? l.available : f.width)
            if ProcessInfo.processInfo.environment["SHOW_AVAIL"] != nil {
                let p = m.run(at: ps).para
                let ext = segs.map { "\(String(format: "%.1f", $0.left))-\(String(format: "%.1f", $0.right))" }.joined(separator: ",")
                print("AVAIL \(url.lastPathComponent) col \(String(format: "%.1f", f.width)) avail \(String(format: "%.1f", l.available)) ind s\(p.startIndent) e\(p.endIndent) f\(p.firstIndent) first \(l.textStart == ps) align \(p.alignment) segs \(ext) theirs \(l.textLength)")
            }
            let ours = c.line(at: l.textStart, paragraph: ps, pe, y: 0, atColumnTop: false, stretches: { _, _ in [stretch] })
            n += 1
            if ours.length == l.textLength {
                same += 1
                if abs(ours.height - l.height) < 0.05 { height += 1 }
                else if ProcessInfo.processInfo.environment["SHOW_H"] == url.lastPathComponent && shown < 12 {
                    shown += 1
                    let p = m.run(at: ps).para, r = m.run(at: l.textStart)
                    print("  H@\(l.textStart) first \(l.textStart == ps) last \(l.textStart + l.textLength >= pe) theirs h\(String(format: "%.2f", l.height)) b\(String(format: "%.2f", l.baseline)) ours h\(String(format: "%.2f", ours.height)) b\(String(format: "%.2f", ours.baseline)) lead \(p.leadingStyle) x\(p.autoBaselineExtra)/\(p.autoLineExtra) fixed \(p.lineSpacing) before \(p.spaceBefore) after \(p.spaceAfter) inter \(p.interLineSpacing) size \(r.char.size) runs \(r.range.upperBound >= l.textStart + l.textLength ? 1 : 2)")
                }
            }
            else if ours.length > l.textLength { longer += 1 } else { shorter += 1 }
            if ours.length != l.textLength && shown < 25 && ProcessInfo.processInfo.environment["SHOW"] == url.lastPathComponent {
                shown += 1
                let theirs = segs.reduce(0) { $0 + $1.right - $1.left }
                var e2 = l.textStart + l.textLength
                while e2 < u.count && u[e2] != 0x20 && u[e2] != 0x0D { e2 += 1 }
                let r = m.run(at: l.textStart)
                let txt = String(decoding: u[l.textStart..<min(u.count, l.textStart + l.textLength)].map { $0 == 0x0D ? 0x23 : $0 }, as: UTF16.self)
                print("  line@\(l.textStart) a\(r.para.alignment) sp\(r.char.spacing) sz\(r.char.size) runs\(r.range.upperBound >= l.textStart + l.textLength ? 1 : 2): theirs \(l.textLength)u segs \(String(format: "%.1f", theirs)) avail \(String(format: "%.1f", l.available)); ours \(ours.length)u; our w(theirs) \(String(format: "%.1f", m.width(l.textStart, l.textStart + l.textLength))) w(+next) \(String(format: "%.1f", m.width(l.textStart, e2))) [\(txt.suffix(12))]")
            }
        } } }
        print("LINES \(url.lastPathComponent): \(same)/\(n) same end (\(height) same height), ours longer \(longer), shorter \(shorter)")
        // Floors measured on 17 Dec 2026 (Noto Nastaliq standing in for InPage's Nastaliq fonts; after InPage's line
        // metrics, Latin size reduction and Nastaliq space widths); raise, never lower.
        let floors = ["two-page-native.inp": 98, "UMA-Vision-native.inp": 254, "AboutFaiz-native-saved.inp": 89,
                      "lite-sample-1.inp": 71, "lite-sample-2.inp": 33]
        if let f = floors[url.lastPathComponent] { #expect(same >= f, "line ends agreeing: \(same), floor \(f)") }
    }

    @Test(arguments: unicodeSamples)
    func objectReport(_ url: URL) throws {
        guard ProcessInfo.processInfo.environment["SHOW_OBJ"] == url.lastPathComponent else { return }
        let main = try ComposerTests.load(url).main
        for g in 0..<main.groups.count {
            for o in main.placedObjects(group: g) {
                let codes = o.records.keys.sorted().filter { $0 != 0x0500 }
                    .map { String(format: "%04X=%d", $0, o.records[$0]!.i32 ?? Int32(o.records[$0]!.u16 ?? 0)) }
                print("OBJ g\(g) #\(o.index) kind \(o.kind): \(codes.joined(separator: " "))")
            }
        }
    }

    @Test(arguments: unicodeSamples)
    func fontReport(_ url: URL) throws {
        guard ProcessInfo.processInfo.environment["SHOW_FONTS"] != nil else { return }
        let main = try ComposerTests.load(url).main
        let r = FormatResolver(main)
        var used: [String: Int] = [:]
        for run in r.runs {
            let n = r.fontNames
            let k = "urdu=\(run.char.urduFont < n.count ? n[run.char.urduFont] : "?") latin=\(run.char.latinFont < n.count ? n[run.char.latinFont] : "?") size=\(run.char.size) sp=\(run.char.spacing) w=\(run.char.widthPermille) wt=\(run.char.weight) lang=\(run.char.language)"
            used[k, default: 0] += run.range.count
        }
        for (k, v) in used.sorted(by: { $0.value > $1.value }).prefix(5) { print("FONTS \(url.lastPathComponent): \(v) units \(k)") }
        print("FONTS \(url.lastPathComponent): list \(r.fontNames)")
    }

    @Test(arguments: unicodeSamples)
    func recomposeAgreesWithStoredLines(_ url: URL) throws {
        let ag = try ComposerTests.agreement(url)
        print("AGREEMENT \(url.lastPathComponent): \(ag)")
        #expect(ag.newLines > 0 || ag.lines == 0)
    }

    @Test func editInsertsTextAndKeepsEverythingInStep() throws {
        guard let url = Samples.named("two-page-native.inp") else { return }
        var file = try ComposerTests.load(url)
        let units = file.main.textUnits
        // Insert a word in the middle of the first story's second paragraph.
        guard let para = units.firstIndex(of: 0x0D) else { Issue.record("no paragraph"); return }
        let at = para + 5
        let word = Array("نیا لفظ ".utf16)
        try StoryComposer().edit(&file.main, replacing: at..<at, with: word)
        let after = file.main.textUnits
        #expect(after.count == units.count + word.count)
        #expect(Array(after[at..<at + word.count]) == word)
        let textBytes = file.main.text.chunks.reduce(0) { $0 + $1.count }
        #expect(file.main.text.runs.reduce(0) { $0 + Int($1.textLength) } == textBytes)
        #expect(file.main.text.documentLists.lines.reduce(0) { $0 + Int($1.textLength) } == textBytes)
        // Frames hold exactly the heights of their lines, and the result reads back the same.
        for s in file.main.storedStories { for f in s.frames {
            #expect(abs(f.lines.reduce(0) { $0 + $1.height } - f.used) < 0.01 || f.lines.isEmpty)
        } }
        let back = try InpFile(bytes: try file.bytes())
        #expect(back.main == file.main)
        // Deleting it again gives the original text back.
        try StoryComposer().edit(&file.main, replacing: at..<at + word.count, with: [])
        #expect(file.main.textUnits == units)
    }

    /// A small edit re-composes its paragraph and stops once lines fall back into their old places: the lines after
    /// that are InPage's own, untouched.
    @Test(arguments: ["two-page-native.inp", "UMA-Vision-native.inp"])
    func editStopsWhereLinesMatchAgain(_ name: String) throws {
        guard let url = Samples.named(name) else { return }
        var file = try ComposerTests.load(url)
        let before = file.main.text.documentLists.lines
        let r = FormatResolver(file.main)
        let calib = Calibration.learn(main: file.main, measurer: TextMeasurer(file.main, r))
        let units = file.main.textUnits
        // Type one letter in the middle of the first long paragraph, like a keystroke.
        let paraMarks = units.indices.filter { units[$0] == 0x0D }
        let at = paraMarks[1] + 30
        let clock = ContinuousClock()
        let t = try clock.measure {
            try StoryComposer().edit(&file.main, replacing: at..<at, with: [0x0628], calibration: calib)
        }
        let after = file.main.text.documentLists.lines
        // The last lines are the old ones (same records, same count from the end).
        let tail = 30
        #expect(Array(after.suffix(tail)) == Array(before.suffix(tail)))
        print("KEYSTROKE \(name): \(t), lines \(before.count) -> \(after.count)")
        #expect(t < .seconds(1))
    }

    @Test func editAcrossAParagraphMarkJoinsParagraphs() throws {
        guard let url = Samples.named("AboutFaiz-native-saved.inp") else { return }
        var file = try ComposerTests.load(url)
        let units = file.main.textUnits
        guard let para = units.firstIndex(of: 0x0D) else { return }
        try StoryComposer().edit(&file.main, replacing: para..<para + 1, with: Array(" ".utf16))
        let textBytes = file.main.text.chunks.reduce(0) { $0 + $1.count }
        #expect(file.main.text.documentLists.lines.reduce(0) { $0 + Int($1.textLength) } == textBytes)
        _ = try InpFile(bytes: try file.bytes())
    }
}

extension ComposerTests {
    /// CALIB=1 prints what each sample's calibration learns, by font name (diagnostic for new-document defaults).
    @Test func calibrationByFont() throws {
        guard ProcessInfo.processInfo.environment["CALIB"] != nil else { return }
        for url in Samples.all {
            let f = try Self.load(url)
            guard f.main.isUnicodeText else { continue }
            let r = FormatResolver(f.main)
            let c = Calibration.learn(main: f.main, measurer: TextMeasurer(f.main, r))
            func name(_ i: Int) -> String { r.fontNames.indices.contains(i) ? r.fontNames[i] : "?\(i)" }
            for (k, v) in c.widthFit { print("CALIB \(url.lastPathComponent) width \(name(k.font)) urdu=\(k.urdu) glyphs=\(v.glyphs) space=\(v.spacePerPoint)") }
            for (k, v) in c.heights.sorted(by: { $0.key.size < $1.key.size }) {
                print("CALIB \(url.lastPathComponent) height \(name(k.font)) urdu=\(k.urdu) size=\(Double(k.size) / 100) a=\(v.a) d=\(v.d) ratio=\((v.a + v.d) / (Double(k.size) / 100))")
            }
        }
    }
}
