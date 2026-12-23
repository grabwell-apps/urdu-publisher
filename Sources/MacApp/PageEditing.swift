import AppKit
import Composer
import InpFormat

/// Typing on the page: caret, selection, keyboard input (any macOS keyboard, including Urdu layouts and input
/// methods), clipboard. Every change goes through the document, which re-composes the story and redraws.
extension PagesView: NSTextInputClient, NSMenuItemValidation {
    var selection: Range<Int> {
        get { document?.selection ?? 0..<0 }
        set { document?.selection = newValue }
    }

    var units: [UInt16] { renderer?.units ?? [] }

    // MARK: coordinates

    func viewRect(page: Int, _ r: CGRect) -> CGRect {
        let rects = pageRects
        guard rects.indices.contains(page) else { return .zero }
        let p = rects[page]
        return CGRect(x: p.minX + r.minX * zoom, y: p.minY + r.minY * zoom, width: r.width * zoom, height: r.height * zoom)
    }

    func textIndex(at viewPoint: CGPoint) -> Int? {
        guard let r = renderer,
              // The page under the point, else the nearest within half a gap (facing pages touch at the spine).
              let (i, rect) = (pageRects.enumerated().first(where: { $0.element.contains(viewPoint) })
                ?? pageRects.enumerated().first(where: { $0.element.insetBy(dx: -gap / 2, dy: -gap / 2).contains(viewPoint) }))
                .map({ ($0.offset, $0.element) }) else { return nil }
        return r.index(page: i, at: CGPoint(x: (viewPoint.x - rect.minX) / zoom, y: (viewPoint.y - rect.minY) / zoom))
    }

    // MARK: selection and caret

    /// Sets the selection (anchor stays where the selection started) and updates the caret.
    func select(_ r: Range<Int>, anchor a: Int? = nil, keepColumn: Bool = false, scroll: Bool = true) {
        let n = units.count
        let r = max(0, min(r.lowerBound, n))..<max(0, min(r.upperBound, n))
        selection = r
        anchor = a ?? r.lowerBound
        if !keepColumn { desiredX = nil }
        document?.endTypingRun()
        selectionDidChange(scroll: scroll)
        // Find and Replace and other commands move the selection: the Story Editor shows it too.
        (window?.windowController as? DocumentWindowController)?.storyMode?.followSelection()
    }

    func selectionDidChange(scroll: Bool) {
        markedText = nil
        refreshTabMode()
        refreshFormatBar()
        updateCaret()
        needsDisplay = true
        if scroll, let c = caretViewRect() { scrollToVisible(c.insetBy(dx: -40, dy: -40)) }
    }

    func caretViewRect() -> CGRect? {
        guard let r = renderer, let c = r.caret(at: activeEnd) else { return nil }
        // In a turned text box the caret stands upright at its turned place.
        let mid = CGPoint(x: c.rect.midX, y: c.rect.midY)
        if let t = r.textTurn(page: c.page, unturned: mid) {
            let m = mid.applying(t)
            return viewRect(page: c.page, CGRect(x: m.x - c.rect.width / 2, y: m.y - c.rect.height / 2, width: c.rect.width, height: c.rect.height))
        }
        return viewRect(page: c.page, c.rect)
    }

