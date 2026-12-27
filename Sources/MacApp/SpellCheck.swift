import AppKit
import Composer
import InpFormat
import SwiftUI
import UniformTypeIdentifiers

/// Spelling (InPage: Utilities › Spelling, Edit › Preferences › Spelling, Dictionary To Text). Urdu words are checked
/// against our Urdu word list (Packaging/Dictionaries, MIT; see Licenses), English words with the Mac's spelling
/// dictionaries (American or British, read only: nothing is learnt into the Mac's dictionary), and both against the
/// user's dictionary, a text file in the app's folder in Application Support (or the folder set with
/// `-SpellingFolder` for checks).
@MainActor enum Spelling {
    private static var d: UserDefaults { .standard }
    static let changed = Notification.Name("SpellingSettingsChanged")

    static var options: SpellChecker.Options {
        get {
            var o = SpellChecker.Options()
            o.ignoreUppercase = d.object(forKey: "SpellIgnoreUppercase") as? Bool ?? true
            o.ignoreNumbers = d.object(forKey: "SpellIgnoreNumbers") as? Bool ?? true
            o.british = d.bool(forKey: "SpellBritish")
            o.languages = SpellChecker.Languages(rawValue: d.object(forKey: "SpellLanguages") as? Int ?? 2) ?? .both
            return o
        }
        set {
            d.set(newValue.ignoreUppercase, forKey: "SpellIgnoreUppercase")
            d.set(newValue.ignoreNumbers, forKey: "SpellIgnoreNumbers")
            d.set(newValue.british, forKey: "SpellBritish")
            d.set(newValue.languages.rawValue, forKey: "SpellLanguages")
            checker.options = newValue
            english.british = newValue.british
            NotificationCenter.default.post(name: changed, object: nil)
        }
    }

    /// Debug runs set these instead of saved settings (self-tests leave the Mac's settings alone).
    static var asYouTypeOverride: Bool?
    static var folderOverride: URL?

    /// Edit › Spelling › Check Spelling While Typing: off by default, as in InPage.
    static var asYouType: Bool {
        get { asYouTypeOverride ?? d.bool(forKey: "SpellAsYouType") }
        set {
            if asYouTypeOverride != nil { asYouTypeOverride = newValue } else { d.set(newValue, forKey: "SpellAsYouType") }
            NotificationCenter.default.post(name: changed, object: nil)
        }
    }

    static var folder: URL {
        if let folderOverride { return folderOverride }
        if let p = d.string(forKey: "SpellingFolder") { return URL(fileURLWithPath: p, isDirectory: true) }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(AppInfo.name).appendingPathComponent("Spelling", isDirectory: true)
    }
    static var userDictionaryURL: URL { folder.appendingPathComponent("User Dictionary.txt") }

    static var userWords: [String] {
        guard let s = try? String(contentsOf: userDictionaryURL, encoding: .utf8) else { return [] }
        return s.split(whereSeparator: \.isNewline).map(String.init).filter { !$0.isEmpty }
    }

    static func saveUserWords(_ words: [String]) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? (words.joined(separator: "\n") + "\n").write(to: userDictionaryURL, atomically: true, encoding: .utf8)
    }

    /// Add: the word goes into the user's dictionary file.
    static func add(_ word: String) {
        checker.add(word)
        var words = userWords
        if !words.contains(word) { words.append(word); saveUserWords(words) }
        NotificationCenter.default.post(name: changed, object: nil)
    }

    static let english = MacEnglishSpeller()

    static let urduList: UrduWordList? = {
        var candidates = [Bundle.main.resourceURL?.appendingPathComponent("Dictionaries/urdu-words.txt")]
        #if DEBUG
        // Development runs outside the app bundle read the list from the source folder. Release builds leave this
        // out, so the build machine's paths never end up in the shipped app.
        candidates.append(URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
                              .deletingLastPathComponent().appendingPathComponent("Packaging/Dictionaries/urdu-words.txt"))
        #endif
        for case let url? in candidates where FileManager.default.fileExists(atPath: url.path) {
            if let l = try? UrduWordList(contentsOf: url) { return l }
        }
        NSLog("spelling: Urdu word list missing")
        return nil
    }()

    static let checker: SpellChecker = {
        let c = SpellChecker(urdu: urduList, english: english, userWords: userWords)
        english.british = d.bool(forKey: "SpellBritish")
        c.options = options
        return c
    }()

    /// Dictionary To Text…: the user's dictionary written to a text file, a word per line.
    static func dictionaryToText(_ url: URL) throws {
        try (userWords.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
    }

    /// Text to Dictionary…: every word of a text file not already known goes into the user's dictionary.
    @discardableResult
    static func textToDictionary(_ url: URL) throws -> Int {
        let text = try String(contentsOf: url, encoding: .utf8)
        var words = userWords, added = 0
        for w in SpellChecker.dictionaryWords(fromText: text) where checker.check(w) != nil && !words.contains(w) {
            words.append(w); checker.add(w); added += 1
        }
        saveUserWords(words)
        NotificationCenter.default.post(name: changed, object: nil)
        return added
    }
}

