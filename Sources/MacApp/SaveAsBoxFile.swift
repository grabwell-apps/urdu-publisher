import AppKit
import Composer
import UniformTypeIdentifiers

/// File › Save as Box File…: for each page, "<name>N.tif" (the page at 300 dpi) and "<name>N.box" (its words or
/// characters with their boxes), as InPage names them ("%d.box" in place of ".box").
extension InpDocument {
    @IBAction func saveAsBoxFile(_ sender: Any?) {
        guard let renderer, let window = windowForSheet else { NSSound.beep(); return }
        let panel = NSSavePanel()
        panel.title = String(localized: "Save as Box File")
        panel.allowedContentTypes = [UTType(filenameExtension: "box") ?? .plainText]
        panel.nameFieldStringValue = baseName + ".box"
        panel.message = String(localized: "Each page is saved as a picture with a box file listing where its text is, for training text recognition.")
        let characters = NSButton(checkboxWithTitle: String(localized: "Box at Character Level"), target: nil, action: nil)
        characters.state = UserDefaults.standard.bool(forKey: "BoxFileCharacters") ? .on : .off
        let from = NSTextField(string: ""), to = NSTextField(string: "")
        from.placeholderString = "1"; to.placeholderString = "\(renderer.pages.count)"
        for f in [from, to] { f.widthAnchor.constraint(equalToConstant: 56).isActive = true }
        let row = NSStackView(views: [characters, NSTextField(labelWithString: String(localized: "Pages from")), from,
                                      NSTextField(labelWithString: String(localized: "to")), to])
        row.edgeInsets = NSEdgeInsets(top: 8, left: 16, bottom: 8, right: 16)
        panel.accessoryView = row
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            UserDefaults.standard.set(characters.state == .on, forKey: "BoxFileCharacters")
            let a = max(1, Int(from.stringValue) ?? 1), b = min(renderer.pages.count, Int(to.stringValue) ?? renderer.pages.count)
            self.writeBoxFiles(to: url, pages: a...max(a, b), characters: characters.state == .on)
        }
    }

    /// Writes the pictures and box files; returns how many boxes were written.
    @discardableResult
    func writeBoxFiles(to url: URL, pages: ClosedRange<Int>, characters: Bool) -> Int {
        guard let renderer else { return 0 }
        let busy = pages.count > 1 ? BusyPanel.show(String(localized: "Saving box files…"), over: windowForSheet) : nil
        defer { if let busy { busy.parent?.removeChildWindow(busy); busy.close() } }
        let folder = url.deletingLastPathComponent()
        let base = url.deletingPathExtension().lastPathComponent
        var boxes = 0
        do {
            for n in pages where n >= 1 && n <= renderer.pages.count {
                guard let pic = BoxFile.picture(renderer, page: n - 1), let tiff = BoxFile.tiff(pic) else {
                    throw CocoaError(.fileWriteUnknown)
                }
                let lines = BoxFile.lines(renderer, page: n - 1, picture: pic, characters: characters)
                try tiff.write(to: folder.appendingPathComponent("\(base)\(n).tif"), options: .atomic)
                try Data(lines.map { $0 + "\n" }.joined().utf8).write(to: folder.appendingPathComponent("\(base)\(n).box"), options: .atomic)
                boxes += lines.count
            }
            NSLog("box: %d pages, %d boxes (%@) to %@", pages.count, boxes, characters ? "characters" : "words", folder.path)
        } catch {
            Alerts.present(error, for: windowForSheet)
        }
        return boxes
    }
}
