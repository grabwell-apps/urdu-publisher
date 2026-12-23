import AppKit
import Composer

/// Story Editor settings (InPage: Edit › Preferences › Story Editor…). Kept in the app's settings.
enum StoryEditorSettings {
    static let sizes: [Double] = [8, 9, 10, 11, 12, 14, 16, 18, 20, 24, 28, 32, 36, 48, 60, 72]

    static func number(_ key: String, _ fallback: Double) -> Double {
        let v = UserDefaults.standard.double(forKey: key)
        return v > 0 ? v : fallback
    }

    /// The size every character shows at in the Story Editor.
    static var fontSize: Double { number("StoryFontSize", 16) }
    /// The size Print Story prints at.
    static var printFontSize: Double { number("StoryPrintFontSize", 12) }
    /// Print Story puts the title and page number at the foot of each page.
    static var printFooter: Bool { UserDefaults.standard.object(forKey: "StoryPrintFooter") == nil || UserDefaults.standard.bool(forKey: "StoryPrintFooter") }
    /// Prompting's starting speed: 0 Low, 1 Medium, 2 High.
    static var promptingSpeed: Int {
        UserDefaults.standard.object(forKey: "PromptingSpeed") == nil ? 1 : min(2, max(0, UserDefaults.standard.integer(forKey: "PromptingSpeed")))
    }
    static let speedNames = [String(localized: "Low"), String(localized: "Medium"), String(localized: "High")]
}

/// The text of one story with its formatting, for the Story Editor and Print Story: every character at one size;
/// Nastaliq fonts shown in a Naskh font; bold, italic, underline, colour, alignment and direction as on the page.
/// One character of the story is one UTF-16 unit here too, so positions match. Paragraph marks become line
/// breaks, and the marks that stand for pictures, notes and automatic text show as a grey diamond.
enum StoryText {
    static let objectMark: UInt16 = 0x25C6

    static func isObjectMarker(_ u: UInt16) -> Bool { u < 0x20 && u != 0x0D && u != 0x09 }

    static func display(_ units: ArraySlice<UInt16>) -> [UInt16] {
        units.map { $0 == 0x0D ? 0x0A : isObjectMarker($0) ? objectMark : $0 }
    }

    static func attributed(_ r: PageRenderer, _ range: Range<Int>, size: Double) -> NSAttributedString {
        let s = NSMutableAttributedString(string: String(decoding: display(r.units[range]), as: UTF16.self))
        var i = range.lowerBound
        while i < range.upperBound {
            guard let run = r.run(at: i) else { break }
            let end = min(range.upperBound, max(run.range.upperBound, i + 1))
            // Split the run where the script changes: Urdu text takes the Urdu font, the rest the English one.
            var a = i
            while a < end {
                let urdu = isArabicScript(r.units[a])
                var b = a + 1
                while b < end && isArabicScript(r.units[b]) == urdu { b += 1 }
                s.setAttributes(attributes(r, run, urdu: urdu, size: size),
                                range: NSRange(location: a - range.lowerBound, length: b - a))
                a = b
            }
            i = end
        }
        for (k, u) in r.units[range].enumerated() where isObjectMarker(u) {
            s.addAttribute(.foregroundColor, value: NSColor.tertiaryLabelColor, range: NSRange(location: k, length: 1))
        }
        return s
    }

    static func attributes(_ r: PageRenderer, _ run: TextRun, urdu: Bool, size: Double) -> [NSAttributedString.Key: Any] {
        let c = run.char
        let idx = urdu ? c.urduFont : c.latinFont
        let name = r.fontNames.indices.contains(idx) ? r.fontNames[idx] : ""
        var family = FontMapper.shared.family(for: name, urdu: urdu)
        if family == FontMapper.nastaliq || FontMapper.isNastaliqName(family) {
            family = FontMapper.urduNaskhCandidates.first(where: FontMapper.isInstalled) ?? family
        }
        var font = NSFont(name: family, size: size) ?? NSFontManager.shared.font(withFamily: family, traits: [], weight: 5, size: size)
            ?? NSFont.systemFont(ofSize: size)
        if c.weight >= 600 { font = NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask) }
        if c.italic { font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask) }
        let p = NSMutableParagraphStyle()
        switch run.para.alignment {
        case 0: p.alignment = .left
        case 1: p.alignment = .right
        case 2: p.alignment = .center
        default: p.alignment = .justified
        }
        p.baseWritingDirection = run.para.rightToLeft ? .rightToLeft : .leftToRight
        p.paragraphSpacing = size * 0.3
        var a: [NSAttributedString.Key: Any] = [.font: font, .paragraphStyle: p]
        if let rgb = r.resolverColour(c.colourIndex) {
            a[.foregroundColor] = NSColor(srgbRed: rgb.r, green: rgb.g, blue: rgb.b, alpha: 1)
        } else {
            a[.foregroundColor] = NSColor.textColor
        }
        if c.underline != 0 { a[.underlineStyle] = NSUnderlineStyle.single.rawValue }
        if c.outline { a[.strokeWidth] = 3.0 }
        return a
    }
}

