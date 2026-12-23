import Foundation
import Testing
@testable import Composer
@testable import InpFormat

/// Copying and pasting text with its formatting, and moving to the next or previous text box.
@Suite struct ClipboardTests {
    static func format(_ main: MainPart, at i: Int) -> TextRun? { FormattingTests.format(main, at: i) }

    /// The source positions a clip of [range) keeps (list markers and other marks left out).
    static func kept(_ units: [UInt16], _ range: Range<Int>) -> [Int] {
        var out: [Int] = [], i = range.lowerBound
        while i < range.upperBound {
            if units[i] == 0x0001 && i + 1 < range.upperBound && units[i + 1] == 0x09 { i += 2; continue }
            if units[i] < 0x20 && units[i] != 0x0D && units[i] != 0x09 { i += 1; continue }
            out.append(i); i += 1
        }
        return out
    }

    @Test(arguments: ["two-page-native.inp", "AboutFaiz-native-saved.inp", "two-page-master-red.inp"])
    func sameDocumentPasteKeepsFormatting(_ name: String) throws {
        guard let (file0, calib) = try ParagraphExtrasTests.setup(name) else { return }
        var file = file0
        let units = file.main.textUnits
        let marks = units.indices.filter { units[$0] == 0x0D }
        guard marks.count >= 5, marks[1] - marks[0] > 3 else { return }
        let source = marks[0] + 2..<marks[2] + 1             // the end of paragraph 2 and all of paragraph 3
        let clip = file.main.textClip(source)
        let positions = Self.kept(units, source)
        #expect(clip.units == positions.map { units[$0] })
        #expect(clip.runs.reduce(0) { $0 + $1.length } == clip.units.count)
        let expected = positions.map { Self.format(file.main, at: $0) }
        let following = Self.format(file.main, at: marks[3] + 1)

        // JSON there and back, as the clipboard carries it.
        let decoded = try JSONDecoder().decode(TextClip.self, from: try JSONEncoder().encode(clip))
        #expect(decoded == clip)

        let at = marks[3] + 1                                // the start of paragraph 5
        let pasted = try Formatter.paste(decoded, over: at..<at, in: &file.main, calibration: calib)
        #expect(pasted == at..<at + clip.units.count)
        let after = file.main.textUnits
        #expect(Array(after[pasted]) == clip.units)
        #expect(Array(after[..<at]) == Array(units[..<at]))
        #expect(Array(after[pasted.upperBound...]) == Array(units[at...]))
        for (k, e) in expected.enumerated() {
            let got = Self.format(file.main, at: at + k)
            #expect(got?.char == e?.char, "character format at pasted unit \(k)")
            #expect(got?.para == e?.para, "paragraph format at pasted unit \(k)")
        }
        // The paragraph after the paste keeps its own formatting.
        #expect(Self.format(file.main, at: pasted.upperBound)?.para == following?.para)
        #expect(Self.format(file.main, at: pasted.upperBound)?.char == following?.char)
        try FormattingTests.check(file)
    }

    /// Text pasted after the last pasted paragraph mark joins the paragraph it lands in and takes its paragraph
    /// formatting; the text before the paste in the paragraph now ending at the first pasted mark takes that mark's.
    @Test func paragraphFormatFollowsTheMark() throws {
        guard let (file0, calib) = try ParagraphExtrasTests.setup("two-page-native.inp") else { return }
        var file = file0
        let marks = file.main.textUnits.indices.filter { file.main.textUnits[$0] == 0x0D }
        guard marks.count >= 6 else { return }
        // Make paragraph 2 centred so its paragraph format differs from the others.
        var change = ParaChange(); change.alignment = 2
        try Formatter.apply(change, to: marks[0] + 1..<marks[0] + 2, in: &file.main, calibration: calib)
        let centred = Self.format(file.main, at: marks[0] + 1)!.para
        let target = Self.format(file.main, at: marks[4] + 1)!.para
        #expect(centred != target)
        // Copy the end of paragraph 2 (with its mark) and the start of paragraph 3.
        let clip = file.main.textClip(marks[1] - 2..<marks[1] + 3)
        let at = marks[4] + 3                                // inside paragraph 6
        let pasted = try Formatter.paste(clip, over: at..<at, in: &file.main, calibration: calib)
        // Paragraph 6's first part now ends at the pasted mark: centred.
        #expect(Self.format(file.main, at: marks[4] + 1)?.para == centred)
        #expect(Self.format(file.main, at: pasted.lowerBound)?.para == centred)
        // The pasted start of paragraph 3 joins the rest of paragraph 6, with paragraph 6's format.
        #expect(Self.format(file.main, at: pasted.upperBound - 1)?.para == target)
        #expect(Self.format(file.main, at: pasted.upperBound)?.para == target)
        try FormattingTests.check(file)
    }

