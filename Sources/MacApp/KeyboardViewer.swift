import AppKit
import SwiftUI

/// The keys of a Mac keyboard's main block, row by row (Mac key codes, with the US label of each key).
enum KeyboardRows {
    static let rows: [[(code: UInt16, label: String)]] = [
        [(0x32, "`"), (0x12, "1"), (0x13, "2"), (0x14, "3"), (0x15, "4"), (0x17, "5"), (0x16, "6"), (0x1A, "7"),
         (0x1C, "8"), (0x19, "9"), (0x1D, "0"), (0x1B, "-"), (0x18, "=")],
        [(0x0C, "Q"), (0x0D, "W"), (0x0E, "E"), (0x0F, "R"), (0x11, "T"), (0x10, "Y"), (0x20, "U"), (0x22, "I"),
         (0x1F, "O"), (0x23, "P"), (0x21, "["), (0x1E, "]"), (0x2A, "\\")],
        [(0x00, "A"), (0x01, "S"), (0x02, "D"), (0x03, "F"), (0x05, "G"), (0x04, "H"), (0x26, "J"), (0x28, "K"),
         (0x25, "L"), (0x29, ";"), (0x27, "'")],
        [(0x06, "Z"), (0x07, "X"), (0x08, "C"), (0x09, "V"), (0x0B, "B"), (0x2D, "N"), (0x2E, "M"), (0x2B, ","),
         (0x2F, "."), (0x2C, "/")],
    ]
    static let indent: [CGFloat] = [0, 0.5, 0.8, 1.3]

    /// A character for showing: a combining mark gets a dotted circle to sit on.
    static func shown(_ s: String?) -> String {
        guard let s, !s.isEmpty else { return "" }
        // Invisible characters (joiners, marks of direction, number signs) show their code.
        if s.unicodeScalars.count == 1, let only = s.unicodeScalars.first, only.properties.generalCategory == .format {
            return String(format: "%04X", only.value)
        }
        if let first = s.unicodeScalars.first, first.properties.generalCategory == .nonspacingMark
            || first.properties.generalCategory == .enclosingMark { return "\u{25CC}" + s }
        return s
    }
}

/// Which two layers the keys show: plain and Shift, or Option and Shift-Option.
enum KeyboardLayer: Int { case normal, option }

/// A keyboard drawn key by key: each key shows its Shift character above its plain one (or the Option
/// pair), with the US label in the corner. `tap` makes the keys buttons (the on-screen keyboard).
struct KeyboardPicture: View {
    let keyboard: InPageKeyboard?
    var layer: KeyboardLayer = .normal
    var shift = false
    var tap: ((String) -> Void)? = nil
    var keySize: CGFloat = 46

    private func pair(_ code: UInt16, _ label: String) -> (upper: String?, lower: String?) {
        guard let keyboard else {
            // The Mac's keyboard as US keys (English).
            let shifted = Array("~!@#$%^&*()_+QWERTYUIOP{}|ASDFGHJKL:\"ZXCVBNM<>?")
            let plain = Array("`1234567890-=qwertyuiop[]\\asdfghjkl;'zxcvbnm,./")
            if let i = plain.firstIndex(of: Character(label.lowercased())) { return (String(shifted[i]), String(plain[i])) }
            return (nil, nil)
        }
        guard let k = keyboard.keys[code] else { return (nil, nil) }
        return layer == .normal ? (k.shift, k.plain) : (k.shiftOption, k.option)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(KeyboardRows.rows.enumerated()), id: \.offset) { r, row in
                HStack(spacing: 4) {
                    Spacer().frame(width: KeyboardRows.indent[r] * keySize * 0.6)
                    ForEach(row, id: \.code) { key in
                        let p = pair(key.code, key.label)
                        keyView(label: key.label, upper: p.upper, lower: p.lower)
                    }
                }
            }
            HStack(spacing: 4) {
                Spacer().frame(width: keySize * 2.8)
                keyView(label: "", upper: nil, lower: " ", wide: true)
            }
        }
        .environment(\.layoutDirection, .leftToRight)
    }

    @ViewBuilder private func keyView(label: String, upper: String?, lower: String?, wide: Bool = false) -> some View {
        let face = ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 5).fill(Color(nsColor: .controlBackgroundColor))
            RoundedRectangle(cornerRadius: 5).strokeBorder(Color(nsColor: .separatorColor))
            Text(label).font(.system(size: keySize * 0.2)).foregroundStyle(.secondary).padding(3)
            VStack(spacing: 0) {
                Text(KeyboardRows.shown(upper)).font(.system(size: keySize * 0.3))
                    .foregroundStyle(shift ? .primary : .secondary)
                Text(KeyboardRows.shown(lower)).font(.system(size: keySize * 0.36))
                    .foregroundStyle(shift ? .secondary : .primary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.top, keySize * 0.12)
        }
        .frame(width: wide ? keySize * 6 : keySize, height: keySize * 1.05)
        if let tap {
            let typed = (shift ? upper : lower) ?? ""
            Button { if !typed.isEmpty { tap(typed) } else { NSSound.beep() } } label: { face }
                .buttonStyle(.plain)
                .help(typed.isEmpty ? "" : typed.unicodeScalars.map { String(format: "U+%04X", $0.value) }.joined(separator: " "))
        } else {
            face
        }
    }
}

/// Keyboard Preferences › View: the chosen keyboard, both layers, with every character it types below and Print.
/// Fixed keyboards can't be changed here (user keyboards: ).
struct KeyboardViewer: View {
    let keyboard: InPageKeyboard
    @State var layer: KeyboardLayer = .normal

