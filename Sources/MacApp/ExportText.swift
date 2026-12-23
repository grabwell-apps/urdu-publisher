import AppKit
import Composer
import InpFormat
import UniformTypeIdentifiers

/// File › Export Text…: the selected text, or with nothing selected the whole story at the text cursor,
/// written to a text file. The menu item reads "Export Selected Text…" or "Export All Text…", as in InPage.
extension InpDocument {
    /// What Export Text writes now: the selection, or the story holding the caret.
    var exportRange: Range<Int>? {
        guard let main = file?.main, main.isUnicodeText else { return nil }
        let caret = selection.lowerBound
        let stories = main.storyIndexes.map(\.textRange).filter { !$0.isEmpty }
        guard let story = stories.first(where: { $0.contains(caret) || $0.upperBound == caret }) ?? stories.first
        else { return nil }
        // A selection runs within one story; anything past that story's end is left out.
        return selection.isEmpty ? story : selection.clamped(to: story)
    }

    static func exportTitle(selected: Bool) -> String {
        selected ? String(localized: "Export Selected Text…") : String(localized: "Export All Text…")
    }

    @IBAction func exportText(_ sender: Any?) {
        guard let range = exportRange, let window = windowForSheet else { NSSound.beep(); return }
        let panel = NSSavePanel()
        let kinds = TextExport.Kind.allCases
        var kind = TextExportPanel.lastKind
        panel.title = Self.exportTitle(selected: !selection.isEmpty).replacingOccurrences(of: "…", with: "")
        panel.message = String(localized: "Export File Name")
        let popup = NSPopUpButton(frame: .zero, pullsDown: false)
        popup.addItems(withTitles: kinds.map(TextExportPanel.title))
        popup.selectItem(at: kinds.firstIndex(of: kind) ?? 0)
        let label = NSTextField(labelWithString: String(localized: "Format:"))
        let row = NSStackView(views: [label, popup])
        row.edgeInsets = NSEdgeInsets(top: 8, left: 16, bottom: 8, right: 16)
        row.frame = NSRect(x: 0, y: 0, width: 420, height: 40)
        panel.accessoryView = row
        let base = (displayName as NSString).deletingPathExtension
        let apply = {
            kind = kinds[max(0, popup.indexOfSelectedItem)]
            panel.allowedContentTypes = [UTType(filenameExtension: kind.fileExtension) ?? .plainText]
            let name = (panel.nameFieldStringValue as NSString).deletingPathExtension
            panel.nameFieldStringValue = (name.isEmpty ? base : name) + "." + kind.fileExtension
        }
        popup.target = TextExportPanel.shared
        popup.action = #selector(TextExportPanel.changed(_:))
        TextExportPanel.shared.onChange = apply
        panel.nameFieldStringValue = base
        apply()
        panel.beginSheetModal(for: window) { response in
            TextExportPanel.shared.onChange = nil
            guard response == .OK, let url = panel.url else { return }
            TextExportPanel.lastKind = kind
            self.writeText(range, kind: kind, to: url)
        }
    }

    /// Writes [range) to url; a failure is shown on the window.
    func writeText(_ range: Range<Int>, kind: TextExport.Kind, to url: URL) {
        guard let main = file?.main else { return }
        do {
            try TextExport.data(main, range: range, kind: kind).write(to: url, options: .atomic)
            NSLog("export: %d characters as %@ to %@", range.count, kind.rawValue, url.lastPathComponent)
        } catch {
            Alerts.present(error, for: windowForSheet)
        }
    }
}

extension DocumentWindowController {
    @IBAction func exportText(_ sender: Any?) { inpDocument?.exportText(sender) }
}

/// The Save panel's Format menu: its titles, the last choice (kept between runs) and its action target.
@MainActor final class TextExportPanel: NSObject {
    static let shared = TextExportPanel()
    var onChange: (() -> Void)?
    @objc func changed(_ sender: Any?) { onChange?() }

    static func title(_ k: TextExport.Kind) -> String {
        switch k {
        case .unicodeText: String(localized: "Text (Unicode, as InPage writes it)")
        case .utf8Text: String(localized: "Text (UTF-8)")
        case .uni: String(localized: "Unicode File (.uni)")
        case .rtf: String(localized: "Rich Text (RTF)")
        }
    }

    static var lastKind: TextExport.Kind {
        get { TextExport.Kind(rawValue: UserDefaults.standard.string(forKey: "ExportTextKind") ?? "") ?? .unicodeText }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "ExportTextKind") }
    }
}
