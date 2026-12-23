import AppKit
import Carbon

/// One of InPage's keyboards: what each key types, by Mac key code (see KeyboardLayouts.swift).
struct InPageKeyboard {
    struct Key: Equatable {
        var plain, shift, option, shiftOption: String?
        var caps: Bool
        init(_ plain: String?, _ shift: String?, _ option: String?, _ shiftOption: String?, caps: Bool) {
            self.plain = plain; self.shift = shift; self.option = option; self.shiftOption = shiftOption; self.caps = caps
        }
    }
    var name: String
    var keys: [UInt16: Key]

    /// A built-in keyboard, or a saved user keyboard, by name.
    @MainActor static func named(_ name: String) -> InPageKeyboard? {
        builtIn.first { $0.name == name } ?? UserKeyboards.saved.first { $0.name == name }
    }

    /// What a key types with these modifiers (Option = Windows AltGr), or nil when the key isn't in the layout.
    /// An empty string: the key is in the layout but types nothing in that state.
    func text(keyCode: UInt16, shift: Bool, option: Bool, capsLock: Bool) -> String? {
        guard let k = keys[keyCode] else { return nil }
        let shifted = shift != (capsLock && k.caps)
        switch (shifted, option) {
        case (false, false): return k.plain ?? ""
        case (true, false): return k.shift ?? ""
        case (false, true): return k.option ?? ""
        case (true, true): return k.shiftOption ?? ""
        }
    }
}

/// The entry language (InPage: Toggle Language, Ctrl+Space, with "URDU" / "English" shown in the window):
/// English types with the Mac's keyboard as it is; Urdu types with the chosen InPage keyboard (Phonetic unless
/// changed), whatever the Mac's keyboard is, as InPage 4.1's own keyboards do; Sindhi (when enabled) with
/// InPage's Sindhi keyboard. With "the Mac's own keyboard" chosen, toggling switches the Mac's input source
/// instead.
@MainActor enum EntryLanguage: Int, CaseIterable {
    case english, urdu, sindhi

    static let changed = Notification.Name("EntryLanguageChanged")
    static let macKeyboard = "Mac"
    private static var d: UserDefaults { .standard }

    static var current: EntryLanguage {
        get {
            let v = EntryLanguage(rawValue: d.object(forKey: "EntryLanguage") == nil ? 1 : d.integer(forKey: "EntryLanguage")) ?? .urdu
            return v == .sindhi && !sindhiEnabled ? .urdu : v
        }
        set {
            d.set(newValue.rawValue, forKey: "EntryLanguage")
            if keyboardName == macKeyboard { selectInputSource(for: newValue) }
            NotificationCenter.default.post(name: changed, object: nil)
        }
    }

    /// Keyboard Preferences › Enable Sindhi: Sindhi joins the toggle.
    static var sindhiEnabled: Bool {
        get { d.bool(forKey: "EnableSindhi") }
        set {
            d.set(newValue, forKey: "EnableSindhi")
            NotificationCenter.default.post(name: changed, object: nil)
        }
    }

    /// Keyboard Preferences › Keyboard: an InPage keyboard's name, or "Mac" for the Mac's own.
    static var keyboardName: String {
        get { d.string(forKey: "UrduKeyboard").flatMap { $0 == macKeyboard || InPageKeyboard.named($0) != nil ? $0 : nil } ?? "Phonetic" }
        set { d.set(newValue, forKey: "UrduKeyboard"); NotificationCenter.default.post(name: changed, object: nil) }
    }

    nonisolated var title: String {
        switch self {
        case .english: return String(localized: "English")
        case .urdu: return String(localized: "Urdu")
        case .sindhi: return String(localized: "Sindhi")
        }
    }

    /// The label shown in the window, in the language's own script.
    nonisolated var label: String {
        switch self {
        case .english: return "English"
        case .urdu: return "اردو"
        case .sindhi: return "سنڌي"
        }
    }

    static var available: [EntryLanguage] { sindhiEnabled ? allCases : [.english, .urdu] }

    static func toggle() {
        let list = available
        let i = list.firstIndex(of: current) ?? 0
        current = list[(i + 1) % list.count]
        NSLog("language: %@", current.title)
    }

    /// The keyboard typing now, or nil when the Mac's keyboard types (English, or the Mac's own chosen).
    static var activeKeyboard: InPageKeyboard? {
        switch current {
        case .english: return nil
        case .urdu: return keyboardName == macKeyboard ? nil : InPageKeyboard.named(keyboardName)
        case .sindhi: return InPageKeyboard.named("Sindhi")
        }
    }

    /// The text a key press types with the active InPage keyboard; nil lets the Mac handle the key (commands,
    /// arrows, Return and keys outside the layout).
    static func typedText(for event: NSEvent) -> String? {
        guard let kb = activeKeyboard else { return nil }
        let flags = event.modifierFlags
        guard flags.isDisjoint(with: [.command, .control, .function]) else { return nil }
        return kb.text(keyCode: event.keyCode, shift: flags.contains(.shift), option: flags.contains(.option),
                       capsLock: flags.contains(.capsLock))
    }

    /// With the Mac's own keyboard: the first enabled input source for the language, or an ASCII one for English.
    /// Never during self-tests (that would change the Mac's keyboard).
    static func selectInputSource(for language: EntryLanguage) {
        guard !Alerts.headless else { return }
        if language == .english {
            if let s = TISCopyCurrentASCIICapableKeyboardInputSource()?.takeRetainedValue() { TISSelectInputSource(s) }
            return
        }
        let wanted = language == .sindhi ? ["sd"] : ["ur", "fa", "ar"]
        let filter = [kTISPropertyInputSourceCategory as String: kTISCategoryKeyboardInputSource as String,
                      kTISPropertyInputSourceIsSelectCapable as String: true] as CFDictionary
        guard let list = TISCreateInputSourceList(filter, false)?.takeRetainedValue() as? [TISInputSource] else { return }
        func languages(_ s: TISInputSource) -> [String] {
            guard let p = TISGetInputSourceProperty(s, kTISPropertyInputSourceLanguages) else { return [] }
            return Unmanaged<CFArray>.fromOpaque(p).takeUnretainedValue() as? [String] ?? []
        }
        for code in wanted {
            if let s = list.first(where: { languages($0).first == code }) { TISSelectInputSource(s); return }
        }
    }
}

extension AppDelegate {
    /// Edit › Language › Toggle Language (⌃⇧Space; InPage's Ctrl+Space is the Mac's input-source switch).
    @IBAction func toggleLanguage(_ sender: Any?) { EntryLanguage.toggle() }

    @IBAction func chooseLanguage(_ sender: NSMenuItem) {
        if let l = EntryLanguage(rawValue: sender.tag) { EntryLanguage.current = l }
    }
}

/// Keeps the Language submenu's ticks and the Sindhi item in step.
final class LanguageMenuDelegate: NSObject, NSMenuDelegate {
    static let shared = LanguageMenuDelegate()
    func menuNeedsUpdate(_ menu: NSMenu) {
        MainActor.assumeIsolated {
            for item in menu.items where item.action == #selector(AppDelegate.chooseLanguage(_:)) {
                item.state = item.tag == EntryLanguage.current.rawValue ? .on : .off
                item.isHidden = item.tag == EntryLanguage.sindhi.rawValue && !EntryLanguage.sindhiEnabled
            }
        }
    }
}