/// The Story Editor's text view: typing goes through InPage's keyboards and symbol shortcuts, the page view's
/// commands (formatting, Find and Replace, Insert) act on its selection, and during prompting the keys steer.
final class StoryTextView: NSTextView {
    weak var mode: StoryMode?

    override func keyDown(with event: NSEvent) {
        MainActor.assumeIsolated {
            if let mode, mode.prompting, mode.promptingKey(event) { return }
            if let v = mode?.pagesView, !hasMarkedText(), let c = SymbolShortcuts.choice(for: event) {
                mode?.pushSelection(); v.insertSymbol(c); return
            }
            if !hasMarkedText(), let text = EntryLanguage.typedText(for: event) {
                if text.isEmpty { NSSound.beep() } else { insertText(text, replacementRange: selectedRange()) }
                return
            }
            super.keyDown(with: event)
        }
    }

    /// Commands this view doesn't handle go to the page view, with the same selection.
    override func supplementalTarget(forAction action: Selector, sender: Any?) -> Any? {
        MainActor.assumeIsolated {
            guard let v = mode?.pagesView, !super.responds(to: action), v.responds(to: action) else {
                return super.supplementalTarget(forAction: action, sender: sender)
            }
            mode?.pushSelection()
            return v
        }
    }
}

/// Edit › Story Editor (F2): the window shows only the text of the story at the text cursor, at one size,
/// instead of the pages. Every change goes straight into the document (one undo history with the pages), so
/// leaving shows the pages composed again.
@MainActor final class StoryMode: NSObject, NSTextViewDelegate {
    weak var controller: DocumentWindowController?
    let scrollView = NSScrollView()
    let textView = StoryTextView()
    /// Where the story starts in the document's text; its end follows the edits.
    private(set) var storyStart: Int
    private(set) var story: Range<Int>
    private var applying = false
    private(set) var prompting = false
    private var promptTimer: Timer?
    private(set) var promptSpeed: Double = 0      // points per second; negative scrolls back
    static let promptSpeeds: [Double] = [15, 30, 60]

    var pagesView: PagesView? { controller?.pagesView }
    var document: InpDocument? { controller?.inpDocument }

    init?(controller: DocumentWindowController, at pos: Int) {
        guard let r = controller.inpDocument?.renderer, let s = r.storyRange(at: pos) else { return nil }
        self.controller = controller
        storyStart = s.lowerBound
        story = s
        super.init()
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = true
        textView.mode = self
        textView.isRichText = true
        textView.allowsUndo = false              // the document keeps the undo history
        textView.usesFindPanel = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.smartInsertDeleteEnabled = false
        textView.textContainerInset = NSSize(width: 40, height: 30)
        textView.isVerticallyResizable = true
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.delegate = self
        scrollView.documentView = textView
        reload()
    }

    /// The story's text and formatting from the document, keeping the selection.
    func reload() {
        guard let r = document?.renderer else { return }
        story = r.storyRange(at: storyStart) ?? storyStart..<storyStart
        if story.lowerBound != storyStart { storyStart = story.lowerBound }
        let size = StoryEditorSettings.fontSize
        applying = true
        textView.textStorage?.setAttributedString(StoryText.attributed(r, story, size: size))
        pullSelection()
        if let run = r.run(at: max(story.lowerBound, min(selectionInDocument.lowerBound, story.upperBound - 1))) {
            textView.typingAttributes = StoryText.attributes(r, run, urdu: EntryLanguage.current != .english, size: size)
        }
        applying = false
    }

    private var selectionInDocument: Range<Int> { document?.selection ?? 0..<0 }

    /// The document's selection, shown in the text view (clipped to the story).
    func pullSelection() {
        let sel = selectionInDocument
        let a = min(max(sel.lowerBound, story.lowerBound), story.upperBound)
        let b = min(max(sel.upperBound, a), story.upperBound)
        let was = applying
        applying = true
        textView.setSelectedRange(NSRange(location: a - story.lowerBound, length: b - a))
        textView.scrollRangeToVisible(textView.selectedRange())
        applying = was
    }

