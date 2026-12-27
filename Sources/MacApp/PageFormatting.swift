import AppKit
import Composer
import SwiftUI

/// Format menu: character and paragraph formatting of the selection (……). Each command applies to the selected
/// text (paragraph commands to every paragraph the selection touches); character commands with no selection set
/// the format for the next text typed.
extension PagesView {
    var currentFormat: SelectionFormat? { document?.formatAtSelection() }

    private func char(_ name: String, _ build: (inout CharChange, SelectionFormat) -> Void) {
        guard let f = currentFormat else { NSSound.beep(); return }
        var c = CharChange()
        build(&c, f)
        document?.applyFormat(char: c, actionName: name)
    }

    private func para(_ name: String, _ build: (inout ParaChange, SelectionFormat) -> Void) {
        guard let f = currentFormat else { NSSound.beep(); return }
        var p = ParaChange()
        build(&p, f)
        document?.applyFormat(para: p, actionName: name)
    }

    @IBAction func toggleBold(_ sender: Any?) {
        char(String(localized: "Bold")) { c, f in c.bold = f.char.weight < 600 }
    }
    @IBAction func toggleItalic(_ sender: Any?) {
        char(String(localized: "Italic")) { c, f in c.italic = !f.char.italic }
    }
    @IBAction func toggleUnderline(_ sender: Any?) {
        char(String(localized: "Underline")) { c, f in c.emphasis = f.char.underline == 0 ? PageRenderer.Emphasis.single : 0 }
    }
    @IBAction func toggleOutline(_ sender: Any?) {
        char(String(localized: "Outline")) { c, f in c.outline = !f.char.outline }
    }
    /// Size steps (InPage's Ctrl+F9 / Ctrl+F10): 1 pt per press.
    @IBAction func biggerText(_ sender: Any?) {
        char(String(localized: "Font Size")) { c, f in c.size = min(1024, (f.char.size + 1).rounded()) }
    }
    @IBAction func smallerText(_ sender: Any?) {
        char(String(localized: "Font Size")) { c, f in c.size = max(1, (f.char.size - 1).rounded()) }
    }
    /// Spacing steps (InPage's Ctrl+F5 / Ctrl+F6): 1% of the size per press.
    @IBAction func tighterSpacing(_ sender: Any?) {
        char(String(localized: "Spacing")) { c, f in c.spacingPercent = (f.char.spacing / f.char.size * 100).rounded() - 1 }
    }
    @IBAction func looserSpacing(_ sender: Any?) {
        char(String(localized: "Spacing")) { c, f in c.spacingPercent = (f.char.spacing / f.char.size * 100).rounded() + 1 }
    }

    /// Baseline shift steps (InPage's Ctrl+F7 / Ctrl+F8): 1 pt per press; up is negative.
    @IBAction func raiseBaseline(_ sender: Any?) {
        char(String(localized: "Baseline Shift")) { c, f in c.baselineShift = (f.char.baselineShift - 1).rounded() }
    }
    @IBAction func lowerBaseline(_ sender: Any?) {
        char(String(localized: "Baseline Shift")) { c, f in c.baselineShift = (f.char.baselineShift + 1).rounded() }
    }
    /// Scaling steps (InPage 4.1's Ctrl+Shift+F8 narrower / F7 wider): 5% per press, within 10–2000%.
    @IBAction func narrowerText(_ sender: Any?) {
        char(String(localized: "Scaling")) { c, f in c.widthPercent = FormatSteps.scaling(from: f.char.widthPermille, wider: false) }
    }
    @IBAction func widerText(_ sender: Any?) {
        char(String(localized: "Scaling")) { c, f in c.widthPercent = FormatSteps.scaling(from: f.char.widthPermille, wider: true) }
    }
    /// Line height steps (InPage 4.1's Ctrl+Shift+F5 / F6): 1,000 units per press (0.5 pt, if the step is in the
    /// file's 1/2000 pt: a hypothesis); from automatic, the font's own height.
    @IBAction func tighterLeading(_ sender: Any?) {
        para(String(localized: "Line Height")) { p, f in
            p.lineSpacing = FormatSteps.lineSpacing(current: f.para.lineSpacing, automaticHeight: Self.fontHeight(f), looser: false)
        }
    }
    @IBAction func looserLeading(_ sender: Any?) {
        para(String(localized: "Line Height")) { p, f in
            p.lineSpacing = FormatSteps.lineSpacing(current: f.para.lineSpacing, automaticHeight: Self.fontHeight(f), looser: true)
        }
    }
    /// The font's own height at the selection's size (where an automatic line height starts stepping).
    static func fontHeight(_ f: SelectionFormat) -> Double {
        let m = TypeSettings.lineMetrics(size: f.char.size)
        return m.a + m.d
    }

