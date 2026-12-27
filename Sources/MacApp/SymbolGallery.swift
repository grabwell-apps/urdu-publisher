import AppKit
import Composer
import SwiftUI

/// Insert › Symbols…: InPage's Symbol Gallery and Insert Symbols dialog in one floating window. The gallery starts
/// with InPage 4.1's own list (its symbol keys' symbols, ™ and ©), then a set for Urdu publishing (our choice);
/// "By Font" shows every character of a chosen font. Insert (or a double-click) puts the symbol at the text cursor;
/// any symbol can get a shortcut, Control-Option and a digit or letter, typed on the page.
enum SymbolSets {
    struct Group: Identifiable {
        let title: String
        let symbols: [String]
        var id: String { title }
    }

    static let groups: [Group] = [
        // InPage 4.1's own symbols gallery: the symbols of its fixed keys, then ™ and ©.
        Group(title: String(localized: "Symbol Keys"), symbols: SymbolKeys.gallery),
        Group(title: String(localized: "Urdu and Arabic"), symbols: [
            "\u{FDFA}", "\u{0610}", "\u{0611}", "\u{0612}", "\u{0613}", "\u{0614}", "\u{FDF2}", "\u{FDFB}", "\u{FDFD}",
            "\u{06DD}", "\u{06DE}", "\u{060F}", "\u{060E}", "\u{06E9}", "\u{066D}", "\u{066A}", "\u{0609}", "\u{060A}",
            "\u{060C}", "\u{061B}", "\u{061F}", "\u{06D4}", "\u{066B}", "\u{066C}", "\u{FD3E}", "\u{FD3F}",
        ]),
        Group(title: String(localized: "Currency"), symbols: [
            "\u{20B9}", "\u{20A8}", "\u{FDFC}", "$", "\u{20AC}", "\u{00A3}", "\u{00A5}", "\u{00A2}", "\u{09F3}",
            "\u{20BA}", "\u{20BD}",
        ]),
        Group(title: String(localized: "Signs"), symbols: [
            "\u{00A9}", "\u{00AE}", "\u{2122}", "\u{00B0}", "\u{00A7}", "\u{00B6}", "\u{2020}", "\u{2021}", "\u{2022}",
            "\u{2026}", "\u{2030}", "\u{2116}", "\u{2105}", "\u{2713}", "\u{2717}", "\u{2605}", "\u{2606}", "\u{2665}",
            "\u{260E}", "\u{2709}", "\u{2702}", "\u{261B}", "\u{25CF}", "\u{25A0}", "\u{25C6}", "\u{2756}",
        ]),
        Group(title: String(localized: "Maths"), symbols: [
            "\u{00B1}", "\u{00D7}", "\u{00F7}", "\u{2212}", "\u{2248}", "\u{2260}", "\u{2264}", "\u{2265}", "\u{221E}",
            "\u{221A}", "\u{2211}", "\u{2206}", "\u{03C0}", "\u{00B5}", "\u{00BC}", "\u{00BD}", "\u{00BE}", "\u{00B2}",
            "\u{00B3}",
        ]),
        Group(title: String(localized: "Arrows"), symbols: [
            "\u{2190}", "\u{2192}", "\u{2191}", "\u{2193}", "\u{2194}", "\u{21D0}", "\u{21D2}", "\u{2794}", "\u{279C}",
        ]),
        Group(title: String(localized: "Quotes and Dashes"), symbols: [
            "\u{00AB}", "\u{00BB}", "\u{2039}", "\u{203A}", "\u{201C}", "\u{201D}", "\u{2018}", "\u{2019}", "\u{2013}",
            "\u{2014}", "\u{3010}", "\u{3011}",
        ]),
    ]

    /// How a symbol shows in a cell: marks on a dotted circle, Arabic signs that enclose numbers (۝) as they are,
    /// other invisible characters as their code.
    static func shown(_ s: String) -> String {
        if let u = s.unicodeScalars.first, s.unicodeScalars.count == 1, u.properties.generalCategory == .format,
           (0x0600...0x06FF).contains(u.value) { return s }
        return KeyboardRows.shown(s)
    }

    /// "Arabic Ligature Sallallahou Alayhe Wasallam" for ﷺ.
    static func name(_ s: String) -> String {
        guard s.unicodeScalars.count == 1, let n = s.unicodeScalars.first?.properties.name else { return "" }
        return n.lowercased().split(separator: " ").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
    }