/// English through the Mac's spell checker, asked for one language explicitly so the Mac's own choice isn't changed.
final class MacEnglishSpeller: EnglishSpeller {
    var british = false
    private var language: String { british ? "en_GB" : "en_US" }

    func isCorrect(_ word: String) -> Bool {
        let r = NSSpellChecker.shared.checkSpelling(of: word, startingAt: 0, language: language, wrap: false,
                                                    inSpellDocumentWithTag: 0, wordCount: nil)
        return r.location == NSNotFound || r.length == 0
    }

    func completions(_ partial: String) -> [String] {
        NSSpellChecker.shared.completions(forPartialWordRange: NSRange(location: 0, length: (partial as NSString).length),
                                          in: partial, language: language, inSpellDocumentWithTag: 0) ?? []
    }

    func guesses(_ word: String) -> [String] {
        NSSpellChecker.shared.guesses(forWordRange: NSRange(location: 0, length: (word as NSString).length), in: word,
                                      language: language, inSpellDocumentWithTag: 0) ?? []
    }
}

// MARK: the Spell Checker panel

/// The Spell Checker (InPage's dialog 5338): Word, Error, Change To, Suggestions, Suggest, Context, Change,
/// Change All, Ignore, Ignore All, Add, Options…, Close. It checks the story holding the text cursor with the I-beam,
/// or every story with the arrow (InPage's help). It stays open beside the document; after working in the document,
/// it pauses as InPage 4.1's does: Word, Change To and Context are cleared, Change becomes Resume (which goes on from
/// the text cursor), and the buttons that need a word are greyed (Composer's SpellPanelButtons).
@MainActor final class SpellModel: ObservableObject {
    static let shared = SpellModel()
    @Published var word = ""
    @Published var error = ""
    @Published var changeTo = ""
    @Published var suggestions: [String] = []
    @Published var chosen: String?
    @Published var context = ""
    @Published var status = ""
    @Published var needsResume = false
    var current: SpellChecker.Finding?
    /// Where the check began, so that it can wrap round to it once.
    private var startedAt: Int?
    private var wrapped = false

    var target: PagesView? { FindModel.shared.target }
    var checker: SpellChecker { Spelling.checker }

    /// The stories checked: the one with the text cursor, or all of them with the arrow tool.
    func scopes(_ v: PagesView) -> [Range<Int>] {
        guard let r = v.renderer else { return [] }
        if v.tool == .text, let s = r.storyRange(at: v.selection.lowerBound) { return [s] }
        return r.storyRanges
    }

    func start() {
        guard let v = target else { NSSound.beep(); return }
        startedAt = v.tool == .text ? v.selection.lowerBound : (scopes(v).first?.lowerBound ?? 0)
        wrapped = false
        status = ""
        next(from: startedAt!)
    }

