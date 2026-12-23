import Foundation
import InpFormat

public enum TableError: Error, Equatable {
    /// Text To Table over text that already holds table cells (InPage refuses it, message 7437).
    case containsCells
    /// A command that needs the caret outside a table, or inside one.
    case insideTable, notInTable
    /// Pasting text that holds table cells into a cell (InPage refuses it, message 7438).
    case pasteCells
}

/// Table commands. Each changes the text and the table's stored shape, then composes the story again whole.
public enum TableEdit {
    /// Insert Table's limits (the dialog's): rows 1–20,000, columns 1–256, column width 18–1,440pt.
    public static let maxRows = 20000, maxColumns = 256
    public static let columnWidths: ClosedRange<Double> = 18...1440

    /// Record 0x7FE0: the table's id, then the cell's.
    static func cellRecord(table: UInt32, cell: UInt32) -> Record {
        var v = [UInt8](repeating: 0, count: 8)
        v.put32(table, at: 0); v.put32(cell, at: 4)
        return Record(code: 0x7FE0, value: v)
    }

    /// The width of the column the text at `pos` is in (the frame's stored width).
    public static func frameWidth(at pos: Int, in main: MainPart) -> Double {
        var best: Double?
        for s in main.storedStories {
            for f in s.frames {
                for l in f.lines where l.textLength > 0 && l.textStart <= pos && pos <= l.textStart + l.textLength {
                    best = f.width
                }
            }
            if best == nil, s.textRange.contains(pos) || s.textRange.upperBound == pos, let f = s.frames.last { best = f.width }
            if let best, best > 0 { return best }
        }
        return main.pageSetup.marginBox(group: main.firstPageGroup).width
    }

    /// Paragraph records that belong to a table: the cell, then the Table Format settings.
    public static let tableCodes: Set<UInt16> = [0x7FE0, 0x7F22, 0x7F24, 0x7F20, 0x7F21, 0x7F60, 0x7FE1, 0x7FE2,
                                                  0x7FE3, 0x7FE7, 0x7FE8]

    /// Whether copied text holds table cells (paragraphs with record 0x7FE0).
    public static func holdsCells(_ clip: TextClip) -> Bool {
        clip.runs.contains { $0.records?.contains { $0.count >= 2 && $0[0] == 0xE0 && $0[1] == 0x7F } ?? false }
    }

    /// The table holding text position i.
    public static func table(at i: Int, in main: MainPart) -> UInt32? {
        main.textTableCells.first { $0.range.contains(i) }?.table
    }

    /// Composes the story that held `pos` before an edit that changed the text's length by `delta`.
    static func recompose(_ main: inout MainPart, before: [StoryIndex], at pos: Int, delta: Int, calibration: Calibration) {
        guard let s = before.first(where: { $0.textRange.contains(pos) })
                ?? before.last(where: { $0.textRange.upperBound == pos && !$0.textRange.isEmpty }) else { return }
        StoryComposer().recompose(&main, story: s, from: s.textRange.lowerBound, to: s.textRange.upperBound + delta,
                                  calibration: calibration)
    }

    /// Marks paragraphs [start, start + count) as the cells of a new table and gives it its stored shape: `columns`
    /// equal columns `width` wide (Auto: the column's width less the gaps, shared out), cells filling rows. New
    /// tables run in the paragraph's direction: right to left and aligned right for Urdu (0x7FE7 and 0x7FE1 from
    /// the paragraph's direction).
    static func makeTable(_ main: inout MainPart, cells: [Range<Int>], columns: Int, width: Double?, at pos: Int) throws -> UInt32 {
        let id = main.unusedTableID
        let para = FormatResolver(main).runs.first { $0.range.contains(pos) }?.para ?? ParaFormat()
        let rtl: UInt16 = para.rightToLeft ? 1 : 0
        for (k, c) in cells.enumerated() {
            try main.setRunRecords(c, set: [cellRecord(table: id, cell: id + 1 + UInt32(k)),
                                            Record(code: 0x7FE7, u16: rtl), Record(code: 0x7FE1, u16: rtl)],
                                   remove: [0x7F9F, 0x7F60])
        }
        let gap = para.table.gap
        let auto = (frameWidth(at: pos, in: main) - gap * Double(columns - 1)) / Double(columns)
        let w = min(columnWidths.upperBound, max(columnWidths.lowerBound, width ?? auto))
        main.addTableEntry(id: id, columnWidths: Array(repeating: w, count: columns))
        let inset = FormatResolver(main).runs.first { $0.range.contains(cells.first?.lowerBound ?? pos) }?.para.table.inset ?? 0
        main.setTableLayout(id: id, cells: cells.indices.map { k in
            (w - 2 * inset, 0, cells[k - k % columns].lowerBound, [])
        })
        return id
    }

