import AppKit
import Composer
import SwiftUI
import UniformTypeIdentifiers

/// User keyboards (InPage: User Defined Keyboard 1–8). Each is kept as a small JSON file in the app's folder in
/// Application Support (or the folder set with `-KeyboardsFolder` for checks): its name and, per Mac key code, the
/// four characters. InPage keeps them as .kbd files, whose layout isn't known; ours export and import as JSON.
@MainActor enum UserKeyboards {
    static let slots = 1...8
    static func name(_ slot: Int) -> String { String(localized: "User Keyboard \(slot)") }

    static var folder: URL {
        if let p = UserDefaults.standard.string(forKey: "KeyboardsFolder") { return URL(fileURLWithPath: p, isDirectory: true) }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(AppInfo.name).appendingPathComponent("Keyboards", isDirectory: true)
    }

    static func url(_ slot: Int) -> URL { folder.appendingPathComponent("User Keyboard \(slot).json") }

    private struct Stored: Codable {
        var name: String
        var keys: [String: [String?]]
        var caps: [String]?
    }

    private static var cache: [InPageKeyboard]?

    /// The user keyboards that have been saved, in slot order.
    static var saved: [InPageKeyboard] {
        if let cache { return cache }
        let list = slots.compactMap { load(from: url($0), name: name($0)) }
        cache = list
        return list
    }

    static func load(slot: Int) -> InPageKeyboard? { load(from: url(slot), name: name(slot)) }

    static func load(from url: URL, name: String? = nil) -> InPageKeyboard? {
        guard let data = try? Data(contentsOf: url), let s = try? JSONDecoder().decode(Stored.self, from: data) else { return nil }
        var keys: [UInt16: InPageKeyboard.Key] = [:]
        let caps = Set(s.caps ?? [])
        for (k, v) in s.keys {
            guard let code = UInt16(k, radix: 16), v.count == 4 else { continue }
            keys[code] = InPageKeyboard.Key(v[0], v[1], v[2], v[3], caps: caps.contains(k))
        }
        return InPageKeyboard(name: name ?? s.name, keys: keys)
    }

    static func write(_ kb: InPageKeyboard, to url: URL) throws {
        var keys: [String: [String?]] = [:], caps: [String] = []
        for (code, k) in kb.keys {
            let id = String(code, radix: 16)
            keys[id] = [k.plain, k.shift, k.option, k.shiftOption]
            if k.caps { caps.append(id) }
        }
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try enc.encode(Stored(name: kb.name, keys: keys, caps: caps.sorted())).write(to: url, options: .atomic)
    }

    static func save(_ kb: InPageKeyboard, slot: Int) throws {
        var kb = kb
        kb.name = name(slot)
        try write(kb, to: url(slot))
        cache = nil
        NotificationCenter.default.post(name: EntryLanguage.changed, object: nil)
        NSLog("user keyboard: saved %@ (%d keys)", kb.name, kb.keys.count)
    }

    /// Every character InPage's keyboards type, in code order: the palette to drag from.
    static let palette: [String] = {
        var seen = Set<String>()
        for kb in InPageKeyboard.builtIn {
            for k in kb.keys.values {
                for c in [k.plain, k.shift, k.option, k.shiftOption].compactMap({ $0 }) where c.unicodeScalars.count == 1 {
                    if let v = c.unicodeScalars.first?.value, v >= 0x0600 || (v >= 0x2000 && v < 0x2100) { seen.insert(c) }
                }
            }
        }
        return seen.sorted { $0.unicodeScalars.first!.value < $1.unicodeScalars.first!.value }
    }()
}

/// The editor's state: the keyboard being made, which slot it goes to, and the layer shown.
@MainActor final class UserKeyboardModel: ObservableObject {
    @Published var slot: Int { didSet { reload() } }
    @Published var keys: [UInt16: InPageKeyboard.Key] = [:]
    @Published var layer: KeyboardLayer = .normal
    @Published var changed = false
    @Published var selectedKey: UInt16?

    init(slot: Int) {
        self.slot = slot
        reload()
    }

    func reload() {
        keys = UserKeyboards.load(slot: slot)?.keys ?? InPageKeyboard.named("Phonetic")?.keys ?? [:]
        changed = false
    }

    /// "Start from" (InPage: Import Keyboard): copies a built-in keyboard's keys.
    func start(from name: String) {
        guard let kb = InPageKeyboard.named(name) else { return }
        keys = kb.keys
        changed = true
    }

    /// Puts a character on a key: on its upper half (Shift, or Shift-Option) or its lower half.
    func put(_ text: String, on code: UInt16, upper: Bool) {
        var k = keys[code] ?? InPageKeyboard.Key(nil, nil, nil, nil, caps: false)
        switch (layer, upper) {
        case (.normal, false): k.plain = text
        case (.normal, true): k.shift = text
        case (.option, false): k.option = text
        case (.option, true): k.shiftOption = text
        }
        keys[code] = k
        changed = true
    }

