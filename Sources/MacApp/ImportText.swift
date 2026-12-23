import AppKit
import Composer
import InpFormat
import UniformTypeIdentifiers

extension UTType {
    /// InPage Story Editor files (.ins): text for File › Import Text.
    static let inpageStory = UTType(importedAs: "com.inpage.story", conformingTo: .data)
}

/// File › Import Text…: a text file's text goes into the story at the caret, replacing any selection; the
/// automatic text box chain adds pages as needed.
@MainActor enum TextImporter {
    /// Kinds of file offered: plain and Unicode text, InPage's .uni and Story Editor files, and the rich text
    /// formats macOS reads (RTF, Word, OpenDocument, web pages), which come in as plain text.
    static var types: [UTType] {
        var t: [UTType] = [.plainText, .utf8PlainText, .utf16PlainText, .rtf, .rtfd, .html, .inpageStory]
        for ext in ["uni", "doc", "docx", "odt"] { if let u = UTType(filenameExtension: ext) { t.append(u) } }
        return t
    }

    static let richExtensions: Set<String> = ["rtf", "rtfd", "doc", "docx", "odt", "html", "htm", "webarchive"]

    /// The file's text as the story's UTF-16 (paragraph marks for line ends).
    static func text(of url: URL) throws -> [UInt16] {
        let ext = url.pathExtension.lowercased()
        if richExtensions.contains(ext) {
            let s = try NSAttributedString(url: url, options: [:], documentAttributes: nil).string
            return TextImport.paragraphs(Array(s.utf16))
        }
        return TextImport.decode([UInt8](try Data(contentsOf: url)), fileExtension: ext).units
    }

    static func choose(for doc: InpDocument?) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = types
        panel.message = String(localized: "Choose a text file. Its text goes in at the text cursor.")
        panel.prompt = String(localized: "Import")
        let run: (URL) -> Void = { url in importFile(url, into: doc) }
        if let window = doc?.windowForSheet {
            panel.beginSheetModal(for: window) { r in if r == .OK, let url = panel.url { run(url) } }
        } else if panel.runModal() == .OK, let url = panel.url {
            run(url)
        }
    }

    /// `doc`, or a new document (New Document defaults) when there is none.
    static func target(_ doc: InpDocument?) -> InpDocument? {
        if let doc { return doc }
        do {
            let target = try InpDocument(newWith: NewDocumentSettings.saved)
            NSDocumentController.shared.addDocument(target)
            target.makeWindowControllers()
            target.showWindows()
            return target
        } catch { Alerts.present(error); return nil }
    }

    /// Puts text at the caret of `doc` (or of a new document) as one undo step.
    static func insert(_ units: [UInt16], into doc: InpDocument?, actionName: String) {
        guard let target = target(doc) else { return }
        let busy = units.count > 20_000 ? BusyPanel.show(actionName + "…", over: target.windowForSheet) : nil
        defer { if let busy { busy.parent?.removeChildWindow(busy); busy.close() } }
        do { try target.importText(TextImport.paragraphs(units), actionName: actionName) }
        catch { Alerts.present(error, for: target.windowForSheet) }
    }

    /// Imports into `doc`, or into a new document when there is none.
    static func importFile(_ url: URL, into doc: InpDocument?) {
        guard let target = target(doc) else { return }
        do {
            let units = try text(of: url)
            guard !units.isEmpty else {
                let alert = NSAlert()
                alert.messageText = String(localized: "“\(url.lastPathComponent)” has no text to import.")
                Alerts.run(alert, for: target.windowForSheet) { _ in }
                return
            }
            let started = Date()
            let busy = units.count > 20_000 ? BusyPanel.show(String(localized: "Importing Text…"),
                                                             over: target.windowForSheet) : nil
            defer { if let busy { busy.parent?.removeChildWindow(busy); busy.close() } }
            try target.importText(units)
            NSLog("import: %d characters from %@ in %.2f s, %d pages", units.count, url.lastPathComponent,
                  Date().timeIntervalSince(started), target.file?.main.pageCount ?? 0)
        } catch {
            Alerts.present(error, for: target.windowForSheet)
        }
    }

    /// A Story Editor file picked in Open (or from Finder): InPage says to import it instead (S21016); ours offers
    /// to import it into the front document, or opens a new document with its text.
    static func openStoryFile(_ url: URL) {
        let front = NSDocumentController.shared.currentDocument as? InpDocument
            ?? NSDocumentController.shared.documents.compactMap { $0 as? InpDocument }.first
        guard let front, front.canEditText else { importFile(url, into: nil); return }
        let alert = NSAlert()
        alert.messageText = String(localized: "“\(url.lastPathComponent)” is a Story Editor file.")
        alert.informativeText = String(localized: "Its text can be imported into “\(front.displayName ?? "")” at the text cursor, or into a new document.")
        alert.addButton(withTitle: String(localized: "Import Here"))
        alert.addButton(withTitle: String(localized: "New Document"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        Alerts.run(alert, for: front.windowForSheet) { r in
            if r == .alertFirstButtonReturn { importFile(url, into: front) }
            else if r == .alertSecondButtonReturn { importFile(url, into: nil) }
        }
    }
}

/// A small window with a spinner and a label, shown over a document while a long job runs on the main thread.
/// The spinner animates on its own thread, so it keeps turning while the work blocks the main thread.
@MainActor enum BusyPanel {
    static func show(_ label: String, over window: NSWindow?) -> NSPanel {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 240, height: 64),
                            styleMask: [.titled, .utilityWindow], backing: .buffered, defer: false)
        panel.title = ""
        let spinner = NSProgressIndicator(frame: NSRect(x: 20, y: 20, width: 24, height: 24))
        spinner.style = .spinning
        spinner.usesThreadedAnimation = true
        let text = NSTextField(labelWithString: label)
        text.frame = NSRect(x: 56, y: 22, width: 170, height: 20)
        panel.contentView?.addSubview(spinner)
        panel.contentView?.addSubview(text)
        if let window {
            let f = window.frame
            panel.setFrameOrigin(NSPoint(x: f.midX - 120, y: f.midY - 32))
            window.addChildWindow(panel, ordered: .above)
        } else {
            panel.center()
        }
        panel.orderFront(nil)
        spinner.startAnimation(nil)
        panel.displayIfNeeded()
        NSLog("busy: %@", label)
        return panel
    }
}

extension InpDocument {
    /// Puts imported text at the selection (one undo step) and leaves the caret after it.
    func importText(_ units: [UInt16], actionName: String = String(localized: "Import Text")) throws {
        guard canEditText else { throw CocoaError(.featureUnsupported) }
        let at = selection
        try replaceText(at, with: units, actionName: actionName)
        let end = at.lowerBound + units.count
        selection = end..<end
        for wc in windowControllers { (wc as? DocumentWindowController)?.pagesView.needsDisplay = true }
    }

    @IBAction func importTextFile(_ sender: Any?) { TextImporter.choose(for: self) }
}
