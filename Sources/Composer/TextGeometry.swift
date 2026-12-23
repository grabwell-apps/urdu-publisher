import CoreGraphics
import CoreText
import Foundation
import InpFormat

/// A line drawn on a page, for editing: where it is and which text it holds.
public struct TextLine {
    public var page: Int
    public var placed: PlacedLine
    public var column: CGRect
    /// The text box the line is in: (group << 16) | object index.
    public var box: Int = 0
    public var range: Range<Int> { placed.line.textStart ..< placed.line.textStart + placed.line.textLength }
    /// The line's box on the page.
    public var rect: CGRect {
        CGRect(x: column.minX, y: placed.origin.y, width: column.width, height: placed.line.height)
    }
}

/// Caret, click and selection geometry over the drawn pages. Text positions are UTF-16 units in the whole text;
/// page coordinates are points from the page's top-left, y down.
extension PageRenderer {
    func buildTextLines() -> [TextLine] {
        var out: [TextLine] = []
        for (i, page) in pages.enumerated() {
            for col in columnsByGroup[page.group] ?? [] {
                for pl in col.lines where !pl.line.isSpacer {
                    out.append(TextLine(page: i, placed: pl, column: pl.cell ?? col.rect, box: col.group << 16 | col.object))
                }
            }
        }
        return out.sorted { $0.placed.line.textStart < $1.placed.line.textStart }
    }

    /// Text position at the top of the next (or previous) text box of the story holding i, following the chain in
    /// text order; nil when there is none.
    public func boxTop(from i: Int, forward: Bool) -> Int? {
        guard let k = lineIndex(at: i), let story = storyRange(at: i) else { return nil }
        let inStory = { (j: Int) in self.textLines.indices.contains(j) && story.contains(self.textLines[j].placed.line.textStart) }
        let box = textLines[k].box
        if forward {
            var j = k + 1
            while inStory(j) && textLines[j].box == box { j += 1 }
            return inStory(j) ? textLines[j].range.lowerBound : nil
        }
        var j = k - 1
        while inStory(j) && textLines[j].box == box { j -= 1 }
        guard inStory(j) else { return nil }
        let prev = textLines[j].box
        while inStory(j - 1) && textLines[j - 1].box == prev { j -= 1 }
        return textLines[j].range.lowerBound
    }

    /// The story holding text position i (a position at a story's very end belongs to it).
    public func storyRange(at i: Int) -> Range<Int>? {
        storyRanges.first { $0.contains(i) } ?? storyRanges.first { $0.upperBound == i }
    }

    /// Index in `textLines` of the line holding position i. At a line's end the next line wins, except at the end
    /// of a story or before a paragraph mark.
    public func lineIndex(at i: Int) -> Int? {
        var lo = 0, hi = textLines.count - 1, found: Int?
        while lo <= hi {
            let mid = (lo + hi) / 2
            if textLines[mid].placed.line.textStart <= i { found = mid; lo = mid + 1 } else { hi = mid - 1 }
        }
        guard let k = found else { return textLines.isEmpty ? nil : 0 }
        if i >= textLines[k].range.upperBound && k > 0 && textLines[k].range.isEmpty { return k - 1 }
        return k
    }

    /// Whether the paragraph holding position i runs right to left.
    public func isRightToLeft(at i: Int) -> Bool { run(at: max(0, min(i, units.count - 1)))?.para.rightToLeft ?? true }

    /// The caret before text position i: its page and a thin rectangle the height of the line.
    public func caret(at i: Int) -> (page: Int, rect: CGRect)? {
        guard let k = lineIndex(at: i) else { return nil }
        let tl = textLines[k]
        let segs = layouts(tl.placed)
        let x: Double
        if let s = segs.first(where: { $0.range.contains(i) }) ?? segs.first(where: { $0.range.upperBound == i }) {
            x = s.offset(i)
        } else if let s = segs.filter({ $0.range.upperBound <= i }).max(by: { $0.range.lowerBound < $1.range.lowerBound }) {
            x = s.offset(s.range.upperBound)            // after the line's text: at its logical end
        } else if let s = segs.min(by: { $0.range.lowerBound < $1.range.lowerBound }) {
            x = s.offset(s.range.lowerBound)
        } else {
            // A line without drawn text (an empty paragraph): at the paragraph's start side.
            let seg = tl.placed.line.segments.first
            let rtl = isRightToLeft(at: i)
            x = tl.placed.origin.x + (seg.map { rtl ? $0.right : $0.left } ?? (rtl ? tl.column.width : 0))
        }
        return (tl.page, CGRect(x: x - 0.5, y: tl.placed.origin.y + 1, width: 1, height: max(4, tl.placed.line.height - 2)))
    }