    var characters: [String] {
        var seen = Set<String>(), out: [String] = []
        for row in KeyboardRows.rows { for key in row {
            guard let k = keyboard.keys[key.code] else { continue }
            for c in [k.plain, k.shift, k.option, k.shiftOption].compactMap({ $0 }) where seen.insert(c).inserted { out.append(c) }
        } }
        return out
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("\(keyboard.name) Keyboard").font(.headline)
                Spacer()
                Picker("", selection: $layer) {
                    Text("Plain and Shift").tag(KeyboardLayer.normal)
                    Text("Option and Shift-Option").tag(KeyboardLayer.option)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                Button("Print…") { KeyboardViewerWindow.printFront() }
            }
            KeyboardPicture(keyboard: keyboard, layer: layer)
            Text("Every character it types").font(.subheadline).foregroundStyle(.secondary)
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(30), spacing: 2), count: 22), spacing: 2) {
                ForEach(characters, id: \.self) { c in
                    Text(KeyboardRows.shown(c)).font(.system(size: 17)).frame(width: 30, height: 30)
                        .overlay(Rectangle().strokeBorder(Color(nsColor: .separatorColor)))
                }
            }
            .environment(\.layoutDirection, .leftToRight)
        }
        .padding(20)
    }
}

@MainActor enum KeyboardViewerWindow {
    private static var windows: [String: NSWindow] = [:]

    static func show(_ keyboard: InPageKeyboard) {
        if let w = windows[keyboard.name] { w.makeKeyAndOrderFront(nil); return }
        let host = NSHostingController(rootView: KeyboardViewer(keyboard: keyboard))
        let w = NSWindow(contentViewController: host)
        w.title = String(localized: "\(keyboard.name) Keyboard")
        w.styleMask = [.titled, .closable, .miniaturizable]
        w.isReleasedWhenClosed = false
        w.center()
        windows[keyboard.name] = w
        w.makeKeyAndOrderFront(nil)
    }

    /// File › Print for the viewer (its own Print command): prints what the window shows, fitted to the page.
    static func printFront() {
        guard let w = NSApp.keyWindow, windows.values.contains(w), let view = w.contentView else { return }
        let info = NSPrintInfo.shared.copy() as! NSPrintInfo
        info.horizontalPagination = .fit; info.verticalPagination = .fit
        info.orientation = .landscape
        NSPrintOperation(view: view, printInfo: info).run()
    }

    /// The picture of a viewer window for self-tests.
    static func snapshot(_ keyboard: InPageKeyboard, layer: KeyboardLayer, to url: URL) {
        let host = NSHostingView(rootView: KeyboardViewer(keyboard: keyboard, layer: layer))
        host.frame = CGRect(origin: .zero, size: host.fittingSize)
        host.layoutSubtreeIfNeeded()
        if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
            host.cacheDisplay(in: host.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: url)
        }
    }
}

/// Window › On-Screen Keyboard (InPage ships a separate on-screen keyboard program): a floating panel of the
/// keyboard typing now; clicking a key types it into the front document at its text cursor. Shift and Option are
/// buttons that stay down until the next key.
struct OnScreenKeyboard: View {
    @State private var language = EntryLanguage.current
    @State private var shift = false
    @State private var option = false
    @State private var keyboardName = EntryLanguage.keyboardName

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(language == .english ? String(localized: "English") : (EntryLanguage.activeKeyboard?.name ?? String(localized: "The Mac’s keyboard")))
                    .font(.headline)
                Spacer()
                Toggle("Shift", isOn: $shift).toggleStyle(.button)
                Toggle("Option", isOn: $option).toggleStyle(.button)
                Button(EntryLanguage.current.label) { EntryLanguage.toggle() }
            }
            KeyboardPicture(keyboard: language == .english ? nil : EntryLanguage.activeKeyboard,
                            layer: option ? .option : .normal, shift: shift, tap: type, keySize: 40)
        }
        .padding(12)
        .onReceive(NotificationCenter.default.publisher(for: EntryLanguage.changed)) { _ in
            language = EntryLanguage.current; keyboardName = EntryLanguage.keyboardName
        }
    }

    private func type(_ text: String) {
        OnScreenKeyboardPanel.type(text)
        shift = false; option = false
    }
}

@MainActor enum OnScreenKeyboardPanel {
    private static var panel: NSPanel?

    static func toggle() {
        if let panel, panel.isVisible { panel.orderOut(nil); return }
        if panel == nil {
            let p = NSPanel(contentRect: .zero, styleMask: [.titled, .closable, .utilityWindow, .nonactivatingPanel],
                            backing: .buffered, defer: false)
            p.title = String(localized: "On-Screen Keyboard")
            p.isFloatingPanel = true
            p.becomesKeyOnlyIfNeeded = true
            p.hidesOnDeactivate = true
            p.isReleasedWhenClosed = false
            p.contentViewController = NSHostingController(rootView: OnScreenKeyboard())
            if !Alerts.headless { p.setFrameAutosaveName("OnScreenKeyboard") }   // a check saves no window place
            if p.frame.origin == .zero { p.center() }
            panel = p
        }
        panel?.orderFront(nil)
    }

    static var isShown: Bool { panel?.isVisible ?? false }

    /// Types into the front document's page view, as a key press would.
    static func type(_ text: String) {
        let wc = NSApp.orderedWindows.lazy.compactMap { $0.windowController as? DocumentWindowController }.first
        guard let v = wc?.pagesView, v.document?.canEditText == true else { NSSound.beep(); return }
        v.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
        NSLog("on-screen keyboard: typed %@", text)
    }
}

extension AppDelegate {
    @IBAction func toggleOnScreenKeyboard(_ sender: Any?) { OnScreenKeyboardPanel.toggle() }
}
