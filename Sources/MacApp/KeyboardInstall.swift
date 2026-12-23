import AppKit
import SwiftUI

/// Install / Uninstall InPage Keyboards: InPage installs its 12 layouts as Windows keyboard layouts so other
/// programs can type with them. Ours writes each as a macOS keyboard layout file (Apple's .keylayout XML) into the
/// user's Keyboard Layouts folder; after logging out and in, they can be added in System Settings › Keyboard ›
/// Input Sources. Uninstall removes only the files this app wrote.
@MainActor enum KeyboardInstaller {
    static var folder: URL {
        if let p = UserDefaults.standard.string(forKey: "KeyboardLayoutsFolder") { return URL(fileURLWithPath: p, isDirectory: true) }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Keyboard Layouts", isDirectory: true)
    }

    static func fileName(_ kb: InPageKeyboard) -> String { "\(kb.name) (\(AppInfo.name)).keylayout" }
    static func url(_ kb: InPageKeyboard) -> URL { folder.appendingPathComponent(fileName(kb)) }
    static func isInstalled(_ kb: InPageKeyboard) -> Bool { FileManager.default.fileExists(atPath: url(kb).path) }

    /// Keys every layout needs besides the typing keys: what the US layout gives them.
    private static let controlKeys: [UInt16: String] = [
        36: "\r", 48: "\t", 49: " ", 51: "\u{8}", 53: "\u{1B}", 76: "\u{3}", 117: "\u{7F}", 115: "\u{1}", 119: "\u{4}",
        116: "\u{B}", 121: "\u{C}", 123: "\u{1C}", 124: "\u{1D}", 125: "\u{1F}", 126: "\u{1E}", 71: "\u{1B}",
    ]
    private static let usPlain = Array("asdfhgzxcv§bqweryt123465=97-80]ou[ip\rlj'k;\\,/nm.\t `")
    private static let usShift = Array("ASDFHGZXCV±BQWERYT!@#$^%+(&_*)}OU{IP\rLJ\"K:|<?NM>\t ~")

    private static func escape(_ s: String) -> String {
        s.unicodeScalars.map { u -> String in
            switch u {
            case "&": return "&#x0026;"
            case "<": return "&#x003C;"
            case ">": return "&#x003E;"
            case "\"": return "&#x0022;"
            case "'": return "&#x0027;"
            default: return u.value < 0x20 || u.value > 0x7E ? String(format: "&#x%04X;", u.value) : String(u)
            }
        }.joined()
    }

    /// The layout as .keylayout XML: maps for no modifier, Shift (and Caps Lock), Option, Shift-Option, and Command
    /// (US keys, so shortcuts keep working).
    static func keylayout(_ kb: InPageKeyboard, id: Int) -> String {
        func map(_ index: Int, _ pick: (InPageKeyboard.Key) -> String?) -> String {
            var lines = ["        <keyMap index=\"\(index)\">"]
            var codes = Set(controlKeys.keys)
            for (i, c) in usPlain.enumerated() where c != "\r" && c != "\t" { codes.insert(UInt16(i)) }
            codes.formUnion(kb.keys.keys)
            for code in codes.sorted() {
                var out: String?
                if let c = controlKeys[code] { out = c }
                else if index == 4 || kb.keys[code] == nil {
                    let table = index == 1 || index == 3 ? usShift : usPlain
                    if Int(code) < table.count { out = String(table[Int(code)]) }
                } else if let k = kb.keys[code] { out = pick(k) ?? "" }
                guard let out else { continue }
                lines.append("            <key code=\"\(code)\" output=\"\(escape(out))\"/>")
            }
            lines.append("        </keyMap>")
            return lines.joined(separator: "\n")
        }
        return """
        <?xml version="1.1" encoding="UTF-8"?>
        <!DOCTYPE keyboard SYSTEM "file://localhost/System/Library/DTDs/KeyboardLayout.dtd">
        <!-- \(kb.name): InPage's \(kb.name) keyboard, written by \(AppInfo.name). -->
        <keyboard group="126" id="\(id)" name="\(escape(kb.name)) (\(escape(AppInfo.name)))" maxout="3">
            <layouts>
                <layout first="0" last="17" modifiers="modifiers" mapSet="maps"/>
            </layouts>
            <modifierMap id="modifiers" defaultIndex="0">
                <keyMapSelect mapIndex="0"><modifier keys=""/></keyMapSelect>
                <keyMapSelect mapIndex="1"><modifier keys="anyShift caps?"/><modifier keys="caps"/></keyMapSelect>
                <keyMapSelect mapIndex="2"><modifier keys="anyOption caps?"/></keyMapSelect>
                <keyMapSelect mapIndex="3"><modifier keys="anyShift anyOption caps?"/></keyMapSelect>
                <keyMapSelect mapIndex="4"><modifier keys="command anyShift? anyOption? caps? anyControl?"/></keyMapSelect>
            </modifierMap>
            <keyMapSet id="maps">
        \(map(0) { $0.plain })
        \(map(1) { $0.shift })
        \(map(2) { $0.option })
        \(map(3) { $0.shiftOption })
        \(map(4) { $0.plain })
            </keyMapSet>
        </keyboard>

        """
    }

