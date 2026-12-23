import AppKit
import Composer

/// File › Check for Table of Contents… (InPage: Check For TOC…): says whether the document has paragraphs
/// marked for a table of contents, and whether a generated one is in it.
extension InpDocument {
    @IBAction func checkForContents(_ sender: Any?) {
        guard let main = file?.main else { NSSound.beep(); return }
        let r = ContentsCheck.scan(main)
        let alert = NSAlert()
        if r.entries.isEmpty {
            alert.messageText = String(localized: "No table of contents was found.")
            alert.informativeText = r.generated > 0
                ? String(localized: "The document holds a generated table of contents, but no paragraphs are marked for one now.")
                : String(localized: "No paragraphs are marked to go in a table of contents.")
        } else {
            alert.messageText = String(localized: "The document has a table of contents.")
            let list = r.entries.prefix(8).map { "• " + ($0.count > 60 ? String($0.prefix(60)) + "…" : $0) }
                .joined(separator: "\n")
            alert.informativeText = String(localized: "Paragraphs marked for it: \(r.entries.count).") + "\n" + list
                + (r.entries.count > 8 ? "\n…" : "")
                + (r.generated > 0 ? "\n" + String(localized: "A generated table of contents is also in the document.") : "")
        }
        NSLog("contents: %d entries, %d generated paragraphs", r.entries.count, r.generated)
        Alerts.run(alert, for: windowForSheet) { _ in }
    }
}