    /// Insert › Table: `rows` × `columns` empty cells at the caret, which goes into the first cell. A caret inside
    /// a paragraph splits it first. Returns the first cell's position.
    @discardableResult
    public static func insert(rows: Int, columns: Int, columnWidth: Double?, at caret: Int, in main: inout MainPart,
                              calibration: Calibration) throws -> Int {
        guard table(at: caret, in: main) == nil else { throw TableError.insideTable }
        let rows = min(maxRows, max(1, rows)), columns = min(maxColumns, max(1, columns))
        let before = main.storyIndexes
        var pos = caret, delta = 0
        let units = main.textUnits
        if pos > 0, pos <= units.count, units[pos - 1] != 0x0D {
            try main.replaceText(pos..<pos, with: [0x0D]); pos += 1; delta += 1
        }
        let n = rows * columns
        try main.replaceText(pos..<pos, with: Array(repeating: 0x0D, count: n))
        delta += n
        // A table at the very end of the text gets a paragraph after it to type in.
        if pos + n == main.textUnits.count {
            try main.replaceText((pos + n)..<(pos + n), with: [0x0D]); delta += 1
        }
        _ = try makeTable(&main, cells: (0..<n).map { (pos + $0)..<(pos + $0 + 1) }, columns: columns, width: columnWidth, at: pos)
        recompose(&main, before: before, at: caret, delta: delta, calibration: calibration)
        return pos
    }

    /// Text To Table: the paragraphs `range` touches become a table. By tabs, each paragraph is a row and its
    /// tab-separated pieces its cells (as many columns as the longest row needs, up to 256); by paragraphs, a
    /// single column with one cell per paragraph. Refused when the text holds table cells. Returns the table's text.
    @discardableResult
    public static func textToTable(_ range: Range<Int>, byTabs: Bool, in main: inout MainPart,
                                   calibration: Calibration) throws -> Range<Int> {
        guard !main.textTableCells.contains(where: { $0.range.overlaps(range) || $0.range.contains(range.lowerBound) })
        else { throw TableError.containsCells }
        let before = main.storyIndexes
        var units = main.textUnits
        var p = Formatter.paragraphRange(units, range)
        var delta = 0
        // The last paragraph needs its mark.
        if p.isEmpty || units[p.upperBound - 1] != 0x0D {
            try main.replaceText(p.upperBound..<p.upperBound, with: [0x0D]); delta += 1
            p = p.lowerBound..<(p.upperBound + 1); units = main.textUnits
        }
        var paras: [Range<Int>] = []
        var s = p.lowerBound
        for i in p where units[i] == 0x0D { paras.append(s..<(i + 1)); s = i + 1 }
        let columns = byTabs ? min(maxColumns, (paras.map { r in units[r].filter { $0 == 0x09 }.count }.max() ?? 0) + 1) : 1
        if byTabs {
            // From the last paragraph back, so earlier positions stay put: tabs become cell ends, short rows get
            // empty cells.
            for r in paras.reversed() {
                let tabs = r.filter { units[$0] == 0x09 }.prefix(columns - 1)
                let missing = columns - 1 - tabs.count
                if missing > 0 {
                    try main.replaceText((r.upperBound - 1)..<(r.upperBound - 1), with: Array(repeating: 0x0D, count: missing))
                    delta += missing
                }
                for t in tabs.reversed() { try main.replaceText(t..<(t + 1), with: [0x0D]) }
            }
        }
        units = main.textUnits
        // Cells: the paragraphs from the table's start, rows × columns of them.
        var cells: [Range<Int>] = []
        var a = p.lowerBound
        var i = a
        while cells.count < paras.count * columns, i < units.count {
            if units[i] == 0x0D { cells.append(a..<(i + 1)); a = i + 1 }
            i += 1
        }
        _ = try makeTable(&main, cells: cells, columns: columns, width: nil, at: p.lowerBound)
        recompose(&main, before: before, at: p.lowerBound, delta: delta, calibration: calibration)
        return (cells.first?.lowerBound ?? p.lowerBound)..<(cells.last?.upperBound ?? p.upperBound)
    }

