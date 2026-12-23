import AppKit
import Composer
import InpFormat
import SwiftUI

/// Format › Table Format… (InPage's dialog 5344): the selected cells' fill; the border of every cell of the table
/// (colour, style, width); the selected columns' width and the gap between columns; the table's indent, alignment
/// and cell order; and Split Table Row (stored; our composer keeps a row in one piece).
struct TableFormatDialog: View {
    typealias Colour = (name: String, rgb: (UInt8, UInt8, UInt8))
    let start: TableFormat
    let columnWidth: Double
    let colours: [Colour]
    let done: (TableEdit.FormatChange?) -> Void
    @State private var fill: Int
    @State private var borderColour: Int
    @State private var borderStyle: Int
    @State private var borderWidth: Double
    @State private var width: Double
    @State private var gap: Double
    @State private var indent: Double
    @State private var alignment: Int
    @State private var rightToLeft: Bool
    @State private var splitRows: Bool

    init(start: TableFormat, columnWidth: Double, colours: [Colour], done: @escaping (TableEdit.FormatChange?) -> Void) {
        self.start = start; self.columnWidth = columnWidth; self.colours = colours; self.done = done
        _fill = State(initialValue: start.fill)
        _borderColour = State(initialValue: start.borderColour)
        _borderStyle = State(initialValue: start.borderStyle)
        _borderWidth = State(initialValue: start.borderWidth)
        _width = State(initialValue: columnWidth)
        _gap = State(initialValue: start.gap)
        _indent = State(initialValue: start.indent)
        _alignment = State(initialValue: start.alignment)
        _rightToLeft = State(initialValue: start.rightToLeft)
        _splitRows = State(initialValue: start.splitRows)
    }