    /// The next word that isn't right from `pos`, across the scope's stories, wrapping round once.
    func next(from pos: Int) {
        guard let v = target else { return }
        let units = v.units
        let stories = scopes(v)
        let begin = startedAt ?? pos
        func search(_ from: Int, upTo limit: Int?) -> SpellChecker.Finding? {
            for s in stories where s.upperBound > from {
                let upper = limit.map { min($0, s.upperBound) } ?? s.upperBound
                guard upper > max(from, s.lowerBound) else { continue }
                if let f = checker.nextError(in: units, within: s.lowerBound..<upper, from: max(from, s.lowerBound)) { return f }
            }
            return nil
        }
        var found = search(pos, upTo: wrapped ? begin : nil)
        if found == nil && !wrapped {
            wrapped = true
            found = search(stories.first?.lowerBound ?? 0, upTo: begin)
        }
        needsResume = false
        guard let f = found else {
            current = nil
            word = ""; error = ""; changeTo = ""; suggestions = []; context = ""
            status = String(localized: "Spelling check finished.")
            NSLog("spell: finished")
            return
        }
        current = f
        word = f.word
        error = switch f.kind {
        case .notFound: String(localized: "Not found")
        case .capitalisation: String(localized: "Capitalisation error")
        case .wrongCase: String(localized: "Case error")
        }
        suggestions = checker.suggestions(for: f.word)
        chosen = suggestions.first
        changeTo = suggestions.first ?? f.word
        context = TextSearch.context(of: f.range, in: units, within: v.renderer?.storyRange(at: f.range.lowerBound) ?? f.range)
        status = ""
        v.select(f.range)
        NSLog("spell: '%@' (%@) at %d; suggestions %@", f.word, error, f.range.lowerBound, suggestions.prefix(5).joined(separator: ", "))
    }

    /// Whether the flagged word is still where it was (nothing typed over it meanwhile).
    private func stillThere(_ v: PagesView) -> SpellChecker.Finding? {
        guard let f = current, f.range.upperBound <= v.units.count,
              String(decoding: v.units[f.range], as: UTF16.self) == f.word else { return nil }
        return f
    }

    func change() {
        guard !needsResume, let v = target, let f = stillThere(v) else { resume(); return }
        let new = Array(changeTo.utf16)
        if changeTo != f.word {
            guard v.canReplace(f.range) else { NSSound.beep(); return }
            v.edit(f.range, with: new, action: String(localized: "Spelling"))
        }
        adjustStart(after: f.range, by: new.count - f.range.count)
        next(from: f.range.lowerBound + new.count)
    }

    /// Change All: every occurrence of the word in the stories checked, as one undo step.
    func changeAll() {
        guard !needsResume, let v = target, let doc = v.document, let f = stillThere(v) else { resume(); return }
        let needle = Array(f.word.utf16), new = Array(changeTo.utf16)
        let matches = scopes(v).flatMap {
            TextSearch.all(needle, in: v.units, within: $0, options: .init(matchCase: true, wholeWord: true))
        }.filter { v.canReplace($0) }
        guard !matches.isEmpty, changeTo != f.word else { next(from: f.range.upperBound); return }
        doc.changeFile(actionName: String(localized: "Change All")) { file, cal in
            for r in matches.reversed() { try StoryComposer().edit(&file.main, replacing: r, with: new, calibration: cal) }
        }
        let before = matches.filter { $0.upperBound <= f.range.lowerBound }.count
        let shift = new.count - needle.count
        if let s = startedAt { startedAt = s + matches.filter { $0.upperBound <= s }.count * shift }
        NSLog("spell: changed %d", matches.count)
        next(from: f.range.lowerBound + before * shift + new.count)
    }

    private func adjustStart(after r: Range<Int>, by delta: Int) {
        if let s = startedAt, s >= r.upperBound { startedAt = s + delta }
    }

    func ignore() {
        guard let f = current, !needsResume else { return }
        next(from: f.range.upperBound)
    }

    func ignoreAll() {
        guard !needsResume, let f = current else { return }
        checker.ignore(f.word)
        NotificationCenter.default.post(name: Spelling.changed, object: nil)
        next(from: f.range.upperBound)
    }

    func add() {
        guard !needsResume, let f = current else { return }
        Spelling.add(f.word)
        next(from: f.range.upperBound)
    }