    /// Clears a key in the layer shown: one half (`upper` true or false: a double-click on that half, as InPage
    /// 4.1) or both (nil: our right-click's Clear Key).
    func clear(_ code: UInt16, upper: Bool? = nil) {
        guard var k = keys[code] else { return }
        let c = KeyHalves.clearing([k.plain, k.shift, k.option, k.shiftOption], optionLayer: layer == .option, upper: upper)
        k.plain = c[0]; k.shift = c[1]; k.option = c[2]; k.shiftOption = c[3]
        keys[code] = k
        changed = true
        NSLog("user keyboard: cleared %@ of key %@: %@", upper.map { $0 ? "upper half" : "lower half" } ?? "both halves",
              String(code, radix: 16), c.map { $0 ?? "-" }.joined(separator: " "))
    }

    var keyboard: InPageKeyboard { InPageKeyboard(name: UserKeyboards.name(slot), keys: keys) }

    func save() {
        do { try UserKeyboards.save(keyboard, slot: slot); changed = false }
        catch { Alerts.present(error) }
    }
}

/// User Keyboard editor (InPage's User Defined Keyboard view, 4.1's Custom Keyboard Editor): the keyboard on top, the
/// characters below. Drag a character onto the top half of a key for Shift (Shift-Option) or the bottom half for
/// plain (Option); or click a key, then a character. Double-click a half to clear it (4.1); right-click a key to clear
/// both halves. Print… prints the keyboard.
struct UserKeyboardEditor: View {
    @ObservedObject var model: UserKeyboardModel
    @State private var upperHalf = false
    var keySize: CGFloat = 46

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Picker("Keyboard:", selection: $model.slot) {
                    ForEach(Array(UserKeyboards.slots), id: \.self) { Text(UserKeyboards.name($0)).tag($0) }
                }
                .fixedSize()
                Menu("Start From") {
                    ForEach(InPageKeyboard.builtIn.map(\.name), id: \.self) { n in Button(n) { model.start(from: n) } }
                }
                .fixedSize()
                Picker("", selection: $model.layer) {
                    Text("Plain and Shift").tag(KeyboardLayer.normal)
                    Text("Option and Shift-Option").tag(KeyboardLayer.option)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                Spacer()
                Button("Export…") { export() }
                Button("Import…") { importFile() }
                Button("Print…") { UserKeyboardWindow.print(model.keyboard) }
                Button("Save") { model.save() }.keyboardShortcut("s").disabled(!model.changed)
            }
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(KeyboardRows.rows.enumerated()), id: \.offset) { r, row in
                    HStack(spacing: 4) {
                        Spacer().frame(width: KeyboardRows.indent[r] * keySize * 0.6)
                        ForEach(row, id: \.code) { key in keyView(key.code, key.label) }
                    }
                }
            }
            .environment(\.layoutDirection, .leftToRight)
            HStack {
                Toggle("Clicking a character fills the key’s upper half (Shift)", isOn: $upperHalf)
                Spacer()
                Text(model.selectedKey == nil ? String(localized: "Drag a character onto a key, or click a key and then a character. Double-click a half to clear it.")
                     : String(localized: "Now click a character for the selected key."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(30), spacing: 2), count: 24), spacing: 2) {
                    ForEach(UserKeyboards.palette, id: \.self) { c in
                        Text(KeyboardRows.shown(c)).font(.system(size: 17)).frame(width: 30, height: 30)
                            .overlay(Rectangle().strokeBorder(Color(nsColor: .separatorColor)))
                            .contentShape(Rectangle())
                            .draggable(c)
                            .onTapGesture {
                                if let k = model.selectedKey { model.put(c, on: k, upper: upperHalf); model.selectedKey = nil }
                            }
                            .help(c.unicodeScalars.map { String(format: "U+%04X", $0.value) }.joined(separator: " "))
                    }
                }
                .environment(\.layoutDirection, .leftToRight)
            }
            .frame(minHeight: 120, maxHeight: 260)
        }
        .padding(16)
    }

    private func keyView(_ code: UInt16, _ label: String) -> some View {
        let k = model.keys[code]
        let upper = model.layer == .normal ? k?.shift : k?.shiftOption
        let lower = model.layer == .normal ? k?.plain : k?.option
        let selected = model.selectedKey == code
        return ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 5).fill(selected ? Color.accentColor.opacity(0.25) : Color(nsColor: .controlBackgroundColor))
            RoundedRectangle(cornerRadius: 5).strokeBorder(Color(nsColor: .separatorColor))
            Text(label).font(.system(size: keySize * 0.2)).foregroundStyle(.secondary).padding(3)
            VStack(spacing: 0) {
                Text(KeyboardRows.shown(upper)).font(.system(size: keySize * 0.3)).foregroundStyle(.secondary)
                Text(KeyboardRows.shown(lower)).font(.system(size: keySize * 0.36))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.top, keySize * 0.12)
        }
        .frame(width: keySize, height: keySize * 1.05)
        .contentShape(Rectangle())
        // A double-click clears the half clicked (upper: Shift or Shift-Option); a single click selects the key.
        .gesture(SpatialTapGesture(count: 2).onEnded { e in
            model.clear(code, upper: e.location.y < keySize * 0.525)
            model.selectedKey = nil
        }.exclusively(before: TapGesture().onEnded { model.selectedKey = selected ? nil : code }))
        .dropDestination(for: String.self) { items, point in
            guard let c = items.first, !c.isEmpty else { return false }
            model.put(c, on: code, upper: point.y < keySize * 0.5)
            return true
        }
        .contextMenu { Button("Clear Key") { model.clear(code) } }
    }

    private func export() {
        let p = NSSavePanel()
        p.allowedContentTypes = [.json]
        p.nameFieldStringValue = UserKeyboards.name(model.slot) + ".json"
        guard p.runModal() == .OK, let url = p.url else { return }
        do { try UserKeyboards.write(model.keyboard, to: url) } catch { Alerts.present(error) }
    }

    private func importFile() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.json]
        guard p.runModal() == .OK, let url = p.url else { return }
        guard let kb = UserKeyboards.load(from: url) else {
            let a = NSAlert()
            a.messageText = String(localized: "“\(url.lastPathComponent)” isn’t a keyboard saved by this app.")
            Alerts.run(a, for: nil) { _ in }
            return
        }
        model.keys = kb.keys
        model.changed = true
    }
}

