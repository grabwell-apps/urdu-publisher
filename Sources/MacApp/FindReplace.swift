import AppKit
import Composer
import InpFormat
import SwiftUI

/// Edit › Find › Find and Replace… (InPage's Find Replace dialog): Find Text, Replace With, From Beginning, Match Case,
/// Match Word, Context, Find Next, Replace and Find, Replace All, Search Count, the English/Urdu toggle and Close. It
/// searches the story holding the text cursor (InPage: the text chain); a find selects the text, and nothing found
/// gives InPage 4.1's message, "The search text is not found." (its help says it beeps). Search Count keeps our rule:
/// it counts with the Match case and Whole word ticks (4.1 always counts whole-word, case-sensitive matches).
@MainActor final class FindModel: ObservableObject {
    static let shared = FindModel()
    @Published var find = ""
    @Published var replace = ""
    @Published var fromBeginning = false
    @Published var matchCase = false
    @Published var matchWord = false
    @Published var context = ""
    @Published var status = ""

    var options: TextSearch.Options { TextSearch.Options(matchCase: matchCase, wholeWord: matchWord) }

    /// The page view of the document being searched: the main window's, else the frontmost document's.
    var target: PagesView? {
        if let wc = NSApp.mainWindow?.windowController as? DocumentWindowController { return wc.pagesView }
        return NSApp.orderedWindows.lazy.compactMap { ($0.windowController as? DocumentWindowController)?.pagesView }.first
    }

    private func scope(_ v: PagesView) -> Range<Int>? {
        guard let r = v.renderer else { return nil }
        return r.storyRange(at: v.selection.lowerBound) ?? r.storyRanges.first
    }

    @discardableResult
    func findNext(backwards: Bool = false) -> Bool {
        guard let v = target, let within = scope(v), !find.isEmpty else { NSSound.beep(); return false }
        let start: Int
        if fromBeginning { start = backwards ? within.upperBound : within.lowerBound; fromBeginning = false }
        else { start = backwards ? v.selection.lowerBound : v.selection.upperBound }
        guard let r = TextSearch.find(Array(find.utf16), in: v.units, within: within, from: start, options: options,
                                      backwards: backwards) else {
            context = ""
            NSLog("find: '%@' not found", find)
            notFound(v)
            return false
        }
        v.window?.makeFirstResponder(v)
        v.select(r)
        context = TextSearch.context(of: r, in: v.units, within: within)
        status = ""
        NSLog("find: '%@' at %d", find, r.lowerBound)
        return true
    }

    /// Replace and Find: replaces the selection when it is the text looked for, then finds the next.
    func replaceAndFind() {
        guard let v = target, !find.isEmpty else { NSSound.beep(); return }
        let needle = Array(find.utf16)
        let sel = v.selection
        if sel.count == needle.count, let within = scope(v),
           TextSearch.find(needle, in: v.units, within: within, from: sel.lowerBound, options: options)?.lowerBound == sel.lowerBound {
            v.edit(sel, with: Array(replace.utf16), action: String(localized: "Replace"))
        }
        findNext()
    }

    /// Replace All: every match in the story (from the cursor on, or all of it with From Beginning), one undo step.
    func replaceAll() {
        guard let v = target, let doc = v.document, let within = scope(v), !find.isEmpty else { NSSound.beep(); return }
        let matches = TextSearch.all(Array(find.utf16), in: v.units, within: within,
                                     from: fromBeginning ? within.lowerBound : v.selection.lowerBound, options: options)
            .filter { v.canReplace($0) }
        // From Beginning unticks itself after Replace All, as after Find Next (4.1).
        fromBeginning = false
        guard !matches.isEmpty else { notFound(v); return }
        let new = Array(replace.utf16)
        doc.changeFile(actionName: String(localized: "Replace All")) { f, cal in
            for r in matches.reversed() { try StoryComposer().edit(&f.main, replacing: r, with: new, calibration: cal) }
        }
        status = String(localized: "\(matches.count) occurrences were replaced.")
        context = ""
        NSLog("find: replaced %d", matches.count)
    }

    /// Nothing found: InPage 4.1's message box, as a sheet on the Find panel when it is in front, else on the
    /// document's window (Find Next with ⌘G). Checks log and answer it instead (Alerts.headless).
    private func notFound(_ v: PagesView) {
        status = ""
        let a = NSAlert()
        a.alertStyle = .informational
        a.messageText = String(localized: "The search text is not found.")
        a.addButton(withTitle: String(localized: "OK"))
        let panel = FindPanel.shared.window
        Alerts.run(a, for: panel?.isVisible == true && panel?.isKeyWindow == true ? panel : v.window) { _ in }
    }