    /// A page rectangle as a view path, turned with its text box when that box is turned.
    func viewPath(page: Int, _ rect: CGRect) -> NSBezierPath {
        guard let r = renderer, let t = r.textTurn(page: page, unturned: CGPoint(x: rect.midX, y: rect.midY)) else {
            return NSBezierPath(rect: viewRect(page: page, rect))
        }
        let path = NSBezierPath()
        for (k, q) in [CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY),
                       CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.maxY)].enumerated() {
            let v = viewRect(page: page, CGRect(origin: q.applying(t), size: .zero)).origin
            if k == 0 { path.move(to: v) } else { path.line(to: v) }
        }
        path.close()
        return path
    }

    /// The moving end of the selection.
    var activeEnd: Int { anchor == selection.lowerBound ? selection.upperBound : selection.lowerBound }

    func updateCaret() {
        let showing = window?.firstResponder === self && selection.isEmpty && document?.canEditText == true && tabMode == nil
            && tool == .text
        guard showing, let rect = caretViewRect() else { caretView.displayMode = .hidden; return }
        if caretView.superview !== self { addSubview(caretView) }
        caretView.frame = CGRect(x: rect.midX - 1, y: rect.minY, width: 2, height: rect.height)
        caretView.displayMode = .automatic
    }

    override var acceptsFirstResponder: Bool { true }
    override func becomeFirstResponder() -> Bool { DispatchQueue.main.async { self.updateCaret(); self.needsDisplay = true }; return true }
    override func resignFirstResponder() -> Bool { caretView.displayMode = .hidden; needsDisplay = true; return true }

    /// Over text boxes the pointer is an I-beam, as with InPage's I-beam tool; elsewhere an arrow.
    override func resetCursorRects() {
        guard let r = renderer, document?.canEditText == true, tabMode == nil else { return }
        if placing != nil { addCursorRect(visibleRect, cursor: .crosshair); return }
        if pastingObjects != nil { addCursorRect(visibleRect, cursor: .dragCopy); return }
        if tool == .arrow { addGuideCursorRects(); addPictureCursorRects(); return }
        if tool.newObject != nil || tool == .link || tool == .unlink || tool == .rotate || tool == .bezier || tool == .freehand { addCursorRect(visibleRect, cursor: .crosshair); return }
        for (i, page) in r.pages.enumerated() {
            for col in r.columnsByGroup[page.group] ?? [] {
                addCursorRect(viewRect(page: i, col.rect), cursor: .iBeam)
            }
        }
    }

    /// Text mode: the boxes of the story being edited are outlined in black, as InPage does with the I-beam tool,
    /// while the pages view has the keyboard and text can be edited.
    func drawChainOutline() {
        guard let r = renderer, document?.canEditText == true, window?.firstResponder === self else { return }
        NSColor.black.withAlphaComponent(0.85).setStroke()
        for b in r.chainBoxes(at: activeEnd) {
            let path = viewPath(page: b.page, b.rect.insetBy(dx: -0.5 / zoom, dy: -0.5 / zoom))
            path.lineWidth = 1
            path.stroke()
        }
    }

    func drawSelection() {
        guard let r = renderer, !selection.isEmpty else { return }
        let colour = window?.firstResponder === self && window?.isKeyWindow == true
            ? NSColor.selectedTextBackgroundColor : NSColor.unemphasizedSelectedTextBackgroundColor
        colour.withAlphaComponent(0.45).setFill()
        NSGraphicsContext.current?.saveGraphicsState()
        NSGraphicsContext.current?.compositingOperation = .multiply
        for s in r.selectionRects(selection) { viewPath(page: s.page, s.rect).fill() }
        NSGraphicsContext.current?.restoreGraphicsState()
    }

    func drawMarkedText() {
        guard let m = markedText, m.length > 0, let c = caretViewRect() else { return }
        let font = NSFont(name: FontMapper.nastaliq, size: 14 * zoom) ?? .systemFont(ofSize: 14 * zoom)
        let s = NSAttributedString(string: m.string, attributes: [.font: font, .underlineStyle: NSUnderlineStyle.single.rawValue,
                                                                   .backgroundColor: NSColor.textBackgroundColor])
        let size = s.size()
        let rtl = renderer?.isRightToLeft(at: selection.lowerBound) ?? true
        s.draw(at: CGPoint(x: rtl ? c.minX - size.width : c.maxX, y: c.maxY - size.height))
    }

    // MARK: mouse

    override func mouseDown(with event: NSEvent) {
        CompletionPanel.shared.hide()
        if handScroll(event) { return }
        if let m = tabMode { tabModeMouseDown(event, m); return }
        if placing != nil { placeMouseDown(event); return }
        if pastingObjects != nil { pasteMouseDown(event); return }
        if tool == .arrow { objectMouseDown(event); return }
        if tool == .rotate { rotationMouseDown(event); return }
        if tool == .link || tool == .unlink { linkMouseDown(event); return }
        if tool.newObject != nil { creationMouseDown(event); return }
        if tool == .bezier || tool == .freehand { pathMouseDown(event); return }
        window?.makeFirstResponder(self)
        let p = convert(event.locationInWindow, from: nil)
        guard let r = renderer, let i = textIndex(at: p) else { return }
        switch event.clickCount {
        case 2:
            // A word is selected with the spaces after it (as in InPage).
            var w = r.wordRange(at: i)
            var e = w.upperBound
            while e < units.count && units[e] == 0x20 { e += 1 }
            w = w.lowerBound..<e
            select(w)
        case 3:
            var a = i, b = i
            while a > 0 && units[a - 1] != 0x0D { a -= 1 }
            while b < units.count && units[b] != 0x0D { b += 1 }
            select(a..<min(units.count, b + 1))
        default:
            // Command-click on linked text follows the link.
            if event.modifierFlags.contains(.command), followLink(at: i) { return }
            if event.modifierFlags.contains(.shift) { select(min(anchor, i)..<max(anchor, i), anchor: anchor) }
            else { select(i..<i) }
        }
    }

    override func mouseUp(with event: NSEvent) {
        if tool == .arrow { if pictureDrag != nil { pictureMouseUp(event) } else { objectMouseUp(event) }; return }
        if tool == .rotate { rotationMouseUp(event); return }
        if tool.newObject != nil { creationMouseUp(event); return }
        if tool == .bezier || tool == .freehand { pathMouseUp(event); return }
        super.mouseUp(with: event)
    }

    override func mouseDragged(with event: NSEvent) {
        if tool == .arrow { if pictureDrag != nil { pictureMouseDragged(event) } else { objectMouseDragged(event) }; return }
        if tool == .rotate { rotationMouseDragged(event); return }
        if tool.newObject != nil { creationMouseDragged(event); return }
        if tool == .bezier || tool == .freehand { pathMouseDragged(event); return }
        autoscroll(with: event)
        let p = convert(event.locationInWindow, from: nil)
        guard let i = textIndex(at: p) else { return }
        select(min(anchor, i)..<max(anchor, i), anchor: anchor, scroll: false)
    }

    // MARK: keyboard

    override func keyDown(with event: NSEvent) {
        if scrollKey(event) { return }
        if let m = tabMode { tabModeKeyDown(event, m); return }
        if tool == .arrow { objectKeyDown(event); return }
        if tool == .rotate {
            // Escape drops a turn in progress, else goes back to the arrow with the picks kept.
            if event.keyCode == 53 { if rotationDrag != nil { rotationDrag = nil; needsDisplay = true } else { tool = .arrow } } else { NSSound.beep() }
            return
        }
        if tool.newObject != nil {
            if event.keyCode == 53 { creation = nil; tool = .arrow } else { NSSound.beep() }
            return
        }
        if tool == .bezier || tool == .freehand { pathKeyDown(event); return }
        if completionKeyDown(event) { return }      // the word list under the cursor
        if applyStyleKey(event) { return }
        if symbolShortcut(event) { return }      // Control-Option shortcuts for symbols
        // Urdu or Sindhi with one of InPage's keyboards: the key types that keyboard's characters.
        if !hasMarkedText(), let text = EntryLanguage.typedText(for: event) {
            if text.isEmpty { NSSound.beep() } else { insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0)) }
            return
        }
        if !hasMarkedText(), arrowCommand(event) { return }
        if !hasMarkedText(), event.keyCode == 48, !event.modifierFlags.intersection([.control, .option]).isEmpty,
           !event.modifierFlags.contains(.command) {
            return insertTabIgnoringFieldEditor(nil)
        }
        if !(inputContext?.handleEvent(event) ?? false) { super.keyDown(with: event) }
    }

    /// Option+Up/Down: start of this or the previous paragraph / start of the next (InPage's Ctrl+Up/Down; handled
    /// here because the system's own binding first steps one character, which skips a paragraph at its end).
    /// Option+Command+Up/Down: top of the previous / next text box (InPage's Alt+Up/Down). Shift extends.
    func arrowCommand(_ event: NSEvent) -> Bool {
        guard let key = event.specialKey, key == .upArrow || key == .downArrow else { return false }
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let extend = flags.contains(.shift), forward = key == .downArrow
        switch flags.subtracting(.shift) {
        case [.option]: moveParagraph(forward: forward, extend: extend)
        case [.option, .command]: moveBox(forward: forward, extend: extend)
        default: return false
        }
        return true
    }

    func moveBox(forward: Bool, extend: Bool) {
        guard let r = renderer, let story = r.storyRange(at: activeEnd) else { return }
        // Past the last box: the story's end; before the first: its start.
        let end = units[story.upperBound - 1] == 0x0D ? story.upperBound - 1 : story.upperBound
        let i = r.boxTop(from: activeEnd, forward: forward) ?? (forward ? end : story.lowerBound)
        if extend { select(min(anchor, i)..<max(anchor, i), anchor: anchor) } else { select(i..<i) }
    }

    override func doCommand(by selector: Selector) {
        if responds(to: selector) { perform(selector, with: nil) } else { NSSound.beep() }
    }

    /// Replaces a range with new text after checking it may be edited here.
    /// Whether [range) may be replaced: it lies in one story, holds no marks for objects, notes or automatic text,
    /// and doesn't take the story's last paragraph mark.
    func canReplace(_ range: Range<Int>) -> Bool {
        guard let doc = document, doc.canEditText, let r = renderer,
              let story = r.storyRange(at: range.lowerBound), range.upperBound <= story.upperBound else { return false }
        if units[range].contains(where: { $0 < 0x20 && $0 != 0x0D && $0 != 0x09 }) { return false }
        if range.upperBound == story.upperBound, range.count > 0, units[story.upperBound - 1] == 0x0D { return false }
        // Tables: a cell keeps its closing mark, and an edit doesn't cross a table's edge.
        if let main = doc.file?.main, TableEdit.rule(replacing: range, in: main) == .refused { return false }
        return true
    }

    func edit(_ range: Range<Int>, with new: [UInt16], typing: Bool = false, action: String = String(localized: "Typing")) {
        guard let doc = document, canReplace(range) else { NSSound.beep(); return }
        // Over several cells of one table: their text is cleared (the cells stay), then the new text goes in the first.
        if let main = doc.file?.main, TableEdit.rule(replacing: range, in: main) == .clearCells {
            doc.clearCells(range, typing: new, actionName: action)
            anchor = selection.lowerBound
            return
        }
        do {
            try doc.replaceText(range, with: new, actionName: action, typing: typing)
            anchor = selection.lowerBound
        } catch {
            NSSound.beep()
        }
    }

    func insertText(_ string: Any, replacementRange: NSRange) {
        let text = (string as? NSAttributedString)?.string ?? (string as? String) ?? ""
        let new = text.utf16.compactMap { u -> UInt16? in
            if u == 0x0A || u == 0x0D || u == 0x2029 { return 0x0D }
            if u < 0x20 && u != 0x09 { return nil }
            return u
        }
        var range = selection
        if replacementRange.location != NSNotFound { range = replacementRange.location..<NSMaxRange(replacementRange) }
        markedText = nil
        edit(range, with: new, typing: true)
        updateCompletion()
    }

    override func insertNewline(_ sender: Any?) { edit(selection, with: [0x0D], action: String(localized: "Typing")) }
    override func insertLineBreak(_ sender: Any?) { insertNewline(sender) }
    /// Tab: in a table, the next cell (its text selected; past the last cell a new row is added); elsewhere a tab.
    override func insertTab(_ sender: Any?) {
        if let main = document?.file?.main, TableEdit.table(at: selection.lowerBound, in: main) != nil {
            return moveCell(forward: true)
        }
        edit(selection, with: [0x09], typing: true)
    }
    /// Shift-Tab: the previous cell in a table.
    override func insertBacktab(_ sender: Any?) {
        if let main = document?.file?.main, TableEdit.table(at: selection.lowerBound, in: main) != nil {
            return moveCell(forward: false)
        }
        NSSound.beep()
    }
    /// Option-Tab (and Control-Tab, InPage's key): a tab character, in a table cell too.
    override func insertTabIgnoringFieldEditor(_ sender: Any?) { edit(selection, with: [0x09], typing: true) }

    func moveCell(forward: Bool) {
        guard let doc = document, let main = doc.file?.main else { return }
        if let r = TableEdit.neighbourCell(of: selection.lowerBound, forward: forward, in: main) { return select(r) }
        guard forward, let (id, row) = TableEdit.row(at: selection.lowerBound, in: main) else { return NSSound.beep() }
        doc.insertTableRow(table: id, row: row, after: true)
    }

    override func deleteBackward(_ sender: Any?) {
        if !selection.isEmpty { edit(selection, with: [], action: String(localized: "Delete")); return }
        let i = selection.lowerBound
        guard let story = renderer?.storyRange(at: i), i > story.lowerBound else { NSSound.beep(); return }
        if let m = renderer?.indexMarkers.first(where: { $0.range.contains(i - 1) }) {
            return edit(m.range, with: [], action: String(localized: "Delete"))
        }
        edit((i - 1)..<i, with: [], action: String(localized: "Delete"))
    }

    override func deleteForward(_ sender: Any?) {
        if !selection.isEmpty { edit(selection, with: [], action: String(localized: "Delete")); return }
        let i = selection.lowerBound
        guard i < units.count else { NSSound.beep(); return }
        if let m = renderer?.indexMarkers.first(where: { $0.range.contains(i) }) {
            return edit(m.range, with: [], action: String(localized: "Delete"))
        }
        edit(i..<(i + 1), with: [], action: String(localized: "Delete"))
    }

    override func deleteWordBackward(_ sender: Any?) {
        guard selection.isEmpty, let r = renderer else { return deleteBackward(sender) }
        var a = selection.lowerBound
        while a > 0 && units[a - 1] == 0x20 { a -= 1 }
        a = r.wordRange(at: a).lowerBound
        if a == selection.lowerBound { return deleteBackward(sender) }
        edit(a..<selection.lowerBound, with: [], action: String(localized: "Delete"))
    }

    // Moving: left and right are visual, so in a right-to-left paragraph left moves forward in the text.
    func logicalStep(visualLeft: Bool) -> Int {
        let rtl = renderer?.isRightToLeft(at: activeEnd) ?? true
        return visualLeft == rtl ? 1 : -1
    }

    func move(by step: Int, extend: Bool) {
        if !extend && !selection.isEmpty {
            let to = step > 0 ? selection.upperBound : selection.lowerBound
            return select(to..<to)
        }
        var i = max(0, min(units.count, activeEnd + step))
        // A hidden index field is passed in one step.
        if let m = renderer?.indexMarkers.first(where: { $0.range.lowerBound < i && i < $0.range.upperBound }) {
            i = step > 0 ? m.range.upperBound : m.range.lowerBound
        }
        if extend { select(min(anchor, i)..<max(anchor, i), anchor: anchor) } else { select(i..<i) }
    }

    override func moveLeft(_ sender: Any?) { move(by: logicalStep(visualLeft: true), extend: false) }
    override func moveRight(_ sender: Any?) { move(by: logicalStep(visualLeft: false), extend: false) }
    override func moveLeftAndModifySelection(_ sender: Any?) { move(by: logicalStep(visualLeft: true), extend: true) }
    override func moveRightAndModifySelection(_ sender: Any?) { move(by: logicalStep(visualLeft: false), extend: true) }
    override func moveForward(_ sender: Any?) { move(by: 1, extend: false) }
    override func moveBackward(_ sender: Any?) { move(by: -1, extend: false) }

    func moveLine(_ dir: Int, extend: Bool) {
        guard let r = renderer, let k = r.lineIndex(at: activeEnd) else { return }
        let target = k + dir
        guard r.textLines.indices.contains(target) else {
            let to = dir < 0 ? (r.storyRange(at: activeEnd)?.lowerBound ?? 0) : activeEnd
            return extend ? select(min(anchor, to)..<max(anchor, to), anchor: anchor) : select(to..<to)
        }
        let x = desiredX ?? r.caret(at: activeEnd).map { Double($0.rect.midX) } ?? 0
        // Same horizontal place on the target line, measured within its column.
        let fromCol = r.textLines[k].column, toCol = r.textLines[target].column
        let i = r.index(onLine: target, x: x - fromCol.minX + toCol.minX)
        if extend { select(min(anchor, i)..<max(anchor, i), anchor: anchor, keepColumn: true) }
        else { select(i..<i, keepColumn: true) }
        desiredX = x - fromCol.minX + toCol.minX
    }

    /// Next or previous word start (forward: after the word and its spaces).
    func wordBoundary(from i: Int, forward: Bool) -> Int {
        var j = i
        if forward {
            while j < units.count && units[j] > 0x20 { j += 1 }
            while j < units.count && units[j] == 0x20 { j += 1 }
        } else {
            while j > 0 && units[j - 1] == 0x20 { j -= 1 }
            while j > 0 && units[j - 1] > 0x20 { j -= 1 }
        }
        return j
    }

    func moveWord(visualLeft: Bool, extend: Bool) {
        let forward = logicalStep(visualLeft: visualLeft) > 0
        let i = wordBoundary(from: activeEnd, forward: forward)
        if extend { select(min(anchor, i)..<max(anchor, i), anchor: anchor) } else { select(i..<i) }
    }

    override func moveWordLeft(_ sender: Any?) { moveWord(visualLeft: true, extend: false) }
    override func moveWordRight(_ sender: Any?) { moveWord(visualLeft: false, extend: false) }
    override func moveWordLeftAndModifySelection(_ sender: Any?) { moveWord(visualLeft: true, extend: true) }
    override func moveWordRightAndModifySelection(_ sender: Any?) { moveWord(visualLeft: false, extend: true) }

    override func deleteWordForward(_ sender: Any?) {
        guard selection.isEmpty else { return deleteForward(sender) }
        let e = wordBoundary(from: selection.lowerBound, forward: true)
        if e > selection.lowerBound { edit(selection.lowerBound..<e, with: [], action: String(localized: "Delete")) }
    }

    /// Start of this paragraph (or of the previous one when already at a start), or start of the next.
    func paragraphBoundary(from i: Int, forward: Bool) -> Int {
        var j = i
        if forward {
            while j < units.count && units[j] != 0x0D { j += 1 }
            return min(units.count, j + 1)
        }
        if j > 0 && units[j - 1] == 0x0D { j -= 1 }
        while j > 0 && units[j - 1] != 0x0D { j -= 1 }
        return j
    }

    func moveParagraph(forward: Bool, extend: Bool) {
        let i = paragraphBoundary(from: activeEnd, forward: forward)
        if extend { select(min(anchor, i)..<max(anchor, i), anchor: anchor) } else { select(i..<i) }
    }

    override func moveToBeginningOfParagraph(_ sender: Any?) { moveParagraph(forward: false, extend: false) }
    /// The end of this paragraph, before its mark (Control+E).
    override func moveToEndOfParagraph(_ sender: Any?) {
        var j = activeEnd
        while j < units.count && units[j] != 0x0D { j += 1 }
        select(j..<j)
    }
    override func moveParagraphBackwardAndModifySelection(_ sender: Any?) { moveParagraph(forward: false, extend: true) }
    override func moveParagraphForwardAndModifySelection(_ sender: Any?) { moveParagraph(forward: true, extend: true) }

    override func moveUp(_ sender: Any?) { moveLine(-1, extend: false) }
    override func moveDown(_ sender: Any?) { moveLine(1, extend: false) }
    override func moveUpAndModifySelection(_ sender: Any?) { moveLine(-1, extend: true) }
    override func moveDownAndModifySelection(_ sender: Any?) { moveLine(1, extend: true) }

    func lineEdge(start: Bool, extend: Bool) {
        guard let r = renderer, let k = r.lineIndex(at: activeEnd) else { return }
        let lr = r.textLines[k].range
        var i = start ? lr.lowerBound : lr.upperBound
        if !start { while i > lr.lowerBound && (units[i - 1] == 0x0D || (i == lr.upperBound && k + 1 < r.textLines.count && units[i - 1] == 0x20)) { i -= 1 } }
        if extend { select(min(anchor, i)..<max(anchor, i), anchor: anchor) } else { select(i..<i) }
    }

    override func moveToBeginningOfLine(_ sender: Any?) { lineEdge(start: true, extend: false) }
    override func moveToEndOfLine(_ sender: Any?) { lineEdge(start: false, extend: false) }
    override func moveToBeginningOfLineAndModifySelection(_ sender: Any?) { lineEdge(start: true, extend: true) }
    override func moveToEndOfLineAndModifySelection(_ sender: Any?) { lineEdge(start: false, extend: true) }
    override func moveToLeftEndOfLine(_ sender: Any?) { lineEdge(start: !(renderer?.isRightToLeft(at: activeEnd) ?? true), extend: false) }
    override func moveToRightEndOfLine(_ sender: Any?) { lineEdge(start: renderer?.isRightToLeft(at: activeEnd) ?? true, extend: false) }

    override func moveToBeginningOfDocument(_ sender: Any?) {
        let i = renderer?.storyRange(at: activeEnd)?.lowerBound ?? 0
        select(i..<i)
    }

    override func moveToEndOfDocument(_ sender: Any?) {
        guard let s = renderer?.storyRange(at: activeEnd) else { return }
        let i = units[s.upperBound - 1] == 0x0D ? s.upperBound - 1 : s.upperBound
        select(i..<i)
    }

    override func moveToBeginningOfDocumentAndModifySelection(_ sender: Any?) {
        let i = renderer?.storyRange(at: activeEnd)?.lowerBound ?? 0
        select(min(anchor, i)..<max(anchor, i), anchor: anchor)
    }

    override func moveToEndOfDocumentAndModifySelection(_ sender: Any?) {
        guard let s = renderer?.storyRange(at: activeEnd) else { return }
        let i = units[s.upperBound - 1] == 0x0D ? s.upperBound - 1 : s.upperBound
        select(min(anchor, i)..<max(anchor, i), anchor: anchor)
    }

    override func selectAll(_ sender: Any?) {
        if tool == .arrow { selectAllObjects(); return }
        guard let s = renderer?.storyRange(at: activeEnd) ?? renderer?.storyRanges.first else { return }
        select(s)
    }

    override func cancelOperation(_ sender: Any?) {}

    // MARK: clipboard

    /// Our own clipboard type: text with its formatting (TextClip). Other apps read the plain text beside it.
    static let clipType = NSPasteboard.PasteboardType((Bundle.main.bundleIdentifier ?? "local.urdupublisher") + ".formatted-text")
    /// The pasteboard used for Cut, Copy and Paste; headless checks swap in a private one.
    static var clipboard: NSPasteboard = .general

    @objc func copy(_ sender: Any?) {
        if tool == .arrow || tool == .rotate { if !copyObjects() { NSSound.beep() }; return }
        guard !selection.isEmpty else { return }
        let pb = Self.clipboard
        pb.clearContents()
        if let main = document?.file?.main, main.isUnicodeText {
            let clip = main.textClip(selection)
            pb.declareTypes([Self.clipType, .string], owner: nil)
            if let data = try? JSONEncoder().encode(clip) { pb.setData(data, forType: Self.clipType) }
            pb.setString(clip.plainText, forType: .string)
            return
        }
        var out: [UInt16] = []
        for u in units[selection] {
            if u == 0x0D { out.append(0x0A) } else if u >= 0x20 || u == 0x09 { out.append(u) }
        }
        pb.setString(String(decoding: out, as: UTF16.self), forType: .string)
    }

    @objc func cut(_ sender: Any?) {
        if tool == .arrow || tool == .rotate { cutObjects(); return }
        guard !selection.isEmpty else { return }
        guard canReplace(selection) else { NSSound.beep(); return }
        copy(sender)
        edit(selection, with: [], action: String(localized: "Cut"))
    }

    @objc func paste(_ sender: Any?) {
        let pb = Self.clipboard
        // Objects (or, in picture edit mode, a picture): the paste cursor.
        if tool == .arrow || tool == .rotate { if !pasteObjects() { NSSound.beep() }; return }
        if pb.data(forType: Self.objectClipType) != nil, pb.string(forType: .string) == nil, pasteObjects() { return }
        if let data = pb.data(forType: Self.clipType), let clip = try? JSONDecoder().decode(TextClip.self, from: data),
           let doc = document, doc.file?.main.isUnicodeText == true {
            guard canReplace(selection), let main = doc.file?.main, TableEdit.rule(replacing: selection, in: main) == .allowed else {
                NSSound.beep(); return
            }
            if TableEdit.table(at: selection.lowerBound, in: main) != nil, TableEdit.holdsCells(clip) {
                let a = NSAlert()
                a.messageText = String(localized: "Can't paste table cells into a table cell")
                a.informativeText = String(localized: "The copied text holds table cells. Paste it outside the table, or copy only the text inside one cell.")
                Alerts.run(a, for: window) { _ in }
                return
            }
            doc.paste(clip, over: selection)
            anchor = selection.lowerBound
            return
        }
        guard let s = pb.string(forType: .string) else { return }
        let new = s.replacingOccurrences(of: "\r\n", with: "\n").utf16.compactMap { u -> UInt16? in
            if u == 0x0A || u == 0x0D || u == 0x2029 { return 0x0D }
            return u < 0x20 && u != 0x09 ? nil : u
        }
        edit(selection, with: new, action: String(localized: "Paste"))
    }

    @objc func delete(_ sender: Any?) {
        if tool == .arrow { deleteSelectedObjects(); return }
        if !selection.isEmpty { edit(selection, with: [], action: String(localized: "Delete")) }
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(exportPicture(_:)) { return pickedPicture != nil }
        switch item.action {
        case #selector(chooseArrowTool(_:)): item.state = tool == .arrow ? .on : .off; return renderer != nil
        case #selector(chooseTextTool(_:)): item.state = tool == .text ? .on : .off; return renderer != nil
        case #selector(chooseRotationTool(_:)): item.state = tool == .rotate ? .on : .off
            return renderer != nil && document?.canEditText == true
        case #selector(chooseDrawingTool(_:)), #selector(chooseLinkTool(_:)): item.state = tool.rawValue == item.tag ? .on : .off
            return renderer != nil && document?.canEditText == true
        case #selector(showObjectDialog(_:)), #selector(showRunaroundDialog(_:)), #selector(showInsetDialog(_:)):
            return tool == .arrow && !selectedObjects.isEmpty && document?.canEditText == true
        case #selector(importPicture(_:)): return pickedPictureBox != nil && document?.canEditText == true
        case #selector(placePicture(_:)): return renderer != nil && document?.canEditText == true
        case #selector(showDuplicateDialog(_:)):
            return tool == .arrow && document?.canEditText == true
                && selectedObjectRects().contains { [3, 4, 5].contains($0.object.kind) && !$0.object.isMasterCopy }
        case #selector(toggleObjectLock(_:)):
            let picked = tool == .arrow ? selectedObjectRects().filter { !$0.object.isMasterCopy } : []
            item.title = !picked.isEmpty && picked.allSatisfy(\.object.isLocked) ? String(localized: "Unlock Objects")
                                                                                  : String(localized: "Lock Objects")
            return !picked.isEmpty && document?.canEditText == true
        case #selector(sendObjectsToBack(_:)), #selector(bringObjectsToFront(_:)), #selector(toggleTopMost(_:)):
            let picked = tool == .arrow || tool == .rotate ? selectedObjectRects().filter { !$0.object.isMasterCopy && $0.object.kind != 6 } : []
            if item.action == #selector(toggleTopMost(_:)) { item.state = !picked.isEmpty && picked.allSatisfy(\.object.isTopMost) ? .on : .off }
            return !picked.isEmpty && document?.canEditText == true
        case #selector(toggleTextWrap(_:)): return validateTextWrap(item)
        case #selector(showObjectLock(_:)): return tool == .text && document?.canEditText == true
        case #selector(showHyperlink(_:)):
            return tool == .text && document?.canEditText == true
                && (!selection.isEmpty || renderer?.hyperlink(at: selection.lowerBound) != nil)
        case #selector(showBookmark(_:)): return tool == .text && document?.canEditText == true
        case #selector(showClipArt(_:)): return document?.canEditText == true
        case #selector(showTable(_:)): return validateShowTable(item)
        case #selector(showTableFormat(_:)), #selector(showTableLayout(_:)), #selector(splitTable(_:)): return validateTableItem(item)
        case #selector(showIndexEntry(_:)), #selector(toggleIndexEntries(_:)), #selector(generateIndex(_:)),
             #selector(generateContents(_:)), #selector(showAutoIndex(_:)): return validateIndexItem(item)
        case #selector(showSpelling(_:)), #selector(toggleSpellAsYouType(_:)), #selector(correctWord(_:)),
             #selector(toggleAutoSuggestion(_:)), #selector(complete(_:)), #selector(showWordCount(_:)): return validateSpellItem(item)
        case #selector(showSortText(_:)): return tool == .text && document?.canEditText == true
        case #selector(openHyperlink(_:)): return tool == .text && renderer?.hyperlink(at: selection.lowerBound) != nil
        case #selector(groupObjects(_:)):
            let picked = tool == .arrow || tool == .rotate ? selectedObjectRects().filter { [3, 4, 5].contains($0.object.kind) && !$0.object.isMasterCopy } : []
            return picked.count >= 2 && document?.canEditText == true
        case #selector(ungroupObjects(_:)):
            let picked = tool == .arrow || tool == .rotate ? selectedObjectRects().filter { $0.object.groupNumber != nil && !$0.object.isMasterCopy } : []
            return !picked.isEmpty && document?.canEditText == true
        case #selector(showFormatGuides(_:)):
            let n = guideTargets().count
            item.title = n == 2 ? String(localized: "Left & Right Page Guides…") : String(localized: "Guides…")
            return document?.canEditText == true && n > 0
        case #selector(toggleLockGuides(_:)): item.state = ViewSettings.lockGuides ? .on : .off; return true
        case #selector(toggleInvisibles(_:)):
            item.title = showInvisibles ? String(localized: "Hide Invisibles") : String(localized: "Show Invisibles")
            return true
        case #selector(toggleSnapToGuides(_:)): item.state = Self.snapsToGuides ? .on : .off; return true
        case #selector(delete(_:)) where tool == .arrow: return !selectedObjects.isEmpty && document?.canEditText == true
        // With the arrow: objects, or the picture in picture edit mode.
        case #selector(copy(_:)) where tool == .arrow || tool == .rotate:
            return selectedObjectRects().contains { [3, 4, 5].contains($0.object.kind) && !$0.object.isMasterCopy }
        case #selector(cut(_:)) where tool == .arrow || tool == .rotate:
            return document?.canEditText == true && selectedObjectRects().contains { [3, 4, 5].contains($0.object.kind) && !$0.object.isMasterCopy }
        case #selector(paste(_:)) where tool == .arrow || tool == .rotate:
            return document?.canEditText == true
                && Self.clipboard.availableType(from: [Self.objectClipType, Self.metafileType, .png, .tiff]) != nil
        case #selector(selectAll(_:)) where tool == .arrow: return true
        default: break
        }
        if let v = validateFormatItem(item) { return v }
        if let v = validateStyleItem(item) { return v }
        if let v = validateExtrasItem(item) { return v }
        if let v = validatePasteSpecial(item) { return v }
        switch item.action {
        case #selector(copy(_:)): return !selection.isEmpty
        case #selector(cut(_:)), #selector(delete(_:)): return !selection.isEmpty && document?.canEditText == true
        case #selector(paste(_:)):
            return document?.canEditText == true && Self.clipboard.availableType(from: [Self.clipType, .string, Self.objectClipType]) != nil
        default: return true
        }
    }

    // MARK: NSTextInputClient

    func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        let s = (string as? NSAttributedString) ?? NSAttributedString(string: (string as? String) ?? "")
        markedText = s.length > 0 ? s : nil
        needsDisplay = true
    }

    func unmarkText() { markedText = nil; needsDisplay = true }

    func selectedRange() -> NSRange { NSRange(location: selection.lowerBound, length: selection.count) }

    func markedRange() -> NSRange {
        guard let m = markedText else { return NSRange(location: NSNotFound, length: 0) }
        return NSRange(location: selection.lowerBound, length: m.length)
    }

    func hasMarkedText() -> Bool { markedText != nil }

    func attributedSubstring(forProposedRange range: NSRange, actualRange: NSRangePointer?) -> NSAttributedString? {
        let n = units.count
        let a = max(0, min(range.location, n)), b = max(a, min(NSMaxRange(range), n))
        actualRange?.pointee = NSRange(location: a, length: b - a)
        return NSAttributedString(string: String(decoding: units[a..<b], as: UTF16.self))
    }

    func validAttributesForMarkedText() -> [NSAttributedString.Key] { [] }

    func firstRect(forCharacterRange range: NSRange, actualRange: NSRangePointer?) -> NSRect {
        guard let r = renderer, let c = r.caret(at: max(0, min(range.location, units.count))), let window else { return .zero }
        let inWindow = convert(viewRect(page: c.page, c.rect), to: nil)
        return window.convertToScreen(inWindow)
    }

    func characterIndex(for point: NSPoint) -> Int {
        guard let window else { return NSNotFound }
        let p = convert(window.convertPoint(fromScreen: point), from: nil)
        return textIndex(at: p) ?? NSNotFound
    }
}