    /// Format › Number Shapes: the selection's digits become Urdu, Arabic, Persian or English digits. Urdu and
    /// Persian share the same characters; their Language (Urdu or Persian) gives the shapes. One undo step.
    @objc func setNumberShapes(_ sender: Any?) {
        let tag = (sender as? NSMenuItem)?.tag ?? 0
        guard let doc = document, !selection.isEmpty else { NSSound.beep(); return }
        let sel = selection, u = units
        func digit(_ x: UInt16) -> UInt16? {
            switch x {
            case 0x30...0x39: return x - 0x30
            case 0x660...0x669: return x - 0x660
            case 0x6F0...0x6F9: return x - 0x6F0
            default: return nil
            }
        }
        let base: UInt16 = [0x6F0, 0x660, 0x6F0, 0x30][min(3, max(0, tag))]
        let spots = sel.filter { digit(u[$0]) != nil }
        guard !spots.isEmpty else { NSSound.beep(); return }
        // Runs of digits, for their Language.
        var groups: [Range<Int>] = []
        for i in spots {
            if let last = groups.last, last.upperBound == i { groups[groups.count - 1] = last.lowerBound..<i + 1 }
            else { groups.append(i..<i + 1) }
        }
        doc.changeMain(actionName: String(localized: "Number Shapes")) { main, cal in
            for i in spots.reversed() where u[i] != base + digit(u[i])! {
                try StoryComposer().edit(&main, replacing: i..<i + 1, with: [base + digit(u[i])!], calibration: cal)
            }
            if tag < 3 {
                var c = CharChange(); c.subLanguage = tag
                for g in groups { try Formatter.apply(c, to: g, in: &main, calibration: cal) }
            }
        }
        NSLog("number shapes: %d digits → %@", spots.count, ["Urdu", "Arabic", "Persian", "English"][min(3, max(0, tag))])
    }

    @IBAction func alignParagraph(_ sender: Any?) {
        guard let tag = (sender as? NSMenuItem)?.tag else { return }
        para(String(localized: "Alignment")) { p, _ in p.alignment = tag }
    }
    @IBAction func setParagraphDirection(_ sender: Any?) {
        guard let tag = (sender as? NSMenuItem)?.tag else { return }
        para(String(localized: "Paragraph Direction")) { p, _ in p.rightToLeft = tag == 1 }
    }

    @IBAction func showCharacterDialog(_ sender: Any?) {
        guard let doc = document, let f = currentFormat, let file = doc.file, let window else { NSSound.beep(); return }
        let colours = file.main.colourList.map(\.name)
        let fonts = FormatResolver(file.main).fontNames
        presentSheet(in: window) { done in
            CharacterDialog(start: CharacterDialog.Values(f), colours: colours, documentFonts: fonts) { change in
                if let change, !change.isEmpty { doc.applyFormat(char: change, actionName: String(localized: "Character")) }
                done()
            }
        }
    }

    @IBAction func showParagraphDialog(_ sender: Any?) {
        guard let doc = document, let f = currentFormat, let window else { NSSound.beep(); return }
        presentSheet(in: window) { done in
            ParagraphDialog(start: ParagraphDialog.Values(f.para)) { change in
                if let change, !change.isEmpty { doc.applyFormat(para: change, actionName: String(localized: "Paragraph")) }
                done()
            }
        }
    }

