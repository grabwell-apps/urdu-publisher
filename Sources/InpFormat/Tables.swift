import Foundation

/// Tables. A table lives in the text: each cell is one or more paragraphs carrying paragraph record 0x7FE0 (the
/// table's id, then the cell's id). Its shape is stored apart, in the story table: one entry per table, holding
/// the table's id, its column widths and its own lists. List A has one frame per cell (its text width and height,
/// and a row key shared by the cells of one row) followed by a closing entry; list B holds the cells' lines in
/// cell order. In the document's lists each row is one line with one 0x7F87 segment per column.

/// A cell in the text: consecutive paragraphs with the same record 0x7FE0.
public struct TextTableCell: Equatable {
    public var table: UInt32
    public var cell: UInt32
    /// Text units, from the cell's first paragraph to just after its last paragraph mark.
    public var range: Range<Int>
}

/// A cell's stored layout: its list-A frame and its lines.
public struct StoredTableCell: Equatable {
    public var frame: FrameEntry
    public var lines: [LineRecord]
    /// The width its text is composed in (the cell less its borders), in points.
    public var textWidth: Double { frame.body.count >= 8 ? points(frame.body.i32(at: 4)) : 0 }
    public var textHeight: Double { frame.body.count >= 4 ? points(frame.body.i32(at: 0)) : 0 }
    /// Shared by the cells of one row: minus one more than twice the row's first text position (seen).
    public var rowKey: Int32 { frame.body.count >= 20 ? frame.body.i32(at: 16) : 0 }
    public var frameID: UInt32 { frame.body.count >= 36 ? frame.body.u32(at: 32) : 0 }
}

/// One table's shape: its columns and, row by row, which cells it holds and how many columns each spans.
public struct TableGrid: Equatable {
    public struct Slot: Equatable {
        /// The cell's place among the table's cells in text order.
        public var cell: Int
        public var span: Int
        public init(cell: Int, span: Int) { self.cell = cell; self.span = span }
    }
    public var columnWidths: [Double]
    public var rows: [[Slot]]
    public init(columnWidths: [Double], rows: [[Slot]]) { self.columnWidths = columnWidths; self.rows = rows }

    public var cellCount: Int { rows.reduce(0) { $0 + $1.count } }
    /// The row holding cell k, and its place in that row.
    public func place(ofCell k: Int) -> (row: Int, slot: Int)? {
        var n = 0
        for (r, row) in rows.enumerated() {
            if k < n + row.count { return (r, k - n) }
            n += row.count
        }
        return nil
    }
    /// The first column a slot covers.
    public func firstColumn(row r: Int, slot s: Int) -> Int { rows[r].prefix(s).reduce(0) { $0 + $1.span } }
    /// A cell's box width: its columns and the gaps between them.
    public func width(row r: Int, slot s: Int, gap: Double) -> Double {
        let c0 = firstColumn(row: r, slot: s), span = rows[r][s].span
        let cols = columnWidths[min(c0, columnWidths.count)..<min(c0 + span, columnWidths.count)]
        return cols.reduce(0, +) + gap * Double(max(0, cols.count - 1))
    }
    public func totalWidth(gap: Double) -> Double {
        columnWidths.reduce(0, +) + gap * Double(max(0, columnWidths.count - 1))
    }
    /// Rows by filling `columns` with one-column cells (a table with no usable stored shape).
    public static func plain(columnWidths: [Double], cells: Int) -> TableGrid {
        let n = max(1, columnWidths.count)
        var rows: [[Slot]] = []
        for k in 0..<cells {
            if k % n == 0 { rows.append([]) }
            rows[rows.count - 1].append(Slot(cell: k, span: 1))
        }
        return TableGrid(columnWidths: columnWidths, rows: rows)
    }
}

extension MainPart {
    /// Cells of every table in text order (paragraphs whose own records hold 0x7FE0).
    public var textTableCells: [TextTableCell] {
        guard isUnicodeText else { return [] }
        var out: [TextTableCell] = []
        var pos = 0
        let units = textUnits
        var paraStart = 0
        var current: (UInt32, UInt32)? = nil
        for run in text.runs {
            let n = Int(run.textLength) / 2
            let rec = run.records.records.first { $0.code == 0x7FE0 }
            let id: (UInt32, UInt32)? = rec.flatMap { $0.value.count >= 8 ? ($0.value.u32(at: 0), $0.value.u32(at: 4)) : nil }
            // Paragraph records are the same on every run of a paragraph; a paragraph's identity is taken where it
            // starts.
            var p = pos
            while p < pos + n {
                if p == paraStart {
                    current = id
                    if let id {
                        if let last = out.last, last.table == id.0, last.cell == id.1, last.range.upperBound == p {
                            // the cell goes on
                        } else {
                            out.append(TextTableCell(table: id.0, cell: id.1, range: p..<p))
                        }
                    }
                }
                // The paragraph's end.
                var q = p
                while q < pos + n && q < units.count && units[q] != 0x0D { q += 1 }
                if q < pos + n {
                    if current != nil, !out.isEmpty { out[out.count - 1].range = out[out.count - 1].range.lowerBound..<(q + 1) }
                    paraStart = q + 1
                    p = q + 1
                } else {
                    if current != nil, !out.isEmpty { out[out.count - 1].range = out[out.count - 1].range.lowerBound..<(pos + n) }
                    p = pos + n
                }
            }
            pos += n
        }
        return out
    }

