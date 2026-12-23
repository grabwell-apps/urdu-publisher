import AppKit
import Composer
import InpFormat
import SwiftUI

/// Tables. One Insert command does three things, as in InPage: Table… at a caret, Text To Table… over selected
/// text, and Table To Text… inside a table (its menu title follows the selection).
enum TableCommand {
    case insert, textToTable, tableToText(UInt32)
}

/// Insert › Table: rows, columns and a column width (Auto shares the column out).
struct InsertTableSheet: View {
    let done: ((rows: Int, columns: Int, width: Double?)?) -> Void
    @State private var rows = 2
    @State private var columns = 2
    @State private var auto = true
    @State private var width = 72.0

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Insert Table").font(.headline)
            Form {
                Stepper(value: $rows, in: 1...TableEdit.maxRows) {
                    LabeledContent("Rows:") { TextField("", value: $rows, format: .number).frame(width: 70) }
                }
                Stepper(value: $columns, in: 1...TableEdit.maxColumns) {
                    LabeledContent("Columns:") { TextField("", value: $columns, format: .number).frame(width: 70) }
                }
                LabeledContent("Column width:") {
                    HStack {
                        Toggle("Auto", isOn: $auto).fixedSize()
                        TextField("", value: $width, format: .number.precision(.fractionLength(0...2))).frame(width: 70)
                            .disabled(auto)
                        Text("pt").foregroundStyle(.secondary)
                    }
                }
            }
            Text(auto ? "Auto: the column's width shared out between the columns." : "From 18 to 1,440 points.")
                .font(.callout).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancel") { done(nil) }.keyboardShortcut(.cancelAction)
                Button("OK") {
                    done((min(TableEdit.maxRows, max(1, rows)), min(TableEdit.maxColumns, max(1, columns)),
                          auto ? nil : min(TableEdit.columnWidths.upperBound, max(TableEdit.columnWidths.lowerBound, width))))
                }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 360)
    }
}

/// Text To Table (convert from) and Table To Text (convert to): tabs or paragraphs.
struct ConvertTableSheet: View {
    let toText: Bool
    let done: (Bool?) -> Void
    @State private var byTabs = true

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(toText ? "Table To Text" : "Text To Table").font(.headline)
            Picker(toText ? "Convert to:" : "Convert from:", selection: $byTabs) {
                Text("Tabs").tag(true)
                Text("Paragraphs").tag(false)
            }
            .pickerStyle(.radioGroup)
            Text(toText ? (byTabs ? "Each row becomes one paragraph, its cells joined by tabs." : "Each cell becomes a paragraph.")
                        : (byTabs ? "Each paragraph becomes a row; tabs separate its cells." : "Each paragraph becomes a cell of one column."))
                .font(.callout).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancel") { done(nil) }.keyboardShortcut(.cancelAction)
                Button("OK") { done(byTabs) }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 360)
    }
}

extension PagesView {
    /// What Insert › Table does here.
    var tableCommand: TableCommand {
        guard let main = document?.file?.main else { return .insert }
        if let id = TableEdit.table(at: selection.lowerBound, in: main) { return .tableToText(id) }
        return selection.isEmpty ? .insert : .textToTable
    }

    @objc func showTable(_ sender: Any?) {
        guard tool == .text, let window, let doc = document, doc.canEditText else { NSSound.beep(); return }
        let command = tableCommand
        let range = selection
        var sheet: NSWindow?
        let view: AnyView
        switch command {
        case .insert:
            view = AnyView(InsertTableSheet { [weak self] answer in
                if let sheet { window.endSheet(sheet) }
                guard let answer, let self else { return }
                self.document?.insertTable(rows: answer.rows, columns: answer.columns, width: answer.width, at: range.lowerBound)
            })
        case .textToTable:
            view = AnyView(ConvertTableSheet(toText: false) { [weak self] byTabs in
                if let sheet { window.endSheet(sheet) }
                guard let byTabs, let self else { return }
                self.document?.textToTable(range, byTabs: byTabs)
            })
        case .tableToText(let id):
            view = AnyView(ConvertTableSheet(toText: true) { [weak self] byTabs in
                if let sheet { window.endSheet(sheet) }
                guard let byTabs, let self else { return }
                self.document?.tableToText(id, byTabs: byTabs)
            })
        }
        sheet = NSWindow(contentViewController: NSHostingController(rootView: view))
        window.beginSheet(sheet!)
    }