    static func code(_ s: String) -> String {
        s.unicodeScalars.map { String(format: "U+%04X", $0.value) }.joined(separator: " ")
    }

    /// Every character `family` has (the Basic Multilingual Plane, without control characters), at most `limit`.
    static func characters(of family: String, limit: Int = 6000) -> [String] {
        let font = CTFontCreateWithFontDescriptor(
            CTFontDescriptorCreateWithAttributes([kCTFontFamilyNameAttribute: family] as CFDictionary), 24, nil)
        let set = CTFontCopyCharacterSet(font) as CharacterSet
        var out: [String] = []
        for v in UInt32(0x20)...0xFFFD {
            guard let u = Unicode.Scalar(v), set.contains(u) else { continue }
            let cat = u.properties.generalCategory
            if cat == .control || cat == .format || cat == .spaceSeparator || cat == .lineSeparator
                || cat == .paragraphSeparator || cat == .surrogate { continue }
            out.append(String(u))
            if out.count >= limit { break }
        }
        return out
    }
}

/// Shortcut keys for symbols. Control-Option and a digit or letter: InPage 4.1's Ctrl+Alt symbols are the defaults
/// on the digits, and the user's own assignments win over them (SymbolShortcutTable). Option and a digit, − or =:
/// InPage's fixed Alt symbols, unless the in-app keyboard typing now has a character on that key's Option half
/// (then the keyboard types it, so typing is never lost). The user's table is kept in the app's settings
/// (SymbolShortcuts); during a check (no screen, `Alerts.headless`) only in memory, so a check never changes the
/// settings.
@MainActor enum SymbolShortcuts {
    static let keys: [String] = "1234567890ABCDEFGHIJKLMNOPQRSTUVWXYZ".map(String.init)
    private static let defaultsKey = "SymbolShortcuts"
    private static var memory: [String: SymbolChoice]?

    /// The user's own assignments (only where they differ from InPage's defaults).
    static var user: [String: SymbolChoice] {
        get {
            if let memory { return memory }
            if Alerts.headless { return [:] }
            guard let data = UserDefaults.standard.data(forKey: defaultsKey),
                  let d = try? JSONDecoder().decode([String: SymbolChoice].self, from: data) else { return [:] }
            return d
        }
        set {
            if Alerts.headless { memory = newValue; return }
            if newValue.isEmpty { UserDefaults.standard.removeObject(forKey: defaultsKey); return }
            if let data = try? JSONEncoder().encode(newValue) { UserDefaults.standard.set(data, forKey: defaultsKey) }
        }
    }

    /// The Control-Option keys in force.
    static var all: [String: SymbolChoice] { SymbolShortcutTable.effective(user: user) }

    static func key(for choice: SymbolChoice) -> String? { all.filter { $0.value == choice }.keys.sorted().first }

    /// Gives `choice` the shortcut `key` (nil: none). A key holds one symbol; a symbol has one key.
    static func assign(_ key: String?, to choice: SymbolChoice) {
        user = SymbolShortcutTable.assigning(key, to: choice, user: user)
        NSLog("symbol shortcut: %@ = %@", key ?? "none", SymbolSets.code(choice.text))
    }

    static func label(_ key: String) -> String { "⌃⌥" + key }

    /// The Mac key codes of the digits and letters (the same on every keyboard layout's key positions).
    static let keyCodes: [UInt16: String] = [
        0x12: "1", 0x13: "2", 0x14: "3", 0x15: "4", 0x17: "5", 0x16: "6", 0x1A: "7", 0x1C: "8", 0x19: "9", 0x1D: "0",
        0x00: "A", 0x0B: "B", 0x08: "C", 0x02: "D", 0x0E: "E", 0x03: "F", 0x05: "G", 0x04: "H", 0x22: "I", 0x26: "J",
        0x28: "K", 0x25: "L", 0x2E: "M", 0x2D: "N", 0x1F: "O", 0x23: "P", 0x0C: "Q", 0x0F: "R", 0x01: "S", 0x11: "T",
        0x20: "U", 0x09: "V", 0x0D: "W", 0x07: "X", 0x10: "Y", 0x06: "Z",
    ]
    /// The keys of InPage's Alt symbols: the digits, minus and equals.
    static let optionKeyCodes: [UInt16: String] = keyCodes.filter { $0.value.first!.isNumber }.merging([0x1B: "-", 0x18: "="]) { a, _ in a }

