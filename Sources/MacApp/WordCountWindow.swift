import AppKit
import Composer
import InpFormat
import SwiftUI

/// Edit › Word Count (InPage 4.1's Word Count tool window): a small floating window that stays in front of the
/// documents with five rows, Words, Lines, Characters, Paragraphs and Pages. It counts the story with the text
/// cursor in the front document (Pages: that document's pages) and follows changes: while the text is changing the
/// rows show stars, and once it has been still for a moment they are counted again. Choosing it again brings it
/// forward.
@MainActor final class WordCountModel: ObservableObject {
    static let shared = WordCountModel()
    @Published var values = WordCountRows.values(nil, pages: nil, changing: false)
    @Published var name = ""
    private var pending: Timer?
    /// The text last counted (its renderer), to tell a text change from a caret move.
    private weak var counted: PageRenderer?

    static let labels = [String(localized: "Words"), String(localized: "Lines"), String(localized: "Characters"),
                         String(localized: "Paragraphs"), String(localized: "Pages")]

    /// Counts now.
    func refresh() {
        pending?.invalidate(); pending = nil
        guard let v = FindModel.shared.target, let r = v.renderer, let doc = v.document,
              let story = r.storyRange(at: v.selection.lowerBound) ?? r.storyRanges.first else {
            values = WordCountRows.values(nil, pages: nil, changing: false); name = ""; counted = nil
            return
        }
        values = WordCountRows.values(r.counts(story: story), pages: doc.file?.main.pages.count ?? r.pages.count, changing: false)
        name = doc.displayName ?? ""
        counted = r
        NSLog("word count: %@", zip(Self.labels, values).map { "\($0) \($1)" }.joined(separator: ", "))
    }

    /// Something changed in a document (text, selection or the front window): when the text itself changed the rows
    /// show stars at once; either way they are counted again once nothing has changed for a moment.
    func noteChange() {
        if let r = FindModel.shared.target?.renderer, r !== counted {
            values = WordCountRows.values(nil, pages: nil, changing: true)
        }
        pending?.invalidate()
        // A run-loop timer, so it also fires while a modal loop or a check's wait is running.
        let t = Timer(timeInterval: WordCountRows.idleDelay, repeats: false) { _ in
            MainActor.assumeIsolated { WordCountModel.shared.refresh() }
        }
        RunLoop.main.add(t, forMode: .common)
        pending = t
    }
}

struct WordCountView: View {
    @ObservedObject var model = WordCountModel.shared

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 6) {
            ForEach(Array(WordCountModel.labels.enumerated()), id: \.offset) { i, label in
                GridRow {
                    Text(label + ":").foregroundStyle(.secondary)
                    Text(model.values[i].isEmpty ? "–" : model.values[i]).monospacedDigit()
                        .frame(minWidth: 70, alignment: .trailing)
                }
            }
        }
        .padding(14)
        .fixedSize()
    }
}

@MainActor final class WordCountPanel: NSObject, NSWindowDelegate {
    static let shared = WordCountPanel()
    private var panel: NSPanel?
    private var observers: [NSObjectProtocol] = []

    var isShown: Bool { panel?.isVisible ?? false }

    func show() {
        if panel == nil {
            let p = NSPanel(contentRect: .zero, styleMask: [.titled, .closable, .utilityWindow], backing: .buffered, defer: false)
            p.title = String(localized: "Word Count")
            p.contentViewController = NSHostingController(rootView: WordCountView())
            p.isFloatingPanel = true
            p.becomesKeyOnlyIfNeeded = true
            p.hidesOnDeactivate = true
            p.isReleasedWhenClosed = false
            p.delegate = self
            if !Alerts.headless { p.setFrameAutosaveName("WordCount") }   // a check saves no window place
            if p.frame.origin == .zero { p.center() }
            panel = p
        }
        if observers.isEmpty {
            // Another document coming to the front, or one closing, counts again.
            for name in [NSWindow.didBecomeMainNotification, NSWindow.willCloseNotification] {
                observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { n in
                    MainActor.assumeIsolated {
                        guard (n.object as? NSWindow)?.windowController is DocumentWindowController else { return }
                        WordCountModel.shared.noteChange()
                    }
                })
            }
        }
        WordCountModel.shared.refresh()
        panel?.orderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
    }

    /// Called by the page view after every change of text or selection.
    func pageViewChanged() {
        if isShown { WordCountModel.shared.noteChange() }
    }
}

extension PagesView {
    /// Edit › Word Count (InPage: Utilities › Word Count): the floating Word Count window.
    @IBAction func showWordCount(_ sender: Any?) {
        guard renderer != nil else { NSSound.beep(); return }
        WordCountPanel.shared.show()
    }
}
