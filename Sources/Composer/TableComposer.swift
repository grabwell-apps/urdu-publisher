import Foundation
import InpFormat

/// Composing tables. A row is one line of the story: each cell's paragraphs are composed in the cell's width less
/// its borders, the row is as tall as its tallest cell plus the borders above and below, and the row line has one
/// 0x7F87 segment per column (seen in both Lite samples).
struct TableLayout {
    struct Table {
        var id: UInt32
        var cells: [TextTableCell]
        var grid: TableGrid
        var format: TableFormat
    }
    var tables: [UInt32: Table] = [:]
    /// Row starts: table id and row.
    var rowAt: [Int: (table: UInt32, row: Int)] = [:]
    /// Each cell's row start, by the cell's text start.
    var rowStartOfCell: [Int: Int] = [:]

    init(main: MainPart, measurer: TextMeasurer) {
        let cells = main.textTableCells
        for id in Set(cells.map(\.table)) {
            let mine = cells.filter { $0.table == id }
            guard let first = mine.first else { continue }
            let f = measurer.run(at: first.range.lowerBound).para.table
            guard let grid = main.tableGrid(id: id, cells: mine, gap: f.gap, border: f.inset),
                  grid.cellCount == mine.count else { continue }
            tables[id] = Table(id: id, cells: mine, grid: grid, format: f)
            for (r, row) in grid.rows.enumerated() {
                guard let s = row.first else { continue }
                let start = mine[s.cell].range.lowerBound
                rowAt[start] = (id, r)
                for slot in row { rowStartOfCell[mine[slot.cell].range.lowerBound] = start }
            }
        }
    }

    /// Start of the row holding text position i, when i is inside a table.
    func rowStart(containing i: Int) -> Int? {
        for t in tables.values {
            guard let c = t.cells.first(where: { $0.range.contains(i) }) else { continue }
            return rowStartOfCell[c.range.lowerBound]
        }
        return nil
    }

    /// The text range a row covers.
    func rowRange(table id: UInt32, row r: Int) -> Range<Int> {
        let t = tables[id]!
        let cells = t.grid.rows[r].map { t.cells[$0.cell] }
        return cells.first!.range.lowerBound..<cells.last!.range.upperBound
    }

    struct ComposedCell { var start: Int; var textWidth: Double; var textHeight: Double; var lines: [LineRecord] }

    /// Composes row r of table `id` in a column `columnWidth` wide: the row line and its cells.
    func composeRow(table id: UInt32, row r: Int, columnWidth: Double, measurer m: TextMeasurer,
                    composer: ParagraphComposer) -> (line: LineRecord, cells: [ComposedCell]) {
        let t = tables[id]!, g = t.grid, f = t.format
        let units = m.units
        var cells: [ComposedCell] = []
        var height = 0.0
        var boxes: [(left: Double, width: Double, span: Int)] = []
        let total = g.totalWidth(gap: f.gap)
        let x0: Double
        switch f.alignment {
        case 1: x0 = columnWidth - total - f.indent
        case 2: x0 = (columnWidth - total) / 2
        default: x0 = f.indent
        }
        for (s, slot) in g.rows[r].enumerated() {
            let cell = t.cells[slot.cell]
            let cf = m.run(at: cell.range.lowerBound).para.table
            let box = g.width(row: r, slot: s, gap: f.gap)
            let tw = max(1, box - 2 * cf.inset)
            var lines: [LineRecord] = []
            var h = 0.0
            var p = cell.range.lowerBound, ps = p, lip = 0
            while p < cell.range.upperBound {
                var pe = p
                while pe < cell.range.upperBound && units[pe] != 0x0D { pe += 1 }
                if pe < cell.range.upperBound { pe += 1 }
                let line = composer.line(at: p, paragraph: ps, pe, lineIndexInParagraph: lip, y: h, atColumnTop: h == 0,
                                         forceFirstWord: true, stretches: { _, _ in [Stretch(left: 0, right: tw)] })
                lines.append(line.record)
                h += line.height
                p += max(1, line.length)
                lip += 1
                if p >= pe { ps = p; lip = 0 }
            }
            cells.append(ComposedCell(start: cell.range.lowerBound, textWidth: tw, textHeight: h, lines: lines))
            height = max(height, h + 2 * cf.inset)
            // Where the box goes: from the table's start side.
            let c0 = g.firstColumn(row: r, slot: s)
            let off = g.columnWidths.prefix(c0).reduce(0, +) + f.gap * Double(c0)
            let left = f.rightToLeft ? x0 + total - off - box : x0 + off
            boxes.append((left, box, slot.span))
        }
        // Segments left to right; a cell covering several columns leaves a zero-width segment at its left edge for
        // each column beyond the first (seen).
        var segs: [(left: Double, right: Double)] = []
        for b in boxes.sorted(by: { $0.left < $1.left }) {
            for _ in 1..<max(1, b.span) { segs.append((b.left, b.left)) }
            segs.append((b.left, b.left + b.width))
        }
        var w = [UInt8](repeating: 0, count: 16 + 34 * segs.count)
        w.put16(UInt16(segs.count), at: 4)
        w.put16(1, at: 6)
        w.putI32(Int32((columnWidth * unitsPerPoint).rounded()), at: 12)
        for (k, s) in segs.enumerated() {
            let o = 16 + 34 * k
            w.put16(0x7F87, at: o)
            w.put16(segs.count == 1 ? 3 : k == 0 ? 1 : k == segs.count - 1 ? 2 : 0, at: o + 2)
            w.putI32(Int32((s.left * unitsPerPoint).rounded()), at: o + 8)
            w.putI32(Int32((s.right * unitsPerPoint).rounded()), at: o + 12)
        }
        let range = rowRange(table: id, row: r)
        let line = LineRecord(textLength: UInt32(2 * range.count), height: UInt32((height * unitsPerPoint).rounded()),
                              mark: 0, body: w)
        return (line, cells)
    }

    /// Writes every table that starts in `range` back to the file: composed cells take their new lines, the others
    /// keep theirs; row keys follow the text.
    func store(_ main: inout MainPart, composed: [Int: ComposedCell], range: Range<Int>) {
        for t in tables.values where range.contains(t.cells.first?.range.lowerBound ?? -1) {
            let old = main.tableEntryIndex(id: t.id).map { main.storedTableCells($0) } ?? []
            var out: [(textWidth: Double, textHeight: Double, rowStart: Int, lines: [LineRecord])] = []
            for (i, c) in t.cells.enumerated() {
                let rs = rowStartOfCell[c.range.lowerBound] ?? c.range.lowerBound
                if let n = composed[c.range.lowerBound] {
                    out.append((n.textWidth, n.textHeight, rs, n.lines))
                } else if i < old.count {
                    out.append((old[i].textWidth, old[i].textHeight, rs, old[i].lines))
                } else {
                    out.append((0, 0, rs, []))
                }
            }
            main.setTableLayout(id: t.id, cells: out)
        }
    }
}