    private func presentSheet<V: View>(in window: NSWindow, _ make: (@escaping () -> Void) -> V) {
        var sheet: NSWindow?
        let view = make { [weak window] in if let sheet { window?.endSheet(sheet) } }
        sheet = NSWindow(contentViewController: NSHostingController(rootView: view))
        window.beginSheet(sheet!)
    }

    /// Format › Keep Characters Together: the selection's spaces become no-break spaces, so no line breaks inside
    /// it; on text kept together already, back to ordinary spaces. One undo step.
    @objc func keepCharactersTogether(_ sender: Any?) {
        guard let doc = document, !selection.isEmpty else { NSSound.beep(); return }
        let sel = selection, u = units
        let join = u[sel].contains(0x20)
        let (from, to): (UInt16, UInt16) = join ? (0x20, 0xA0) : (0xA0, 0x20)
        let spots = sel.filter { u[$0] == from }
        guard !spots.isEmpty else { NSSound.beep(); return }
        doc.changeMain(actionName: String(localized: "Keep Characters Together")) { main, cal in
            for i in spots.reversed() { try StoryComposer().edit(&main, replacing: i..<i + 1, with: [to], calibration: cal) }
        }
        NSLog("keep together: %d spaces %@", spots.count, join ? "joined" : "released")
    }

    /// Checkmarks and enabling for the Format menu.
    func validateFormatItem(_ item: NSMenuItem) -> Bool? {
        let formatActions: [Selector] = [
            #selector(toggleBold(_:)), #selector(toggleItalic(_:)), #selector(toggleUnderline(_:)),
            #selector(toggleOutline(_:)), #selector(biggerText(_:)), #selector(smallerText(_:)),
            #selector(tighterSpacing(_:)), #selector(looserSpacing(_:)), #selector(alignParagraph(_:)),
            #selector(setParagraphDirection(_:)), #selector(showCharacterDialog(_:)), #selector(showParagraphDialog(_:)),
            #selector(raiseBaseline(_:)), #selector(lowerBaseline(_:)), #selector(narrowerText(_:)), #selector(widerText(_:)),
            #selector(tighterLeading(_:)), #selector(looserLeading(_:)),
        ]
        if item.action == #selector(setNumberShapes(_:)) {
            let sel = selection, u = units
            return document?.canEditText == true && sel.upperBound <= u.count
                && u[sel].contains { (0x30...0x39).contains($0) || (0x660...0x669).contains($0) || (0x6F0...0x6F9).contains($0) }
        }
        if item.action == #selector(keepCharactersTogether(_:)) {
            let sel = selection, u = units
            let inside = sel.upperBound <= u.count ? u[sel] : []
            item.state = !inside.contains(0x20) && inside.contains(0xA0) ? .on : .off
            return document?.canEditText == true && (inside.contains(0x20) || inside.contains(0xA0))
        }
        guard let action = item.action, formatActions.contains(action) else { return nil }
        guard document?.canEditText == true, let f = currentFormat else { item.state = .off; return false }
        switch action {
        case #selector(toggleBold(_:)): item.state = f.char.weight >= 600 ? .on : .off
        case #selector(toggleItalic(_:)): item.state = f.char.italic ? .on : .off
        case #selector(toggleUnderline(_:)): item.state = f.char.underline == PageRenderer.Emphasis.single ? .on : .off
        case #selector(toggleOutline(_:)): item.state = f.char.outline ? .on : .off
        case #selector(alignParagraph(_:)): item.state = f.para.alignment == item.tag ? .on : .off
        case #selector(setParagraphDirection(_:)): item.state = f.para.rightToLeft == (item.tag == 1) ? .on : .off
        default: break
        }
        return true
    }
}

/// Style sheets on the page: the Style submenu, ⌃⇧ keys, the Style Sheets dialog, redefining a style.
extension PagesView {
    static func styleSlot(_ sender: Any?) -> Int? {
        guard let item = sender as? NSMenuItem else { return nil }
        return item.tag == StyleMenuDelegate.firstStyleTag ? (item.representedObject as? Int) : item.tag
    }

