import AppKit
import Composer
import CoreText
import InpFormat
import SwiftUI
import UniformTypeIdentifiers
import WebKit

// MARK: Help

/// Help › <app> Help (⌘?) and How To…: our own help pages, in the app's Resources/Help, in a window of their own.
@MainActor enum HelpWindow {
    private static var window: NSWindow?
    private static var web: WKWebView?

    static var folder: URL? { Bundle.main.resourceURL?.appendingPathComponent("Help", isDirectory: true) }

    static func show(page: String = "index.html") {
        guard let folder, FileManager.default.fileExists(atPath: folder.appendingPathComponent(page).path) else {
            let alert = NSAlert()
            alert.messageText = String(localized: "Help isn't available.")
            alert.informativeText = String(localized: "The help pages are missing from the app. Install it again to get them back.")
            Alerts.run(alert, for: nil) { _ in }
            return
        }
        if window == nil {
            let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 760, height: 640))
            let w = NSWindow(contentRect: web.frame, styleMask: [.titled, .closable, .resizable, .miniaturizable],
                             backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.contentView = web
            w.contentMinSize = NSSize(width: 420, height: 300)
            w.title = String(localized: "\(AppInfo.name) Help")
            w.toolbar = HelpToolbar.shared.toolbar
            w.center()
            window = w
            self.web = web
        }
        web?.loadFileURL(folder.appendingPathComponent(page), allowingReadAccessTo: folder)
        window?.makeKeyAndOrderFront(nil)
    }

    static func back() { web?.goBack() }
    static var currentPage: String? { web?.url?.lastPathComponent }
}

/// The help window's Back and Contents buttons.
@MainActor final class HelpToolbar: NSObject, NSToolbarDelegate {
    static let shared = HelpToolbar()
    lazy var toolbar: NSToolbar = {
        let t = NSToolbar(identifier: "HelpToolbar")
        t.delegate = self
        t.displayMode = .iconOnly
        return t
    }()
    private let backID = NSToolbarItem.Identifier("back"), contentsID = NSToolbarItem.Identifier("contents")

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [backID, contentsID] }
    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [backID, contentsID] }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        let item = NSToolbarItem(itemIdentifier: id)
        let back = id == backID
        item.label = back ? String(localized: "Back") : String(localized: "Contents")
        item.image = NSImage(systemSymbolName: back ? "chevron.backward" : "list.bullet", accessibilityDescription: item.label)
        item.target = self
        item.action = back ? #selector(goBack) : #selector(contents)
        item.isBordered = true
        return item
    }

    @objc func goBack() { HelpWindow.back() }
    @objc func contents() { HelpWindow.show() }
}

// MARK: Keyboard Shortcuts

/// Help › Keyboard Shortcuts: every menu command with a key, read from the menus themselves (so the list is always
/// right), and the mouse and key actions that have no menu command.
struct ShortcutList: View {
    struct Row: Identifiable { let id = UUID(); let command: String; let keys: String }
    struct Group: Identifiable { let id = UUID(); let title: String; let rows: [Row] }
    let groups: [Group]
    @State private var search = ""