    /// The symbol a key press types, and whether it is one of InPage's fixed keys (which take its space rule).
    static func press(for event: NSEvent) -> (choice: SymbolChoice, inPage: Bool)? {
        let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if mods == [.control, .option], let key = keyCodes[event.keyCode], let c = all[key] {
            return (c, SymbolShortcutTable.isDefault(key, user: user))
        }
        if mods == [.option], let key = optionKeyCodes[event.keyCode], let symbol = SymbolKeys.option[key] {
            // An in-app keyboard's Option character on this key wins (Phonetic's ⌥1 types ١, for one).
            if let typed = EntryLanguage.typedText(for: event), !typed.isEmpty { return nil }
            return (SymbolChoice(text: symbol), true)
        }
        return nil
    }
}

@MainActor final class SymbolModel: ObservableObject {
    enum Tab: String { case gallery, font }
    @Published var tab: Tab = .gallery
    @Published var family: String
    @Published var selected: SymbolChoice?
    @Published var fontCharacters: [String] = []
    @Published var shortcutsChanged = 0
    let families: [String]

    init() {
        families = NSFontManager.shared.availableFontFamilies.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        family = families.contains("Apple Symbols") ? "Apple Symbols" : families.first ?? ""
        loadFont()
    }

    func loadFont() { fontCharacters = SymbolSets.characters(of: family) }

    func insert() {
        guard let s = selected else { NSSound.beep(); return }
        SymbolsPanel.insert(s)
    }

    var shortcut: String? {
        get { _ = shortcutsChanged; return selected.flatMap(SymbolShortcuts.key(for:)) }
        set {
            guard let s = selected else { return }
            SymbolShortcuts.assign(newValue, to: s)
            shortcutsChanged += 1
        }
    }
}

struct SymbolGalleryView: View {
    @ObservedObject var model: SymbolModel
    private let columns = [GridItem(.adaptive(minimum: 40, maximum: 40), spacing: 4)]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("", selection: $model.tab) {
                Text("Gallery").tag(SymbolModel.Tab.gallery)
                Text("By Font").tag(SymbolModel.Tab.font)
            }
            .pickerStyle(.segmented).labelsHidden().frame(maxWidth: 260)

            if model.tab == .font {
                Picker("Font:", selection: $model.family) {
                    ForEach(model.families, id: \.self) { Text($0).tag($0) }
                }
                .onChange(of: model.family) { _, _ in model.loadFont(); model.selected = nil }
            }

            ScrollView {
                if model.tab == .gallery {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(SymbolSets.groups) { g in
                            Text(g.title).font(.caption).foregroundStyle(.secondary)
                            LazyVGrid(columns: columns, alignment: .leading, spacing: 4) {
                                ForEach(g.symbols, id: \.self) { cell(SymbolChoice(text: $0, font: nil)) }
                            }
                        }
                    }.padding(4)
                } else {
                    LazyVGrid(columns: columns, alignment: .leading, spacing: 4) {
                        ForEach(model.fontCharacters, id: \.self) { cell(SymbolChoice(text: $0, font: model.family)) }
                    }.padding(4)
                }
            }
            .frame(minHeight: 200)
            .background(Color(nsColor: .textBackgroundColor))
            .border(Color(nsColor: .separatorColor))

            HStack(alignment: .center, spacing: 12) {
                Text(model.selected.map { SymbolSets.shown($0.text) } ?? " ")
                    .font(font(for: model.selected, size: 34))
                    .frame(width: 56, height: 56)
                    .background(RoundedRectangle(cornerRadius: 6).stroke(Color(nsColor: .separatorColor)))
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.selected.map { SymbolSets.name($0.text) } ?? String(localized: "Choose a symbol"))
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    Text(model.selected.map { SymbolSets.code($0.text) + ($0.font.map { " · " + $0 } ?? "") } ?? " ")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }

            HStack {
                Picker("Shortcut:", selection: Binding(get: { model.shortcut }, set: { model.shortcut = $0 })) {
                    Text("None").tag(String?.none)
                    ForEach(SymbolShortcuts.keys, id: \.self) { k in
                        Text(SymbolShortcuts.label(k) + used(k)).tag(String?.some(k))
                    }
                }
                .frame(maxWidth: 220)
                .disabled(model.selected == nil)
                Spacer()
                Button("Insert") { model.insert() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(model.selected == nil)
            }
        }
        .padding(14)
        .frame(minWidth: 420, idealWidth: 460, minHeight: 420, idealHeight: 500)
    }

    /// " (ﷺ)" after a key already used by another symbol.
    private func used(_ k: String) -> String {
        _ = model.shortcutsChanged
        guard let c = SymbolShortcuts.all[k], c != model.selected else { return "" }
        return " (\(SymbolSets.shown(c.text)))"
    }

    private func font(for c: SymbolChoice?, size: CGFloat) -> Font {
        if let f = c?.font { return .custom(f, size: size) }
        return .system(size: size)
    }

    private func cell(_ c: SymbolChoice) -> some View {
        Text(SymbolSets.shown(c.text))
            .font(font(for: c, size: 22))
            .frame(width: 40, height: 40)
            .background(RoundedRectangle(cornerRadius: 4)
                .fill(model.selected == c ? Color.accentColor.opacity(0.3) : Color(nsColor: .controlBackgroundColor)))
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { model.selected = c; model.insert() }
            .simultaneousGesture(TapGesture().onEnded { model.selected = c })
            .help(SymbolSets.name(c.text))
    }
}