    /// The story table entry of table `id`.
    public func tableEntryIndex(id: UInt32) -> Int? {
        text.stories.firstIndex { $0.entry.count >= 4 && $0.entry.u32(at: 0) == id }
    }

    /// Column widths of story table entry k (4 bytes each, 1/2000 pt).
    public func tableColumnWidths(_ k: Int) -> [Double] {
        text.stories[k].frames.map { $0.count >= 4 ? points($0.i32(at: 0)) : 0 }
    }

    /// The cells' stored layout of story table entry k: each cell frame (the entries whose body holds a row key),
    /// with the lines it holds.
    public func storedTableCells(_ k: Int) -> [StoredTableCell] {
        let lists = text.stories[k].lists
        var out: [StoredTableCell] = []
        var li = 0
        for f in lists.frames {
            let b = f.body
            let isCell = b.count >= 36 && b.u32(at: 32) != 0xFFFF_FFFF && (b.i32(at: 4) != 0 || b.i32(at: 16) != 0)
            var lines: [LineRecord] = []
            var sum: UInt32 = 0
            if isCell {
                while li < lists.lines.count, sum < f.height {
                    lines.append(lists.lines[li]); sum += lists.lines[li].height; li += 1
                }
                out.append(StoredTableCell(frame: f, lines: lines))
            }
        }
        return out
    }

    /// The shape of table `id`: rows from the stored cells' row keys, spans from their widths. Falls back to
    /// one-column cells when the stored cells don't match the text's.
    public func tableGrid(id: UInt32, cells: [TextTableCell]? = nil, gap: Double = 0, border: Double = 0) -> TableGrid? {
        guard let k = tableEntryIndex(id: id) else { return nil }
        let widths = tableColumnWidths(k)
        let textCells = (cells ?? textTableCells).filter { $0.table == id }
        let stored = storedTableCells(k)
        guard stored.count == textCells.count, !stored.isEmpty else {
            return .plain(columnWidths: widths, cells: textCells.count)
        }
        var rows: [[TableGrid.Slot]] = []
        var lastKey: Int32? = nil
        var column = 0
        for (i, c) in stored.enumerated() {
            if lastKey != c.rowKey || column >= widths.count { rows.append([]); column = 0 }
            lastKey = c.rowKey
            // How many columns the stored width covers (the cell's box less twice its border).
            var span = 1
            var w = widths.indices.contains(column) ? widths[column] : 0
            while column + span < widths.count, abs(w - 2 * border - c.textWidth) > 0.05,
                  w - 2 * border < c.textWidth {
                w += gap + widths[column + span]
                span += 1
            }
            rows[rows.count - 1].append(.init(cell: i, span: span))
            column += span
        }
        return TableGrid(columnWidths: widths, rows: rows)
    }

    /// The row key InPage stores for a row starting at text position `start` (seen).
    public static func tableRowKey(rowStart: Int) -> Int32 { Int32(truncatingIfNeeded: -(2 * rowStart + 1)) }

    /// One cell's frame entry: its text height and width, its row key and an id (code-free: copied from samples).
    public static func tableCellFrame(textWidth: Double, textHeight: Double, rowKey: Int32, frameID: UInt32,
                                      template: FrameEntry? = nil) -> FrameEntry {
        var b = template?.body.count == 50 ? template!.body : [UInt8](repeating: 0, count: 50)
        b.putI32(Int32((textHeight * unitsPerPoint).rounded()), at: 0)
        b.putI32(Int32((textWidth * unitsPerPoint).rounded()), at: 4)
        b.putI32(rowKey, at: 16)
        b.put16(3, at: 24); b.put16(1, at: 26); b.put32(1, at: 28)
        b.put32(frameID, at: 32)
        if template == nil { b.put32(1000, at: 40) }
        return FrameEntry(height: UInt32((textHeight * unitsPerPoint).rounded()), ids: 0, body: b)
    }

    static var tableCellClose: FrameEntry {
        var b = [UInt8](repeating: 0, count: 50)
        b.put16(3, at: 24); b.put16(1, at: 26); b.put32(1, at: 28)
        b.put32(0xFFFF_FFFF, at: 32)
        return FrameEntry(height: 0, ids: 0x0001_0001, body: b)
    }

