import Foundation
import Testing
@testable import Composer
@testable import InpFormat

/// Kashida justification: the document settings, where kashidas may go, and justified lines in a
/// non-Nastaliq font.
@Suite struct KashidaTests {
    static func u(_ s: String) -> [UInt16] { Array(s.utf16) }

    @Test func settingsComeFromTheFirstStyle() throws {
        if let url = Samples.named("two-page-native.inp") {
            let k = KashidaSettings(try ComposerTests.load(url).main)
            #expect(k.auto && k.connect == 12 && k.raBa == 14 && k.alef == 16 && k.ha == 18 && k.seen == 20)
        }
        if let url = Samples.named("lite-sample-2.inp") {
            #expect(!KashidaSettings(try ComposerTests.load(url).main).auto)     // seen: 0x021B = 0
        }
        #expect(!KashidaSettings(styleRecords: []).auto)
        var main = try InpFile(bytes: try NewDocument.make(NewDocumentSettings()).bytes()).main
        #expect(KashidaSettings(main).auto)
        try main.setTypographySetting(0x021B, to: 0)
        #expect(!KashidaSettings(main).auto)
        let back = try InpFile(bytes: try { var f = try InpFile(bytes: try NewDocument.make(NewDocumentSettings()).bytes()); f.main = main; return f }().bytes())
        #expect(!KashidaSettings(back.main).auto)
    }

    @Test func placesFollowTheJoins() {
        let s = KashidaSettings()
        func kinds(_ w: String) -> [Kashida.Kind] { let t = Self.u(w); return Kashida.places(t, 0, t.count, settings: s).map(\.kind) }
        #expect(kinds("بسم") == [.connect, .seen])          // ba-seen, then after seen
        #expect(kinds("کتاب") == [.connect, .alef])         // kaf-teh, then before a final alef; alef doesn't join on
        #expect(kinds("لا").isEmpty)                        // lam-alef stays one shape
        #expect(kinds("در").isEmpty)                        // dal joins only backwards
        #expect(kinds("بہ") == [.ha])
        #expect(kinds("بر") == [.raBa])
        #expect(kinds("ب ب").isEmpty)                       // never across a space
        let marked = Self.u("بَب")                           // a mark between the letters: the kashida goes after it
        #expect(Kashida.places(marked, 0, marked.count, settings: s).map(\.before) == [2])
    }

    @Test func spreadByWeightThenPriority() {
        let p = [Kashida.Place(before: 1, kind: .connect, weight: 12), Kashida.Place(before: 3, kind: .seen, weight: 20)]
        #expect(Kashida.spread(1, over: p) == [0, 1])
        #expect(Kashida.spread(2, over: p) == [0, 2])          // 12×2÷32 = 0, 20×2÷32 = 1, the rest to seen
        #expect(Kashida.spread(8, over: p) == [3, 5])
        #expect(Kashida.spread(0, over: p) == [0, 0])
        #expect(Kashida.spread(3, over: []).isEmpty)
    }

    /// A new document holding justified Arabic text in `font` (nil: the default Nastaliq).
    static func justified(font: String?, auto: Bool, always: Bool = false) throws -> InpFile? {
        var file = try InpFile(bytes: try NewDocument.make(NewDocumentSettings()).bytes())
        let calib = FormattingTests.calibration(file.main)
        let at = file.main.firstPageTextStart
        let words = ["بسم", "الله", "الرحمن", "الرحيم", "كتاب", "مستقيم", "سلسلة", "بيت", "تتبع", "علم", "مسجد", "سمع"]
        let text = (0..<80).map { words[$0 % words.count] }.joined(separator: " ")
        try StoryComposer().edit(&file.main, replacing: at..<at, with: Self.u(text), calibration: calib)
        let range = at..<at + text.utf16.count
        if let font {
            var c = CharChange(); c.urduFont = font
            try Formatter.apply(c, to: range, in: &file.main, calibration: calib)
        }
        if !auto { try file.main.setTypographySetting(0x021B, to: 0) }
        if always { var c = CharChange(); c.kashida = 2; try Formatter.apply(c, to: range, in: &file.main, calibration: calib) }
        var p = ParaChange(); p.alignment = 3
        try Formatter.apply(p, to: range, in: &file.main, calibration: calib)
        return file
    }