    static func fromMenus() -> [Group] {
        var out: [Group] = []
        func keys(_ i: NSMenuItem) -> String? {
            guard !i.keyEquivalent.isEmpty else { return nil }
            var s = ""
            let m = i.keyEquivalentModifierMask
            if m.contains(.function) { s += "fn " }
            if m.contains(.control) { s += "⌃" }
            if m.contains(.option) { s += "⌥" }
            var key = i.keyEquivalent
            if key != key.lowercased() || m.contains(.shift) { s += "⇧" }
            if m.contains(.command) { s += "⌘" }
            let special: [Int: String] = [NSF1FunctionKey: "F1", NSF2FunctionKey: "F2", NSF3FunctionKey: "F3", NSF4FunctionKey: "F4",
                NSF5FunctionKey: "F5", NSF6FunctionKey: "F6", NSF7FunctionKey: "F7", NSF8FunctionKey: "F8", NSF9FunctionKey: "F9",
                NSF10FunctionKey: "F10", NSF11FunctionKey: "F11", NSF12FunctionKey: "F12", NSPageUpFunctionKey: "Page Up",
                NSPageDownFunctionKey: "Page Down", NSHomeFunctionKey: "Home", NSEndFunctionKey: "End",
                NSUpArrowFunctionKey: "↑", NSDownArrowFunctionKey: "↓", NSLeftArrowFunctionKey: "←", NSRightArrowFunctionKey: "→",
                0x1B: "Esc", 0x0D: "Return", 0x09: "Tab", 0x20: "Space", 0x08: "Delete", 0x7F: "Delete"]
            if let u = key.unicodeScalars.first, let name = special[Int(u.value)] { key = name } else { key = key.uppercased() }
            return s + key
        }
        func walk(_ menu: NSMenu, path: String, into rows: inout [Row]) {
            for i in menu.items where !i.isSeparatorItem && !i.isHidden {
                let title = path.isEmpty ? i.title : path + " › " + i.title
                if let sub = i.submenu { walk(sub, path: title, into: &rows) } else if let k = keys(i) { rows.append(Row(command: title, keys: k)) }
            }
        }
        for top in NSApp.mainMenu?.items ?? [] {
            guard let sub = top.submenu else { continue }
            var rows: [Row] = []
            walk(sub, path: "", into: &rows)
            if !rows.isEmpty { out.append(Group(title: top.title.isEmpty ? AppInfo.name : top.title, rows: rows)) }
        }
        out.append(Group(title: String(localized: "Mouse and other keys"), rows: [
            ("Story start or end (select with ⇧)", "⌘↑ / ⌘↓"), ("Previous or next paragraph", "⌥↑ / ⌥↓"),
            ("Previous or next text box", "⌥⌘↑ / ⌥⌘↓"), ("Next or previous table cell", "Tab / ⇧Tab"),
            ("A tab in a table cell", "⌥Tab"), ("Move the page like a hand", "⌥⌘-drag"),
            ("Previous or next page (also ⌥)", "Page Up / Page Down"), ("Scroll a line up or down", "⇧Page Up / ⇧Page Down"),
            ("Scroll a screen or a line left or right", "⌃ or ⌃⇧ Page Up / Page Down"), ("Fit in Window; Actual Size", "F5; F7"),
            ("Move the picture in picture mode; take it out", "Arrows; Delete"),
            ("Zoom with the right button (Settings › View)", "Right-click; ⇧ right-click"),
            ("Add objects to the picked ones", "⇧-click"), ("Nudge picked objects", "Arrows; ⌥ arrows for small steps"),
            ("Turn picked objects 1° with the rotation tool (⌥: 0.1°)", "↑ / ↓"),
            ("Remove or add a polygon corner", "⌥-click"), ("Object dialog, or import into an empty picture box", "Double-click"),
            ("Open Settings", "Double-click the tool strip"), ("Put a guide on the page", "Drag from a ruler"),
            ("Move the ruler origin; reset it", "Drag / double-click the ruler corner"), ("Leave tab or picture mode", "Esc"),
            ("Pick a word suggestion; put it in", "↓ ↑; Return"),
            ("Prompting: start reading on; go back", "↓ or +; ↑"),
            ("Prompting: faster or slower, half a step", "+ / − (main keys or keypad)"),
            ("Prompting: pause while held", "Space"),
            ("Prompting: stop and jump a screen; to the start or end", "Page Up / Page Down; ⌃Page Up / ⌃Page Down"),
            ("Prompting: end", "Esc"),
        ].map { Row(command: String(localized: String.LocalizationValue($0.0)), keys: $0.1) }))
        return out
    }

