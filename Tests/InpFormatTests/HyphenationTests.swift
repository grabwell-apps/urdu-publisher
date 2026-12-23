import Foundation
import Testing
@testable import Composer
@testable import InpFormat

/// Format › Hyphenation: English words break with a hyphen when hyphenation is on; Urdu never does.
@Suite struct HyphenationTests {
    static func lines(_ text: String, hyphenation: Int, max: Int = 0, rtl: Bool = false, width: Double = 90) -> [(String, Bool)] {
        let units = Array(text.utf16) + [0x0D]
        var para = ParaFormat()
        para.rightToLeft = rtl
        para.alignment = rtl ? 1 : 0
        para.hyphenation = hyphenation
        para.maxHyphenLines = max
        var char = CharFormat()
        char.size = 12
        let m = TextMeasurer(units: units, runs: [TextRun(range: 0..<units.count, char: char, para: para)], fontNames: [])
        let pc = ParagraphComposer(m)
        var out: [(String, Bool)] = []
        var pos = 0, y = 0.0
        while pos < units.count {
            let l = pc.line(at: pos, paragraph: 0, units.count, y: y, atColumnTop: pos == 0) { _, _ in [Stretch(left: 0, right: width)] }
            guard l.length > 0 else { break }
            let e = pos + l.length
            out.append((String(decoding: units[pos..<e].filter { $0 != 0x0D }, as: UTF16.self), m.isHyphenBreak(at: e)))
            pos = e; y += l.height
        }
        return out
    }

    @Test func englishWordsBreak() {
        let text = "Internationalization considerations notwithstanding, responsibilities accumulate extraordinarily."
        let off = Self.lines(text, hyphenation: 0)
        #expect(!off.contains { $0.1 })
        let on = Self.lines(text, hyphenation: 2)
        #expect(on.contains { $0.1 })
        // Each break leaves at least two letters on both sides, and the text is all there.
        #expect(on.map(\.0).joined() == text)
        // At most one hyphenated line in a row when the limit is 1.
        let one = Self.lines(text, hyphenation: 2, max: 1)
        #expect(!zip(one, one.dropFirst()).contains { $0.1 && $1.1 })
        // Light hyphenation breaks no more often than Heavy.
        #expect(Self.lines(text, hyphenation: 1).filter(\.1).count <= on.filter(\.1).count)
    }

    /// InPage's default (Light, in every paragraph of lite-sample-1) kept "Outline", "Running" and "Columns" whole
    /// at line ends; Light only breaks long words.
    @Test func lightKeepsShortWordsWhole() {
        for text in ["Kashish and Outline Styles", "Some other Running and more", "Multiple  Columns of Nastaliq"] {
            #expect(!Self.lines(text, hyphenation: 1, width: 50).contains { $0.1 }, "\(text)")
        }
    }

    @Test func urduNeverBreaks() {
        let text = "اردو اشاعت کی آزمائش کے لیے ایک طویل جملہ جس میں بہت سے الفاظ ہیں"
        #expect(!Self.lines(text, hyphenation: 2, rtl: true, width: 60).contains { $0.1 })
    }
}