    @IBAction func applyStyleSheet(_ sender: Any?) {
        guard let slot = Self.styleSlot(sender) else { return }
        document?.applyStyle(slot)
    }

    /// Re-applies the paragraph's own style and drops all local formatting in the selection's paragraphs.
    @IBAction func clearLocalFormatting(_ sender: Any?) {
        guard let f = currentFormat else { NSSound.beep(); return }
        document?.applyStyle(f.style, clearCharacter: true)
    }

    /// Applies a style by its ⌃⇧ key. Returns true when a style has that key.
    /// Paragraph styles are looked up first, then character styles (as InPage does).
    func applyStyleKey(_ event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard mods.contains(.control), mods.contains(.shift), !mods.contains(.command), !mods.contains(.option),
              let ch = event.charactersIgnoringModifiers?.uppercased().first, let main = document?.file?.main else { return false }
        if let st = main.styleList.first(where: { $0.key == ch }) {
            document?.applyStyle(st.slot)
            return true
        }
        if let st = main.charStyleList.first(where: { $0.key == ch }) {
            document?.applyCharStyle(st.slot)
            return true
        }
        return false
    }

    @IBAction func applyCharStyleSheet(_ sender: Any?) {
        guard let item = sender as? NSMenuItem else { return }
        document?.applyCharStyle(item.tag)
    }

    @IBAction func showCharStyleSheets(_ sender: Any?) {
        guard let doc = document, let main = doc.file?.main, doc.canEditText, let window else { NSSound.beep(); return }
        let model = CharStyleSheetsModel(main: main, current: currentFormat?.charStyle)
        var sheet: NSWindow?
        let view = CharStyleSheetsDialog(model: model) { [weak window, weak doc] result in
            if let sheet { window?.endSheet(sheet) }
            guard let doc, let result else { return }
            if model.main != main { doc.commitCharStyleSheets(model.main, changed: model.changed) }
            if result >= 0 { doc.applyCharStyle(result) }
        }
        sheet = NSWindow(contentViewController: NSHostingController(rootView: view))
        window.beginSheet(sheet!)
    }

