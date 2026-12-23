import AppKit
import Composer
import InpFormat

/// File › Open in Recovery Mode…: opens a damaged file as far as possible, as an untitled copy, so the
/// damaged file itself is never replaced. A notice says what was repaired or lost.
@MainActor enum RecoveryFlow {
    static func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.inpage, .inpageTemplate, .inpageQPS]
        panel.allowsOtherFileTypes = true
        panel.message = String(localized: "Choose a damaged document. What can be read opens as a new, untitled copy.")
        panel.prompt = String(localized: "Recover")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        open(url)
    }

    static func open(_ url: URL) {
        let name = url.lastPathComponent
        let data: Data
        do { data = try Data(contentsOf: url) } catch { Alerts.present(error); StartWindow.showIfNoDocuments(); return }
        switch Recovery.recover([UInt8](data)) {
        case .intact:
            NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { doc, _, error in
                if let error { Alerts.present(error); return }
                let alert = NSAlert()
                alert.messageText = String(localized: "“\(name)” isn't damaged.")
                alert.informativeText = String(localized: "It opened normally; nothing needed repairing.")
                Alerts.run(alert, for: doc?.windowForSheet) { _ in }
            }
        case .repaired(let f, let notes):
            show(InpDocument(recovered: f, textOnly: false), name: name, notes: notes, textOnly: false)
        case .textOnly(let text, let notes):
            var s = NewDocumentSettings.saved
            s.automaticTextBox = true
            var f = NewDocument.make(s, typography: Typography.saved)
            StoryComposer.composeAll(&f.main)
            let calibration = Calibration.defaults(fontNames: FormatResolver(f.main).fontNames)
            let start = f.main.firstPageTextStart
            // The new document's story already ends with a paragraph mark.
            let body = text.last == 0x0D ? Array(text.dropLast()) : text
            do {
                try StoryComposer().edit(&f.main, replacing: start..<start, with: body, calibration: calibration)
            } catch {
                Alerts.present(error); StartWindow.showIfNoDocuments(); return
            }
            StoryComposer.addPagesForOverflow(&f.main, calibration: calibration)
            show(InpDocument(recovered: f, textOnly: true), name: name, notes: notes, textOnly: true)
        case .failed(let e):
            if e == .otherEdition {
                Alerts.present(OpenErrors.error(for: e, name: name))
            } else {
                let alert = NSAlert()
                alert.messageText = String(localized: "Nothing could be recovered from “\(name)”.")
                alert.informativeText = String(localized: "No part of the document and no text could be read from it.")
                Alerts.run(alert, for: nil) { _ in }
            }
            StartWindow.showIfNoDocuments()
        }
    }

    private static func show(_ doc: InpDocument, name: String, notes: [String], textOnly: Bool) {
        NSDocumentController.shared.addDocument(doc)
        doc.makeWindowControllers()
        doc.showWindows()
        let alert = NSAlert()
        alert.messageText = textOnly
            ? String(localized: "Only the text of “\(name)” could be recovered.")
            : String(localized: "“\(name)” was recovered.")
        let what = notes.isEmpty ? "" : "\n\n" + String(localized: "Repaired: \(notes.joined(separator: "; ")).")
        alert.informativeText = (textOnly
            ? String(localized: "Its pages, boxes and formatting couldn't be read, so the text found in the file has been put into a new document. Check it, then save it under a new name.")
            : String(localized: "It opens as an untitled copy, laid out afresh. Check it, then save it under a new name; the damaged file is left as it was.")) + what
        Alerts.run(alert, for: doc.windowForSheet) { _ in }
    }
}
