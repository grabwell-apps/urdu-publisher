import AppKit
import Composer
import InpFormat
import SwiftUI

/// Insert › Hyperlink… (InPage's "Hyperlink" dialog: Web Page Name, Browse Bookmark) and Insert › Bookmark…
/// ("Bookmark": name, Add, Go To). Both are character settings of the selected text. Command-click on linked text
/// follows the link: a web page opens in the browser, "#name" goes to that bookmark.
enum LinkOpener {
    /// Self-tests and snapshot runs only log what would open (they must not touch the Mac).
    @MainActor static func open(_ url: URL) {
        if Alerts.headless { NSLog("open link: %@", url.absoluteString); return }
        NSWorkspace.shared.open(url)
    }

    /// A web address as typed: "www.x.com" or "x.com/page" become https; mail addresses mailto.
    static func url(for address: String) -> URL? {
        let a = address.trimmingCharacters(in: .whitespaces)
        guard !a.isEmpty, !a.hasPrefix("#") else { return nil }
        if a.range(of: "^[A-Za-z][A-Za-z0-9+.-]*:", options: .regularExpression) != nil { return URL(string: a) }
        if a.contains("@"), !a.contains("/") { return URL(string: "mailto:" + a) }
        return URL(string: "https://" + a)
    }
}

struct HyperlinkSheet: View {
    let current: String?
    let bookmarks: [String]
    let done: (String?) -> Void
    @State private var address: String

    init(current: String?, bookmarks: [String], done: @escaping (String?) -> Void) {
        self.current = current; self.bookmarks = bookmarks; self.done = done
        _address = State(initialValue: current ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Hyperlink").font(.headline)
            LabeledContent("Web page or address:") {
                TextField("https://", text: $address).frame(minWidth: 260)
            }
            HStack {
                Menu("Bookmark") {
                    ForEach(bookmarks, id: \.self) { b in Button(b) { address = "#" + b } }
                }
                .disabled(bookmarks.isEmpty)
                .fixedSize()
                Text(bookmarks.isEmpty ? "The document has no bookmarks." : "Links to a bookmark start with #.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            if !LinkText.fits(address) {
                Text("Too long, or has letters the link can't keep (at most 259 letters).").font(.callout).foregroundStyle(.red)
            }
            HStack {
                if current != nil { Button("Remove Link") { done("") } }
                Spacer()
                Button("Cancel") { done(nil) }.keyboardShortcut(.cancelAction)
                Button("OK") { done(address) }.keyboardShortcut(.defaultAction)
                    .disabled(address.trimmingCharacters(in: .whitespaces).isEmpty || !LinkText.fits(address))
            }
        }
        .padding(20)
        .frame(width: 460)
    }
}

struct BookmarkSheet: View {
    enum Action { case add(String), goTo(String), remove(String) }
    let bookmarks: [String]
    let canAdd: Bool
    let done: (Action?) -> Void
    @State private var name = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Bookmark").font(.headline)
            LabeledContent("Bookmark name:") { TextField("", text: $name).frame(minWidth: 220) }
            List(bookmarks, id: \.self, selection: Binding(get: { bookmarks.contains(name) ? name : nil },
                                                           set: { name = $0 ?? name })) { Text($0) }
                .frame(height: 120)
            Text(canAdd ? "Add names the selected text. Go To selects a bookmark's text."
                 : "Select the text to bookmark first; Go To selects a bookmark's text.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Remove") { done(.remove(name)) }.disabled(!bookmarks.contains(name))
                Spacer()
                Button("Cancel") { done(nil) }.keyboardShortcut(.cancelAction)
                Button("Go To") { done(.goTo(name)) }.disabled(!bookmarks.contains(name))
                Button("Add") { done(.add(name)) }.keyboardShortcut(.defaultAction)
                    .disabled(!canAdd || name.trimmingCharacters(in: .whitespaces).isEmpty || !LinkText.fits(name))
            }
        }
        .padding(20)
        .frame(width: 420)
    }
}