    var change: TableEdit.FormatChange {
        var c = TableEdit.FormatChange()
        if fill != start.fill { c.fill = fill }
        if borderColour != start.borderColour { c.borderColour = borderColour }
        if borderStyle != start.borderStyle { c.borderStyle = borderStyle }
        let bw = min(20, max(0.01, borderWidth))
        if abs(bw - start.borderWidth) > 0.001 { c.borderWidth = bw }
        let w = min(1440, max(2, width))
        if abs(w - columnWidth) > 0.001 { c.columnWidth = w }
        let g = min(1440, max(0, gap))
        if abs(g - start.gap) > 0.001 { c.gap = g }
        let i = min(1440, max(0, indent))
        if abs(i - start.indent) > 0.001 { c.indent = i }
        if alignment != start.alignment { c.alignment = alignment }
        if rightToLeft != start.rightToLeft { c.rightToLeft = rightToLeft }
        if splitRows != start.splitRows { c.splitRows = splitRows }
        return c
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Table Format").font(.headline)
            HStack(alignment: .top, spacing: 0) {
                Form {
                    Section("Selected cells") {
                        Picker("Fill colour", selection: $fill) { colourItems(includeNone: true, current: fill) }
                    }
                    Section("Border of every cell") {
                        Picker("Style", selection: $borderStyle) {
                            Text("None").tag(0)
                            ForEach(RulePainter.styles.filter { $0 != 0 }, id: \.self) { s in
                                Image(nsImage: RulePreview.image(style: s, width: 3, size: CGSize(width: 120, height: 12))).tag(s)
                            }
                            if borderStyle != 0 && !RulePainter.styles.contains(borderStyle) { Text("Style \(borderStyle)").tag(borderStyle) }
                        }
                        Group {
                            points("Width", $borderWidth)
                            Picker("Colour", selection: $borderColour) { colourItems(includeNone: false, current: borderColour) }
                        }
                        .disabled(borderStyle == 0)
                    }
                }
                Form {
                    Section("Columns") {
                        points("Selected columns' width", $width)
                        points("Gap between columns", $gap)
                    }
                    Section("Table") {
                        points("Indent", $indent)
                        Picker("Alignment", selection: $alignment) {
                            Text("Left").tag(0)
                            Text("Right").tag(1)
                            Text("Centred").tag(2)
                        }
                        Picker("Cell order", selection: $rightToLeft) {
                            Text("Right to left").tag(true)
                            Text("Left to right").tag(false)
                        }
                        Toggle("Split table rows", isOn: $splitRows)
                    }
                }
            }
            .formStyle(.grouped)
            .frame(height: ScreenFit.height(410))   // each side scrolls if its rows ever outgrow this
            Text("Cell order sets which side the first column is on, and so where Tab goes next.")
                .font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel") { done(nil) }.keyboardShortcut(.cancelAction)
                Button("OK") { done(change) }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 780)
    }

    private func points(_ label: LocalizedStringKey, _ value: Binding<Double>) -> some View {
        LabeledContent(label) {
            HStack(spacing: 4) {
                TextField("", value: value, format: .number.precision(.fractionLength(0...2))).labelsHidden().frame(width: 70)
                Text("pt").foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private func colourItems(includeNone: Bool, current: Int) -> some View {
        ForEach(colours.indices.filter { (includeNone || $0 > 0) && !colours[$0].name.isEmpty }, id: \.self) { i in
            Text(colours[i].name).tag(i)
        }
        if !colours.indices.contains(current) || colours[current].name.isEmpty { Text("Colour \(current)").tag(current) }
    }
}

/// Format › Table Layout… (InPage's dialog 5345): insert a row or column before or after the selection's,
/// delete the selected rows or columns, merge the selected cells of each row, or split merged cells again.
struct TableLayoutDialog: View {
    enum Action: Int { case insert, delete, merge, split }
    struct Answer: Equatable { var action: Action; var columns: Bool; var after: Bool }
    let canSplit: Bool
    let done: (Answer?) -> Void
    @State private var action = Action.insert
    @State private var columns = false
    @State private var after = true

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Table Layout").font(.headline)
            Form {
                Picker("Action:", selection: $action) {
                    Text("Insert").tag(Action.insert)
                    Text("Delete").tag(Action.delete)
                    Text("Merge selection").tag(Action.merge)
                    Text("Split selection").tag(Action.split).disabled(!canSplit)
                }
                .pickerStyle(.radioGroup)
                Picker("Of:", selection: $columns) {
                    Text("Row").tag(false)
                    Text("Column").tag(true)
                }
                .pickerStyle(.segmented).fixedSize()
                .disabled(action == .merge || action == .split)
                Picker("Where:", selection: $after) {
                    Text("Before").tag(false)
                    Text("After").tag(true)
                }
                .pickerStyle(.segmented).fixedSize()
                .disabled(action != .insert)
            }
            Text(note).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel") { done(nil) }.keyboardShortcut(.cancelAction)
                Button("OK") { done(Answer(action: action, columns: columns, after: after)) }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 380)
    }

    private var note: String {
        switch action {
        case .insert: return String(localized: "A new row or column beside the one holding the selection.")
        case .delete: return String(localized: "Deletes every row or column the selection touches.")
        case .merge: return String(localized: "The selected cells of each row become one cell. Cells of different rows aren't merged.")
        case .split: return String(localized: "Merged cells in the selection go back to one cell per column.")
        }
    }
}

extension PagesView {
    /// The table holding the selection, when the whole selection lies in it.
    var selectedTable: TableEdit.Context? {
        guard let main = document?.file?.main, let t = TableEdit.context(at: selection.lowerBound, in: main),
              selection.upperBound <= t.range.upperBound else { return nil }
        return t
    }

    @objc func showTableFormat(_ sender: Any?) {
        guard let doc = document, doc.canEditText, let t = selectedTable, let main = doc.file?.main else { NSSound.beep(); return }
        let range = selection
        let ks = t.cells(touching: range)
        let fill = FormatResolver(main).runs.first { $0.range.contains(t.cells[ks.first ?? 0].range.lowerBound) }?.para.table
        var start = t.format
        start.fill = fill?.fill ?? 0
        let col = t.columns(of: ks).first.map { t.grid.columnWidths[$0] } ?? t.grid.columnWidths.first ?? 72
        sheet { close in
            TableFormatDialog(start: start, columnWidth: col, colours: main.colourList) { c in
                if let c, c != TableEdit.FormatChange() { doc.formatTable(c, selection: range) }
                close()
            }
        }
    }