    var body: some View {
        VStack(spacing: 0) {
            TextField("Search", text: $search).textFieldStyle(.roundedBorder).padding(10)
            List {
                ForEach(groups) { g in
                    let rows = g.rows.filter { search.isEmpty || $0.command.localizedCaseInsensitiveContains(search) || $0.keys.contains(search) }
                    if !rows.isEmpty {
                        Section(g.title) {
                            ForEach(rows) { r in
                                HStack {
                                    Text(r.command)
                                    Spacer()
                                    Text(r.keys).font(.system(.body, design: .monospaced)).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }
        }
        .frame(minWidth: 460, idealWidth: 560, minHeight: 300, idealHeight: 620)
    }
}

@MainActor enum ShortcutWindow {
    private static var window: NSWindow?
    static func show() {
        if window == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: ShortcutList(groups: ShortcutList.fromMenus())))
            w.title = String(localized: "Keyboard Shortcuts")
            w.styleMask = [.titled, .closable, .resizable, .miniaturizable]
            w.isReleasedWhenClosed = false
            w.setContentSize(NSSize(width: 560, height: 620))
            w.center()
            window = w
        }
        window?.makeKeyAndOrderFront(nil)
    }
}

// MARK: About

extension AppDelegate {
    /// <app> › About: the Mac's About panel with the version, copyright and what the app is.
    @IBAction func showAbout(_ sender: Any?) {
        let credits = NSMutableAttributedString(string: String(localized: "Urdu desktop publishing that opens, edits and saves InPage documents. Nastaliq is drawn with Noto Nastaliq Urdu, which comes with macOS. The licences of the parts we use are in the app's Resources/Licenses folder."),
            attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor])
        let p = NSMutableParagraphStyle(); p.alignment = .center
        credits.addAttribute(.paragraphStyle, value: p, range: NSRange(location: 0, length: credits.length))
        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
    }

    @IBAction func showHelpPages(_ sender: Any?) { HelpWindow.show() }
    @IBAction func showHowTo(_ sender: Any?) { HelpWindow.show(page: "howto.html") }
    @IBAction func showShortcuts(_ sender: Any?) { ShortcutWindow.show() }
    @IBAction func sendFeedback(_ sender: Any?) { FeedbackWindow.show() }
    @IBAction func openSampleDocument(_ sender: Any?) { SampleDocument.open() }
}

// MARK: Feedback

/// Help › Send Feedback…: name, e-mail and feedback, each with a grey hint while empty (InPage 4.1's); Submit is greyed
/// until all three hold text, and our address check still runs on Submit. The message is written in Mail.
struct FeedbackForm: View {
    @State var name = ""
    @State var email = ""
    @State var text = ""
    @State private var problem: LocalizedStringKey?
    let done: (_ sent: Bool) -> Void

    static func validEmail(_ s: String) -> Bool { FeedbackRules.validEmail(s) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Send Feedback").font(.headline)
            Text("Tell us what works, what doesn't and what you miss. Your message opens in Mail, ready to send.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Form {
                TextField("Name:", text: $name, prompt: Text("Enter your full name"))
                TextField("E-mail:", text: $email, prompt: Text("Enter your email address"))
            }
            Text("Feedback:")
            ZStack(alignment: .topLeading) {
                TextEditor(text: $text).font(.body)
                if text.isEmpty {
                    Text("Please provide your valuable feedback here...")
                        .foregroundStyle(.tertiary).padding(.horizontal, 5).padding(.vertical, 1)
                        .allowsHitTesting(false)
                }
            }
            .frame(minHeight: 160).border(Color.secondary.opacity(0.4))
            if let problem { Text(problem).font(.footnote).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Cancel") { done(false) }.keyboardShortcut(.cancelAction)
                Button("Submit") {
                    if !Self.validEmail(email) { problem = "Type your e-mail address, so we can answer you."; return }
                    FeedbackWindow.compose(name: name, email: email, text: text)
                    done(true)
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!FeedbackRules.canSubmit(name: name, email: email, text: text))
            }
        }
        .padding(20)
        .frame(width: 460)
    }
}

@MainActor enum FeedbackWindow {
    private static var window: NSWindow?
    static var address: String { Bundle.main.object(forInfoDictionaryKey: "FeedbackEmail") as? String ?? "" }

    static func show() {
        if let window, window.isVisible { window.makeKeyAndOrderFront(nil); return }
        let w = NSWindow(contentViewController: NSHostingController(rootView: FeedbackForm { _ in FeedbackWindow.close() }))
        w.title = String(localized: "Send Feedback")
        w.styleMask = [.titled, .closable]
        w.center()
        window = w
        w.makeKeyAndOrderFront(nil)
    }

