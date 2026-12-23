import AppKit
import InpFormat
import UniformTypeIdentifiers

/// File › Save a Copy for InPage 3… (InPage: export to an older version). Writes what Save would, then turns it
/// into the form every InPage 3 file has (see `MainPart.forInPage3`). The document itself is left as it is. InPage
/// 2.4's 8-bit form isn't written: no InPage 2 file has been seen to check one against.
extension InpDocument {
    @IBAction func saveCopyForInPage3(_ sender: Any?) {
        guard file != nil, let window = windowForSheet else { NSSound.beep(); return }
        let panel = NSSavePanel()
        panel.title = String(localized: "Save a Copy for InPage 3")
        panel.allowedContentTypes = [.inpage]
        panel.nameFieldStringValue = baseName + " (InPage 3).inp"
        panel.message = String(localized: "The copy opens in InPage 3.0 to 3.61. This document stays as it is.")
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            self.writeCopyForInPage3(to: url)
        }
    }

    @discardableResult
    func writeCopyForInPage3(to url: URL) -> OlderVersionReport? {
        do {
            var copy = try InpFile(bytes: [UInt8](try data(ofType: UTType.inpage.identifier)))
            guard copy.main.isUnicodeText else { throw CocoaError(.featureUnsupported) }
            let (part, report) = copy.main.forInPage3()
            copy.main = part
            try Data(try copy.bytes()).write(to: url, options: .atomic)
            NSLog("older: %@ from version %d (text %x%@) — %d runs took character styles, %d styles, %d runs to Normal, %d unread",
                  url.lastPathComponent, report.oldVersion, report.oldTextVersion, report.wasLite ? ", Lite" : "",
                  report.runsFlattened, report.characterStyles, report.runsToNormal, report.runsUnread)
            var notes: [String] = []
            if report.wasLite {
                notes.append(String(localized: "It is marked as an InPage 3 document instead of an InPage Lite one."))
            } else if report.oldVersion != 3 || report.oldTextVersion != MainPart.inPage3TextVersion {
                notes.append(String(localized: "It is marked as an InPage 3 document instead of a newer one."))
            }
            if report.characterStyles > 0 {
                notes.append(String(localized: "InPage 3 has no character style sheets: text that used them keeps their formatting as its own."))
            }
            if report.runsToNormal > 0 {
                notes.append(String(localized: "Text in the 2 extra paragraph styles now uses Normal."))
            }
            let alert = NSAlert()
            alert.messageText = String(localized: "The copy for InPage 3 has been saved.")
            alert.informativeText = notes.isEmpty
                ? String(localized: "It is the same as this document, which is already in InPage 3’s form.") : notes.joined(separator: "\n")
            alert.addButton(withTitle: String(localized: "OK"))
            alert.addButton(withTitle: String(localized: "Show in Finder"))
            Alerts.run(alert, for: windowForSheet) { r in
                if r == .alertSecondButtonReturn { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            }
            return report
        } catch {
            Alerts.present(error, for: windowForSheet)
            return nil
        }
    }
}