    @objc func showTableLayout(_ sender: Any?) {
        guard let doc = document, doc.canEditText, let t = selectedTable else { NSSound.beep(); return }
        let range = selection
        let canSplit = t.cells(touching: range).contains { k in t.grid.place(ofCell: k).map { t.grid.rows[$0.row][$0.slot].span > 1 } ?? false }
        sheet { close in
            TableLayoutDialog(canSplit: canSplit) { a in
                close()
                if let a { doc.changeTableLayout(a, table: t.id, selection: range) }
            }
        }
    }

    /// Insert › Split Table; over merged cells, Split Selection.
    @objc func splitTable(_ sender: Any?) {
        guard let doc = document, doc.canEditText, let t = selectedTable else { NSSound.beep(); return }
        if splitsSelection(t) {
            doc.changeTableLayout(.init(action: .split, columns: false, after: false), table: t.id, selection: selection)
        } else {
            doc.splitTable(t.id)
        }
    }

    func splitsSelection(_ t: TableEdit.Context) -> Bool {
        !selection.isEmpty && t.cells(touching: selection).contains { k in
            t.grid.place(ofCell: k).map { t.grid.rows[$0.row][$0.slot].span > 1 } ?? false
        }
    }

    func validateTableItem(_ item: NSMenuItem) -> Bool {
        let t = tool == .text && document?.canEditText == true ? selectedTable : nil
        if item.action == #selector(splitTable(_:)) {
            item.title = t.map(splitsSelection) == true ? String(localized: "Split Selection") : String(localized: "Split Table")
        }
        return t != nil
    }
}

extension InpDocument {
    func formatTable(_ change: TableEdit.FormatChange, selection range: Range<Int>) {
        changeFile(actionName: String(localized: "Table Format")) { f, cal in
            try TableEdit.format(change, selection: range, in: &f.main, calibration: cal)
        }
    }

    func changeTableLayout(_ a: TableLayoutDialog.Answer, table id: UInt32, selection range: Range<Int>) {
        guard let t = file.flatMap({ TableEdit.context(id, in: $0.main) }) else { NSSound.beep(); return }
        let ks = t.cells(touching: range)
        let name: String
        switch a.action {
        case .insert: name = a.columns ? String(localized: "Insert Column") : String(localized: "Insert Row")
        case .delete: name = a.columns ? String(localized: "Delete Columns") : String(localized: "Delete Rows")
        case .merge: name = String(localized: "Merge Cells")
        case .split: name = String(localized: "Split Cells")
        }
        var caret = range.lowerBound
        changeFile(actionName: name, selection: { _ in caret..<caret }) { f, cal in
            switch (a.action, a.columns) {
            case (.insert, false):
                let rows = t.rows(of: ks)
                caret = try TableEdit.insertRow(table: id, row: (a.after ? rows.last : rows.first) ?? 0, after: a.after,
                                                in: &f.main, calibration: cal)
            case (.insert, true):
                let cols = t.columns(of: ks)
                try TableEdit.insertColumn(table: id, column: (a.after ? cols.last : cols.first) ?? 0, after: a.after,
                                           in: &f.main, calibration: cal)
            case (.delete, false):
                caret = t.range.lowerBound
                try TableEdit.deleteRows(table: id, rows: t.rows(of: ks), in: &f.main, calibration: cal)
            case (.delete, true):
                caret = t.range.lowerBound
                try TableEdit.deleteColumns(table: id, columns: t.columns(of: ks), in: &f.main, calibration: cal)
            case (.merge, _):
                try TableEdit.mergeCells(table: id, touching: range, in: &f.main, calibration: cal)
            case (.split, _):
                try TableEdit.splitCells(table: id, touching: range, in: &f.main, calibration: cal)
            }
            caret = min(caret, f.main.textUnits.count)
        }
    }

    func splitTable(_ id: UInt32) {
        var at = selection.lowerBound
        changeFile(actionName: String(localized: "Split Table"), selection: { _ in at..<at }) { f, cal in
            at = try TableEdit.splitTable(table: id, in: &f.main, calibration: cal)
        }
    }
}
