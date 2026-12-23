import Foundation
import Testing
@testable import Composer
@testable import InpFormat

/// : numbers with their marks inside Urdu text, and quotes that stay with their word.
@Suite struct MixedDirectionTests {
    static func measurer(_ text: String) -> TextMeasurer {
        let units = Array(text.utf16) + [0x0D]
        var para = ParaFormat(); para.rightToLeft = true; para.alignment = 1
        var char = CharFormat(); char.size = 12
        return TextMeasurer(units: units, runs: [TextRun(range: 0..<units.count, char: char, para: para)], fontNames: [])
    }

    /// The line's segments from left to right, as text.
    static func visual(_ text: String, width: Double = 400) -> [String] {
        let m = measurer(text)
        let l = ParagraphComposer(m).line(at: 0, paragraph: 0, m.units.count, y: 0, atColumnTop: true) { _, _ in [Stretch(left: 0, right: width)] }
        return l.segments.sorted { $0.left < $1.left }
            .map { String(decoding: m.units[$0.start..<$0.end].filter { $0 != 0x0D }, as: UTF16.self) }
            .filter { !$0.isEmpty }
    }

    @Test func punctuationAfterDigitsStaysWithTheNumber() {
        #expect(Self.visual("قیمت 2500/- روپے") == [" روپے", "2500/-", "قیمت "])
        #expect(Self.visual("رعایت 50% اور") == [" اور", "50%", "رعایت "])
        #expect(Self.visual("ای میل a@b.com اور") == [" اور", "a@b.com", "ای میل "])
        #expect(Self.visual("رقم 1,250.75 اور") == [" اور", "1,250.75", "رقم "])
        // A dash between Urdu words is still Urdu.
        #expect(Self.visual("ایک - دو").count == 1)
    }

    @Test func quotesStayWithTheirWord() {
        let m = Self.measurer("یہ ‘کتاب’ اور “رسالہ” اچھے ہیں اور 'book' بھی")
        let pc = ParagraphComposer(m)
        for width in stride(from: 30.0, through: 200, by: 7) {
            var pos = 0, y = 0.0
            while pos < m.units.count {
                let l = pc.line(at: pos, paragraph: 0, m.units.count, y: y, atColumnTop: pos == 0) { _, _ in [Stretch(left: 0, right: width)] }
                guard l.length > 0 else { break }
                pos += l.length; y += l.height
                // Lines only end after a space (or at the end): never between a quote and its word.
                if pos < m.units.count { #expect(m.units[pos - 1] == 0x20, "width \(width) breaks at \(pos)") }
            }
        }
    }
}
