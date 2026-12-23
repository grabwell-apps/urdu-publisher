import AppKit
import InpFormat

/// The page scroller: InPage's status-bar control, here in the toolbar. Arrows step a page (a spread in facing
/// pages); the field takes a page number (as the pages are numbered) and Return goes there.
final class PageScroller: NSStackView, NSTextFieldDelegate {
    let field = NSTextField(string: "")
    private let total = NSTextField(labelWithString: "")
    private let back = NSButton(), forward = NSButton()
    weak var controller: DocumentWindowController?

    init() {
        super.init(frame: .zero)
        orientation = .horizontal; spacing = 4
        for (b, name, action, tip) in [(back, "chevron.left", #selector(DocumentWindowController.previousPage(_:)), "Previous Page"),
                                       (forward, "chevron.right", #selector(DocumentWindowController.nextPage(_:)), "Next Page")] {
            b.image = NSImage(systemSymbolName: name, accessibilityDescription: tip)
            b.bezelStyle = .toolbar; b.isBordered = false; b.action = action
            b.toolTip = String(localized: String.LocalizationValue(tip))
        }
        field.alignment = .center
        field.delegate = self
        field.target = self; field.action = #selector(go(_:))
        field.widthAnchor.constraint(equalToConstant: 44).isActive = true
        field.toolTip = String(localized: "Type a page number and press Return")
        field.setAccessibilityLabel(String(localized: "Page number"))
        total.textColor = .secondaryLabelColor
        for v in [back, field, total, forward] { addArrangedSubview(v) }
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Shows which master page is shown, in place of a number (View › Master Page).
    func showMaster(_ name: String) {
        back.target = controller; forward.target = controller
        field.stringValue = ""; field.isEnabled = false
        total.stringValue = name
    }

    /// Shows the current page and the count.
    func update(current: Int?, count: Int, firstNumber: Int) {
        back.target = controller; forward.target = controller
        field.isEnabled = true
        guard let current, count > 0 else { field.stringValue = ""; total.stringValue = ""; return }
        if field.currentEditor() == nil { field.stringValue = "\(firstNumber + current)" }
        total.stringValue = String(localized: "of \(count)")
    }

    @objc func go(_ sender: Any?) {
        controller?.goToPage(number: field.stringValue)
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        // Leaving the field without Return puts the current page back.
        controller?.updateLabels()
    }
}

extension DocumentWindowController {
    /// Goes to the page with this number (as numbered in the document). A number outside the document is refused
    /// with a message, as InPage does.
    func goToPage(number text: String) {
        guard let main = inpDocument?.file?.main, main.pageCount > 0 else { return }
        let first = main.pageSetup.firstPageNumber, last = first + main.pageCount - 1
        let digits = String(text.unicodeScalars.map { s -> Character in
            // Urdu and Arabic digits typed in the field count too.
            if (0x06F0...0x06F9).contains(s.value) { return Character(UnicodeScalar(s.value - 0x06F0 + 0x30)!) }
            if (0x0660...0x0669).contains(s.value) { return Character(UnicodeScalar(s.value - 0x0660 + 0x30)!) }
            return Character(s)
        }).trimmingCharacters(in: .whitespaces)
        guard let n = Int(digits), (first...last).contains(n) else {
            NSSound.beep()
            let a = NSAlert()
            a.messageText = String(localized: "There is no page \(text).")
            a.informativeText = String(localized: "Pages are numbered from \(first) to \(last).")
            Alerts.run(a, for: window) { [weak self] _ in self?.updateLabels() }
            return
        }
        pagesView.scroll(toPage: n - first)
        updateLabels()
        window?.makeFirstResponder(pagesView)
    }

    @IBAction func firstPage(_ sender: Any?) { pagesView.scroll(toPage: 0); updateLabels() }

    @IBAction func lastPage(_ sender: Any?) {
        let rows = pagesView.rows
        if let last = rows.last?.first { pagesView.scroll(toPage: last) }
        updateLabels()
    }

    /// View › Go to Page… (InPage Window › Page, Alt+F12): puts the cursor in the page scroller.
    @IBAction func focusPageScroller(_ sender: Any?) {
        guard let window else { return }
        if window.toolbar?.isVisible == false { window.toolbar?.isVisible = true }
        window.makeFirstResponder(pageScroller.field)
        pageScroller.field.selectText(nil)
    }
}