    /// Suggest: suggestions for the word in Change To.
    func suggest() {
        guard !needsResume else { return }
        suggestions = checker.suggestions(for: changeTo)
        chosen = suggestions.first
        if suggestions.isEmpty { status = String(localized: "No suggestions.") }
    }

    /// Resume: go on from the text cursor after working in the document.
    func resume() {
        guard let v = target else { return }
        needsResume = false
        next(from: v.selection.lowerBound)
    }

    /// The panel came forward: if the selection moved away from the flagged word, pause until Resume (Word, Change
    /// To and Context cleared; Change reads Resume). A paused panel stays paused until Resume.
    func panelBecameKey() {
        guard let v = target, !needsResume, let f = current else { return }
        guard v.selection != f.range || stillThere(v) == nil else { return }
        needsResume = true
        current = nil
        word = ""; error = ""; changeTo = ""; suggestions = []; chosen = nil; context = ""; status = ""
        NSLog("spell: paused; Change reads Resume")
    }

    /// Edit › Spelling while the panel is open brings it forward and goes on (4.1 presses Change/Resume): a paused
    /// check goes on from the text cursor, a finished one starts again; a word still flagged stays as it is (our choice: pressing
    /// Change for the user would change the word).
    func spellingChosenAgain() {
        if needsResume { resume() } else if current == nil { start() }
    }
}

struct SpellCheckerView: View {
    @ObservedObject var model = SpellModel.shared
    @State private var showOptions = false

    private func on(_ b: SpellPanelButtons.Button) -> Bool { SpellPanelButtons.enabled(b, paused: model.needsResume) }

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 6) {
                    GridRow {
                        Text("Word:").foregroundStyle(.secondary)
                        Text(model.word.isEmpty ? " " : model.word).font(.system(size: 15)).lineLimit(1)
                    }
                    GridRow {
                        Text("Error:").foregroundStyle(.secondary)
                        Text(model.error.isEmpty ? " " : model.error)
                    }
                    GridRow {
                        Text("Change to:")
                        TextField("", text: $model.changeTo).font(.system(size: 15)).frame(minWidth: 200)
                    }
                }
                Text("Suggestions:")
                List(model.suggestions, id: \.self, selection: Binding(get: { model.chosen }, set: { v in
                    model.chosen = v
                    if let v { model.changeTo = v }
                })) { s in Text(s).font(.system(size: 15)) }
                    .frame(minHeight: 110)
                Text("Context:").foregroundStyle(.secondary)
                Text(model.context.isEmpty ? " " : model.context)
                    .frame(maxWidth: .infinity, minHeight: 36, alignment: .topTrailing)
                    .padding(6)
                    .background(RoundedRectangle(cornerRadius: 4).fill(Color(nsColor: .textBackgroundColor)))
                    .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color(nsColor: .separatorColor)))
                Text(model.status.isEmpty ? " " : model.status).font(.callout).foregroundStyle(.secondary)
            }
            VStack(spacing: 8) {
                Button(SpellPanelButtons.changeIsResume(paused: model.needsResume) ? "Resume" : "Change") { model.change() }
                    .keyboardShortcut(.defaultAction)
                Button("Change All") { model.changeAll() }.disabled(!on(.changeAll))
                Divider()
                Button("Ignore") { model.ignore() }.disabled(!on(.ignore))
                Button("Ignore All") { model.ignoreAll() }.disabled(!on(.ignoreAll))
                Button("Add") { model.add() }.disabled(!on(.add))
                Divider()
                Button("Suggest") { model.suggest() }.disabled(!on(.suggest))
                Button("Options…") { showOptions = true }
                Spacer()
                Button("Close") { SpellPanel.shared.close() }
            }
            .buttonStyle(.bordered)
            .controlSize(.regular)
            .frame(width: 110)
        }
        .padding(16)
        .frame(minWidth: 520, minHeight: 380)
        .sheet(isPresented: $showOptions) {
            VStack(alignment: .leading) {
                SpellingPreferencesView()
                HStack { Spacer(); Button("Done") { showOptions = false }.keyboardShortcut(.defaultAction) }
            }
            .padding(20)
            .frame(width: 440)
        }
    }
}

