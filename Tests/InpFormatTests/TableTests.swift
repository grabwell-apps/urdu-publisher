import Foundation
import Testing
@testable import Composer
@testable import InpFormat

/// Tables: reading the stored shape, composing rows, keeping the stored lists in step.
@Suite struct TableTests {
    static func storedRows(_ main: MainPart) -> [StoredLine] {
        main.storedStories.flatMap { $0.frames.flatMap(\.lines) }
            .filter { !$0.segments.isEmpty && $0.segments.allSatisfy { $0.kind == 0x7F87 } }
    }

    @Test func readingTheSamples() throws {
        guard let url = Samples.named("lite-sample-1.inp") else { return }
        let main = try ComposerTests.load(url).main
        let cells = main.textTableCells
        #expect(cells.count == 17 && Set(cells.map(\.table)) == [40, 57])
        let grid = try #require(main.tableGrid(id: 40))
        #expect(grid.columnWidths.count == 3 && abs(grid.columnWidths[1] - 14.4) < 0.001)
        // The title row is one cell across all three columns; then five rows of three.
        #expect(grid.rows.map(\.count) == [1, 3, 3, 3, 3, 3] && grid.rows[0][0].span == 3)
        // The single-cell table holds two paragraphs.
        #expect(cells.last?.range == 2005..<2047)
        let f = FormatResolver(main).runs.first { $0.range.contains(1776) }!.para.table
        #expect(f.table == 40 && f.cell == 41 && f.alignment == 2 && f.borderStyle == 0 && f.inset == 0)
    }