    /// The text view's selection, given to the document and the page view (for commands they carry out).
    func pushSelection() {
        let r = textView.selectedRange()
        let sel = story.lowerBound + r.location..<story.lowerBound + r.location + r.length
        guard let v = pagesView, v.selection != sel else { return }
        let was = applying
        applying = true
        v.select(sel, scroll: false)
        applying = was
    }

    /// The document changed (an undo, a command): show it, unless the change came from this view.
    func documentChanged() { if !applying { reload() } }

    /// The page view's selection moved (Find, a command): show it here.
    func followSelection() { if !applying { pullSelection() } }

    func textViewDidChangeSelection(_ notification: Notification) {
        if !applying { pushSelection() }
    }

    /// Every change goes into the document; the text view then shows the result.
    func textView(_ textView: NSTextView, shouldChangeTextIn range: NSRange, replacementString: String?) -> Bool {
        if applying { return true }
        guard let doc = document, let new = replacementString, let v = pagesView else { return false }
        let start = story.lowerBound + range.location
        let docRange = start..<start + range.length
        guard docRange.upperBound <= story.upperBound,
              let units = document?.renderer?.units,
              !units[docRange].contains(where: StoryText.isObjectMarker) else { NSSound.beep(); return false }
        let typed = Array(new.utf16).map { $0 == 0x0A || $0 == 0x2029 ? 0x0D : $0 }
        applying = true
        v.select(docRange, scroll: false)
        applying = false
        let typing = typed.count == 1 && range.length == 0
        do {
            applying = true
            try doc.replaceText(docRange, with: typed, actionName: String(localized: "Typing"), typing: typing)
            applying = false
        } catch {
            applying = false
            NSSound.beep()
        }
        reload()
        return false
    }

    /// Story Editor settings changed: every open Story Editor shows the new size.
    static func settingsChanged() {
        for doc in NSDocumentController.shared.documents {
            for wc in doc.windowControllers { (wc as? DocumentWindowController)?.storyMode?.reload() }
        }
    }

    // MARK: prompting

    func startPrompting() {
        guard !prompting else { return }
        prompting = true
        promptSpeed = StoryMode.promptSpeeds[StoryEditorSettings.promptingSpeed]
        if let lm = textView.layoutManager, let tc = textView.textContainer { lm.ensureLayout(for: tc) }
        textView.sizeToFit()
        textView.window?.makeFirstResponder(textView)
        // About 60 steps a second; each moves the text by speed × elapsed time.
        var last = Date()
        promptTimer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                let now = Date()
                self?.promptStep(now.timeIntervalSince(last))
                last = now
            }
        }
        RunLoop.main.add(promptTimer!, forMode: .common)
        NSLog("prompting: started at %.0f pt/s", promptSpeed)
    }

    func stopPrompting() {
        guard prompting else { return }
        prompting = false
        promptTimer?.invalidate()
        promptTimer = nil
        NSLog("prompting: stopped")
    }

    func promptStep(_ seconds: Double) {
        let clip = scrollView.contentView
        let maxY = max(0, textView.frame.height - clip.bounds.height)
        var y = clip.bounds.origin.y + promptSpeed * seconds
        y = min(max(0, y), maxY)
        clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: y))
        scrollView.reflectScrolledClipView(clip)
    }

    /// Plus and minus (the numeric keypad's, or the main keys') change the speed; Down Arrow moves the text up
    /// (reading on), Up Arrow down; Escape stops. Other keys are handled as usual.
    func promptingKey(_ event: NSEvent) -> Bool {
        let ch = event.charactersIgnoringModifiers ?? ""
        let step = 1.25
        switch event.specialKey {
        case .downArrow?: promptSpeed = abs(promptSpeed); log(); return true
        case .upArrow?: promptSpeed = -abs(promptSpeed); log(); return true
        default: break
        }
        if event.keyCode == 0x35 { stopPrompting(); return true }        // Escape
        if ch == "+" || ch == "=" {
            promptSpeed = min(abs(promptSpeed) * step, 600) * (promptSpeed < 0 ? -1 : 1); log(); return true
        }
        if ch == "-" {
            promptSpeed = max(abs(promptSpeed) / step, 3) * (promptSpeed < 0 ? -1 : 1); log(); return true
        }
        return false
    }

    private func log() { NSLog("prompting: speed %.1f pt/s", promptSpeed) }

    // MARK: Print Story

    /// A view of the story at the print size, for Print Story.
    func printView(width: CGFloat) -> StoryPrintView {
        let v = StoryPrintView(frame: NSRect(x: 0, y: 0, width: width, height: 100))
        if let r = document?.renderer {
            v.textStorage?.setAttributedString(StoryText.attributed(r, story, size: StoryEditorSettings.printFontSize))
        }
        // The title from Document Info, else the document's name.
        let title = document?.file?.documentInfo[field: 0] ?? ""
        v.title = title.isEmpty ? (document?.displayName ?? "") : title
        v.isVerticallyResizable = true
        v.textContainer?.widthTracksTextView = true
        v.sizeToFit()
        return v
    }

    func printOperation() -> NSPrintOperation {
        let info = (document?.printInfo.copy() as? NSPrintInfo) ?? NSPrintInfo()
        info.horizontalPagination = .fit
        info.verticalPagination = .automatic
        info.isVerticallyCentered = false
        info.isHorizontallyCentered = false
        info.dictionary()[NSPrintInfo.AttributeKey.headerAndFooter] = StoryEditorSettings.printFooter
        let width = info.paperSize.width - info.leftMargin - info.rightMargin
        let op = NSPrintOperation(view: printView(width: width), printInfo: info)
        op.jobTitle = document?.displayName ?? ""
        return op
    }
}