@MainActor enum SymbolsPanel {
    private static var panel: NSPanel?
    static let model = SymbolModel()

    static func show() {
        if panel == nil {
            let p = NSPanel(contentRect: .zero, styleMask: [.titled, .closable, .resizable, .utilityWindow, .nonactivatingPanel],
                            backing: .buffered, defer: false)
            p.title = String(localized: "Symbols")
            p.isFloatingPanel = true
            p.becomesKeyOnlyIfNeeded = true
            p.hidesOnDeactivate = true
            p.isReleasedWhenClosed = false
            let host = NSHostingController(rootView: SymbolGalleryView(model: model))
            host.sizingOptions = [.minSize]
            p.contentViewController = host
            p.setContentSize(NSSize(width: 460, height: 500))
            if !Alerts.headless { p.setFrameAutosaveName("Symbols") }   // a check saves no window place
            if p.frame.origin == .zero { p.center() }
            panel = p
        }
        panel?.orderFront(nil)
    }

    static var window: NSWindow? { panel }

    /// Puts the symbol at the text cursor of the front document, in its font when it has one.
    static func insert(_ c: SymbolChoice) {
        let wc = NSApp.orderedWindows.lazy.compactMap { $0.windowController as? DocumentWindowController }.first
        guard let v = wc?.pagesView else { NSSound.beep(); return }
        v.insertSymbol(c)
    }
}

extension PagesView {
    @objc func showSymbols(_ sender: Any?) { SymbolsPanel.show() }

    /// Puts a symbol at the cursor. InPage's fixed symbol keys (`inPageKey`) put a space before it unless the
    /// character before is a space, except before the curly double quotes; the space takes the text's font.
    func insertSymbol(_ c: SymbolChoice, inPageKey: Bool = false) {
        guard let doc = document, doc.canEditText else { NSSound.beep(); return }
        let typed = inPageKey ? SymbolKeys.text(for: c.text, after: characterBeforeSelection()) : c.text
        let start = selection.lowerBound + typed.utf16.count - c.text.utf16.count, units = Array(c.text.utf16)
        edit(selection, with: Array(typed.utf16), action: String(localized: "Insert Symbol"))
        if let f = c.font {
            // The symbol in its font: Urdu-script characters take the Urdu font, the rest the English one.
            var change = CharChange()
            if units.contains(where: isArabicScript) { change.urduFont = f } else { change.latinFont = f }
            select(start..<start + units.count, scroll: false)
            doc.applyFormat(char: change, actionName: String(localized: "Insert Symbol"))
            select(start + units.count..<start + units.count)
        }
        NSLog("symbol: inserted %@%@", SymbolSets.code(typed), c.font.map { " in " + $0 } ?? "")
    }

    /// Control-Option and a digit or letter (InPage's Ctrl+Alt symbols, or the user's own), or Option and a digit,
    /// − or = (InPage's Alt symbols): the symbol for that key.
    func symbolShortcut(_ event: NSEvent) -> Bool {
        guard let p = SymbolShortcuts.press(for: event) else { return false }
        insertSymbol(p.choice, inPageKey: p.inPage)
        return true
    }

    /// The character before the selection in its story (nil at the story's start).
    func characterBeforeSelection() -> UInt16? {
        let i = selection.lowerBound
        guard i > 0, let story = renderer?.storyRange(at: i), i > story.lowerBound else { return nil }
        return units[i - 1]
    }
}
