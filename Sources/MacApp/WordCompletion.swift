import AppKit
import Composer
import InpFormat
import SwiftUI

/// Word suggestions (InPage: Application Preferences › Auto Suggestion, Format › Correct Word…).
/// - With Auto Suggestion on, a list of words that start with the word being typed shows under the text cursor once
///   it has two letters. Typing goes on as usual; ↓ and ↑ pick a word, Return puts the picked word in, Escape closes
///   the list, and a click on a word puts it in.
/// - Edit › Spelling › Complete Word (⌥⎋, the Mac's Complete) shows the list whenever asked.
/// - Edit › Spelling › Correct Word shows the corrections for the word at the text cursor.
@MainActor enum WordCompletion {
    static var autoOverride: Bool?
    /// Off by default (our choice; InPage's default isn't known).
    static var auto: Bool {
        get { autoOverride ?? UserDefaults.standard.bool(forKey: "AutoSuggestion") }
        set { if autoOverride != nil { autoOverride = newValue } else { UserDefaults.standard.set(newValue, forKey: "AutoSuggestion") } }
    }
}

@MainActor final class CompletionModel: ObservableObject {
    @Published var words: [String] = []
    @Published var picked: Int?
    var range: Range<Int> = 0..<0
    weak var view: PagesView?
}

struct CompletionListView: View {
    @ObservedObject var model: CompletionModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(model.words.enumerated()), id: \.offset) { i, w in
                Text(w)
                    .font(.system(size: 15))
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.horizontal, 8).padding(.vertical, 2)
                    .background(i == model.picked ? Color.accentColor.opacity(0.3) : Color.clear)
                    .contentShape(Rectangle())
                    .onTapGesture { model.picked = i; model.view?.acceptCompletion() }
            }
        }
        .padding(.vertical, 4)
        .frame(minWidth: 140)
        .background(Color(nsColor: .controlBackgroundColor))
        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color(nsColor: .separatorColor)))
    }
}

/// A small window under the text cursor that never takes the keyboard from the document.
@MainActor final class CompletionPanel {
    static let shared = CompletionPanel()
    let model = CompletionModel()
    private lazy var panel: NSPanel = {
        let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        p.isFloatingPanel = true
        p.hidesOnDeactivate = true
        p.becomesKeyOnlyIfNeeded = true
        p.hasShadow = true
        p.contentView = NSHostingView(rootView: CompletionListView(model: model))
        return p
    }()

    var isShown: Bool { panel.isVisible && !model.words.isEmpty }

    func show(_ words: [String], for range: Range<Int>, in view: PagesView) {
        guard !words.isEmpty, let caret = view.caretViewRect(), let window = view.window else { hide(); return }
        model.words = words; model.picked = nil; model.range = range; model.view = view
        let size = panel.contentView?.fittingSize ?? NSSize(width: 160, height: 120)
        let inWindow = view.convert(caret, to: nil)
        let onScreen = window.convertToScreen(inWindow)
        panel.setFrame(NSRect(x: onScreen.maxX - size.width, y: onScreen.minY - size.height - 4, width: size.width, height: size.height),
                       display: true)
        if panel.parent == nil { window.addChildWindow(panel, ordered: .above) }
        panel.orderFront(nil)
        NSLog("complete: %@", words.joined(separator: " "))
    }

    func hide() {
        guard panel.isVisible || !model.words.isEmpty else { return }
        panel.parent?.removeChildWindow(panel)
        panel.orderOut(nil)
        model.words = []
    }
}

extension PagesView {
    /// The word ending at the text cursor (letters before it, none after), or nil.
    func wordBeforeCaret() -> Range<Int>? {
        guard selection.isEmpty, renderer != nil else { return nil }
        let u = units, e = selection.lowerBound
        if e < u.count, TextSearch.isWordUnit(u[e]) { return nil }
        var a = e
        while a > 0, TextSearch.isWordUnit(u[a - 1]) { a -= 1 }
        return a < e ? a..<e : nil
    }