    /// Pasting into another document: fonts and colours match by name, styles come along by name.
    @Test func crossDocumentPasteMapsFontsColoursAndStyles() throws {
        guard let (source0, scal) = try ParagraphExtrasTests.setup("two-page-master-red.inp") else { return }
        var source = source0
        var units = source.main.textUnits
        var marks = units.indices.filter { units[$0] == 0x0D }
        guard marks.count >= 4 else { return }
        // A style and a colour the new document doesn't have, used in the copied text.
        let slot = try source.main.setStyle(slot: nil, name: "Pasted Heading", key: nil, base: 0,
                                            set: [Record(code: 0x7F00, u32: 30 * 2000)])
        try Formatter.applyStyle(slot, to: marks[0] + 1..<marks[0] + 2, clearCharacter: true, in: &source.main, calibration: scal)
        let sea = try source.main.addColour(DocColour(name: "Clip Teal", red: 46, green: 139, blue: 87))
        var c = CharChange(); c.colourIndex = sea
        try Formatter.apply(c, to: marks[1] + 1..<marks[1] + 4, in: &source.main, calibration: scal)
        units = source.main.textUnits
        marks = units.indices.filter { units[$0] == 0x0D }
        let range = 0..<marks[3] + 1
        let clip = source.main.textClip(range)
        let positions = Self.kept(units, range)
        let src = FormatResolver(source.main)

        // A new document as it reads back once saved (the builder's own parts are laid out on writing).
        var dest = try InpFile(bytes: try NewDocument.make(NewDocumentSettings()).bytes())
        let calib = FormattingTests.calibration(dest.main)
        let at = dest.main.firstPageTextStart
        let pasted = try Formatter.paste(clip, over: at..<at, in: &dest.main, calibration: calib)
        #expect(Array(dest.main.textUnits[pasted]) == clip.units)
        let dst = FormatResolver(dest.main)
        let srcColours = source.main.colourList.map(\.name), dstColours = dest.main.colourList.map(\.name)
        for (k, p) in positions.enumerated() {
            guard let a = Self.format(source.main, at: p), let b = Self.format(dest.main, at: at + k) else {
                Issue.record("no run"); continue
            }
            #expect(src.fontNames[a.char.urduFont] == dst.fontNames[b.char.urduFont])
            #expect(src.fontNames[a.char.latinFont] == dst.fontNames[b.char.latinFont])
            #expect(srcColours[a.char.colourIndex].lowercased() == dstColours[b.char.colourIndex].lowercased())
            #expect(src.styleName(a.style) == dst.styleName(b.style))
            #expect(a.char.size == b.char.size && a.char.weight == b.char.weight)
        }
        // Every style the clip names is in the new document now.
        #expect(!clip.styles.isEmpty)
        for st in clip.styles { #expect(dst.main.styleList.contains { $0.name.caseInsensitiveCompare(st.name) == .orderedSame }) }
        #expect(clip.styles.contains { $0.name == "Pasted Heading" })
        #expect(dest.main.colourList.contains { $0.name == "Clip Teal" })
        #expect(Self.format(source.main, at: marks[0] + 1)?.char.size == 30)
        if let k = positions.firstIndex(of: marks[0] + 1) { #expect(Self.format(dest.main, at: at + k)?.char.size == 30) }
        else { Issue.record("styled paragraph not in the clip") }
        // No style name twice.
        let names = dest.main.styleList.map { $0.name.lowercased() }
        #expect(Set(names).count == names.count)
        try FormattingTests.check(dest)
    }

    @Test func listParagraphsGetTheirMarkersBack() throws {
        guard let (file0, calib) = try ParagraphExtrasTests.setup("two-page-native.inp") else { return }
        var file = file0
        let original = file.main.textUnits
        let marks = original.indices.filter { original[$0] == 0x0D }
        guard marks.count >= 8 else { return }
        try Formatter.setBullets(BulletChange(type: 2), on: marks[0] + 3..<marks[1] + 3, in: &file.main, calibration: calib)
        let u = file.main.textUnits
        let m = u.indices.filter { u[$0] == 0x0D }
        #expect(u[m[0] + 1] == 0x0001)
        let clip = file.main.textClip(m[0] + 1..<m[2] + 1)  // list items 1 and 2, whole
        #expect(!clip.units.contains(0x0001))
        let at = m[6] + 1
        let pasted = try Formatter.paste(clip, over: at..<at, in: &file.main, calibration: calib)
        let v = file.main.textUnits
        #expect(pasted.count == clip.units.count + 4)
        let second = at + (clip.units.firstIndex(of: 0x0D)! + 1) + 2
        for s in [at, second] { #expect(v[s] == 0x0001 && v[s + 1] == 0x09) }
        #expect(Self.format(file.main, at: at)?.para.bullet.isList == true)
        try FormattingTests.check(file)
    }

    @Test func nextAndPreviousTextBox() throws {
        guard let url = Samples.named("two-page-native.inp") else { return }
        let r = PageRenderer(file: try InpFile(contentsOf: url))
        guard let first = r.textLines.first, let story = r.storyRange(at: first.range.lowerBound),
              let k = r.textLines.firstIndex(where: { $0.box != first.box && story.contains($0.range.lowerBound) })
        else { Issue.record("the sample's story should run through more than one box"); return }
        let second = r.textLines[k].range.lowerBound
        #expect(r.boxTop(from: first.range.lowerBound + 1, forward: true) == second)
        #expect(r.boxTop(from: second + 1, forward: false) == first.range.lowerBound)
        #expect(r.boxTop(from: first.range.lowerBound, forward: false) == nil)
    }
}