    /// Rewrites table `id`'s list A and B from its cells, in text order: (text width, text height, row start,
    /// lines; nil keeps the stored ones). Ends with the entry of height 2 and the one-unit closing line (seen).
    public mutating func setTableLayout(id: UInt32, cells: [(textWidth: Double, textHeight: Double, rowStart: Int, lines: [LineRecord])]) {
        guard let k = tableEntryIndex(id: id) else { return }
        let old = storedTableCells(k)
        var lists = text.stories[k].lists
        var nextID = (old.map(\.frameID).filter { $0 != 0xFFFF_FFFF }.max() ?? (text.stories[k].entry.u32(at: 24) + 1)) + 2
        var frames: [FrameEntry] = [], lines: [LineRecord] = []
        for (i, c) in cells.enumerated() {
            let id: UInt32
            if i < old.count { id = old[i].frameID } else { id = nextID; nextID += 2 }
            frames.append(Self.tableCellFrame(textWidth: c.textWidth, textHeight: c.textHeight,
                                              rowKey: Self.tableRowKey(rowStart: c.rowStart), frameID: id,
                                              template: i < old.count ? old[i].frame : nil))
            frames.append(Self.tableCellClose)
            lines += c.lines
        }
        frames.append(FrameEntry(height: 2, ids: 0x0001_0000, body: [UInt8](repeating: 0, count: 50)))
        lines.append(LineRecord(textLength: 2, height: 2, mark: 1, body: [UInt8](repeating: 0, count: 8)))
        lists.frames = frames
        lists.lines = lines
        text.stories[k].lists = lists
    }

    /// Adds a story table entry for a new table (36 bytes: id, column count, two list headers; seen).
    public mutating func addTableEntry(id: UInt32, columnWidths: [Double]) {
        var e = [UInt8](repeating: 0, count: 36)
        e.put32(id, at: 0)
        e.put16(UInt16(columnWidths.count), at: 4)
        let base = UInt32(0x100) + id * 4
        e.put32(base, at: 8); e.put16(50, at: 16); e.put16(8, at: 18); e.put32(10, at: 20)
        e.put32(base + 2, at: 24); e.put16(50, at: 28); e.put16(8, at: 30); e.put32(10, at: 32)
        let lists = LineLists(frames: [], framesEnd: (0, 0), lines: [], linesEnd: (0, 0, 0))
        text.stories.append(Story(entry: e, frames: columnWidths.map { w in
            var b = [UInt8](repeating: 0, count: 4); b.putI32(Int32((w * unitsPerPoint).rounded()), at: 0); return b
        }, lists: lists))
    }

    /// Sets the column widths of table `id`.
    public mutating func setTableColumns(id: UInt32, widths: [Double]) {
        guard let k = tableEntryIndex(id: id) else { return }
        text.stories[k].frames = widths.map { w in
            var b = [UInt8](repeating: 0, count: 4); b.putI32(Int32((w * unitsPerPoint).rounded()), at: 0); return b
        }
        text.stories[k].entry.put16(UInt16(widths.count), at: 4)
    }

    /// Before saving: every table's row keys follow the current text, and tables no text refers to are dropped
    /// (InPage drops them too). Cell frames are matched to the text's cells in order.
    public mutating func tidyTables() {
        let cells = textTableCells
        let ids = Set(cells.map(\.table))
        text.stories.removeAll { $0.entry.count >= 4 && !ids.contains($0.entry.u32(at: 0)) }
        for k in text.stories.indices {
            let id = text.stories[k].entry.u32(at: 0)
            let mine = cells.filter { $0.table == id }
            var stored = storedTableCells(k)
            guard stored.count == mine.count, !stored.isEmpty else { continue }
            // Rows: runs of equal keys; each row's key comes from its first cell's text position.
            var lastOld: Int32? = nil, rowStart = 0
            for i in stored.indices {
                if stored[i].rowKey != lastOld { rowStart = mine[i].range.lowerBound; lastOld = stored[i].rowKey }
                stored[i].frame.body.putI32(Self.tableRowKey(rowStart: rowStart), at: 16)
            }
            var lists = text.stories[k].lists
            var si = 0
            for fi in lists.frames.indices {
                let b = lists.frames[fi].body
                guard b.count >= 36, b.u32(at: 32) != 0xFFFF_FFFF, b.i32(at: 4) != 0 || b.i32(at: 16) != 0,
                      si < stored.count else { continue }
                lists.frames[fi] = stored[si].frame
                si += 1
            }
            text.stories[k].lists = lists
        }
    }

    /// A table id no table or cell uses yet (ids and cell ids share one counter in InPage).
    public var unusedTableID: UInt32 {
        let used = textTableCells.flatMap { [$0.table, $0.cell] } + text.stories.compactMap { $0.entry.count >= 4 ? $0.entry.u32(at: 0) : nil }
        return (used.max() ?? 0x10) + 1
    }
}
