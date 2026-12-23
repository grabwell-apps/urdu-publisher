import CoreGraphics
import Foundation
import InpFormat

/// Drawing tables: a table row is stored as one line whose segments (kind 0x7F87) are the row's cells, in
/// left-to-right order; a merged cell leaves zero-width segments for the columns it covers. Each cell's own lines
/// come from the table's stored lists and are placed inside its box, less the border (seen).
extension PageRenderer {
    /// A row line's cells, placed: their lines and boxes. Nil for any other line.
    func tableRow(_ l: StoredLine, at origin: CGPoint) -> (lines: [PlacedLine], boxes: [TableBox])? {
        guard l.textLength > 0, !l.segments.isEmpty, l.segments.allSatisfy({ $0.kind == 0x7F87 }) else { return nil }
        let range = l.textStart..<(l.textStart + l.textLength)
        let cells = tableCellIndex.values.filter { range.contains($0.cell.range.lowerBound) }
            .sorted { $0.cell.range.lowerBound < $1.cell.range.lowerBound }
        guard !cells.isEmpty else { return nil }
        let boxes = l.segments.filter { $0.right - $0.left > 0.01 }.sorted { $0.left < $1.left }
        let first = run(at: cells[0].cell.range.lowerBound)?.para.table ?? TableFormat()
        // Cells in text order, from the right when the table's cells run right to left.
        let ordered = first.rightToLeft ? Array(boxes.reversed()) : boxes
        var lines: [PlacedLine] = [], out: [TableBox] = []
        for (k, c) in cells.enumerated() where k < ordered.count {
            let seg = ordered[k]
            let f = run(at: c.cell.range.lowerBound)?.para.table ?? first
            let rect = CGRect(x: origin.x + seg.left, y: origin.y, width: seg.right - seg.left, height: l.height)
            let inset = f.inset
            let text = rect.insetBy(dx: inset, dy: inset)
            out.append(TableBox(rect: rect, format: f))
            var y = text.minY, pos = c.cell.range.lowerBound
            for rec in c.stored?.lines ?? [] {
                let sl = MainPart.parseLine(rec, start: pos)
                lines.append(PlacedLine(origin: CGPoint(x: text.minX, y: y), line: sl, columnWidth: text.width,
                                        cell: CGRect(x: text.minX, y: text.minY, width: text.width, height: max(text.height, 1))))
                y += sl.height
                pos += sl.textLength
            }
        }
        return (lines, out)
    }

    func tableColour(_ i: Int) -> CGColor {
        if let c = resolverColour(i) { return CGColor(red: c.r, green: c.g, blue: c.b, alpha: 1) }
        return CGColor(red: 0, green: 0, blue: 0, alpha: 1)
    }

    func drawCellFill(_ b: TableBox, in ctx: CGContext) {
        guard b.format.fill != 0, resolverColour(b.format.fill) != nil else { return }
        ctx.setFillColor(tableColour(b.format.fill))
        ctx.fill(b.rect)
    }

    /// The border inside the cell's box, in the cell's line style (the same styles as paragraph rules).
    func drawCellBorder(_ b: TableBox, in ctx: CGContext) {
        let f = b.format, w = f.inset
        guard w > 0 else { return }
        let colour = tableColour(f.borderColour), r = b.rect
        RulePainter.draw(style: f.borderStyle, from: r.minX, to: r.maxX, top: r.minY, width: w, colour: colour, background: nil, in: ctx)
        RulePainter.draw(style: f.borderStyle, from: r.minX, to: r.maxX, top: r.maxY - w, width: w, colour: colour, background: nil, in: ctx)
        for x in [r.minX, r.maxX - w] {
            // A vertical band: the horizontal one turned a quarter about the band's left edge.
            ctx.saveGState()
            ctx.translateBy(x: x + w, y: 0)
            ctx.rotate(by: .pi / 2)
            RulePainter.draw(style: f.borderStyle, from: r.minY, to: r.maxY, top: 0, width: w, colour: colour, background: nil, in: ctx)
            ctx.restoreGState()
        }
    }
}