    static func close() { window?.close(); window = nil }

    static func body(name: String, email: String, text: String) -> String {
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        let os = ProcessInfo.processInfo.operatingSystemVersionString
        return "\(text)\n\n— \(name) <\(email)>\n\(AppInfo.name) \(v), macOS \(os)"
    }

    /// The message goes to Mail (or the Mac's mail app) to be sent; self-tests only log it.
    static func compose(name: String, email: String, text: String, attachments: [URL] = []) {
        let subject = String(localized: "\(AppInfo.name) feedback")
        let message = body(name: name, email: email, text: text)
        if Alerts.headless { NSLog("feedback: to '%@' subject '%@' body '%@' attachments %d", address, subject, message, attachments.count); return }
        if let s = NSSharingService(named: .composeEmail) {
            s.recipients = address.isEmpty ? [] : [address]
            s.subject = subject
            if s.canPerform(withItems: [message] + attachments) { s.perform(withItems: [message] + attachments); return }
        }
        var c = URLComponents(); c.scheme = "mailto"; c.path = address
        c.queryItems = [URLQueryItem(name: "subject", value: subject), URLQueryItem(name: "body", value: message)]
        if let url = c.url { NSWorkspace.shared.open(url) }
    }
}

// MARK: Long jobs

/// A job of several steps with a progress sheet and Cancel (InPage's progress window): Save as PDF and Export Page
/// of several pages. Each step runs on its own turn of the main loop so the bar moves and Cancel is heard.
/// Self-tests run the steps at once, with no sheet.
@MainActor final class LongJob {
    private let title: String
    private let count: Int
    private let step: (Int) throws -> Void
    private let finish: (Result<Bool, Error>) -> Void
    private var sheet: NSWindow?
    private var bar: NSProgressIndicator?
    private var label: NSTextField?
    private var cancelled = false
    private static var running: [LongJob] = []

    /// Runs `step` for 0..<count; `finish` gets true when all ran, false when cancelled, or the error.
    static func run(title: String, count: Int, in window: NSWindow?, step: @escaping (Int) throws -> Void,
                    finish: @escaping (Result<Bool, Error>) -> Void) {
        let job = LongJob(title: title, count: count, step: step, finish: finish)
        if Alerts.headless || window == nil || count < 3 {
            do { for i in 0..<count { try step(i) }; finish(.success(true)) } catch { finish(.failure(error)) }
            return
        }
        running.append(job)
        job.begin(in: window!)
    }

    private init(title: String, count: Int, step: @escaping (Int) throws -> Void, finish: @escaping (Result<Bool, Error>) -> Void) {
        self.title = title; self.count = count; self.step = step; self.finish = finish
    }

    private func begin(in window: NSWindow) {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 360, height: 110), styleMask: [.titled], backing: .buffered, defer: false)
        let label = NSTextField(labelWithString: title)
        let bar = NSProgressIndicator()
        bar.isIndeterminate = false; bar.minValue = 0; bar.maxValue = Double(count)
        let cancel = NSButton(title: String(localized: "Cancel"), target: self, action: #selector(cancel(_:)))
        cancel.keyEquivalent = "\u{1b}"
        let stack = NSStackView(views: [label, bar, cancel])
        stack.orientation = .vertical; stack.alignment = .leading
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 20, bottom: 16, right: 20)
        bar.widthAnchor.constraint(equalToConstant: 320).isActive = true
        w.contentView = stack
        self.sheet = w; self.bar = bar; self.label = label
        window.beginSheet(w)
        next(0, in: window)
    }

    private func next(_ i: Int, in window: NSWindow) {
        guard !cancelled else { end(.success(false), window); return }
        guard i < count else { end(.success(true), window); return }
        label?.stringValue = String(localized: "\(title) \(i + 1) of \(count)")
        bar?.doubleValue = Double(i)
        do { try step(i) } catch { end(.failure(error), window); return }
        DispatchQueue.main.async { self.next(i + 1, in: window) }
    }

    @objc private func cancel(_ sender: Any?) {
        cancelled = true
        label?.stringValue = String(localized: "Cancelling…")
    }

    private func end(_ r: Result<Bool, Error>, _ window: NSWindow) {
        if let sheet { window.endSheet(sheet) }
        Self.running.removeAll { $0 === self }
        finish(r)
    }
}