    /// After typing: the list follows the word, when Auto Suggestion is on.
    func updateCompletion() {
        guard WordCompletion.auto, tool == .text, let r = wordBeforeCaret(), r.count >= 2 else { CompletionPanel.shared.hide(); return }
        let word = String(decoding: units[r], as: UTF16.self)
        CompletionPanel.shared.show(Spelling.checker.completions(for: word, limit: 6), for: r, in: self)
    }

    /// Edit › Spelling › Complete Word (⌥⎋).
    override func complete(_ sender: Any?) {
        guard tool == .text, let r = wordBeforeCaret() else { NSSound.beep(); return }
        let words = Spelling.checker.completions(for: String(decoding: units[r], as: UTF16.self), limit: 8)
        if words.isEmpty { NSSound.beep(); return }
        CompletionPanel.shared.show(words, for: r, in: self)
    }

    /// ↓ ↑ Return and Escape while the list shows; true when the key was used.
    func completionKeyDown(_ event: NSEvent) -> Bool {
        let p = CompletionPanel.shared
        guard p.isShown, event.modifierFlags.intersection([.command, .option, .control]).isEmpty else { return false }
        let m = p.model
        switch event.keyCode {
        case 125: m.picked = min((m.picked ?? -1) + 1, m.words.count - 1); return true
        case 126: m.picked = m.picked.map { max(0, $0 - 1) }; return true
        case 36, 76:
            guard m.picked != nil else { p.hide(); return false }
            acceptCompletion(); return true
        case 53: p.hide(); return true
        default: return false
        }
    }

    func acceptCompletion() {
        let m = CompletionPanel.shared.model
        guard let i = m.picked, m.words.indices.contains(i), m.range.upperBound <= units.count, selection.isEmpty,
              selection.lowerBound == m.range.upperBound else { CompletionPanel.shared.hide(); return }
        let word = m.words[i]
        CompletionPanel.shared.hide()
        edit(m.range, with: Array(word.utf16), action: String(localized: "Word Completion"))
        NSLog("complete: took '%@'", word)
    }

    /// Edit › Spelling › Correct Word: the corrections for the word at the text cursor (InPage's Correct Word…).
    @IBAction func correctWord(_ sender: Any?) {
        guard tool == .text, let r = renderer else { NSSound.beep(); return }
        let at = selection.lowerBound
        guard let (range, word) = SpellChecker.words(in: units, within: r.storyRange(at: at) ?? 0..<units.count)
                .first(where: { $0.range.contains(at) || $0.range.upperBound == at }),
              let kind = Spelling.checker.check(word) else {
            NSSound.beep(); NSLog("correct: nothing to correct"); return
        }
        let menu = spellingMenu(for: SpellChecker.Finding(range: range, word: word, kind: kind, urdu: SpellChecker.isUrdu(word)))
        NSLog("correct: %@", menu.items.map(\.title).joined(separator: " | "))
        if UserDefaults.standard.string(forKey: "DebugObjects") != nil { return }
        let point = caretViewRect().map { CGPoint(x: $0.midX, y: $0.maxY + 2) } ?? .zero
        menu.popUp(positioning: nil, at: point, in: self)
    }

    @IBAction func toggleAutoSuggestion(_ sender: Any?) {
        WordCompletion.auto.toggle()
        if !WordCompletion.auto { CompletionPanel.shared.hide() }
    }
}

extension PagesView {
    /// Edit › Word Count… (InPage: Utilities › Word Count): the story with the text cursor.
    @IBAction func showWordCount(_ sender: Any?) {
        guard let r = renderer, let story = r.storyRange(at: selection.lowerBound) ?? r.storyRanges.first else { NSSound.beep(); return }
        let c = r.counts(story: story)
        let a = NSAlert()
        a.messageText = String(localized: "Word Count")
        a.informativeText = String(localized: "Words: \(c.words)\nLines: \(c.lines)\nCharacters: \(c.characters)\nParagraphs: \(c.paragraphs)\n\nIn the story with the text cursor.")
        a.addButton(withTitle: String(localized: "OK"))
        Alerts.run(a, for: window) { _ in }
    }
}