    /// Composing the tables afresh puts every cell box where InPage stored it, with the same text widths, and the
    /// tables' own lists keep their shape (cells, rows and closing entries).
    @Test func composingRowsMatchesTheStoredBoxes() throws {
        for name in ["lite-sample-2.inp", "lite-sample-1.inp"] {
            guard let url = Samples.named(name) else { continue }
            let file = try ComposerTests.load(url)
            var main = file.main
            let calib = Calibration.learn(main: main, measurer: TextMeasurer(main, FormatResolver(main)))
            let before = Self.storedRows(main)
            let oldCells = main.text.stories.indices.map { main.storedTableCells($0) }
            for story in main.storyIndexes.reversed() where !story.textRange.isEmpty {
                StoryComposer().recompose(&main, story: story, from: story.textRange.lowerBound,
                                          to: story.textRange.upperBound, calibration: calib)
            }
            let after = Self.storedRows(main)
            #expect(before.count == after.count, "\(name) rows")
            for (a, b) in zip(before, after) {
                #expect(a.textStart == b.textStart && a.textLength == b.textLength)
                #expect(a.segments.count == b.segments.count, "\(name) row at \(a.textStart)")
                // Our rows may be a little taller and so go on in another column: positions are compared in
                // columns of the same width, widths always.
                for (s, t) in zip(a.segments, b.segments) {
                    #expect(abs((s.right - s.left) - (t.right - t.left)) < 0.02)
                    guard abs(a.available - b.available) < 0.01 else { continue }
                    #expect(abs(s.left - t.left) < 0.02 && abs(s.right - t.right) < 0.02,
                            "\(name) row \(a.textStart): \(s.left)-\(s.right) vs \(t.left)-\(t.right)")
                }
            }
            for k in main.text.stories.indices {
                let cells = main.storedTableCells(k)
                #expect(cells.count == oldCells[k].count)
                for (o, n) in zip(oldCells[k], cells) {
                    #expect(abs(o.textWidth - n.textWidth) < 0.02, "\(name) cell width \(o.textWidth) vs \(n.textWidth)")
                    #expect(o.rowKey == n.rowKey && o.frameID == n.frameID)
                    let lineHeights = n.lines.reduce(0.0) { $0 + points($1.height) }
                    #expect(abs(lineHeights - n.textHeight) < 0.01)
                }
                #expect(main.text.stories[k].lists.frames.count == 2 * cells.count + 1)
            }
            // What we write reads back the same.
            var f2 = file; f2.main = main
            let bytes = try f2.bytes()
            let back = try InpFile(bytes: bytes).main
            #expect(back.textTableCells == main.textTableCells)
            #expect(back.text.stories == main.text.stories)
        }
    }

    /// Before saving, row keys follow the text and unused tables are dropped (InPage does both).
    @Test func tidyingKeysAndUnusedTables() throws {
        guard let url = Samples.named("lite-sample-2.inp") else { return }
        var main = try ComposerTests.load(url).main
        let keys = main.storedTableCells(0).map(\.rowKey)
        #expect(keys.first == MainPart.tableRowKey(rowStart: 86) && keys.last == MainPart.tableRowKey(rowStart: 96))
        try main.replaceText(0..<0, with: Array("ab".utf16))
        main.tidyTables()
        #expect(main.storedTableCells(0).map(\.rowKey).first == MainPart.tableRowKey(rowStart: 88))
        // No text refers to a table any more: its entry goes.
        main.text.runs = main.text.runs.map { r in
            var r = r; r.records = .parsed(r.records.records.filter { $0.code != 0x7FE0 }); return r
        }
        main.tidyTables()
        #expect(main.text.stories.isEmpty)
    }

    static func setUp(_ name: String) throws -> (MainPart, Calibration)? {
        guard let url = Samples.named(name) else { return nil }
        let main = try ComposerTests.load(url).main
        return (main, Calibration.learn(main: main, measurer: TextMeasurer(main, FormatResolver(main))))
    }

    /// Insert › Table: a caret inside a paragraph splits it; rows × columns empty cells, equal Auto columns,
    /// right to left and aligned right in an Urdu paragraph; one row line per row.
    @Test func insertingATable() throws {
        guard var (main, cal) = try Self.setUp("two-page-native.inp") else { return }
        let n0 = main.textUnits.count
        let first = try TableEdit.insert(rows: 2, columns: 3, columnWidth: nil, at: 5, in: &main, calibration: cal)
        #expect(first == 6 && main.textUnits.count == n0 + 7)
        let cells = main.textTableCells
        #expect(cells.count == 6 && cells.allSatisfy { $0.range.count == 1 })
        let id = cells[0].table
        #expect(Set(cells.map(\.cell)).count == 6 && !cells.contains { $0.cell == id })
        let grid = try #require(main.tableGrid(id: id))
        #expect(grid.rows.map(\.count) == [3, 3])
        let frame = TableEdit.frameWidth(at: 0, in: main)
        #expect(abs(grid.totalWidth(gap: 4) - frame) < 0.5)     // the file's Normal style has a 4pt gap
        let f = FormatResolver(main).runs.first { $0.range.contains(6) }!.para.table
        #expect(f.rightToLeft && f.alignment == 1)
        let rows = Self.storedRows(main)
        #expect(rows.count == 2 && rows.allSatisfy { $0.segments.count == 3 })
        // The first cell is on the right.
        #expect(abs((rows[0].segments.map(\.right).max() ?? 0) - frame) < 0.5)
        // Saved and read back, the table is the same.
        let back = try MainPart(bytes: main.bytes())
        #expect(back.textTableCells == cells && back.tableGrid(id: id) == grid)
        // Inside a table the command is Table To Text instead.
        #expect(throws: TableError.insideTable) { try TableEdit.insert(rows: 1, columns: 1, columnWidth: nil, at: 6, in: &main, calibration: cal) }
    }

    /// Text To Table by tabs and back again.
    @Test func textToTableAndBack() throws {
        guard var (main, cal) = try Self.setUp("two-page-native.inp") else { return }
        try main.replaceText(0..<0, with: Array("a\tb\tc\rd\te\r".utf16))
        StoryComposer.composeAll(&main, calibration: cal)
        let range = try TableEdit.textToTable(0..<8, byTabs: true, in: &main, calibration: cal)
        let cells = main.textTableCells
        #expect(cells.count == 6 && range == 0..<11)
        #expect(String(decoding: main.textUnits[0..<11], as: UTF16.self) == "a\rb\rc\rd\re\r\r")
        #expect(main.tableGrid(id: cells[0].table)?.rows.map(\.count) == [3, 3])
        // Again over the table: refused.
        #expect(throws: TableError.containsCells) { try TableEdit.textToTable(0..<2, byTabs: true, in: &main, calibration: cal) }
        let text = try TableEdit.tableToText(cells[0].table, byTabs: true, in: &main, calibration: cal)
        #expect(text == 0..<11 && main.textTableCells.isEmpty && main.text.stories.isEmpty)
        #expect(String(decoding: main.textUnits[0..<11], as: UTF16.self) == "a\tb\tc\rd\te\t\r")
        // By paragraphs: one column.
        let r2 = try TableEdit.textToTable(0..<11, byTabs: false, in: &main, calibration: cal)
        #expect(main.textTableCells.count == 2 && main.tableGrid(id: main.textTableCells[0].table)?.columnWidths.count == 1)
        #expect(r2 == 0..<11)
    }

    /// Table Layout, Split and Table Format keep the text, the grid and the row lines in step.
    @Test func layoutCommands() throws {
        guard var (main, cal) = try Self.setUp("two-page-native.inp") else { return }
        let pos = try TableEdit.insert(rows: 2, columns: 3, columnWidth: 60, at: 40, in: &main, calibration: cal)
        let id = try #require(TableEdit.table(at: pos, in: main))
        func shape() -> [[Int]] { TableEdit.context(id, in: main).map { $0.grid.rows.map { $0.map(\.span) } } ?? [] }
        func consistent() -> Bool {
            guard let t = TableEdit.context(id, in: main) else { return false }
            return Self.storedRows(main).filter { t.range.contains($0.textStart) }.count == t.grid.rows.count
        }
        try TableEdit.insertRow(table: id, row: 0, after: true, in: &main, calibration: cal)
        #expect(shape() == [[1, 1, 1], [1, 1, 1], [1, 1, 1]] && consistent())
        try TableEdit.insertColumn(table: id, column: 2, after: true, in: &main, calibration: cal)
        #expect(shape() == [[1, 1, 1, 1], [1, 1, 1, 1], [1, 1, 1, 1]] && consistent())
        #expect(TableEdit.context(id, in: main)?.grid.columnWidths == [60, 60, 60, 60])
        // Type into the first two cells, then merge them: one cell spanning two columns with both paragraphs.
        try main.replaceText(pos..<pos, with: Array("x".utf16))
        try main.replaceText((pos + 2)..<(pos + 2), with: Array("y".utf16))
        try TableEdit.mergeCells(table: id, touching: pos..<(pos + 3), in: &main, calibration: cal)
        #expect(shape() == [[2, 1, 1], [1, 1, 1, 1], [1, 1, 1, 1]] && consistent())
        #expect(main.textTableCells.filter { $0.table == id }[0].range == pos..<(pos + 4))
        // Every row line still has one segment per column, the merged cell leaving a zero-width one.
        let t = try #require(TableEdit.context(id, in: main))
        let rows = Self.storedRows(main).filter { t.range.contains($0.textStart) }
        #expect(rows.allSatisfy { $0.segments.count == 4 } && rows[0].segments.filter { $0.right - $0.left < 0.01 }.count == 1)
        try TableEdit.splitCells(table: id, touching: pos..<pos, in: &main, calibration: cal)
        #expect(shape() == [[1, 1, 1, 1], [1, 1, 1, 1], [1, 1, 1, 1]] && consistent())
        try TableEdit.deleteColumns(table: id, columns: [0, 1], in: &main, calibration: cal)
        #expect(shape() == [[1, 1], [1, 1], [1, 1]] && consistent())
        try TableEdit.deleteRows(table: id, rows: [1], in: &main, calibration: cal)
        #expect(shape() == [[1, 1], [1, 1]] && consistent())
        // Table Format: borders on every cell, a fill on the selected one, a column width.
        var change = TableEdit.FormatChange()
        change.borderStyle = 1; change.borderWidth = 0.5; change.fill = 3; change.columnWidth = 50; change.alignment = 2
        let first = main.textTableCells.filter { $0.table == id }[0].range.lowerBound
        try TableEdit.format(change, selection: first..<first, in: &main, calibration: cal)
        let runs = FormatResolver(main).runs
        let cells = main.textTableCells.filter { $0.table == id }
        let f0 = runs.first { $0.range.contains(cells[0].range.lowerBound) }!.para.table
        let f1 = runs.first { $0.range.contains(cells[1].range.lowerBound) }!.para.table
        #expect(f0.fill == 3 && f1.fill == 0 && f1.borderStyle == 1 && f1.inset == 0.5 && f0.alignment == 2)
        #expect(TableEdit.context(id, in: main)?.grid.columnWidths == [50, 60] && consistent())
        // Cells are composed 1pt narrower than their boxes now.
        let k = try #require(main.tableEntryIndex(id: id))
        #expect(abs(main.storedTableCells(k)[0].textWidth - 49) < 0.01)
        // Split Table: an empty paragraph before the table, not in it.
        let start = try TableEdit.splitTable(table: id, in: &main, calibration: cal)
        #expect(main.textUnits[start] == 0x0D && TableEdit.table(at: start, in: main) == nil && consistent())
        // Deleting over two cells clears them and keeps both.
        let c2 = main.textTableCells.filter { $0.table == id }
        try main.replaceText(c2[1].range.lowerBound..<c2[1].range.lowerBound, with: Array("abc".utf16))
        let c3 = main.textTableCells.filter { $0.table == id }
        try TableEdit.clearCells(c3[0].range.lowerBound..<(c3[1].range.lowerBound + 2), in: &main, calibration: cal)
        let c4 = main.textTableCells.filter { $0.table == id }
        #expect(c4.count == c3.count && c4[1].range.count == 2 && consistent())
        // All of it reads back from a saved file.
        let back = try MainPart(bytes: main.bytes())
        #expect(back.textTableCells == main.textTableCells && back.tableGrid(id: id) == main.tableGrid(id: id))
    }

    /// Typing in tables: what an edit may do, Tab's cells, and pasting into and out of cells.
    @Test func typingInTables() throws {
        guard var (main, cal) = try Self.setUp("two-page-native.inp") else { return }
        let pos = try TableEdit.insert(rows: 2, columns: 2, columnWidth: 60, at: 40, in: &main, calibration: cal)
        try StoryComposer().edit(&main, replacing: pos..<pos, with: Array("ab".utf16), calibration: cal)
        // Typing at a cell's start keeps it a cell.
        #expect(main.textTableCells.first { $0.range.lowerBound == pos }?.range == pos..<(pos + 3))
        let c = main.textTableCells.filter { $0.range.lowerBound >= pos }.map(\.range)
        #expect(c.count == 4)
        #expect(TableEdit.rule(replacing: (pos)..<(pos + 2), in: main) == .allowed)          // text in one cell
        #expect(TableEdit.rule(replacing: (pos + 1)..<(pos + 3), in: main) == .refused)      // its closing mark
        #expect(TableEdit.rule(replacing: (pos + 1)..<(pos + 4), in: main) == .clearCells)   // two cells
        #expect(TableEdit.rule(replacing: (pos - 1)..<pos, in: main) == .refused)            // the mark before it
        #expect(TableEdit.rule(replacing: (pos - 1)..<(pos + 1), in: main) == .refused)      // across its edge
        #expect(TableEdit.rule(replacing: (pos - 1)..<c[3].upperBound, in: main) == .allowed) // the whole table
        #expect(TableEdit.neighbourCell(of: pos + 1, forward: true, in: main) == c[1].lowerBound..<(c[1].upperBound - 1))
        #expect(TableEdit.neighbourCell(of: pos + 1, forward: false, in: main) == nil)
        #expect(TableEdit.neighbourCell(of: c[3].lowerBound, forward: true, in: main) == nil)
        #expect(TableEdit.row(at: c[3].lowerBound, in: main)?.row == 1)
        // Text pasted into a cell stays in it, two paragraphs too; copied cells are refused there (InPage's message
        // 7438) and come in as plain paragraphs outside a table.
        let clip = main.textClip(pos..<(pos + 4))
        #expect(TableEdit.holdsCells(clip))
        #expect(throws: TableError.pasteCells) { try Formatter.paste(clip, over: c[2].lowerBound..<c[2].lowerBound, in: &main, calibration: cal) }
        try main.replaceText(0..<0, with: Array("p\rq\r".utf16))
        StoryComposer.composeAll(&main, calibration: cal)
        let plain = main.textClip(0..<4)
        let c2 = main.textTableCells.map(\.range)
        try Formatter.paste(plain, over: c2[2].lowerBound..<c2[2].lowerBound, in: &main, calibration: cal)
        let cells = main.textTableCells
        #expect(cells.count == 4 && cells[2].range.count == 5)
        try Formatter.paste(clip, over: 0..<0, in: &main, calibration: cal)
        #expect(main.textTableCells.count == 4 && main.textTableCells.allSatisfy { $0.range.lowerBound > 4 })
    }
}