    /// Search Count: how many times the text occurs in the story.
    func count() {
        guard let v = target, let within = scope(v), !find.isEmpty else { NSSound.beep(); return }
        let n = TextSearch.all(Array(find.utf16), in: v.units, within: within, options: options).count
        status = n == 0 ? String(localized: "The search text was not found.") : String(localized: "Found \(n) times in this story.")
        NSLog("find: count %d", n)
    }

    /// Edit › Find › Use Selection for Find.
    func useSelection() {
        guard let v = target, !v.selection.isEmpty else { NSSound.beep(); return }
        find = String(decoding: v.units[v.selection], as: UTF16.self)
    }
}

struct FindReplaceView: View {
    @ObservedObject var model = FindModel.shared
    @State private var language = EntryLanguage.current

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 8) {
                GridRow {
                    Text("Find:")
                    TextField("", text: $model.find).font(.system(size: 15)).onSubmit { model.findNext() }
                    Button(EntryLanguage.current.label) { EntryLanguage.toggle() }
                        .help(String(localized: "Typing language for these fields (⌃⇧Space)"))
                }
                GridRow {
                    Text("Replace with:")
                    TextField("", text: $model.replace).font(.system(size: 15))
                    Color.clear.frame(width: 1, height: 1)
                }
            }
            HStack(spacing: 16) {
                Toggle("From beginning", isOn: $model.fromBeginning)
                Toggle("Match case", isOn: $model.matchCase)
                Toggle("Whole word", isOn: $model.matchWord)
            }
            Text("Context:").foregroundStyle(.secondary)
            Text(model.context.isEmpty ? " " : model.context)
                .frame(maxWidth: .infinity, minHeight: 36, alignment: .topTrailing)
                .padding(6)
                .background(RoundedRectangle(cornerRadius: 4).fill(Color(nsColor: .textBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color(nsColor: .separatorColor)))
                .textSelection(.enabled)
            Text(model.status.isEmpty ? " " : model.status).font(.callout).foregroundStyle(.secondary)
            HStack {
                Button("Search Count") { model.count() }
                Spacer()
                Button("Replace All") { model.replaceAll() }
                Button("Replace and Find") { model.replaceAndFind() }
                Button("Find Next") { model.findNext() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(minWidth: 520)
        .onReceive(NotificationCenter.default.publisher(for: EntryLanguage.changed)) { _ in language = EntryLanguage.current }
    }
}

/// A field editor that types through the chosen InPage keyboard, so the Find fields take Urdu as the page does.
final class KeyboardFieldEditor: NSTextView {
    override func keyDown(with event: NSEvent) {
        if !hasMarkedText(), let text = MainActor.assumeIsolated({ EntryLanguage.typedText(for: event) }) {
            if text.isEmpty { NSSound.beep() } else { insertText(text, replacementRange: selectedRange()) }
            return
        }
        super.keyDown(with: event)
    }
}

@MainActor final class FindPanel: NSObject, NSWindowDelegate {
    static let shared = FindPanel()
    private var panel: NSPanel?
    var window: NSWindow? { panel }
    private lazy var fieldEditor: KeyboardFieldEditor = {
        let e = KeyboardFieldEditor()
        e.isFieldEditor = true
        return e
    }()

    func show() {
        if panel == nil {
            let p = NSPanel(contentRect: .zero, styleMask: [.titled, .closable, .utilityWindow, .resizable],
                            backing: .buffered, defer: false)
            p.title = String(localized: "Find and Replace")
            p.contentViewController = NSHostingController(rootView: FindReplaceView())
            p.isReleasedWhenClosed = false
            p.hidesOnDeactivate = true
            p.delegate = self
            if !Alerts.headless { p.setFrameAutosaveName("FindReplace") }   // a check saves no window place
            if p.frame.origin == .zero { p.center() }
            panel = p
        }
        if let v = FindModel.shared.target, !v.selection.isEmpty, v.selection.count < 80 { FindModel.shared.useSelection() }
        panel?.makeKeyAndOrderFront(nil)
    }

    func windowWillReturnFieldEditor(_ sender: NSWindow, to client: Any?) -> Any? {
        client is NSTextField ? fieldEditor : nil
    }
}

extension AppDelegate {
    @IBAction func showFindReplace(_ sender: Any?) { FindPanel.shared.show() }
    @IBAction func findNextMatch(_ sender: Any?) { FindModel.shared.findNext() }
    @IBAction func findPreviousMatch(_ sender: Any?) { FindModel.shared.findNext(backwards: true) }
    @IBAction func useSelectionForFind(_ sender: Any?) { FindModel.shared.useSelection() }
}