extension InpDocument {
    func setHyperlink(_ address: String?, on range: Range<Int>) {
        changeMain(actionName: String(localized: address?.isEmpty == false ? "Hyperlink" : "Remove Link")) { main, cal in
            try Formatter.setHyperlink(address, on: range, in: &main, calibration: cal)
        }
    }

    func setBookmark(_ name: String?, on range: Range<Int>) {
        changeMain(actionName: String(localized: name?.isEmpty == false ? "Bookmark" : "Remove Bookmark")) { main, cal in
            try Formatter.setBookmark(name, on: range, in: &main, calibration: cal)
        }
    }
}

extension PagesView {
    var bookmarkNames: [String] {
        var seen = Set<String>()
        return (renderer?.bookmarks ?? []).map(\.name).filter { seen.insert($0).inserted }
    }

    /// Insert › Hyperlink… (⌘K): on the selected text; with only a caret inside a link, on that link.
    @objc func showHyperlink(_ sender: Any?) {
        guard tool == .text, let window, let doc = document, doc.canEditText, let r = renderer else { NSSound.beep(); return }
        let existing = r.hyperlink(at: selection.isEmpty ? selection.lowerBound : selection.lowerBound)
        let range = selection.isEmpty ? existing?.range : selection
        guard let range else { NSSound.beep(); return }
        var sheet: NSWindow?
        let view = HyperlinkSheet(current: existing?.address, bookmarks: bookmarkNames) { [weak self] address in
            if let sheet { window.endSheet(sheet) }
            guard let address, let self else { return }
            self.document?.setHyperlink(address, on: range)
        }
        sheet = NSWindow(contentViewController: NSHostingController(rootView: view))
        window.beginSheet(sheet!)
    }

    /// Insert › Bookmark…: name the selected text, or go to a bookmark.
    @objc func showBookmark(_ sender: Any?) {
        guard tool == .text, let window, let doc = document, doc.canEditText else { NSSound.beep(); return }
        let range = selection
        var sheet: NSWindow?
        let view = BookmarkSheet(bookmarks: bookmarkNames, canAdd: !range.isEmpty) { [weak self] action in
            if let sheet { window.endSheet(sheet) }
            guard let action, let self else { return }
            switch action {
            case .add(let name): self.document?.setBookmark(name, on: range)
            case .goTo(let name): self.goToBookmark(name)
            case .remove(let name):
                for b in self.renderer?.bookmarks ?? [] where b.name == name { self.document?.setBookmark(nil, on: b.range) }
            }
        }
        sheet = NSWindow(contentViewController: NSHostingController(rootView: view))
        window.beginSheet(sheet!)
    }

    @discardableResult
    func goToBookmark(_ name: String) -> Bool {
        guard let b = renderer?.bookmarks.first(where: { $0.name == name }) else { NSSound.beep(); return false }
        tool = .text
        select(b.range)
        if let s = renderer?.selectionRects(b.range).first, pageRects.indices.contains(s.page) {
            let pr = pageRects[s.page]
            scrollToVisible(CGRect(x: pr.minX + s.rect.minX * zoom, y: pr.minY + s.rect.minY * zoom,
                                   width: s.rect.width * zoom, height: s.rect.height * zoom).insetBy(dx: -40, dy: -80))
        }
        return true
    }

    /// Follows the hyperlink at text position `pos`. Returns whether there was one.
    @discardableResult
    func followLink(at pos: Int) -> Bool {
        guard let l = renderer?.hyperlink(at: pos) else { return false }
        if l.address.hasPrefix("#") { goToBookmark(String(l.address.dropFirst())) }
        else if let url = LinkOpener.url(for: l.address) { LinkOpener.open(url) }
        else { NSSound.beep() }
        return true
    }

    /// Insert › Open Hyperlink: the link at the caret.
    @objc func openHyperlink(_ sender: Any?) {
        if !followLink(at: selection.lowerBound) { NSSound.beep() }
    }
}
