import AppKit
import Composer
import InpFormat

/// A sheet for editing one story's text. On Apply the change is reduced to one replacement (the text between the
/// unchanged start and end), which the document hands to our composer; the pages are then laid out again.
final class StoryEditorController: NSViewController, NSTextViewDelegate {
    let original: [UInt16]
    let storyStart: Int
    let caret: Int
    let onDone: ([UInt16]?) -> Void
    private let textView = NSTextView()
    private let status = NSTextField(labelWithString: "")

    /// Paragraph marks are U+000D in the file and line feeds in the editor.
    static func editorString(_ units: [UInt16]) -> String {
        String(decoding: units.map { $0 == 0x0D ? 0x0A : $0 }, as: UTF16.self)
    }

    static func fileUnits(_ s: String) -> [UInt16] {
        s.utf16.map { $0 == 0x0A || $0 == 0x2029 ? 0x0D : $0 }
    }

    init(text: [UInt16], storyStart: Int, caret: Int, onDone: @escaping ([UInt16]?) -> Void) {
        original = text
        self.storyStart = storyStart
        self.caret = caret
        self.onDone = onDone
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 640, height: 520))
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.translatesAutoresizingMaskIntoConstraints = false
        textView.isRichText = false
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.isVerticallyResizable = true
        textView.autoresizingMask = [.width]
        textView.textContainerInset = NSSize(width: 8, height: 8)
        textView.delegate = self
        let para = NSMutableParagraphStyle()
        para.baseWritingDirection = .rightToLeft
        para.alignment = .right
        para.lineSpacing = 4
        let font = NSFont(name: FontMapper.nastaliq, size: 18) ?? NSFont.systemFont(ofSize: 16)
        textView.typingAttributes = [.font: font, .paragraphStyle: para]
        textView.defaultParagraphStyle = para
        textView.string = Self.editorString(original)
        textView.textStorage?.setAttributes([.font: font, .paragraphStyle: para],
                                            range: NSRange(location: 0, length: (textView.string as NSString).length))
        scroll.documentView = textView

        let title = NSTextField(labelWithString: String(localized: "Edit the story's text. Paragraphs are separated by Return."))
        title.translatesAutoresizingMaskIntoConstraints = false
        status.translatesAutoresizingMaskIntoConstraints = false
        status.textColor = .secondaryLabelColor
        let cancel = NSButton(title: String(localized: "Cancel"), target: self, action: #selector(cancel(_:)))
        cancel.keyEquivalent = "\u{1b}"
        let apply = NSButton(title: String(localized: "Apply"), target: self, action: #selector(apply(_:)))
        apply.keyEquivalent = "\r"
        apply.keyEquivalentModifierMask = [.command]
        for b in [cancel, apply] { b.translatesAutoresizingMaskIntoConstraints = false; b.bezelStyle = .rounded }
        [title, scroll, status, cancel, apply].forEach(root.addSubview)
        NSLayoutConstraint.activate([
            title.topAnchor.constraint(equalTo: root.topAnchor, constant: 16),
            title.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            title.trailingAnchor.constraint(lessThanOrEqualTo: root.trailingAnchor, constant: -20),
            scroll.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 10),
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            scroll.bottomAnchor.constraint(equalTo: apply.topAnchor, constant: -14),
            apply.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            apply.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -16),
            cancel.trailingAnchor.constraint(equalTo: apply.leadingAnchor, constant: -10),
            cancel.centerYAnchor.constraint(equalTo: apply.centerYAnchor),
            status.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            status.centerYAnchor.constraint(equalTo: apply.centerYAnchor),
            status.trailingAnchor.constraint(lessThanOrEqualTo: cancel.leadingAnchor, constant: -10),
            root.widthAnchor.constraint(greaterThanOrEqualToConstant: 480),
            root.heightAnchor.constraint(greaterThanOrEqualToConstant: 320),
        ])
        view = root
        updateStatus()
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        view.window?.makeFirstResponder(textView)
        let offset = max(0, min(caret - storyStart, original.count))
        textView.setSelectedRange(NSRange(location: offset, length: 0))
        textView.scrollRangeToVisible(NSRange(location: offset, length: 0))
    }

    func textDidChange(_ notification: Notification) { updateStatus() }

    private func updateStatus() {
        let units = Self.fileUnits(textView.string)
        let paras = units.filter { $0 == 0x0D }.count + 1
        status.stringValue = String(localized: "\(paras) paragraphs, \(units.count) characters")
    }

    /// Control characters other than paragraph marks and tabs stand for objects, notes and automatic text. They
    /// can't be typed, so their count must not change.
    static func markers(_ u: [UInt16]) -> [UInt16: Int] {
        var out: [UInt16: Int] = [:]
        for c in u where c < 0x20 && c != 0x0D && c != 0x09 { out[c, default: 0] += 1 }
        return out
    }

    @objc func apply(_ sender: Any?) {
        let new = Self.fileUnits(textView.string)
        if Self.markers(new) != Self.markers(original) {
            let alert = NSAlert()
            alert.messageText = String(localized: "Objects and automatic text can't be removed here.")
            alert.informativeText = String(localized: "The text holds marks for inline objects, notes or automatic text (such as page numbers). Undo the change that removed one, then apply again.")
            alert.beginSheetModal(for: view.window!)
            return
        }
        onDone(new == original ? nil : new)
    }

    @objc func cancel(_ sender: Any?) { onDone(nil) }
}

