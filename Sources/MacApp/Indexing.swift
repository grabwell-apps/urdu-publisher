import AppKit
import Composer
import InpFormat
import SwiftUI
import UniformTypeIdentifiers

/// Insert › Index Entry… (InPage's dialog 5353): the main entry (the selection to start with) and a sub entry; Mark
/// puts one field after the selection, Mark All one after every place the main entry occurs.
struct IndexEntrySheet: View {
    enum Action { case mark, markAll }
    let start: String
    let done: ((action: Action, main: String, sub: String)?) -> Void
    @State private var main: String
    @State private var sub = ""

    init(start: String, done: @escaping ((action: Action, main: String, sub: String)?) -> Void) {
        self.start = start; self.done = done
        _main = State(initialValue: start)
    }

    private var cleanMain: String { main.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Index Entry").font(.headline)
            Form {
                TextField("Main entry:", text: $main)
                TextField("Sub entry:", text: $sub)
            }
            .frame(width: 340)
            Text("Mark puts an index marker after the selected text; Mark All puts one after every place the main entry occurs. Markers take no room on the page.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Close") { done(nil) }.keyboardShortcut(.cancelAction)
                Button("Mark All") { done((.markAll, cleanMain, sub.trimmingCharacters(in: .whitespaces))) }.disabled(cleanMain.isEmpty)
                Button("Mark") { done((.mark, cleanMain, sub.trimmingCharacters(in: .whitespaces))) }
                    .keyboardShortcut(.defaultAction).disabled(cleanMain.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 400)
    }
}

extension PagesView {
    @objc func showIndexEntry(_ sender: Any?) {
        guard tool == .text, let doc = document, doc.canEditText else { NSSound.beep(); return }
        let range = selection
        let text = String(decoding: IndexEntries.masked(Array(units[range])).filter { $0 >= 0x20 && $0 != 0x200B }, as: UTF16.self)
        // After the selection, outside any field it ends in.
        var at = range.upperBound
        if let m = IndexEntries.marker(around: at, in: units) { at = m.range.upperBound }
        sheet { close in
            IndexEntrySheet(start: String(text.prefix(200)).trimmingCharacters(in: .whitespacesAndNewlines)) { a in
                close()
                guard let a else { return }
                switch a.action {
                case .mark: doc.markIndexEntry(main: a.main, sub: a.sub, at: at)
                case .markAll: doc.markAllIndexEntries(main: a.main, sub: a.sub)
                }
            }
        }
    }

    @objc func toggleIndexEntries(_ sender: Any?) { showIndexEntries.toggle() }

    @objc func generateIndex(_ sender: Any?) { document?.generateList(.index) }
    @objc func generateContents(_ sender: Any?) { document?.generateList(.contents) }

    /// Auto Index…: a text file of terms, one per line ("main" or "main:sub"), each marked everywhere, then the
    /// index made (InPage's help).
    @objc func showAutoIndex(_ sender: Any?) {
        guard let doc = document, doc.canEditText, let window else { NSSound.beep(); return }
        let panel = NSOpenPanel()
        panel.message = String(localized: "Choose a text file of index terms, one per line.")
        panel.allowedContentTypes = [.plainText, .text]
        panel.beginSheetModal(for: window) { r in
            guard r == .OK, let url = panel.url else { return }
            doc.autoIndex(url)
        }
    }

    func validateIndexItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(toggleIndexEntries(_:)) {
            item.title = showIndexEntries ? String(localized: "Hide Index Entries") : String(localized: "Show Index Entries")
            return true
        }
        return tool == .text && document?.canEditText == true && document?.file?.main.isUnicodeText == true
    }
}

extension InpDocument {
    func markIndexEntry(main entry: String, sub: String, at pos: Int) {
        var end = pos
        changeFile(actionName: String(localized: "Index Entry"), selection: { _ in end..<end }) { f, cal in
            end = try IndexEntries.mark(main: entry, sub: sub, after: pos, in: &f.main, calibration: cal).upperBound
        }
    }