    /// A stable negative id per layout (macOS wants a unique id for custom layouts; negative ones are free).
    static func id(_ kb: InPageKeyboard) -> Int {
        -(kb.name.unicodeScalars.reduce(5381) { ($0 &* 33 &+ Int($1.value)) & 0x7FFF } + 1000)
    }

    static func install(_ list: [InPageKeyboard]) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for kb in list {
            try Data(keylayout(kb, id: id(kb)).utf8).write(to: url(kb), options: .atomic)
        }
        NSLog("keyboards: installed %@ in %@", list.map(\.name).joined(separator: ", "), folder.path)
    }

    static func uninstall(_ list: [InPageKeyboard]) throws {
        for kb in list where isInstalled(kb) { try FileManager.default.removeItem(at: url(kb)) }
        NSLog("keyboards: removed %@", list.map(\.name).joined(separator: ", "))
    }
}

/// The Install InPage Keyboards window: a tick for each layout (ticked = installed); OK writes or removes files.
struct KeyboardInstallView: View {
    @State private var ticked: Set<String> = Set(InPageKeyboard.builtIn.filter(KeyboardInstaller.isInstalled).map(\.name))
    var done: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Install InPage Keyboards in macOS").font(.headline)
            Text("Installed keyboards can type in every app. After installing, log out and back in, then add them in System Settings › Keyboard › Input Sources (under Others or Urdu).")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading),
                                GridItem(.flexible(), alignment: .leading)], spacing: 6) {
                ForEach(InPageKeyboard.builtIn.map(\.name), id: \.self) { name in
                    Toggle(name, isOn: Binding(get: { ticked.contains(name) },
                                               set: { if $0 { ticked.insert(name) } else { ticked.remove(name) } }))
                }
            }
            HStack {
                Button("Show Folder") { NSWorkspace.shared.open(KeyboardInstaller.folder) }
                    .disabled(!FileManager.default.fileExists(atPath: KeyboardInstaller.folder.path))
                Spacer()
                Button("Cancel") { done() }.keyboardShortcut(.cancelAction)
                Button("OK") { apply(); done() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 460)
    }

    private func apply() {
        let all = InPageKeyboard.builtIn
        let add = all.filter { ticked.contains($0.name) && !KeyboardInstaller.isInstalled($0) }
        let remove = all.filter { !ticked.contains($0.name) && KeyboardInstaller.isInstalled($0) }
        do {
            if !add.isEmpty { try KeyboardInstaller.install(add) }
            if !remove.isEmpty { try KeyboardInstaller.uninstall(remove) }
            if !add.isEmpty {
                let a = NSAlert()
                a.messageText = String(localized: "\(add.count) keyboards were installed.")
                a.informativeText = String(localized: "Log out and back in, then add them in System Settings › Keyboard › Input Sources.")
                Alerts.run(a, for: nil) { _ in }
            }
        } catch {
            Alerts.present(error)
        }
    }
}

@MainActor enum KeyboardInstallWindow {
    private static var window: NSWindow?
    static func show() {
        window?.close()
        var w: NSWindow?
        let host = NSHostingController(rootView: KeyboardInstallView { w?.close() })
        w = NSWindow(contentViewController: host)
        w?.title = String(localized: "Install Keyboards")
        w?.styleMask = [.titled, .closable]
        w?.isReleasedWhenClosed = false
        w?.center()
        window = w
        w?.makeKeyAndOrderFront(nil)
    }
}

extension AppDelegate {
    /// Help › Install InPage Keyboards… (InPage: Help › Install / Uninstall InPage Keyboards).
    @IBAction func installKeyboards(_ sender: Any?) { KeyboardInstallWindow.show() }
}