    /// Table To Text: the table's cells become ordinary paragraphs; by tabs, the cells of a row are joined by tabs
    /// into one paragraph. Returns the text the table held.
    @discardableResult
    public static func tableToText(_ id: UInt32, byTabs: Bool, in main: inout MainPart, calibration: Calibration) throws -> Range<Int> {
        let cells = main.textTableCells.filter { $0.table == id }
        guard let first = cells.first, let last = cells.last, let grid = main.tableGrid(id: id, cells: cells) else {
            throw TableError.notInTable
        }
        let before = main.storyIndexes
        if byTabs {
            for row in grid.rows.reversed() {
                for slot in row.dropLast().reversed() {
                    let end = cells[slot.cell].range.upperBound - 1
                    try main.replaceText(end..<(end + 1), with: [0x09])
                }
            }
        }
        let range = first.range.lowerBound..<last.range.upperBound
        try main.setRunRecords(range, set: [], remove: [0x7FE0, 0x7F60])
        main.text.stories.removeAll { $0.entry.count >= 4 && $0.entry.u32(at: 0) == id }
        recompose(&main, before: before, at: range.lowerBound, delta: 0, calibration: calibration)
        return range
    }
}

// MARK: - Table Layout, Split, Table Format

extension TableEdit {
    /// A table as it stands: its cells in text order, its grid and its first cell's settings.
    public struct Context {
        public var id: UInt32
        public var cells: [TextTableCell]
        public var grid: TableGrid
        public var format: TableFormat
        public var range: Range<Int> { cells.first!.range.lowerBound..<cells.last!.range.upperBound }
        /// Cells (indices) that text range r touches; a caret touches its cell.
        public func cells(touching r: Range<Int>) -> [Int] {
            cells.indices.filter { k in
                let c = cells[k].range
                return r.isEmpty ? (c.contains(r.lowerBound)) : c.overlaps(r)
            }
        }
        /// Rows and columns the cells cover.
        public func rows(of ks: [Int]) -> [Int] { Array(Set(ks.compactMap { grid.place(ofCell: $0)?.row })).sorted() }
        public func columns(of ks: [Int]) -> [Int] {
            var out = Set<Int>()
            for k in ks {
                guard let p = grid.place(ofCell: k) else { continue }
                let c0 = grid.firstColumn(row: p.row, slot: p.slot)
                for c in c0..<(c0 + grid.rows[p.row][p.slot].span) { out.insert(c) }
            }
            return out.sorted()
        }
    }

    public static func context(_ id: UInt32, in main: MainPart) -> Context? {
        let cells = main.textTableCells.filter { $0.table == id }
        guard let first = cells.first else { return nil }
        let f = FormatResolver(main).runs.first { $0.range.contains(first.range.lowerBound) }?.para.table ?? TableFormat()
        guard let grid = main.tableGrid(id: id, cells: cells, gap: f.gap, border: f.inset), grid.cellCount == cells.count else { return nil }
        return Context(id: id, cells: cells, grid: grid, format: f)
    }

    public static func context(at i: Int, in main: MainPart) -> Context? {
        table(at: i, in: main).flatMap { context($0, in: main) }
    }