    func markAllIndexEntries(main entry: String, sub: String) {
        var n = 0
        let sel = selection
        changeFile(actionName: String(localized: "Mark All"), selection: { _ in sel.lowerBound..<sel.lowerBound }) { f, cal in
            n = try IndexEntries.markAll(main: entry, sub: sub, in: &f.main, calibration: cal)
        }
        report(n == 1 ? String(localized: "One index marker was added.") : String(localized: "\(n) index markers were added."))
    }

    func autoIndex(_ url: URL) {
        guard let terms = (try? String(contentsOf: url, encoding: .utf8)) ?? (try? String(contentsOf: url, encoding: .utf16)) else {
            report(String(localized: "The file of index terms couldn't be read as text.")); return
        }
        var n = 0
        changeFile(actionName: String(localized: "Auto Index")) { f, cal in
            n = try IndexEntries.autoIndex(terms: terms, in: &f.main, calibration: cal)
        }
        NSLog("auto index: %d markers added", n)
        generateList(.index, askFirst: false)
    }

    private func report(_ text: String) {
        let a = NSAlert()
        a.messageText = text
        Alerts.run(a, for: windowForSheet) { _ in }
    }

    /// Generate Index and Table of Contents, in InPage's steps: a warning that the clipboard will be replaced;
    /// nothing to list; a list made before, which may be replaced in place; then the list on the clipboard.
    func generateList(_ kind: GeneratedList.Kind, askFirst: Bool = true) {
        guard let f = file, let window = windowForSheet else { return }
        if askFirst {
            let a = NSAlert()
            a.messageText = kind == .index ? String(localized: "Generate the index?") : String(localized: "Generate the table of contents?")
            a.informativeText = String(localized: "It will be copied to the clipboard, replacing what is there now.")
            a.addButton(withTitle: String(localized: "Continue"))
            a.addButton(withTitle: String(localized: "Cancel"))
            Alerts.run(a, for: window) { [weak self] r in
                if r == .alertFirstButtonReturn || r.rawValue == 1000 { self?.generateList(kind, askFirst: false) }
            }
            return
        }
        let r = PageRenderer(file: f)
        let entries = kind == .index ? GeneratedList.indexEntries(r) : GeneratedList.contentsEntries(r, main: f.main)
        NSLog("generate %@: %d entries", kind == .index ? "index" : "contents", entries.count)
        guard let clip = try? GeneratedList.clip(entries, kind: kind, from: f.main) else {
            report(kind == .index ? String(localized: "There are no index entries in this document.")
                                  : String(localized: "No paragraphs are marked for a table of contents."))
            return
        }
        let pb = PagesView.clipboard
        pb.clearContents()
        pb.declareTypes([PagesView.clipType, .string], owner: nil)
        if let data = try? JSONEncoder().encode(clip) { pb.setData(data, forType: PagesView.clipType) }
        pb.setString(clip.plainText, forType: .string)
        let done = kind == .index ? String(localized: "The index is ready and has been copied to the clipboard.")
                                  : String(localized: "The table of contents is ready and has been copied to the clipboard.")
        guard let old = GeneratedList.existing(kind, in: f.main) else { return report(done) }
        let a = NSAlert()
        a.messageText = kind == .index ? String(localized: "The document already has an index.")
                                       : String(localized: "The document already has a table of contents.")
        a.informativeText = String(localized: "Replace it with the new one? Either way, the new one is on the clipboard.")
        a.addButton(withTitle: String(localized: "Replace"))
        a.addButton(withTitle: String(localized: "Don't Replace"))
        Alerts.run(a, for: window) { [weak self] resp in
            guard let self, resp == .alertFirstButtonReturn || resp.rawValue == 1000 else { return }
            self.paste(clip, over: old)
            self.report(done)
        }
    }
}
