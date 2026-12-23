import Composer
import CoreGraphics
import Foundation
import InpFormat
import Testing

/// Caret, click and selection geometry over drawn pages.
@Suite struct TextGeometryTests {
    @Test(arguments: ["two-page-native.inp", "AboutFaiz-native-saved.inp", "lite-sample-1.inp"])
    func clickingAtTheCaretGivesItsPosition(_ name: String) throws {
        guard let url = Samples.named(name) else { return }
        let r = PageRenderer(file: try InpFile(contentsOf: url))
        var tried = 0, same = 0
        var misses: [String] = []
        for tl in r.textLines.prefix(60) {
            for i in stride(from: tl.range.lowerBound + 1, to: tl.range.upperBound - 1, by: 3) {
                // Skip spaces and control characters: a caret there sits on a shared edge.
                guard r.units[i] > 0x20, r.units[i - 1] > 0x20, let c = r.caret(at: i) else { continue }
                tried += 1
                let back = r.index(page: c.page, at: CGPoint(x: c.rect.midX, y: c.rect.midY))
                if back == i { same += 1 } else if misses.count < 5 { misses.append("\(i)->\(back ?? -1)") }
            }
        }
        print("GEOMETRY \(name): \(same)/\(tried) round trips; misses \(misses)")
        #expect(tried > 50)
        #expect(Double(same) >= 0.9 * Double(tried))
    }

    @Test func caretsOnALineAreInVisualOrder() throws {
        guard let url = Samples.named("two-page-native.inp") else { return }
        let r = PageRenderer(file: try InpFile(contentsOf: url))
        // In a right-to-left Urdu line, carets move left as the text goes on (within one segment).
        let tl = r.textLines[2]
        let seg = try #require(r.layouts(tl.placed).max { $0.range.count < $1.range.count })
        let xs = stride(from: seg.range.lowerBound, to: seg.range.upperBound, by: 4).map { seg.offset($0) }
        #expect(r.isRightToLeft(at: seg.range.lowerBound))
        #expect(zip(xs, xs.dropFirst()).filter { $0 >= $1 }.count >= xs.count - 2)
    }

    @Test func selectionCoversALine() throws {
        guard let url = Samples.named("two-page-native.inp") else { return }
        let r = PageRenderer(file: try InpFile(contentsOf: url))
        let tl = r.textLines[3]
        let rects = r.selectionRects(tl.range)
        #expect(!rects.isEmpty)
        let width = rects.reduce(0) { $0 + $1.rect.width }
        #expect(width > tl.column.width * 0.8)
    }
}

extension TextGeometryTests {
    /// The tabs ribbon's blocks: the paragraphs a selection touches, one block per column, covering their lines.
    @Test func paragraphBlocksCoverTheSelectedParagraphs() throws {
        guard let url = Samples.named("two-page-native.inp") else { return }
        let r = PageRenderer(file: try InpFile(contentsOf: url))
        let marks = r.units.indices.filter { r.units[$0] == 0x0D }
        // A caret inside the second paragraph: that paragraph, mark included.
        let caret = marks[0] + 10
        #expect(r.paragraphRange(caret..<caret) == marks[0] + 1..<marks[1] + 1)
        // A selection ending just after a mark doesn't take the next paragraph.
        #expect(r.paragraphRange(marks[0] + 5..<marks[1] + 1) == marks[0] + 1..<marks[1] + 1)
        #expect(r.paragraphRange(marks[0] + 5..<marks[1] + 2) == marks[0] + 1..<marks[2] + 1)
        let blocks = r.paragraphBlocks(caret..<caret)
        #expect(blocks.count == 1)
        let lines = r.textLines.filter { $0.range.lowerBound > marks[0] && $0.range.lowerBound <= marks[1] }
        let b = try #require(blocks.first)
        #expect(abs(b.rect.minY - lines.first!.rect.minY) < 0.01 && abs(b.rect.maxY - lines.last!.rect.maxY) < 0.01)
        #expect(b.rect.width == b.column.width)
        // Paragraphs running from one column into the next give a block in each.
        let many = r.paragraphBlocks(marks[0] + 1..<marks[12])
        #expect(Set(many.map { $0.column.minX }).count >= 2)
    }
}