    /// Writes a table's shape (column widths and each row's spans) back, cells in text order.
    static func storeShape(_ id: UInt32, widths: [Double], spans: [[Int]], in main: inout MainPart) {
        let cells = main.textTableCells.filter { $0.table == id }
        guard cells.count == spans.reduce(0, { $0 + $1.count }) else { return }
        main.setTableColumns(id: id, widths: widths)
        let runs = FormatResolver(main).runs
        func fmt(_ i: Int) -> TableFormat { runs.first { $0.range.contains(i) }?.para.table ?? TableFormat() }
        let gap = fmt(cells[0].range.lowerBound).gap
        let grid = TableGrid(columnWidths: widths, rows: { () -> [[TableGrid.Slot]] in
            var k = 0
            return spans.map { row in row.map { s in defer { k += 1 }; return TableGrid.Slot(cell: k, span: s) } }
        }())
        var out: [(textWidth: Double, textHeight: Double, rowStart: Int, lines: [LineRecord])] = []
        for (r, row) in grid.rows.enumerated() {
            let start = cells[row[0].cell].range.lowerBound
            for (s, slot) in row.enumerated() {
                let box = grid.width(row: r, slot: s, gap: gap)
                out.append((max(1, box - 2 * fmt(cells[slot.cell].range.lowerBound).inset), 0, start, []))
            }
        }
        main.setTableLayout(id: id, cells: out)
    }

    static func spans(_ g: TableGrid) -> [[Int]] { g.rows.map { $0.map(\.span) } }

    /// New empty cells at `pos`, each its own paragraph with a new cell id (formatted like the text it joins).
    static func insertCells(_ n: Int, at pos: Int, table id: UInt32, in main: inout MainPart) throws {
        guard n > 0 else { return }
        var next = main.unusedTableID
        try main.replaceText(pos..<pos, with: Array(repeating: 0x0D, count: n))
        for k in 0..<n {
            try main.setRunRecords((pos + k)..<(pos + k + 1), set: [cellRecord(table: id, cell: next)], remove: [0x7F9F])
            next += 1
        }
    }

    /// Table Layout › Row › Insert: a row like row `r` (same spans), before or after it.
    @discardableResult
    public static func insertRow(table id: UInt32, row r: Int, after: Bool, in main: inout MainPart, calibration: Calibration) throws -> Int {
        guard let t = context(id, in: main), t.grid.rows.indices.contains(r) else { throw TableError.notInTable }
        let before = main.storyIndexes
        let row = t.grid.rows[r]
        let pos = after ? t.cells[row.last!.cell].range.upperBound : t.cells[row.first!.cell].range.lowerBound
        try insertCells(row.count, at: pos, table: id, in: &main)
        var spans = spans(t.grid)
        spans.insert(row.map(\.span), at: after ? r + 1 : r)
        storeShape(id, widths: t.grid.columnWidths, spans: spans, in: &main)
        recompose(&main, before: before, at: t.range.lowerBound, delta: row.count, calibration: calibration)
        return pos
    }

    /// Table Layout › Row › Delete: the rows the selection touches. Deleting every row deletes the table.
    public static func deleteRows(table id: UInt32, rows: [Int], in main: inout MainPart, calibration: Calibration) throws {
        guard let t = context(id, in: main), !rows.isEmpty else { throw TableError.notInTable }
        let before = main.storyIndexes
        var delta = 0
        var spans = spans(t.grid)
        for r in rows.sorted().reversed() where t.grid.rows.indices.contains(r) {
            let row = t.grid.rows[r]
            let range = t.cells[row.first!.cell].range.lowerBound..<t.cells[row.last!.cell].range.upperBound
            try main.replaceText(range, with: [])
            delta -= range.count
            spans.remove(at: r)
        }
        if spans.isEmpty { main.text.stories.removeAll { $0.entry.count >= 4 && $0.entry.u32(at: 0) == id } }
        else { storeShape(id, widths: t.grid.columnWidths, spans: spans, in: &main) }
        recompose(&main, before: before, at: t.range.lowerBound, delta: delta, calibration: calibration)
    }

    /// Table Layout › Column › Insert: a column as wide as column `c`, before or after it (in cell order). A cell
    /// spanning the place gets the new cell beside it.
    public static func insertColumn(table id: UInt32, column c: Int, after: Bool, in main: inout MainPart, calibration: Calibration) throws {
        guard let t = context(id, in: main), t.grid.columnWidths.indices.contains(c) else { throw TableError.notInTable }
        let before = main.storyIndexes
        var spans = spans(t.grid)
        var delta = 0
        for r in t.grid.rows.indices.reversed() {
            let row = t.grid.rows[r]
            // The slot covering column c.
            var s = 0
            while s < row.count - 1 && t.grid.firstColumn(row: r, slot: s) + row[s].span <= c { s += 1 }
            let cell = t.cells[row[s].cell]
            try insertCells(1, at: after ? cell.range.upperBound : cell.range.lowerBound, table: id, in: &main)
            delta += 1
            spans[r].insert(1, at: after ? s + 1 : s)
        }
        var widths = t.grid.columnWidths
        widths.insert(widths[c], at: after ? c + 1 : c)
        storeShape(id, widths: widths, spans: spans, in: &main)
        recompose(&main, before: before, at: t.range.lowerBound, delta: delta, calibration: calibration)
    }