    /// The text position nearest a horizontal page position on one line.
    public func index(onLine k: Int, x px: Double) -> Int {
        let tl = textLines[k]
        let segs = layouts(tl.placed)
        let r = tl.range
        var end = r.upperBound
        while end > r.lowerBound && units[end - 1] == 0x0D { end -= 1 }
        guard !segs.isEmpty else { return r.lowerBound }
        let seg = segs.first(where: { px >= min($0.left, $0.x) - 0.5 && px <= max($0.right, $0.x) + 0.5 })
            ?? segs.min { abs(($0.left + $0.right) / 2 - px) < abs(($1.left + $1.right) / 2 - px) }!
        // Beyond the line's text at its logical end: before the paragraph mark.
        let lineLeft = segs.map(\.left).min()!, lineRight = segs.map(\.right).max()!
        let rtl = isRightToLeft(at: r.lowerBound)
        if (rtl && px < lineLeft) || (!rtl && px > lineRight) { return min(end, r.upperBound) }
        if (rtl && px > lineRight) || (!rtl && px < lineLeft) { return r.lowerBound }
        return min(seg.index(at: px), end)
    }

    /// The text position under a point on a page, or nil outside every text column.
    public func index(page: Int, at p: CGPoint) -> Int? {
        let candidates = textLines.indices.filter { textLines[$0].page == page }
        guard !candidates.isEmpty else { return nil }
        // In a turned text box the point is turned back first.
        func local(_ k: Int) -> CGPoint { textTurns[textLines[k].box].map { p.applying($0.inverted()) } ?? p }
        // Table cells sit side by side: a cell holding the point wins over its neighbours' margins.
        let exact = candidates.filter { textLines[$0].placed.cell != nil && textLines[$0].column.contains(local($0)) }
        let inColumn = !exact.isEmpty ? exact : candidates.filter { textLines[$0].column.insetBy(dx: -6, dy: -6).contains(local($0)) }
        guard !inColumn.isEmpty else { return nil }
        let k = inColumn.first { textLines[$0].rect.minY <= local($0).y && local($0).y < textLines[$0].rect.maxY }
            ?? inColumn.min { abs(textLines[$0].rect.midY - local($0).y) < abs(textLines[$1].rect.midY - local($1).y) }!
        return index(onLine: k, x: local(k).x)
    }

    /// Rectangles covering text range r, per page.
    public func selectionRects(_ r: Range<Int>) -> [(page: Int, rect: CGRect)] {
        guard !r.isEmpty, let first = lineIndex(at: r.lowerBound) else { return [] }
        var out: [(Int, CGRect)] = []
        var k = first
        while k < textLines.count && textLines[k].placed.line.textStart < r.upperBound {
            let tl = textLines[k]
            let top = tl.placed.origin.y, h = tl.placed.line.height
            for s in layouts(tl.placed) {
                let a = max(r.lowerBound, s.range.lowerBound), b = min(r.upperBound, s.range.upperBound)
                guard a < b else { continue }
                let x1 = s.offset(a), x2 = s.offset(b)
                out.append((tl.page, CGRect(x: min(x1, x2), y: top, width: max(1, abs(x2 - x1)), height: h)))
            }
            // A selected paragraph mark shows as a small block at the line's logical end.
            let lr = tl.range
            if lr.upperBound > lr.lowerBound, units[lr.upperBound - 1] == 0x0D, r.contains(lr.upperBound - 1),
               let c = caret(at: lr.upperBound - 1) {
                let w = 4.0, rtl = isRightToLeft(at: lr.lowerBound)
                out.append((tl.page, CGRect(x: rtl ? c.rect.minX - w : c.rect.maxX, y: top, width: w, height: h)))
            }
            k += 1
        }
        return out
    }

    /// The paragraphs that text range r touches, from the first one's start to the last one's mark.
    public func paragraphRange(_ r: Range<Int>) -> Range<Int> {
        let n = units.count
        var a = min(r.lowerBound, n), b = min(max(r.upperBound, r.lowerBound + 1), n)
        if b > a && b > 0 && units[b - 1] == 0x0D && r.upperBound > r.lowerBound { b -= 1 }   // ends just after a mark
        while a > 0 && units[a - 1] != 0x0D { a -= 1 }
        while b < n && units[max(a, b - 1)] != 0x0D { b += 1 }
        return a..<max(a, b)
    }

    /// Where the paragraphs that r touches are drawn: one block per column they pass through, as wide as the
    /// column, from their first line's top to their last line's foot (the tabs ribbon shows them so).
    public func paragraphBlocks(_ r: Range<Int>) -> [(page: Int, rect: CGRect, column: CGRect)] {
        let pr = paragraphRange(r)
        var out: [(page: Int, rect: CGRect, column: CGRect)] = []
        for tl in textLines where tl.range.lowerBound < max(pr.upperBound, pr.lowerBound + 1)
            && (tl.range.upperBound > pr.lowerBound || tl.range.lowerBound == pr.lowerBound) {
            let box = tl.rect
            if let last = out.last, last.page == tl.page, last.column == tl.column, abs(last.rect.maxY - box.minY) < 0.5 {
                out[out.count - 1].rect = last.rect.union(box)
            } else {
                out.append((tl.page, box, tl.column))
            }
        }
        return out
    }

    /// Word around position i (words end at spaces and control characters).
    public func wordRange(at i: Int) -> Range<Int> {
        func isWord(_ u: UInt16) -> Bool { u > 0x20 }
        var a = min(i, units.count), b = min(i, units.count)
        while a > 0 && isWord(units[a - 1]) { a -= 1 }
        while b < units.count && isWord(units[b]) { b += 1 }
        return a..<b
    }
}