@MainActor final class SpellPanel: NSObject, NSWindowDelegate {
    static let shared = SpellPanel()
    private(set) var panel: NSPanel?

    func show() {
        if let panel, panel.isVisible {
            panel.makeKeyAndOrderFront(nil)
            SpellModel.shared.spellingChosenAgain()
            return
        }
        if panel == nil {
            let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 560, height: 420),
                            styleMask: [.titled, .closable, .utilityWindow, .resizable], backing: .buffered, defer: false)
            p.title = String(localized: "Spelling")
            p.contentViewController = NSHostingController(rootView: SpellCheckerView())
            p.isReleasedWhenClosed = false
            p.hidesOnDeactivate = true
            p.delegate = self
            if !Alerts.headless { p.setFrameAutosaveName("SpellChecker") }   // a check saves no window place
            if p.frame.origin == .zero { p.center() }
            panel = p
        }
        panel?.makeKeyAndOrderFront(nil)
        SpellModel.shared.start()
    }

    func close() { panel?.orderOut(nil) }

    func windowDidBecomeKey(_ notification: Notification) { SpellModel.shared.panelBecameKey() }
}

// MARK: preferences

/// Spelling Preferences (InPage's dialog 5339): Ignore UPPERCASE words and words with numbers; American or UK
/// English; check English, Urdu or both; Dictionary To Text… and Text to Dictionary….
struct SpellingPreferencesView: View {
    @State private var o = Spelling.options
    @State private var note = ""
    @State private var suggest = WordCompletion.auto

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Ignore:")
            Toggle("UPPERCASE words", isOn: $o.ignoreUppercase).padding(.leading, 16)
            Toggle("Words with numbers", isOn: $o.ignoreNumbers).padding(.leading, 16)
            Picker("English dictionary:", selection: $o.british) {
                Text("American English").tag(false)
                Text("UK English").tag(true)
            }
            .pickerStyle(.radioGroup)
            Picker("Check:", selection: $o.languages) {
                Text("English").tag(SpellChecker.Languages.english)
                Text("Urdu").tag(SpellChecker.Languages.urdu)
                Text("Both").tag(SpellChecker.Languages.both)
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 300)
            Toggle("Suggest words while typing (↓ ↑ pick, Return puts the word in)", isOn: $suggest)
                .onChange(of: suggest) { _, v in WordCompletion.auto = v }
            HStack {
                Button("Dictionary To Text…") { dictionaryToText() }
                Button("Text to Dictionary…") { textToDictionary() }
            }
            .fixedSize()
            Text(note.isEmpty ? String(localized: "Added words are kept in your own dictionary; Dictionary To Text writes them to a text file, and Text to Dictionary adds a text file’s unknown words.") : note)
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .onChange(of: o) { _, v in Spelling.options = v }
    }

    private func dictionaryToText() {
        let p = NSSavePanel()
        p.nameFieldStringValue = String(localized: "User Dictionary.txt")
        p.allowedContentTypes = [.plainText]
        guard p.runModal() == .OK, let url = p.url else { return }
        do { try Spelling.dictionaryToText(url); note = String(localized: "\(Spelling.userWords.count) words written.") }
        catch { note = error.localizedDescription }
    }

    private func textToDictionary() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.plainText]
        guard p.runModal() == .OK, let url = p.url else { return }
        do { note = String(localized: "\(try Spelling.textToDictionary(url)) words added.") }
        catch { note = error.localizedDescription }
    }
}

// MARK: in the page view

extension PagesView {
    @IBAction func showSpelling(_ sender: Any?) { SpellPanel.shared.show() }

    @IBAction func toggleSpellAsYouType(_ sender: Any?) {
        Spelling.asYouType.toggle()
        NSLog("spell: as you type %@", Spelling.asYouType ? "on" : "off")
    }