    /// Table Layout › Column › Delete: the columns the selection touches. A cell spanning them all goes; one spanning
    /// some of them gets narrower. Deleting every column deletes the table.
    public static func deleteColumns(table id: UInt32, columns: [Int], in main: inout MainPart, calibration: Calibration) throws {
        guard let t = context(id, in: main), !columns.isEmpty else { throw TableError.notInTable }
        let gone = Set(columns)
        if gone.isSuperset(of: Set(t.grid.columnWidths.indices)) {
            return try deleteRows(table: id, rows: Array(t.grid.rows.indices), in: &main, calibration: calibration)
        }
        let before = main.storyIndexes
        var spans = spans(t.grid)
        var delta = 0
        for r in t.grid.rows.indices.reversed() {
            for s in t.grid.rows[r].indices.reversed() {
                let c0 = t.grid.firstColumn(row: r, slot: s), span = t.grid.rows[r][s].span
                let lost = (c0..<(c0 + span)).filter { gone.contains($0) }.count
                guard lost > 0 else { continue }
                if lost == span {
                    let range = t.cells[t.grid.rows[r][s].cell].range
                    try main.replaceText(range, with: [])
                    delta -= range.count
                    spans[r].remove(at: s)
                } else {
                    spans[r][s] -= lost
                }
            }
        }
        // A row left without cells goes with them.
        spans.removeAll { $0.isEmpty }
        let widths = t.grid.columnWidths.enumerated().filter { !gone.contains($0.offset) }.map(\.element)
        storeShape(id, widths: widths, spans: spans, in: &main)
        recompose(&main, before: before, at: t.range.lowerBound, delta: delta, calibration: calibration)
    }

    /// Table Layout › Merge Selection: in each row the selection touches, its cells there become one (across
    /// columns, never across rows; InPage's help). Their paragraphs stay, now in the first cell.
    public static func mergeCells(table id: UInt32, touching r: Range<Int>, in main: inout MainPart, calibration: Calibration) throws {
        guard let t = context(id, in: main) else { throw TableError.notInTable }
        let ks = t.cells(touching: r)
        var spans = spans(t.grid)
        var changed = false
        let before = main.storyIndexes
        for row in t.rows(of: ks).reversed() {
            let slots = t.grid.rows[row].indices.filter { ks.contains(t.grid.rows[row][$0].cell) }
            guard slots.count >= 2, let a = slots.first, let b = slots.last else { continue }
            let first = t.cells[t.grid.rows[row][a].cell]
            let rest = t.cells[t.grid.rows[row][a + 1].cell].range.lowerBound..<t.cells[t.grid.rows[row][b].cell].range.upperBound
            try main.setRunRecords(rest, set: [cellRecord(table: id, cell: first.cell)], remove: [])
            let total = (a...b).reduce(0) { $0 + spans[row][$1] }
            spans[row].replaceSubrange(a...b, with: [total])
            changed = true
        }
        guard changed else { return }
        storeShape(id, widths: t.grid.columnWidths, spans: spans, in: &main)
        recompose(&main, before: before, at: t.range.lowerBound, delta: 0, calibration: calibration)
    }

    /// Split Selection: merged cells the selection touches go back to one cell per column (the new ones empty).
    public static func splitCells(table id: UInt32, touching r: Range<Int>, in main: inout MainPart, calibration: Calibration) throws {
        guard let t = context(id, in: main) else { throw TableError.notInTable }
        let ks = Set(t.cells(touching: r))
        var spans = spans(t.grid)
        var delta = 0
        let before = main.storyIndexes
        for row in t.grid.rows.indices.reversed() {
            for s in t.grid.rows[row].indices.reversed() {
                let slot = t.grid.rows[row][s]
                guard ks.contains(slot.cell), slot.span > 1 else { continue }
                try insertCells(slot.span - 1, at: t.cells[slot.cell].range.upperBound, table: id, in: &main)
                delta += slot.span - 1
                spans[row].replaceSubrange(s...s, with: Array(repeating: 1, count: slot.span))
            }
        }
        guard delta > 0 else { return }
        storeShape(id, widths: t.grid.columnWidths, spans: spans, in: &main)
        recompose(&main, before: before, at: t.range.lowerBound, delta: delta, calibration: calibration)
    }