// MARK: Font check at start

@MainActor enum StartupChecks {
    /// After launch: the Nastaliq stand-in must be on the Mac, and the extra fonts folder's fonts must load.
    static func fontCheck() {
        var problems: [String] = []
        let f = CTFontCreateWithName(FontMapper.nastaliq as CFString, 12, nil)
        if CTFontCopyFamilyName(f) as String != FontMapper.nastaliq {
            problems.append(String(localized: "The Nastaliq font \(FontMapper.nastaliq) isn't on this Mac, so Urdu is drawn in another face. It comes with macOS: reinstalling the system fonts or macOS brings it back."))
        }
        if ExtraFonts.failed > 0 {
            problems.append(String(localized: "Could not use \(ExtraFonts.failed) font files in the fonts folder chosen in Settings › Fonts. They may be damaged, or not TrueType or OpenType fonts."))
        }
        guard !problems.isEmpty else { return }
        let alert = NSAlert()
        alert.messageText = String(localized: "Some fonts couldn't be used.")
        alert.informativeText = problems.joined(separator: "\n\n")
        Alerts.run(alert, for: nil) { _ in }
    }

    // MARK: crash reports

    /// The Mac's crash reports for this app newer than a date.
    static func crashReports(newerThan date: Date) -> [URL] {
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/DiagnosticReports")
        // The Mac names crash reports after the executable (EXECUTABLE_NAME in app.env).
        let name = ProcessInfo.processInfo.processName
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return files.filter {
            $0.lastPathComponent.hasPrefix(name + "-") && ["ips", "crash"].contains($0.pathExtension)
                && ((try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast) > date
        }
        .sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    /// After launch: when the Mac recorded a crash of this app since the last launch, offer to send its report.
    static func crashCheck() {
        let d = UserDefaults.standard
        let last = d.object(forKey: "CrashCheckDate") as? Date
        if !Alerts.headless { d.set(Date(), forKey: "CrashCheckDate") }
        guard let last, let report = crashReports(newerThan: last).first else { return }
        let alert = NSAlert()
        alert.messageText = String(localized: "\(AppInfo.name) quit unexpectedly the last time it was used.")
        alert.informativeText = String(localized: "The Mac kept a report of what happened. Sending it helps us fix the problem; it holds no document text. Documents saved automatically are offered back when you open them.")
        alert.addButton(withTitle: String(localized: "Send Report…"))
        alert.addButton(withTitle: String(localized: "Show Report"))
        alert.addButton(withTitle: String(localized: "Not Now"))
        Alerts.run(alert, for: nil) { r in
            switch r.rawValue {
            case NSApplication.ModalResponse.alertFirstButtonReturn.rawValue, 1000:
                FeedbackWindow.compose(name: NSFullUserName(), email: "", text: String(localized: "The app quit unexpectedly. The Mac's report is attached."),
                                       attachments: [report])
            case NSApplication.ModalResponse.alertSecondButtonReturn.rawValue, 1001:
                if !Alerts.headless { NSWorkspace.shared.activateFileViewerSelecting([report]) }
            default: break
            }
        }
    }
}

// MARK: Sample

/// Help › Sample Document: a new untitled document with a heading and a few paragraphs to try things on.
@MainActor enum SampleDocument {
    static let paragraphs = [
        "اردو میں خوش آمدید",
        "یہ نمونے کی دستاویز ہے۔ اس میں لکھیے، متن کو منتخب کر کے اس کا خط اور سائز بدلیے، اور صفحے پر خانے اور تصویریں رکھیے۔",
        "This is a sample document. Click in the text and type: English and اردو can share one line.",
        "فارمیٹ کے مینو سے پیراگراف، اسٹائل شیٹ اور رنگ بدلے جا سکتے ہیں۔ فائل کے مینو سے صفحات چھاپیے یا پی ڈی ایف بنائیے۔",
    ]

    @discardableResult
    static func open() -> InpDocument? {
        do {
            var s = NewDocumentSettings()
            s.automaticTextBox = true
            let doc = try InpDocument(newWith: s)
            let text = paragraphs.joined(separator: "\r")
            try doc.replaceText(doc.selection, with: Array(text.utf16), actionName: String(localized: "Typing"))
            // The heading takes the Heading style.
            let start = doc.selection.upperBound - text.utf16.count
            doc.selection = start..<(start + paragraphs[0].utf16.count)
            if let slot = doc.file?.main.styleList.first(where: { $0.name == "Heading" })?.slot { doc.applyStyle(slot) }
            // The English paragraph runs left to right, so its full stop ends the sentence on the right.
            let english = start + paragraphs[0].utf16.count + 1 + paragraphs[1].utf16.count + 1
            doc.selection = english..<(english + paragraphs[2].utf16.count)
            var ltr = ParaChange(); ltr.rightToLeft = false; ltr.alignment = 0
            doc.applyFormat(para: ltr, actionName: String(localized: "Paragraph"))
            doc.selection = (start + text.utf16.count)..<(start + text.utf16.count)
            doc.undoManager?.removeAllActions()
            doc.updateChangeCount(.changeCleared)
            NSDocumentController.shared.addDocument(doc)
            doc.makeWindowControllers()
            doc.showWindows()
            return doc
        } catch {
            Alerts.present(error)
            return nil
        }
    }
}

// MARK: self-tests

extension HelpWindow {
    static var webView: WKWebView? { web }
}

extension PagesView {
    /// -DebugObjects steps (Help itself is checked with -DebugHelp PAGE): shortcuts logs the shortcut list and pictures it; feedback=NAME|EMAIL|TEXT submits the form (logged,
    /// not sent); sample opens Help › Sample Document; fontcheck runs the start-up font check; crashreports logs the
    /// Mac's crash reports for this app.
    func helpDebugStep(_ key: String, _ value: String) {
        switch key {
        case "shortcuts":
            let groups = ShortcutList.fromMenus()
            NSLog("help: shortcuts %d groups, %d rows; e.g. %@", groups.count, groups.reduce(0) { $0 + $1.rows.count },
                  groups.flatMap(\.rows).prefix(6).map { "\($0.command)=\($0.keys)" }.joined(separator: ", "))
            if !value.isEmpty {
                try? groups.flatMap { g in g.rows.map { "\(g.title) › \($0.command)\t\($0.keys)" } }.joined(separator: "\n")
                    .write(toFile: value, atomically: true, encoding: .utf8)
            }
            debugPicture(AnyView(ShortcutList(groups: groups).frame(width: 560, height: 500)), suffix: "shortcuts")
        case "feedback":
            // Submit as the form would: greyed unless all three fields hold text, then the address check.
            let p = value.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
            let name = p.first ?? "", email = p.count > 1 ? p[1] : "", text = p.count > 2 ? p[2] : ""
            let can = FeedbackRules.canSubmit(name: name, email: email, text: text)
            NSLog("help: feedback submit %@; e-mail '%@' %@", can ? "on" : "greyed", email, FeedbackForm.validEmail(email) ? "valid" : "refused")
            if can && FeedbackForm.validEmail(email) { FeedbackWindow.compose(name: name, email: email, text: text) }
            debugPicture(AnyView(FeedbackForm(name: name, email: email, text: text) { _ in }), suffix: "feedback")
        case "sample":
            if let doc = SampleDocument.open(), let main = doc.file?.main {
                // sample=PATH also writes it to PATH (for pictures of the app made from our own document).
                if !value.isEmpty { try? Data(try doc.data(ofType: UTType.inpage.identifier)).write(to: URL(fileURLWithPath: value)) }
                let text = String(decoding: doc.renderer?.units ?? [], as: UTF16.self)
                NSLog("help: sample '%@' style at start %@ edited %@", String(text.suffix(80)).replacingOccurrences(of: "\r", with: "¶"),
                      doc.renderer.flatMap { r in r.run(at: main.firstPageTextStart).flatMap { run in main.styleList.first { $0.slot == run.style }?.name } } ?? "?", doc.isDocumentEdited ? "yes" : "no")
            }
        case "fontcheck": StartupChecks.fontCheck()
        case "crashreports":
            NSLog("help: crash reports %d", StartupChecks.crashReports(newerThan: .distantPast).count)
        default: break
        }
    }
}

extension PagesView {
    /// -DebugObjects press=KEY[+shift][+option][+control][+command]: the key goes to the menus, then to the page view,
    /// as a typed key would; logs the tool, zoom, page and the picked picture's offsets. KEY: F1–F12, pageup,
    /// pagedown, left, right, up, down, delete, or a character.
    func pressDebugStep(_ value: String) {
        let parts = value.split(separator: "+").map { String($0).lowercased() }
        guard let k = parts.first else { return }
        var mods: NSEvent.ModifierFlags = []
        if parts.contains("shift") { mods.insert(.shift) }
        if parts.contains("option") { mods.insert(.option) }
        if parts.contains("control") { mods.insert(.control) }
        if parts.contains("command") { mods.insert(.command) }
        let fkeys = [NSF1FunctionKey, NSF2FunctionKey, NSF3FunctionKey, NSF4FunctionKey, NSF5FunctionKey, NSF6FunctionKey,
                     NSF7FunctionKey, NSF8FunctionKey, NSF9FunctionKey, NSF10FunctionKey, NSF11FunctionKey, NSF12FunctionKey]
        let fcodes: [UInt16] = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111]
        var chars = k, code: UInt16 = 0
        if k.hasPrefix("f"), let n = Int(k.dropFirst()), (1...12).contains(n) {
            chars = String(UnicodeScalar(fkeys[n - 1])!); code = fcodes[n - 1]; mods.insert(.function)
        } else {
            let named: [String: (Int, UInt16)] = ["pageup": (NSPageUpFunctionKey, 116), "pagedown": (NSPageDownFunctionKey, 121),
                "left": (NSLeftArrowFunctionKey, 123), "right": (NSRightArrowFunctionKey, 124), "up": (NSUpArrowFunctionKey, 126),
                "down": (NSDownArrowFunctionKey, 125), "delete": (0x7F, 51)]
            if let (u, c) = named[k] {
                chars = String(UnicodeScalar(u)!); code = c
                if u >= 0xF700 { mods.insert(.function); if c >= 123 { mods.insert(.numericPad) } }
            }
        }
        guard let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: mods, timestamp: 0,
                                       windowNumber: window?.windowNumber ?? 0, context: nil, characters: chars,
                                       charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code) else { return }
        // The menu item the key belongs to; its action goes through this view's responder chain (a test run in the
        // background has no key window for the menus to send to).
        func find(_ m: NSMenu) -> NSMenuItem? {
            for i in m.items {
                if let sub = i.submenu, let f = find(sub) { return f }
                let want = mods.intersection([.shift, .option, .control, .command])
                if !i.keyEquivalent.isEmpty, i.keyEquivalent == chars, i.keyEquivalentModifierMask.intersection([.shift, .option, .control, .command]) == want { return i }
            }
            return nil
        }
        var byMenu = false
        if let item = NSApp.mainMenu.flatMap(find), let action = item.action {
            byMenu = true
            var r: NSResponder? = self
            while let x = r, !x.responds(to: action) { r = x.nextResponder }
            if let target = r ?? (windowController?.responds(to: action) == true ? windowController : nil) {
                NSApp.sendAction(action, to: target, from: item)
            } else { NSApp.sendAction(action, to: nil, from: item) }
        }
        if !byMenu { keyDown(with: e) }
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        let pic = selectedObjectRects().first.map { String(format: "%.1f,%.1f", $0.object.points(0x0501) ?? 0, $0.object.points(0x0502) ?? 0) } ?? "-"
        NSLog("keys: %@ %@ → tool %d zoom %.0f%% page %d picture %@ mode %@ undo '%@'", value, byMenu ? "menu" : "view", tool.rawValue,
              zoom * 100, currentPage + 1, pic, pictureMode ? "picture" : "-", document?.undoManager?.undoActionName ?? "")
    }
}