    @IBAction func redefineStyleFromSelection(_ sender: Any?) {
        guard let doc = document, let f = currentFormat, let window,
              let st = doc.file?.main.styleList.first(where: { $0.slot == f.style }) else { NSSound.beep(); return }
        let alert = NSAlert()
        alert.messageText = String(localized: "Redefine style sheet \(st.name) from the formatting of the selected text?")
        alert.informativeText = String(localized: "Every paragraph that uses it will change.")
        alert.addButton(withTitle: String(localized: "Redefine"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.beginSheetModal(for: window) { response in
            guard response == .alertFirstButtonReturn else { return }
            let sel = doc.selection
            doc.changeMain(actionName: String(localized: "Redefine Style Sheet")) { main, cal in
                _ = try Formatter.redefineStyle(from: sel, in: &main, calibration: cal)
            }
        }
    }

    @IBAction func showStyleSheets(_ sender: Any?) {
        guard let doc = document, let main = doc.file?.main, doc.canEditText, let window else { NSSound.beep(); return }
        let model = StyleSheetsModel(main: main, current: currentFormat?.style ?? 0)
        var sheet: NSWindow?
        let view = StyleSheetsDialog(model: model) { [weak window, weak doc] result in
            if let sheet { window?.endSheet(sheet) }
            guard let doc, let result else { return }
            if model.main != main { doc.commitStyleSheets(model.main, changed: model.changed) }
            if result >= 0 { doc.applyStyle(result) }
        }
        sheet = NSWindow(contentViewController: NSHostingController(rootView: view))
        window.beginSheet(sheet!)
    }

    func validateStyleItem(_ item: NSMenuItem) -> Bool? {
        switch item.action {
        case #selector(applyStyleSheet(_:)):
            guard document?.canEditText == true, let f = currentFormat else { return false }
            item.state = Self.styleSlot(item) == f.style ? .on : .off
            return true
        case #selector(applyCharStyleSheet(_:)):
            guard document?.canEditText == true, let f = currentFormat else { return false }
            item.state = item.tag == f.charStyle ? .on : .off
            return true
        case #selector(clearLocalFormatting(_:)), #selector(redefineStyleFromSelection(_:)), #selector(showStyleSheets(_:)),
             #selector(showCharStyleSheets(_:)):
            return document?.canEditText == true
        default:
            return nil
        }
    }
}

/// Tabs, rules, bullets and numbering (…).
extension PagesView {
    func sheet<V: View>(_ make: (@escaping () -> Void) -> V) {
        guard let window else { return }
        var sheet: NSWindow?
        let view = make { [weak window] in if let sheet { window?.endSheet(sheet) } }
        sheet = NSWindow(contentViewController: NSHostingController(rootView: view))
        window.beginSheet(sheet!)
    }

    @IBAction func showTabsDialog(_ sender: Any?) {
        guard let doc = document, let f = currentFormat, doc.canEditText else { NSSound.beep(); return }
        sheet { close in
            TabsDialog(tabs: f.para.tabs, defaultTab: f.para.defaultTab, rightToLeft: f.para.rightToLeft) { tabs, d in
                if tabs != nil || d != nil { doc.setTabs(tabs ?? f.para.tabs, defaultTab: d) }
                close()
            }
        }
    }

    @IBAction func showBordersDialog(_ sender: Any?) {
        guard let doc = document, let f = currentFormat, doc.canEditText else { NSSound.beep(); return }
        let colours = doc.file?.main.colourList ?? []
        sheet { close in
            BordersDialog(start: f.para, colours: colours) { c in
                if let c, !c.isEmpty { doc.applyFormat(para: c, actionName: String(localized: "Borders")) }
                close()
            }
        }
    }

    /// Tag 0 opens on bullets, 1 on numbers.
    @IBAction func showBulletsDialog(_ sender: Any?) {
        guard let doc = document, let f = currentFormat, doc.canEditText else { NSSound.beep(); return }
        let numbers = (sender as? NSMenuItem)?.tag == 1
        sheet { close in
            BulletsDialog(start: f.para, defaults: ListDefaults.saved, preferNumbers: numbers) { c, d in
                if let d { ListDefaults.saved = d }
                if let c { doc.setBullets(c) }
                close()
            }
        }
    }

    @IBAction func increaseListLevel(_ sender: Any?) { document?.changeListLevel(by: 1) }
    /// Format › Bulleted List, Numbered List, Multi-level List (tags 0, 1, 2): InPage's paragraph palette buttons.
    @IBAction func toggleList(_ sender: Any?) {
        guard let doc = document, doc.canEditText else { NSSound.beep(); return }
        doc.toggleList(Self.listKind((sender as? NSMenuItem)?.tag ?? 0))
    }
    static func listKind(_ tag: Int) -> ListKind { tag == 1 ? .number : tag == 2 ? .multiLevel : .bullet }
    @IBAction func decreaseListLevel(_ sender: Any?) { document?.changeListLevel(by: -1) }

    func validateExtrasItem(_ item: NSMenuItem) -> Bool? {
        switch item.action {
        case #selector(toggleTabMode(_:)):
            item.state = tabMode != nil ? .on : .off
            return document?.canEditText == true
        case #selector(showTabsDialog(_:)), #selector(showBordersDialog(_:)), #selector(showHyphenationDialog(_:)), #selector(showBulletsDialog(_:)),
             #selector(showDefineColours(_:)):
            return document?.canEditText == true
        case #selector(increaseListLevel(_:)), #selector(decreaseListLevel(_:)):
            return document?.canEditText == true && (currentFormat?.para.bullet.isList ?? false)
        case #selector(toggleList(_:)):
            let b = currentFormat?.para.bullet ?? BulletFormat()
            item.state = Self.listKind(item.tag).matches(b) ? .on : .off
            return document?.canEditText == true
        default: return nil
        }
    }
}