    /// Insert › Split Table: an empty paragraph just before the table, outside it, to type in (InPage's help).
    @discardableResult
    public static func splitTable(table id: UInt32, in main: inout MainPart, calibration: Calibration) throws -> Int {
        guard let t = context(id, in: main) else { throw TableError.notInTable }
        let before = main.storyIndexes
        let pos = t.range.lowerBound
        try main.replaceText(pos..<pos, with: [0x0D])
        try main.setRunRecords(pos..<(pos + 1), set: [], remove: [0x7FE0, 0x7F60, 0x7F22])
        storeShape(id, widths: t.grid.columnWidths, spans: spans(t.grid), in: &main)
        recompose(&main, before: before, at: pos, delta: 1, calibration: calibration)
        return pos
    }

    /// Table Format's settings. Nil leaves a setting as it is.
    public struct FormatChange: Equatable {
        /// Fill colour of the selected cells (0 none).
        public var fill: Int?
        /// Border of every cell of the table: colour, style (0 none), width.
        public var borderColour: Int?, borderStyle: Int?
        public var borderWidth: Double?
        /// Width of the selected columns.
        public var columnWidth: Double?
        /// The whole table: gap between columns, indent, alignment (0 left, 1 right, 2 centred), cell order,
        /// rows split between columns.
        public var gap: Double?, indent: Double?
        public var alignment: Int?
        public var rightToLeft: Bool?
        public var splitRows: Bool?
        public init() {}
    }

    /// Format › Table Format: applies a change to the table at `selection`.
    public static func format(_ change: FormatChange, selection: Range<Int>, in main: inout MainPart, calibration: Calibration) throws {
        guard let t = context(at: selection.lowerBound, in: main) else { throw TableError.notInTable }
        let before = main.storyIndexes
        let ks = t.cells(touching: selection)
        var whole: [Record] = []
        if let v = change.borderColour { whole.append(Record(code: 0x7F24, u16: UInt16(v))) }
        if let v = change.borderStyle { whole.append(Record(code: 0x7F20, u16: UInt16(v))) }
        if let v = change.borderWidth { whole.append(Record(code: 0x7F21, u32: UInt32(bitPattern: Int32((v * unitsPerPoint).rounded())))) }
        if let v = change.gap { whole.append(Record(code: 0x7FE3, u32: UInt32(bitPattern: Int32((v * unitsPerPoint).rounded())))) }
        if let v = change.indent { whole.append(Record(code: 0x7FE2, u32: UInt32(bitPattern: Int32((v * unitsPerPoint).rounded())))) }
        if let v = change.alignment { whole.append(Record(code: 0x7FE1, u16: UInt16(v))) }
        if let v = change.rightToLeft { whole.append(Record(code: 0x7FE7, u16: v ? 1 : 0)) }
        if let v = change.splitRows { whole.append(Record(code: 0x7FE8, u16: v ? 1 : 0)) }
        if !whole.isEmpty { try main.setRunRecords(t.range, set: whole, remove: []) }
        if let v = change.fill {
            for k in ks { try main.setRunRecords(t.cells[k].range, set: [Record(code: 0x7F22, u16: UInt16(v))], remove: []) }
        }
        var widths = t.grid.columnWidths
        if let w = change.columnWidth {
            let w = min(1440, max(2, w))
            let cols = t.columns(of: ks)
            for c in cols { widths[c] = w }
            // The width is also kept on the cells of those columns (record 0x7F60, seen on Lite's tables).
            for (r, row) in t.grid.rows.enumerated() {
                for (s, slot) in row.enumerated() where slot.span == 1 && cols.contains(t.grid.firstColumn(row: r, slot: s)) {
                    let rec = Record(code: 0x7F60, u32: UInt32(bitPattern: Int32((w * unitsPerPoint).rounded())))
                    try main.setRunRecords(t.cells[slot.cell].range, set: [rec], remove: [])
                }
            }
        }
        storeShape(t.id, widths: widths, spans: spans(t.grid), in: &main)
        recompose(&main, before: before, at: t.range.lowerBound, delta: 0, calibration: calibration)
    }