    func validateSpellItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(toggleSpellAsYouType(_:)) { item.state = Spelling.asYouType ? .on : .off; return true }
        if item.action == #selector(toggleAutoSuggestion(_:)) { item.state = WordCompletion.auto ? .on : .off; return true }
        if item.action == #selector(correctWord(_:)) || item.action == #selector(complete(_:)) { return renderer != nil && tool == .text }
        return renderer != nil
    }

    /// The words to underline: every story's, worked out again after each change (cached by word in the checker).
    func misspelt() -> [SpellChecker.Finding] {
        guard Spelling.asYouType, let r = renderer else { return [] }
        if let c = spellCache, c.units == r.units { return c.findings }
        let found = r.storyRanges.flatMap { Spelling.checker.errors(in: r.units, within: $0) }
        spellCache = SpellCache(units: r.units, findings: found)
        return found
    }

    /// A red dotted line under each word that isn't right, on screen only.
    func drawMisspelt() {
        guard Spelling.asYouType, tool == .text, let r = renderer else { return }
        let visible = visibleRect
        let path = NSBezierPath()
        path.lineWidth = max(1, 1.5 * zoom / 2)
        path.setLineDash([2 * max(1, zoom / 2), 2 * max(1, zoom / 2)], count: 2, phase: 0)
        for f in misspelt() {
            for s in r.selectionRects(f.range) {
                let b = viewPath(page: s.page, s.rect).bounds
                guard b.intersects(visible) else { continue }
                path.move(to: CGPoint(x: b.minX, y: b.maxY - 1))
                path.line(to: CGPoint(x: b.maxX, y: b.maxY - 1))
            }
        }
        NSColor.systemRed.setStroke()
        path.stroke()
    }

    /// Right-click on an underlined word: its suggestions, Ignore Spelling and Learn Spelling.
    func spellingMenu(at event: NSEvent) -> NSMenu? {
        guard Spelling.asYouType, tool == .text, let i = textIndex(at: convert(event.locationInWindow, from: nil)),
              let f = misspelt().first(where: { $0.range.contains(i) || $0.range.upperBound == i }) else { return nil }
        return spellingMenu(for: f)
    }

    func spellingMenu(for f: SpellChecker.Finding) -> NSMenu {
        let m = NSMenu()
        let guesses = Spelling.checker.suggestions(for: f.word).prefix(8)
        if guesses.isEmpty { m.addItem(withTitle: String(localized: "No Guesses Found"), action: nil, keyEquivalent: "") }
        for g in guesses {
            let it = NSMenuItem(title: g, action: #selector(useGuess(_:)), keyEquivalent: "")
            it.representedObject = SpellChoice(range: f.range, word: f.word, text: g)
            it.target = self
            m.addItem(it)
        }
        m.addItem(.separator())
        for (title, sel) in [(String(localized: "Ignore Spelling"), #selector(ignoreGuess(_:))),
                             (String(localized: "Learn Spelling"), #selector(learnGuess(_:)))] {
            let it = NSMenuItem(title: title, action: sel, keyEquivalent: "")
            it.representedObject = SpellChoice(range: f.range, word: f.word, text: f.word)
            it.target = self
            m.addItem(it)
        }
        return m
    }

    @objc func useGuess(_ sender: NSMenuItem) {
        guard let c = sender.representedObject as? SpellChoice, c.range.upperBound <= units.count,
              String(decoding: units[c.range], as: UTF16.self) == c.word, canReplace(c.range) else { NSSound.beep(); return }
        edit(c.range, with: Array(c.text.utf16), action: String(localized: "Spelling"))
    }

    @objc func ignoreGuess(_ sender: NSMenuItem) {
        guard let c = sender.representedObject as? SpellChoice else { return }
        Spelling.checker.ignore(c.word)
        NotificationCenter.default.post(name: Spelling.changed, object: nil)
    }

    @objc func learnGuess(_ sender: NSMenuItem) {
        guard let c = sender.representedObject as? SpellChoice else { return }
        Spelling.add(c.word)
    }
}

final class SpellChoice: NSObject {
    let range: Range<Int>, word: String, text: String
    init(range: Range<Int>, word: String, text: String) { self.range = range; self.word = word; self.text = text }
}

struct SpellCache {
    var units: [UInt16]
    var findings: [SpellChecker.Finding]
}
