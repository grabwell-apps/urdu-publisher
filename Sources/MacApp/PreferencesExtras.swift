import AppKit
import CoreText
import InpFormat
import SwiftUI

// MARK: preferences with no document open

/// Document Preferences with no document open (InPage's start-screen Preferences menu): the values new documents
/// take. OK keeps them; Defaults puts back the built-in ones.
@MainActor enum DocumentDefaultsWindow {
    private static var window: NSWindow?
    static var isOpen: Bool { window?.isVisible == true }

    static func show() {
        if let window, window.isVisible { window.makeKeyAndOrderFront(nil); return }
        let w = NSWindow(contentViewController: NSHostingController(rootView: DocumentPreferencesDialog(
            start: DocumentPreferences.saved ?? DocumentPreferences.builtIn, forNewDocuments: true) { p in
                if let p { DocumentPreferences.saved = p }
                DocumentDefaultsWindow.close()
            }))
        w.title = String(localized: "Document Preferences")
        w.styleMask = [.titled]
        w.center()
        window = w
        w.makeKeyAndOrderFront(nil)
    }

    static func close() {
        window?.close(); window = nil
        StartWindow.showIfNoDocuments()
    }
}

extension AppDelegate {
    /// Format › Document Preferences… with no document window in front: the values new documents take.
    @IBAction func showDocumentPreferences(_ sender: Any?) { DocumentDefaultsWindow.show() }
}

// MARK: extra fonts

/// Settings › Fonts: a folder whose fonts this app uses as well as the Mac's installed ones (InPage's vendor fonts
/// path). They're registered for this app only, at launch and when the folder changes; nothing is installed.
@MainActor enum ExtraFonts {
    private static var registered: [URL] = []
    /// Debug runs set this instead of the saved setting.
    static var folderOverride: String?

    static var folder: String {
        get { folderOverride ?? UserDefaults.standard.string(forKey: "ExtraFontsFolder") ?? "" }
        set {
            if folderOverride != nil { folderOverride = newValue } else { UserDefaults.standard.set(newValue, forKey: "ExtraFontsFolder") }
            register()
        }
    }

    static let fontExtensions: Set<String> = ["ttf", "otf", "ttc", "otc", "dfont"]

    /// The font files in the folder (and its subfolders).
    static func fontFiles(in path: String) -> [URL] {
        guard !path.isEmpty, let e = FileManager.default.enumerator(at: URL(fileURLWithPath: path, isDirectory: true),
                                                                     includingPropertiesForKeys: nil) else { return [] }
        return e.compactMap { $0 as? URL }.filter { fontExtensions.contains($0.pathExtension.lowercased()) }
    }

    /// Registers the folder's fonts for this process, after unregistering the last folder's. Returns how many
    /// files were taken.
    @discardableResult
    static func register() -> Int {
        if !registered.isEmpty {
            CTFontManagerUnregisterFontURLs(registered as CFArray, .process, nil)
            registered = []
        }
        failed = 0
        let files = fontFiles(in: folder)
        guard !files.isEmpty else { return 0 }
        for f in files {
            var error: Unmanaged<CFError>?
            if CTFontManagerRegisterFontsForURL(f as CFURL, .process, &error) { registered.append(f) } else { failed += 1 }
        }
        NotificationCenter.default.post(name: NSFont.fontSetChangedNotification, object: nil)
        return registered.count
    }

    /// Font files in the folder that couldn't be used, at the last registration.
    static var failed = 0
}

/// The Fonts part of Settings.
struct ExtraFontsView: View {
    @State private var folder = ExtraFonts.folder
    @State private var count = ExtraFonts.fontFiles(in: ExtraFonts.folder).count

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("Also use the fonts in:")
                Text(folder.isEmpty ? String(localized: "No folder") : folder).lineLimit(1).truncationMode(.middle)
                    .foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                Button("Choose…") { choose() }
                Button("Clear") { set("") }.disabled(folder.isEmpty)
            }
            Text(folder.isEmpty ? "Fonts in a folder you choose are offered with the Mac's own, for this app only; nothing is installed."
                 : "\(count) font files are offered with the Mac's own, for this app only; nothing is installed.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func choose() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.message = String(localized: "Choose a folder of fonts (TrueType or OpenType).")
        guard p.runModal() == .OK, let url = p.url else { return }
        set(url.path)
    }

    private func set(_ path: String) {
        ExtraFonts.folder = path
        folder = path
        count = ExtraFonts.fontFiles(in: path).count
    }
}

// MARK: double-click on the tool strip

extension ToolStrip {
    /// A double-click on the strip itself (not a tool) opens Settings, as InPage's opens Application Preferences.
    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { (NSApp.delegate as? AppDelegate)?.showPreferences(nil) } else { super.mouseDown(with: event) }
    }
}

// MARK: self-tests

extension PagesView {
    /// -DebugObjects steps: docdefaults pictures Document Preferences for new documents; fontsfolder=PATH uses a
    /// fonts folder (unsaved) and logs whether its families are available; stripclick double-clicks the tool strip.
    func preferencesDebugStep(_ key: String, _ value: String) {
        switch key {
        case "docdefaults":
            debugPicture(AnyView(DocumentPreferencesDialog(start: DocumentPreferences.saved ?? DocumentPreferences.builtIn,
                                                           forNewDocuments: true) { _ in }), suffix: "docdefaults")
        case "fontsfolder":
            ExtraFonts.folderOverride = ""
            ExtraFonts.folder = value
            let files = ExtraFonts.fontFiles(in: value)
            let names = files.compactMap { (CTFontManagerCreateFontDescriptorsFromURL($0 as CFURL) as? [CTFontDescriptor])?.first }
                .compactMap { CTFontDescriptorCopyAttribute($0, kCTFontFamilyNameAttribute) as? String }
            NSLog("prefs: fonts folder %d files, families %@, available %@", files.count, names.joined(separator: ", "),
                  names.map { n in
                      let f = CTFontCreateWithName(n as CFString, 12, nil)
                      let fams = CTFontManagerCopyAvailableFontFamilyNames() as? [String] ?? []
                      return "\(CTFontCopyFamilyName(f) as String == n ? "yes" : "no")/\(fams.contains(n) ? "listed" : "unlisted")/\(NSFontManager.shared.availableFontFamilies.contains(n) ? "menu" : "nomenu")"
                  }.joined(separator: ", "))
        case "stripclick":
            if let strip = windowController?.toolStrip, let e = NSEvent.mouseEvent(with: .leftMouseDown, location: .zero, modifierFlags: [],
                timestamp: 0, windowNumber: window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 2, pressure: 1) {
                strip.mouseDown(with: e)
                NSLog("prefs: settings window %@", PreferencesWindow.window?.isVisible == true ? "open" : "closed")
            }
        default: break
        }
    }
}

// MARK: dialogs on small screens

/// A dialog's designed height, less when the screen is too small for it: its two sides scroll inside, so nothing is
/// out of reach (the layout rule). Room is left for the title, buttons and the menu bar.
enum ScreenFit {
    static func height(_ designed: CGFloat) -> CGFloat {
        let screen = NSScreen.main?.visibleFrame.height ?? 900
        return max(240, min(designed, screen - 170))
    }
}