    /// Clears the text of the cells a selection spans, keeping every cell (Delete over several cells).
    @discardableResult
    public static func clearCells(_ r: Range<Int>, in main: inout MainPart, calibration: Calibration) throws -> Int {
        guard let t = context(at: r.lowerBound, in: main) else { throw TableError.notInTable }
        let before = main.storyIndexes
        var delta = 0
        for k in t.cells(touching: r).reversed() {
            let c = t.cells[k].range
            let a = max(c.lowerBound, r.lowerBound), b = min(c.upperBound - 1, r.upperBound)
            guard a < b else { continue }
            try main.replaceText(a..<b, with: [])
            delta -= b - a
        }
        storeShape(t.id, widths: t.grid.columnWidths, spans: spans(t.grid), in: &main)
        recompose(&main, before: before, at: t.range.lowerBound, delta: delta, calibration: calibration)
        return r.lowerBound
    }
}

// MARK: typing in tables

extension TableEdit {
    /// What replacing text [r) does to the tables it touches.
    public enum EditRule: Equatable {
        /// A plain edit: inside one cell (its closing mark kept), outside every table, or over whole tables.
        case allowed
        /// The edit would break a table: it takes a cell's closing mark, crosses a table's edge, or joins the
        /// paragraph before a table to its first cell.
        case refused
        /// The selection spans several cells of one table: their text is cleared, the cells stay.
        case clearCells
    }

    public static func rule(replacing r: Range<Int>, in main: MainPart) -> EditRule {
        let cells = main.textTableCells
        guard !cells.isEmpty, !r.isEmpty else { return .allowed }
        let touched = cells.filter { $0.range.overlaps(r) }
        if touched.isEmpty {
            // Deleting the mark just before a table, but not its whole paragraph, would pull that text into the cell.
            let units = main.textUnits
            if cells.contains(where: { $0.range.lowerBound == r.upperBound }), r.lowerBound > 0, units[r.lowerBound - 1] != 0x0D {
                return .refused
            }
            return .allowed
        }
        if touched.count == 1, let c = touched.first, c.range.lowerBound <= r.lowerBound, r.upperBound < c.range.upperBound {
            return .allowed
        }
        // Whole tables, with any text around them.
        let ids = Set(touched.map(\.table))
        if touched.allSatisfy({ r.contains($0.range.lowerBound) && r.upperBound >= $0.range.upperBound }),
           ids.allSatisfy({ id in cells.filter { $0.table == id }.count == touched.filter { $0.table == id }.count }) {
            return .allowed
        }
        // Several cells of one table, the selection inside it.
        if touched.count >= 2, ids.count == 1, let id = ids.first, let t = context(id, in: main),
           t.range.lowerBound <= r.lowerBound, r.upperBound <= t.range.upperBound {
            return .clearCells
        }
        return .refused
    }

    /// Tab and Shift-Tab: the text of the next or previous cell of the table at `i`, in cell order (its closing
    /// mark left out). Nil past the last or before the first cell.
    public static func neighbourCell(of i: Int, forward: Bool, in main: MainPart) -> Range<Int>? {
        guard let t = context(at: i, in: main), let k = t.cells.firstIndex(where: { $0.range.contains(i) }) else { return nil }
        let n = k + (forward ? 1 : -1)
        guard t.cells.indices.contains(n) else { return nil }
        let c = t.cells[n].range
        return c.lowerBound..<(c.upperBound - 1)
    }

    /// The row of the table at `i` holding that position.
    public static func row(at i: Int, in main: MainPart) -> (table: UInt32, row: Int)? {
        guard let t = context(at: i, in: main), let k = t.cells.firstIndex(where: { $0.range.contains(i) }),
              let p = t.grid.place(ofCell: k) else { return nil }
        return (t.id, p.row)
    }
}