    func validateShowTable(_ item: NSMenuItem) -> Bool {
        switch tableCommand {
        case .insert: item.title = String(localized: "Table…")
        case .textToTable: item.title = String(localized: "Text To Table…")
        case .tableToText: item.title = String(localized: "Table To Text…")
        }
        return tool == .text && document?.canEditText == true
    }
}

extension InpDocument {
    func insertTable(rows: Int, columns: Int, width: Double?, at caret: Int) {
        var first = caret
        changeFile(actionName: String(localized: "Insert Table"), selection: { _ in first..<first }) { f, cal in
            first = try TableEdit.insert(rows: rows, columns: columns, columnWidth: width, at: caret, in: &f.main, calibration: cal)
        }
    }

    func textToTable(_ range: Range<Int>, byTabs: Bool) {
        var made = range
        let ok = changeFile(actionName: String(localized: "Text To Table"), quiet: true, selection: { _ in made }) { f, cal in
            made = try TableEdit.textToTable(range, byTabs: byTabs, in: &f.main, calibration: cal)
        }
        if !ok, let main = file?.main, main.textTableCells.contains(where: { $0.range.overlaps(range) }) {
            let a = NSAlert()
            a.messageText = String(localized: "Can't make a table from this text")
            a.informativeText = String(localized: "The selected text already holds table cells.")
            Alerts.run(a, for: windowForSheet) { _ in }
        } else if !ok { NSSound.beep() }
    }

    /// Delete or typing over several cells: their text goes, the cells stay; new text goes in the first cell.
    func clearCells(_ range: Range<Int>, typing new: [UInt16], actionName: String) {
        var end = range.lowerBound
        changeFile(actionName: actionName, selection: { _ in end..<end }) { f, cal in
            end = try TableEdit.clearCells(range, in: &f.main, calibration: cal)
            if !new.isEmpty {
                try StoryComposer().edit(&f.main, replacing: end..<end, with: new, calibration: cal)
                end += new.count
            }
        }
    }

    /// Tab in a table's last cell (and Table Layout › Row › Insert): a new row; the caret goes into its first cell.
    func insertTableRow(table id: UInt32, row: Int, after: Bool) {
        var at = selection.lowerBound
        changeFile(actionName: String(localized: "Insert Row"), selection: { _ in at..<at }) { f, cal in
            at = try TableEdit.insertRow(table: id, row: row, after: after, in: &f.main, calibration: cal)
        }
    }

    func tableToText(_ id: UInt32, byTabs: Bool) {
        var made = 0..<0
        changeFile(actionName: String(localized: "Table To Text"), selection: { _ in made.lowerBound..<made.lowerBound }) { f, cal in
            made = try TableEdit.tableToText(id, byTabs: byTabs, in: &f.main, calibration: cal)
        }
    }
}

extension PagesView {
    /// For headless checks: a dialog drawn off screen and saved beside the snapshot as <snapshot>-<suffix>.png.
    func debugPicture(_ root: AnyView, suffix: String) {
        let host = NSHostingView(rootView: root)
        let win = NSWindow(contentRect: CGRect(x: -3000, y: 0, width: 10, height: 10), styleMask: [.titled], backing: .buffered, defer: false)
        win.isReleasedWhenClosed = false
        win.contentView = host
        win.setContentSize(host.fittingSize)
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        win.displayIfNeeded()
        if let path = UserDefaults.standard.string(forKey: "SnapshotTo"), let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
            host.cacheDisplay(in: host.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path.replacingOccurrences(of: ".png", with: "-\(suffix).png")))
        }
    }
}