@MainActor enum UserKeyboardWindow {
    private static var window: NSWindow?
    private static var model: UserKeyboardModel?

    static func show(slot: Int = 1) {
        if let window { model?.slot = slot; window.makeKeyAndOrderFront(nil); return }
        let m = UserKeyboardModel(slot: slot)
        let w = NSWindow(contentViewController: NSHostingController(rootView: UserKeyboardEditor(model: m)))
        w.title = String(localized: "User Keyboards")
        w.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        w.isReleasedWhenClosed = false
        w.center()
        window = w; model = m
        w.makeKeyAndOrderFront(nil)
    }

    /// Print… in the editor (InPage 4.1 prints "InPage Keyboard Layout"): the keyboard's name and both layers,
    /// through the Mac's print panel. Checks give a PDF path (`-DebugKeyboardEditorPrint`) and never see a panel;
    /// any other headless run only logs.
    static func print(_ keyboard: InPageKeyboard, toPDF path: String? = nil) {
        let page = VStack(alignment: .leading, spacing: 14) {
            Text("\(keyboard.name) Keyboard Layout").font(.title2)
            Text("Plain and Shift").font(.headline)
            KeyboardPicture(keyboard: keyboard, layer: .normal)
            Text("Option and Shift-Option").font(.headline)
            KeyboardPicture(keyboard: keyboard, layer: .option)
        }
        .padding(24)
        .background(Color.white)
        .environment(\.colorScheme, .light)
        let host = NSHostingView(rootView: page)
        host.frame = CGRect(origin: .zero, size: host.fittingSize)
        host.layoutSubtreeIfNeeded()
        let info = NSPrintInfo.shared.copy() as! NSPrintInfo
        info.horizontalPagination = .fit; info.verticalPagination = .fit
        info.orientation = .landscape
        if let path {
            info.jobDisposition = .save
            info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = URL(fileURLWithPath: path)
        } else if Alerts.headless {
            NSLog("user keyboard: print %@ (no panel in checks)", keyboard.name)
            return
        }
        let op = NSPrintOperation(view: host, printInfo: info)
        op.jobTitle = String(localized: "\(keyboard.name) Keyboard Layout")
        op.showsPrintPanel = path == nil
        op.showsProgressPanel = path == nil
        let ok = op.run()
        NSLog("user keyboard: print %@ %@", keyboard.name, ok ? "done" : "cancelled")
    }

    /// Self-test picture of the editor.
    static func snapshot(slot: Int, to url: URL) {
        let host = NSHostingView(rootView: UserKeyboardEditor(model: UserKeyboardModel(slot: slot)))
        host.frame = CGRect(origin: .zero, size: CGSize(width: max(900, host.fittingSize.width), height: host.fittingSize.height))
        host.layoutSubtreeIfNeeded()
        if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
            host.cacheDisplay(in: host.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: url)
        }
    }
}