extension DocumentWindowController {
    /// Opens the story editor for the story holding text position `pos` (or the first story on the current page).
    func editStory(at pos: Int?) {
        guard let doc = inpDocument, let file = doc.file, let window else { return }
        guard doc.canEditText else {
            let alert = NSAlert()
            alert.messageText = String(localized: "Text in this document can't be edited yet.")
            alert.informativeText = String(localized: "It was made with an early version of InPage. Its pages can be viewed and exported.")
            alert.beginSheetModal(for: window)
            return
        }
        let stories = file.main.storyIndexes.filter { !$0.textRange.isEmpty }
        let target = pos ?? firstTextPositionOnCurrentPage()
        guard let story = stories.first(where: { target.map($0.textRange.contains) ?? false }) ?? stories.first
        else { return }
        let units = file.main.textUnits
        let range = story.textRange.clamped(to: 0..<units.count)
        let text = Array(units[range])
        var sheet: NSWindow?
        let editor = StoryEditorController(text: text, storyStart: range.lowerBound, caret: target ?? range.lowerBound) {
            [weak self, weak doc] new in
            if let sheet { window.endSheet(sheet) }
            guard let new, let doc else { return }
            // One replacement: what lies between the unchanged start and the unchanged end.
            var a = 0
            while a < min(text.count, new.count) && text[a] == new[a] { a += 1 }
            var b = 0
            while b < min(text.count, new.count) - a && text[text.count - 1 - b] == new[new.count - 1 - b] { b += 1 }
            do {
                try doc.replaceText(range.lowerBound + a ..< range.lowerBound + text.count - b,
                                    with: Array(new[a..<new.count - b]), actionName: String(localized: "Edit Text"))
            } catch {
                self?.window.map { doc.presentError(error, modalFor: $0, delegate: nil, didPresent: nil, contextInfo: nil) }
            }
        }
        let w = NSWindow(contentViewController: editor)
        w.styleMask = [.titled, .resizable]
        w.setContentSize(NSSize(width: 680, height: 560))
        sheet = w
        window.beginSheet(w)
    }

    func firstTextPositionOnCurrentPage() -> Int? {
        guard let r = pagesView.renderer, r.pages.indices.contains(pagesView.currentPage) else { return nil }
        let cols = r.columnsByGroup[r.pages[pagesView.currentPage].group] ?? []
        return cols.flatMap { $0.lines }.first { !$0.line.isSpacer }?.line.textStart
    }
}