/// Print Story's page: the story's text; with Print Footer on, the title and page number at each page's foot.
final class StoryPrintView: NSTextView {
    var title = ""
    override var pageHeader: NSAttributedString { NSAttributedString(string: "") }
    override var pageFooter: NSAttributedString {
        let n = NSPrintOperation.current?.currentPage ?? 1
        let p = NSMutableParagraphStyle()
        p.alignment = .center
        let text = title.isEmpty ? String(localized: "Page \(n)") : String(localized: "\(title) — Page \(n)")
        return NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 9), .paragraphStyle: p])
    }
}

extension DocumentWindowController {
    /// Edit › Story Editor (F2): the Story Editor on or off.
    @IBAction func toggleStoryEditor(_ sender: Any?) {
        if storyMode != nil { leaveStoryEditor() } else { enterStoryEditor() }
    }

    func enterStoryEditor() {
        guard let doc = inpDocument, let window, let content = window.contentView else { return }
        guard doc.canEditText else { editStory(at: nil); return }          // explains why (an early InPage file)
        let pos = pagesView.selection.isEmpty && pagesView.selection.lowerBound == 0
            ? firstTextPositionOnCurrentPage() ?? 0 : pagesView.selection.lowerBound
        guard let mode = StoryMode(controller: self, at: pos) else { NSSound.beep(); return }
        if pagesView.selection.isEmpty && pagesView.selection.lowerBound == 0 { pagesView.select(pos..<pos, scroll: false) }
        storyMode = mode
        let sv = mode.scrollView
        sv.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(sv)
        NSLayoutConstraint.activate([
            sv.topAnchor.constraint(equalTo: scrollView.topAnchor),
            sv.leadingAnchor.constraint(equalTo: scrollView.leadingAnchor),
            sv.trailingAnchor.constraint(equalTo: scrollView.trailingAnchor),
            sv.bottomAnchor.constraint(equalTo: scrollView.bottomAnchor),
        ])
        content.layoutSubtreeIfNeeded()
        mode.textView.frame.size.width = sv.contentSize.width
        mode.reload()
        scrollView.isHidden = true
        window.makeFirstResponder(mode.textView)
        NSLog("story editor: on, story %d..<%d (%d characters)", mode.story.lowerBound, mode.story.upperBound, mode.story.count)
    }

    func leaveStoryEditor() {
        guard let mode = storyMode else { return }
        mode.stopPrompting()
        mode.pushSelection()
        mode.scrollView.removeFromSuperview()
        storyMode = nil
        scrollView.isHidden = false
        window?.makeFirstResponder(pagesView)
        pagesView.selectionDidChange(scroll: true)
        NSLog("story editor: off")
    }

    /// Edit › Start Prompting: the Story Editor scrolls the story by itself; again to stop.
    @IBAction func togglePrompting(_ sender: Any?) {
        if storyMode == nil { enterStoryEditor() }
        guard let mode = storyMode else { return }
        if mode.prompting { mode.stopPrompting() } else { mode.startPrompting() }
    }

    /// File › Print Story… (⌘P, in the Story Editor).
    @IBAction func printStory(_ sender: Any?) {
        guard let mode = storyMode, let window else { NSSound.beep(); return }
        mode.printOperation().runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
    }
}