    /// The Character dialog's Kashida "Always" (0x021C = 2): stored with the text, and the text stretches with
    /// kashidas even with Auto Kashida off (our choice); without it, no kashidas.
    @Test func characterKashidaAlways() throws {
        guard let font = Self.naskh else { Issue.record("no Naskh font installed"); return }
        func count(_ f: InpFile) -> Int {
            f.main.storedStories.flatMap(\.frames).flatMap(\.lines).flatMap(\.segments).reduce(0) { $0 + Int($1.kashidas) }
        }
        let off = try Self.justified(font: font, auto: false)!
        let always = try Self.justified(font: font, auto: false, always: true)!
        #expect(count(off) == 0)
        #expect(count(always) > 0)
        let back = try InpFile(bytes: try always.bytes())
        let r = PageRenderer(file: back)
        #expect(r.textLines.contains { tl in r.layouts(tl.placed).contains { !$0.kashidas.isEmpty } })
        try FormattingTests.check(always)
    }

    static var naskh: String? { FontMapper.naskhCandidates.first(where: FontMapper.installed) }

    @Test func justifiedNaskhLinesStretchWithKashidas() throws {
        guard let font = Self.naskh else { Issue.record("no Naskh font installed"); return }
        guard let file = try Self.justified(font: font, auto: true) else { Issue.record("no document"); return }
        let frames = file.main.storedStories.flatMap(\.frames).filter { !$0.lines.isEmpty }
        let lines = frames.flatMap { f in f.lines.map { (f, $0) } }.filter { !$0.1.isSpacer }
        #expect(lines.count >= 3)
        var stretched = 0
        for (k, (f, line)) in lines.enumerated() where k < lines.count - 1 {        // every line but the paragraph's last
            let n = line.segments.reduce(0) { $0 + Int($1.kashidas) }
            if n > 0 { stretched += 1 }
            // Both edges stay flush.
            let right = line.segments.map(\.right).max() ?? 0, left = line.segments.map(\.left).min() ?? 0
            #expect(abs(right - f.width) < 0.01 && left < 0.01, "line \(k): \(left)…\(right) of \(f.width)")
        }
        #expect(stretched > 0)
        // KASHIDA_OUT=/path.inp saves the document (and /path.inp-off.inp, the same with Auto Kashida off) to look at.
        if let out = ProcessInfo.processInfo.environment["KASHIDA_OUT"] {
            print("KASHIDA font \(font): \(lines.count) lines, \(stretched) stretched")
            try Data(try file.bytes()).write(to: URL(fileURLWithPath: out))
            let off = try Self.justified(font: font, auto: false)!
            try Data(try off.bytes()).write(to: URL(fileURLWithPath: out + "-off.inp"))
        }
        try FormattingTests.check(file)

        // The renderer draws them as tatweels and maps text positions around them.
        let r = PageRenderer(file: try InpFile(bytes: try file.bytes()))
        var drawn = 0
        for tl in r.textLines {
            for s in r.layouts(tl.placed) where !s.kashidas.isEmpty {
                drawn += s.kashidas.count
                for i in s.range { #expect(s.unitIndex(s.stringIndex(i)) == i) }
            }
        }
        #expect(drawn > 0)
    }

    @Test func noKashidaWhenOffOrInNastaliq() throws {
        for (font, auto) in [(Self.naskh, false), (nil, true)] as [(String?, Bool)] {
            if font == nil && auto == false { continue }
            guard let file = try Self.justified(font: font, auto: auto) else { continue }
            let n = file.main.storedStories.flatMap(\.frames).flatMap(\.lines).flatMap(\.segments).reduce(0) { $0 + Int($1.kashidas) }
            #expect(n == 0, "font \(font ?? "default"), auto \(auto)")
        }
    }
}
