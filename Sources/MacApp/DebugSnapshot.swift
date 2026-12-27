import AppKit
import InpFormat
import Composer
import SwiftUI
import UniformTypeIdentifiers

/// For checks without the screen: `-SnapshotTo /path.png` saves the first document window's contents once the
/// document has opened, then quits. With `-DebugInsert "text" -DebugInsertAt n` it first inserts text at text
/// position n through the same path as the story editor, and with `-DebugSaveTo /path.inp` saves the result.
/// Not shown in any menu.
enum DebugSnapshot {
    /// A tab leader in a debug step: a number is a character code (46 = "."), anything else the leader's text.
    static func debugLeader(_ s: String) -> String {
        if let n = UInt16(s) { return n == 0 ? "" : String(decoding: [n], as: UTF16.self) }
        return s
    }

    /// Runs `body` after `delay` seconds, and then only once no text recognition is running.
    static func afterIdle(_ delay: Double, _ body: @escaping @MainActor () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            MainActor.assumeIsolated {
                if TextRecognition.running > 0 { afterIdle(0.5, body) } else { body() }
            }
        }
    }

    static func runIfRequested() {
        guard let path = UserDefaults.standard.string(forKey: "SnapshotTo") else { return }
        // -DebugPreferences YES: the Preferences window, saved as the snapshot.
        if UserDefaults.standard.bool(forKey: "DebugPreferences") {
            MainActor.assumeIsolated { PreferencesWindow.show() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                if let v = MainActor.assumeIsolated({ PreferencesWindow.window?.contentView }), let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
                    v.cacheDisplay(in: v.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
                }
                NSApp.terminate(nil)
            }
            return
        }
        // -DebugHelp PAGE: the help window on that page, saved as the snapshot, with its title and links logged.
        if let page = UserDefaults.standard.string(forKey: "DebugHelp") {
            MainActor.assumeIsolated { HelpWindow.show(page: page) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                MainActor.assumeIsolated {
                    let web = HelpWindow.webView
                    web?.evaluateJavaScript("document.title + ' | ' + document.links.length + ' links | ' + document.body.innerText.length + ' chars | ' + (document.body.innerText.indexOf('{{APP}}') >= 0 ? 'placeholder left' : 'names filled')") { r, e in
                        NSLog("help: page %@ %@", HelpWindow.currentPage ?? "?", (r as? String) ?? e.map { "\($0)" } ?? "")
                        web?.takeSnapshot(with: nil) { img, _ in
                            if let tiff = img?.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) {
                                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
                            }
                            NSApp.terminate(nil)
                        }
                    }
                }
            }
            return
        }
        // -DebugPreview /file.inp: the Open panel's preview pane for that file, saved as the snapshot.
        if let file = UserDefaults.standard.string(forKey: "DebugPreview") {
            let p = OpenPreview()
            p.show(URL(fileURLWithPath: file))
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                let v = p.view
                v.layoutSubtreeIfNeeded()
                if let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
                    v.cacheDisplay(in: v.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
                }
                NSLog("preview: controller %@", String(describing: type(of: NSDocumentController.shared)))
                NSApp.terminate(nil)
            }
            return
        }
        afterIdle(2.5) {
            // -DebugNew dialog: save the New Document dialog's picture and quit.
            if let p = NewDocumentFlow.panel, let v = p.contentView {
                v.layoutSubtreeIfNeeded()
                if let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
                    v.cacheDisplay(in: v.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
                }
                NSApp.terminate(nil)
                return
            }
            // No document: -DebugStart typography opens Typographic Preferences for new documents; the start
            // window (or that dialog) is saved as the snapshot.
            if NSDocumentController.shared.documents.isEmpty, StartWindow.window?.isVisible == true {
                if UserDefaults.standard.string(forKey: "DebugStart") == "typography" {
                    NSApp.sendAction(#selector(AppDelegate.showTypographicPreferences(_:)), to: nil, from: nil)
                }
                let w = NSApp.windows.first { $0.isVisible && $0 != StartWindow.window } ?? StartWindow.window
                if let v = w?.contentView {
                    v.layoutSubtreeIfNeeded()
                    if let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
                        v.cacheDisplay(in: v.bounds, to: rep)
                        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
                    }
                }
                NSLog("start: windows %@", NSApp.windows.filter(\.isVisible).map(\.title).joined(separator: ", "))
                NSApp.terminate(nil)
                return
            }
            let wc = NSApp.windows.compactMap { $0.windowController as? DocumentWindowController }.first
            if let doc = wc?.inpDocument {
                NSLog("snapshot: document %@, file %@, type %@, %d open, edited %@", doc.displayName,
                      doc.fileURL?.path ?? "none", doc.fileType ?? "", NSDocumentController.shared.documents.count,
                      doc.isDocumentEdited ? "yes" : "no")
                NSLog("snapshot: windows %@", NSApp.windows.filter(\.isVisible).map(\.title).joined(separator: " | "))
                // -DebugSaveAs /path: Save As to that path; a failure is logged as the user would see it.
                if let to = UserDefaults.standard.string(forKey: "DebugSaveAs") {
                    doc.save(to: URL(fileURLWithPath: to), ofType: UTType.inpage.identifier, for: .saveAsOperation) { error in
                        guard let error else { NSLog("saveas: saved %@", to); return }
                        let e = doc.willPresentError(error) as NSError
                        NSLog("saveas: %@ | %@ | options: %@", e.localizedDescription, e.localizedRecoverySuggestion ?? "",
                              (e.localizedRecoveryOptions ?? []).joined(separator: ", "))
                    }
                }
                // -DebugSaveError full|readonly|disk: log the message a failed save of that kind shows.
                if let kind = UserDefaults.standard.string(forKey: "DebugSaveError") {
                    let code = ["full": Int(ENOSPC), "readonly": Int(EROFS), "disk": Int(EIO)][kind] ?? Int(EIO)
                    let raw = NSError(domain: NSCocoaErrorDomain, code: 512,
                                      userInfo: [NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: code)])
                    let e = doc.willPresentError(raw) as NSError
                    NSLog("saveerror %@: %@ | %@ | options: %@", kind, e.localizedDescription,
                          e.localizedRecoverySuggestion ?? "", (e.localizedRecoveryOptions ?? []).joined(separator: ", "))
                }
                // -DebugAutoSave YES: one auto-save run once the other steps have edited (as the timer would), then
                // report each document.
                if UserDefaults.standard.bool(forKey: "DebugAutoSave") { DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    AutoSaver.shared.saveAll {
                        for d in NSDocumentController.shared.documents {
                            NSLog("autosave run done: %@ edited %@", d.fileURL?.path ?? d.displayName ?? "",
                                  d.isDocumentEdited ? "yes" : "no")
                        }
                    }
                } }
                // -DebugSave YES: File › Save, then report whether the file is there.
                if UserDefaults.standard.bool(forKey: "DebugSave") {
                    doc.save(nil)
                    let url = doc.fileURL
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                        NSLog("save: %@ %@, edited %@", url?.path ?? "none",
                              url.map { FileManager.default.fileExists(atPath: $0.path) } == true ? "exists" : "missing",
                              doc.isDocumentEdited ? "yes" : "no")
                    }
                }
            }
            // -DebugCloseAll YES: close the documents (as Close would, without asking), then save the window
            // shown afterwards.
            if UserDefaults.standard.bool(forKey: "DebugCloseAll") {
                for d in NSDocumentController.shared.documents { d.close() }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    let w = StartWindow.window
                    NSLog("after close: start window %@, documents %d", w?.isVisible == true ? "shown" : "not shown",
                          NSDocumentController.shared.documents.count)
                    if let v = w?.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
                        v.cacheDisplay(in: v.bounds, to: rep)
                        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
                    }
                    NSApp.terminate(nil)
                }
                return
            }
            if let insert = UserDefaults.standard.string(forKey: "DebugInsert"), let doc = wc?.inpDocument {
                let at = UserDefaults.standard.integer(forKey: "DebugInsertAt")
                do {
                    try doc.replaceText(at..<at, with: Array(insert.utf16), actionName: "Edit Text")
                    if let out = UserDefaults.standard.string(forKey: "DebugSaveTo") {
                        try Data(try doc.data(ofType: UTType.inpage.identifier)).write(to: URL(fileURLWithPath: out))
                    }
                } catch { NSLog("DebugInsert failed: \(error)") }
            }
            // -DebugType "text" -DebugTypeAt n [-DebugKeys "deleteBackward:,moveLeft:,..."]: type through the page view's
            // own keyboard path, one character at a time, then run key commands.
            if let typed = UserDefaults.standard.string(forKey: "DebugType"), let wc {
                let v = wc.pagesView
                wc.window?.makeFirstResponder(v)
                let at = UserDefaults.standard.integer(forKey: "DebugTypeAt")
                v.select(at..<at)
                for ch in typed { v.insertText(String(ch), replacementRange: NSRange(location: NSNotFound, length: 0)) }
                for cmd in (UserDefaults.standard.string(forKey: "DebugKeys") ?? "").split(separator: ",") {
                    v.doCommand(by: Selector(String(cmd)))
                }
                NSLog("DebugType: selection %@, undo '%@'", "\(v.selection)", wc.inpDocument?.undoManager?.undoActionName ?? "")
                if let out = UserDefaults.standard.string(forKey: "DebugSaveTo"), let doc = wc.inpDocument {
                    try? Data(try doc.data(ofType: UTType.inpage.identifier)).write(to: URL(fileURLWithPath: out))
                }
            }
            // -DebugExport "kind:/path" [-DebugSelect "a,b"]: File › Export Text in that format (unicodeText, utf8Text,
            // uni, rtf) without the Save panel; logs the menu item's title and what was written.
            if let spec = UserDefaults.standard.string(forKey: "DebugExport"), let wc, let doc = wc.inpDocument,
               let colon = spec.firstIndex(of: ":"), let kind = TextExport.Kind(rawValue: String(spec[..<colon])) {
                let ab = (UserDefaults.standard.string(forKey: "DebugSelect") ?? "").split(separator: ",").compactMap { Int($0) }
                if ab.count == 2 { wc.pagesView.select(ab[0]..<ab[1]) }
                let item = NSMenuItem(title: "", action: #selector(DocumentWindowController.exportText(_:)), keyEquivalent: "")
                let enabled = wc.validateMenuItem(item)
                NSLog("export menu: '%@' %@", item.title, enabled ? "enabled" : "disabled")
                if let range = doc.exportRange {
                    doc.writeText(range, kind: kind, to: URL(fileURLWithPath: String(spec[spec.index(after: colon)...])))
                }
            }
            // -DebugEPub /path/book.epub [-DebugEPubMeta /path/meta.json]: Save as ePub with the sheet's fields (stored
            // ones, or from that JSON file), without the sheet or the Save panel.
            if let p = UserDefaults.standard.string(forKey: "DebugEPub"), let doc = wc?.inpDocument {
                var meta = doc.epubMetadata
                if let j = UserDefaults.standard.string(forKey: "DebugEPubMeta"), let d = FileManager.default.contents(atPath: j),
                   let m = try? JSONDecoder().decode(EPubMetadata.self, from: d) { meta = m }
                if meta.missing.isEmpty { doc.writeEPub(meta, to: URL(fileURLWithPath: p)) }
                else { NSLog("epub: missing %@", meta.missing.joined(separator: ", ")) }
            }
            // -DebugBox /path/name.box [-DebugBoxChars YES]: Save as Box File for every page, without the Save panel.
            if let p = UserDefaults.standard.string(forKey: "DebugBox"), let doc = wc?.inpDocument, let n = doc.renderer?.pages.count {
                doc.writeBoxFiles(to: URL(fileURLWithPath: p), pages: 1...max(1, n),
                                  characters: UserDefaults.standard.bool(forKey: "DebugBoxChars"))
            }
            // -DebugCheckContents YES: File › Check for Table of Contents (the message is logged).
            if UserDefaults.standard.bool(forKey: "DebugCheckContents"), let doc = wc?.inpDocument { doc.checkForContents(nil) }
            // -DebugMenu "Menu>Item;Menu>Item": chooses those menu items as a click would (each must be enabled);
            // logs each one. With -CommandLog YES -CommandLogFile /path they go into that command log.
            if let spec = UserDefaults.standard.string(forKey: "DebugMenu") {
                for entry in spec.split(separator: ";") {
                    let names = entry.split(separator: ">").map { $0.trimmingCharacters(in: .whitespaces) }
                    var menu = NSApp.mainMenu
                    var found: (NSMenu, Int)?
                    for (k, name) in names.enumerated() {
                        guard let m = menu, let i = m.items.firstIndex(where: { $0.title == name }) else { found = nil; break }
                        if k == names.count - 1 { found = (m, i) } else { menu = m.items[i].submenu }
                    }
                    if let (m, i) = found {
                        // The app is in the background, so find the handler as the key window's chain would.
                        let item = m.items[i], kept = item.target
                        if item.target == nil, let action = item.action {
                            var r: NSResponder? = wc?.pagesView
                            while let x = r, !x.responds(to: action) { r = x.nextResponder }
                            let doc = wc?.document as AnyObject?
                            item.target = r ?? (doc?.responds(to: action) == true ? doc
                                : (NSApp.delegate?.responds(to: action) == true ? NSApp.delegate : nil))
                        }
                        m.update()
                        NSLog("menu: %@ %@", String(entry), item.isEnabled ? "chosen" : "disabled")
                        if item.isEnabled { m.performActionForItem(at: i) }
                        item.target = kept
                    } else {
                        NSLog("menu: %@ not found", String(entry))
                    }
                }
            }
            // -DebugPressKeys "salam": presses those US keys (uppercase = with Shift) into the page as key presses, through the
            // entry language and keyboard (-EntryLanguage 0|1|2 -UrduKeyboard Name); logs the text before the caret.
            if let typed = UserDefaults.standard.string(forKey: "DebugPressKeys"), let v = wc?.pagesView, let w = wc?.window {
                let us: [Character: UInt16] = ["a": 0x00, "s": 0x01, "d": 0x02, "f": 0x03, "h": 0x04, "g": 0x05, "z": 0x06,
                    "x": 0x07, "c": 0x08, "v": 0x09, "b": 0x0B, "q": 0x0C, "w": 0x0D, "e": 0x0E, "r": 0x0F, "y": 0x10,
                    "t": 0x11, "1": 0x12, "2": 0x13, "3": 0x14, "4": 0x15, "6": 0x16, "5": 0x17, "=": 0x18, "9": 0x19,
                    "7": 0x1A, "-": 0x1B, "8": 0x1C, "0": 0x1D, "]": 0x1E, "o": 0x1F, "u": 0x20, "[": 0x21, "i": 0x22,
                    "p": 0x23, "l": 0x25, "j": 0x26, "'": 0x27, "k": 0x28, ";": 0x29, "\\": 0x2A, ",": 0x2B, "/": 0x2C,
                    "n": 0x2D, "m": 0x2E, ".": 0x2F, " ": 0x31, "`": 0x32]
                w.makeFirstResponder(v)
                for ch in typed {
                    let lower = Character(ch.lowercased())
                    guard let code = us[lower] else { continue }
                    let shift = ch.isUppercase
                    if let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: shift ? [.shift] : [],
                                                timestamp: 0, windowNumber: w.windowNumber, context: nil,
                                                characters: String(ch), charactersIgnoringModifiers: String(lower),
                                                isARepeat: false, keyCode: code) {
                        v.keyDown(with: e)
                    }
                }
                let units = v.units, end = v.selection.lowerBound
                NSLog("keys: %@ -> %@", typed, String(decoding: units[max(0, end - typed.count)..<end], as: UTF16.self))
            }
            // -DebugKeyboardView "Phonetic" or "Phonetic:option": the keyboard viewer pictured as <snapshot>-sheet.png.
            if let spec = UserDefaults.standard.string(forKey: "DebugKeyboardView") {
                let parts = spec.split(separator: ":").map(String.init)
                if let k = InPageKeyboard.named(parts[0]) {
                    KeyboardViewerWindow.snapshot(k, layer: parts.count > 1 ? .option : .normal,
                                                  to: URL(fileURLWithPath: path.replacingOccurrences(of: ".png", with: "-sheet.png")))
                    NSLog("keyboard view: %@", spec)
                }
            }
            // -DebugUserKeyboard "1:Phonetic:1=ص,1^=س,2^=,3*" (with -KeyboardsFolder /tmp/…): makes user keyboard 1 from
            // Phonetic, puts characters on keys (hex key code; ^ = upper half), clears a half with an empty value (a
            // double-click there) or a whole key with * (right-click › Clear Key), and saves it. -DebugKeyboardEditor 1
            // pictures the editor as <snapshot>-sheet.png; -DebugKeyboardEditorPrint /x.pdf prints it to that PDF.
            if let spec = UserDefaults.standard.string(forKey: "DebugUserKeyboard") {
                let parts = spec.split(separator: ":", maxSplits: 2).map(String.init)
                if parts.count >= 2, let slot = Int(parts[0]) {
                    let m = UserKeyboardModel(slot: slot)
                    m.start(from: parts[1])
                    for put in (parts.count > 2 ? parts[2] : "").split(separator: ",") {
                        let kv = put.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
                        let upper = kv[0].hasSuffix("^")
                        guard let code = UInt16(kv[0].replacingOccurrences(of: "^", with: "").replacingOccurrences(of: "*", with: ""), radix: 16) else { continue }
                        if kv.count == 1, kv[0].hasSuffix("*") { m.clear(code) }
                        else if kv.count == 2, kv[1].isEmpty { m.clear(code, upper: upper) }
                        else if kv.count == 2 { m.put(kv[1], on: code, upper: upper) }
                    }
                    m.save()
                }
            }
            if let slot = UserDefaults.standard.object(forKey: "DebugKeyboardEditor").flatMap({ Int("\($0)") }) {
                UserKeyboardWindow.snapshot(slot: slot, to: URL(fileURLWithPath: path.replacingOccurrences(of: ".png", with: "-sheet.png")))
                if let pdf = UserDefaults.standard.string(forKey: "DebugKeyboardEditorPrint") {
                    UserKeyboardWindow.print(UserKeyboardModel(slot: slot).keyboard, toPDF: pdf)
                }
            }
            // -DebugInstallKeyboards "Phonetic,Sindhi" -KeyboardLayoutsFolder /tmp/…: writes those .keylayout files there.
            if let spec = UserDefaults.standard.string(forKey: "DebugInstallKeyboards"),
               UserDefaults.standard.string(forKey: "KeyboardLayoutsFolder") != nil {
                let list = spec.split(separator: ",").compactMap { InPageKeyboard.named(String($0)) }
                do { try KeyboardInstaller.install(list) } catch { NSLog("keyboards: %@", error.localizedDescription) }
            }
            // -DebugOnScreen YES: opens the on-screen keyboard, pictures it as <snapshot>-sheet.png and clicks the S key.
            if UserDefaults.standard.bool(forKey: "DebugOnScreen") {
                OnScreenKeyboardPanel.toggle()
                if let p = NSApp.windows.first(where: { $0.title == String(localized: "On-Screen Keyboard") }), let sv = p.contentView {
                    sv.layoutSubtreeIfNeeded()
                    if let rep = sv.bitmapImageRepForCachingDisplay(in: sv.bounds) {
                        sv.cacheDisplay(in: sv.bounds, to: rep)
                        try? rep.representation(using: .png, properties: [:])?
                            .write(to: URL(fileURLWithPath: path.replacingOccurrences(of: ".png", with: "-sheet.png")))
                    }
                }
                if let s = EntryLanguage.activeKeyboard?.keys[0x01]?.plain { OnScreenKeyboardPanel.type(s) }
            }
            // -DebugFind "find=…;replace=…;word;case;begin;next;next;replaceall;count;prev;rf" (-DebugTypeAt n for the
            // start): runs Find and Replace steps on the document; logs each ("find: …"); -DebugSheet find pictures the panel.
            if let spec = UserDefaults.standard.string(forKey: "DebugFind"), let wc {
                let m = FindModel.shared
                wc.window?.makeMain()
                let at = UserDefaults.standard.integer(forKey: "DebugTypeAt")
                wc.pagesView.select(at..<at)
                for step in spec.split(separator: ";").map(String.init) {
                    if step.hasPrefix("find=") { m.find = String(step.dropFirst(5)) }
                    else if step.hasPrefix("replace=") { m.replace = String(step.dropFirst(8)) }
                    else if step == "word" { m.matchWord = true }
                    else if step == "case" { m.matchCase = true }
                    else if step == "begin" { m.fromBeginning = true }
                    else if step == "next" { m.findNext() }
                    else if step == "prev" { m.findNext(backwards: true) }
                    else if step == "rf" { m.replaceAndFind() }
                    else if step == "replaceall" { m.replaceAll() }
                    else if step == "count" { m.count() }
                    NSLog("find step %@: selection %@, status '%@', context '%@'", step, "\(wc.pagesView.selection)", m.status, m.context)
                }
                if UserDefaults.standard.string(forKey: "DebugSheet") == "find" {
                    let host = NSHostingView(rootView: FindReplaceView())
                    host.frame = CGRect(origin: .zero, size: host.fittingSize)
                    host.layoutSubtreeIfNeeded()
                    if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                        host.cacheDisplay(in: host.bounds, to: rep)
                        try? rep.representation(using: .png, properties: [:])?
                            .write(to: URL(fileURLWithPath: path.replacingOccurrences(of: ".png", with: "-sheet.png")))
                    }
                }
            }
            // -DebugSymbols "tab=font;font=Apple Symbols;select=2605;shortcut=1;insert;press=1" (-DebugTypeAt n): steps
            // in the Symbols window (hex codes; select picks a gallery symbol, or one of the font with tab=font);
            // press=K types Control-Option-K on the page. With -DebugSheet symbols the window is pictured.
            if let spec = UserDefaults.standard.string(forKey: "DebugSymbols"), let v = wc?.pagesView, let w = wc?.window {
                let at = UserDefaults.standard.integer(forKey: "DebugTypeAt")
                v.select(at..<at)
                w.makeFirstResponder(v)
                let m = SymbolsPanel.model
                SymbolsPanel.show()
                for step in spec.split(separator: ";").map(String.init) {
                    let parts = step.split(separator: "=", maxSplits: 1).map(String.init)
                    let value = parts.count > 1 ? parts[1] : ""
                    switch parts[0] {
                    case "tab": m.tab = value == "font" ? .font : .gallery
                    case "font": m.family = value; m.loadFont()
                    case "select":
                        let text = String(UnicodeScalar(UInt32(value, radix: 16) ?? 0x20) ?? " ")
                        m.selected = SymbolChoice(text: text, font: m.tab == .font ? m.family : nil)
                    case "shortcut": m.shortcut = value.isEmpty ? nil : value
                    case "insert": m.insert()
                    case "press", "presso":     // press=K: Control-Option-K; presso=K: Option-K
                        let code = (parts[0] == "press" ? SymbolShortcuts.keyCodes : SymbolShortcuts.optionKeyCodes)
                            .first(where: { $0.value == value })?.key ?? 0
                        let mods: NSEvent.ModifierFlags = parts[0] == "press" ? [.control, .option] : [.option]
                        if let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: mods,
                                                    timestamp: 0, windowNumber: w.windowNumber, context: nil,
                                                    characters: "", charactersIgnoringModifiers: value.lowercased(),
                                                    isARepeat: false, keyCode: code) {
                            v.keyDown(with: e)
                        }
                    default: break
                    }
                    NSLog("symbols step %@", step)
                }
                let end = v.selection.lowerBound, units = v.units
                NSLog("symbols: before caret %@", String(decoding: units[max(0, end - 4)..<end], as: UTF16.self))
                if UserDefaults.standard.string(forKey: "DebugSheet") == "symbols", let sv = SymbolsPanel.window?.contentView {
                    sv.layoutSubtreeIfNeeded()
                    sv.displayIfNeeded()
                    if let rep = sv.bitmapImageRepForCachingDisplay(in: sv.bounds) {
                        sv.cacheDisplay(in: sv.bounds, to: rep)
                        try? rep.representation(using: .png, properties: [:])?
                            .write(to: URL(fileURLWithPath: path.replacingOccurrences(of: ".png", with: "-sheet.png")))
                    }
                }
            }
            // -DebugStory "on;select=0,5;type=…;keys=slam;bold;undo;find=…;print=/x.pdf;off" (-DebugTypeAt n for
            // the story): Story Editor steps, each logged; the Story Editor is pictured as <snapshot>-sheet.png.
            if let spec = UserDefaults.standard.string(forKey: "DebugStory"), let wc, let w = wc.window {
                let at = UserDefaults.standard.integer(forKey: "DebugTypeAt")
                wc.pagesView.select(at..<at)
                w.makeMain()
                var picture: NSView?
                for step in spec.split(separator: ";").map(String.init) {
                    let parts = step.split(separator: "=", maxSplits: 1).map(String.init)
                    let value = parts.count > 1 ? parts[1] : ""
                    let mode = wc.storyMode, tv = mode?.textView
                    switch parts[0] {
                    case "on": wc.enterStoryEditor(); picture = wc.storyMode?.scrollView
                    case "off": wc.leaveStoryEditor()
                    case "select":
                        let n = value.split(separator: ",").compactMap { Int($0) }
                        if n.count == 2 { tv?.setSelectedRange(NSRange(location: n[0], length: n[1] - n[0])) }
                    case "type": tv?.insertText(value, replacementRange: tv?.selectedRange() ?? NSRange())
                    case "keys":
                        for ch in value {
                            let codes: [Character: UInt16] = ["s": 0x01, "l": 0x25, "a": 0x00, "m": 0x2E, "d": 0x02, "o": 0x1F, "t": 0x11]
                            if let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                                        windowNumber: w.windowNumber, context: nil, characters: String(ch),
                                                        charactersIgnoringModifiers: String(ch), isARepeat: false,
                                                        keyCode: codes[ch] ?? 0) { tv?.keyDown(with: e) }
                        }
                    case "bold", "centre":
                        let sel = parts[0] == "bold" ? #selector(PagesView.toggleBold(_:)) : #selector(PagesView.alignParagraph(_:))
                        let item = NSMenuItem(); item.tag = 2
                        if let t = tv?.supplementalTarget(forAction: sel, sender: item) as? NSObject { t.perform(sel, with: item) }
                    case "undo": wc.inpDocument?.undoManager?.undo()
                    case "find":
                        FindModel.shared.find = value
                        FindModel.shared.fromBeginning = true
                        FindModel.shared.findNext()
                    case "print":
                        if let op = mode?.printOperation() {
                            op.printInfo.jobDisposition = .save
                            op.printInfo.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = URL(fileURLWithPath: value)
                            op.showsPrintPanel = false
                            op.showsProgressPanel = false
                            NSLog("story print: %@", op.run() ? "done" : "failed")
                        }
                    default: break
                    }
                    let r = wc.storyMode?.textView.selectedRange()
                    NSLog("story step %@: selection %@, document %@, text %@", step, r.map { "\($0.location),\($0.length)" } ?? "-",
                          "\(wc.pagesView.selection)",
                          wc.storyMode.map { String(($0.textView.string as NSString).substring(with: NSRange(location: 0, length: min(30, $0.textView.string.utf16.count)))) } ?? "-")
                }
                if let sv = picture, sv.superview != nil {
                    sv.layoutSubtreeIfNeeded()
                    if let rep = sv.bitmapImageRepForCachingDisplay(in: sv.bounds) {
                        sv.cacheDisplay(in: sv.bounds, to: rep)
                        try? rep.representation(using: .png, properties: [:])?
                            .write(to: URL(fileURLWithPath: path.replacingOccurrences(of: ".png", with: "-sheet.png")))
                    }
                }
            }
            // -DebugInsertDate "ur-full" (-DebugTypeAt n): Insert › Date & Time with that format, without the sheet.
            // -DebugPrompting "start;v;ticks=100;+;space;ticks=50;spaceup;pgdn;ctrl-pgup;esc" (-DebugTypeAt n for the
            // story; after -DebugStory "on" it prompts the Story Editor's story): headless, nothing is shown.
            if let spec = UserDefaults.standard.string(forKey: "DebugPrompting"), let wc {
                if UserDefaults.standard.string(forKey: "DebugStory") == nil {
                    let at = UserDefaults.standard.integer(forKey: "DebugTypeAt")
                    wc.pagesView.select(at..<at)
                }
                PromptingController.debug(spec, controller: wc)
                let item = NSMenuItem(title: "", action: #selector(DocumentWindowController.togglePrompting(_:)), keyEquivalent: "")
                _ = wc.validateMenuItem(item)
                NSLog("prompting: menu reads %@", item.title)
            }
            if let id = UserDefaults.standard.string(forKey: "DebugInsertDate"), let v = wc?.pagesView,
               let f = DateTimeFormats.all.first(where: { $0.id == id }) {
                v.select(UserDefaults.standard.integer(forKey: "DebugTypeAt")..<UserDefaults.standard.integer(forKey: "DebugTypeAt"))
                v.insertDate(DateTimeFormats.string(f))
            }
            // -DebugOlder /path.inp: Save a Copy for InPage 3 to that file, without the Save panel.
            if let path = UserDefaults.standard.string(forKey: "DebugOlder"), let doc = wc?.inpDocument {
                doc.writeCopyForInPage3(to: URL(fileURLWithPath: path))
            }
            // -DebugDrop /path or "text:…": as if dropped in the middle of the first page; logs what it did.
            if let spec = UserDefaults.standard.string(forKey: "DebugDrop"), let v = wc?.pagesView {
                let kind: PagesView.DropKind? = spec.hasPrefix("text:") ? .text(String(spec.dropFirst(5))) : {
                    let url = URL(fileURLWithPath: spec)
                    if PagesView.opensAsDocument(url) { return .open([url]) }
                    if AppPreferences.dropTextFiles, PagesView.isTextFile(url) { return .importFile(url) }
                    if PagesView.isPictureFile(url) { return .picture(url) }
                    return nil
                }()
                if let kind, let page = v.pageRects.first { v.performDrop(kind, at: CGPoint(x: page.midX, y: page.midY)) }
                else { NSLog("drop: refused %@", spec) }
            }
            // -DebugMail "a-b,scaling": Send by Mail for those pages; the pictures are written and logged, Mail isn't opened.
            if let spec = UserDefaults.standard.string(forKey: "DebugMail"), let doc = wc?.inpDocument {
                let n = spec.split(whereSeparator: { $0 == "-" || $0 == "," }).compactMap { Int($0) }
                if n.count == 3 { doc.sendPages(n[0]...max(n[0], n[1]), scaling: n[2]) }
            }
            // -DebugHTML /path/page.html: File › Save as HTML to that file, without the Save panel.
            if let p = UserDefaults.standard.string(forKey: "DebugHTML"), let doc = wc?.inpDocument {
                doc.writeHTML(to: URL(fileURLWithPath: p))
            }
            // -DebugCollect /path/folder: File › Collect for Output into that folder, without the Save panel.
            if let p = UserDefaults.standard.string(forKey: "DebugCollect"), let doc = wc?.inpDocument {
                doc.collect(into: URL(fileURLWithPath: p))
                Thread.sleep(forTimeInterval: 1)
            }
            // -DebugSelect "a,b" -DebugFormat "toggleBold:,alignParagraph:2,..." [-DebugUndo YES]: run Format menu
            // commands (a number after the colon is the menu item's tag) on a selection.
            if let cmds = UserDefaults.standard.string(forKey: "DebugFormat"), let wc {
                let v = wc.pagesView
                wc.window?.makeFirstResponder(v)
                let ab = (UserDefaults.standard.string(forKey: "DebugSelect") ?? "0,0").split(separator: ",").compactMap { Int($0) }
                if ab.count == 2 { v.select(ab[0]..<ab[1]) }
                for cmd in cmds.split(separator: ",") {
                    // newchar=NAME/SIZE/BOLD[/KEY]: make a character style sheet as its dialog would (Done).
                    if cmd.hasPrefix("newchar="), let doc = wc.inpDocument, let main = doc.file?.main {
                        let p = cmd.dropFirst(8).split(separator: "/").map(String.init)
                        let model = CharStyleSheetsModel(main: main, current: nil)
                        var c = CharChange()
                        if p.count > 1, let n = Double(p[1]) { c.size = n }
                        if p.count > 2 { c.bold = p[2] == "1" }
                        if !model.save(slot: nil, name: p.first ?? "Debug", key: p.count > 3 ? p[3].first : nil, base: 0, char: c) {
                            NSLog("newchar: %@", model.message ?? "")
                        }
                        doc.commitCharStyleSheets(model.main, changed: model.changed)
                        continue
                    }
                    // bar=FIELD/VALUE: change a field of the formatting bar as if typed or picked there.
                    if cmd.hasPrefix("bar=") {
                        let parts = cmd.dropFirst(4).split(separator: "/").map(String.init)
                        let m = wc.formatBar, n = Double(parts.last ?? "") ?? 0
                        m.load(v.currentFormat, main: wc.inpDocument?.file?.main, editable: true)
                        switch parts.first ?? "" {
                        case "size": m.size = n; m.commitNumbers()
                        case "spacing": m.spacing = n; m.commitNumbers()
                        case "scaling": m.scaling = n; m.commitNumbers()
                        case "leading": m.lineSpacing = n; m.commitNumbers()
                        case "interline": m.interLine = n; m.commitNumbers()
                        case "align": m.setAlignment(Int(n))
                        case "rtl": m.setDirection(n != 0)
                        case "bold": m.setBold(n != 0)
                        case "colour": m.setColour(Int(n))
                        case "emphasis": m.setEmphasis(Int(n))
                        case "style": m.setStyle(Int(n))
                        case "charstyle": m.setCharStyle(Int(n))
                        case "kashidachar":
                            // As the Character dialog's (or the bar's) Kashida list; logs the kashidas stored.
                            m.setKashida(Int(n))
                            let k = wc.inpDocument?.file?.main.storedStories.flatMap(\.frames).flatMap(\.lines)
                                .flatMap(\.segments).filter { $0.kind == SegmentKind.rtl }.reduce(0) { $0 + Int($1.kashidas) } ?? -1
                            NSLog("DebugObjects kashidachar=%d stored kashidas %d", Int(n), k)
                        case "hatch":
                            // As the Character dialog's Hatch list.
                            var c = CharChange(); c.hatch = Int(n)
                            wc.inpDocument?.applyFormat(char: c, actionName: "Character")
                        case "outline":
                            var c = CharChange(); c.outline = n != 0
                            wc.inpDocument?.applyFormat(char: c, actionName: "Character")
                        case "urdufont": m.setUrduFont(parts.last ?? "")
                        case "latinfont": m.setLatinFont(parts.last ?? "")
                        default:
                            let f = v.currentFormat
                            NSLog("bar: selection %@ size %@ colour %@ style %@ runs %@", "\(v.selection)", "\(f?.char.size ?? -1)",
                                  "\(f?.char.colourIndex ?? -1)", "\(f?.style ?? -1)",
                                  "\(v.units.prefix(3).map { String($0, radix: 16) }) \(v.renderer?.runs.prefix(4).map { "\($0.range):\($0.char.size)/\($0.char.colourIndex)" } ?? [])")
                        }
                        continue
                    }
                    // bullets=TYPE/LEVEL, tabs=POS/ALIGN/LEADER;…, rules=ABOVE/BELOW (points).
                    if cmd.hasPrefix("bullets="), let doc = wc.inpDocument {
                        // bullets=TYPE[/START or BULLET-INDEX]
                        let v = cmd.dropFirst(8).split(separator: "/").compactMap { Int($0) }
                        let type = v.first ?? 0
                        var c = BulletChange(type: type, indent: ListDefaults.saved.indent)
                        if type == BulletFormat.bulletType {
                            c.bullet = BulletFormat.bullets[v.count > 1 ? v[1] : BulletFormat.defaultBulletIndex]
                        } else if v.count > 1 { c.start = v[1] }
                        doc.setBullets(c)
                        continue
                    }
                    // list=KIND (0 bullets, 1 numbers, 2 multi-level), level=+1 / level=-1.
                    if cmd.hasPrefix("list="), let doc = wc.inpDocument {
                        doc.toggleList(PagesView.listKind(Int(cmd.dropFirst(5)) ?? 0))
                        continue
                    }
                    if cmd.hasPrefix("level="), let doc = wc.inpDocument {
                        doc.changeListLevel(by: Int(cmd.dropFirst(6)) ?? 1)
                        continue
                    }
                    if cmd.hasPrefix("tabs="), let doc = wc.inpDocument {
                        let tabs = cmd.dropFirst(5).split(separator: ";").map { t -> TabStop in
                            let v = t.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
                            return TabStop(position: Double(v[0]) ?? 0, alignment: v.count > 1 ? Int(v[1]) ?? 0 : 0,
                                           leader: v.count > 2 ? Self.debugLeader(v[2]) : "")
                        }
                        doc.setTabs(tabs, defaultTab: nil)
                        continue
                    }
                    // Tab mode: tabadd=POS/ALIGN/LEADER adds a stop through the ribbon's path (entering tab mode
                    // first); tabsel=N selects stop N (also checks the view's hit test at that stop).
                    if cmd.hasPrefix("tabadd=") {
                        if v.tabMode == nil { v.toggleTabMode(nil) }
                        let raw = cmd.dropFirst(7).split(separator: "/", omittingEmptySubsequences: false).map(String.init)
                        let a = raw.compactMap { Double($0) }
                        if let m = v.tabMode {
                            m.select(nil)
                            m.alignment = a.count > 1 ? Int(a[1]) : 0
                            m.leader = raw.count > 2 ? Self.debugLeader(raw[2]) : ""
                            m.position = a[0]
                            m.commitPosition()
                        }
                        continue
                    }
                    if cmd.hasPrefix("tabindent="), let m = v.tabMode {     // FIRST/START/END through the ribbon
                        let a = cmd.dropFirst(10).split(separator: "/").compactMap { Double($0) }
                        m.firstIndent = a[0]; m.startIndent = a[1]; m.endIndent = a[2]
                        m.commitIndents()
                        continue
                    }
                    if cmd.hasPrefix("tabsel="), let m = v.tabMode, let k = Int(cmd.dropFirst(7)), m.tabs.indices.contains(k),
                       let r = v.renderer, let blk = r.paragraphBlocks(v.selection).first {
                        let pageX = m.rightToLeft ? blk.column.maxX - m.tabs[k].position : blk.column.minX + m.tabs[k].position
                        let pt = CGPoint(x: v.pageRects[blk.page].minX + pageX * v.zoom, y: v.viewRect(page: blk.page, blk.rect).midY)
                        let hit = v.tabBlock(at: pt)
                        NSLog("DebugTab: stop %d at %.2f, hit position %.2f", k, m.tabs[k].position, hit?.position ?? -1)
                        m.select(k)
                        continue
                    }
                    if cmd.hasPrefix("rules="), let doc = wc.inpDocument {
                        // Each side: WIDTH (solid, to the indents) or EXTENT:STYLE:WIDTH[:COLOUR[:BACKGROUND]]; 0 = none.
                        func rule(_ s: Substring) -> RuleFormat {
                            let v = s.split(separator: ":").compactMap { Double($0) }
                            if v.count == 1 { return v[0] > 0 ? RuleFormat(extent: 1, width: v[0]) : RuleFormat() }
                            var r = RuleFormat(extent: Int(v[0]), style: Int(v[1]), width: v[2])
                            if v.count > 3 { r.colour = Int(v[3]) }
                            if v.count > 4 { r.background = Int(v[4]) }
                            return r
                        }
                        let sides = cmd.dropFirst(6).split(separator: "/")
                        var c = ParaChange()
                        c.ruleAbove = rule(sides[0]); c.ruleBelow = rule(sides.count > 1 ? sides[1] : "0")
                        doc.applyFormat(para: c, actionName: "Borders")
                        continue
                    }
                    let parts = cmd.split(separator: ":", omittingEmptySubsequences: false)
                    let item = NSMenuItem()
                    item.tag = parts.count > 1 ? Int(parts[1]) ?? 0 : 0
                    v.perform(Selector(String(parts[0]) + ":"), with: item)
                }
                // -DebugTypeAfter "text": type after the commands (checks formatting chosen with no selection).
                for ch in UserDefaults.standard.string(forKey: "DebugTypeAfter") ?? "" {
                    v.insertText(String(ch), replacementRange: NSRange(location: NSNotFound, length: 0))
                }
                if UserDefaults.standard.bool(forKey: "DebugUndo") { wc.inpDocument?.undoManager?.undo() }
                NSLog("DebugFormat: undo '%@'", wc.inpDocument?.undoManager?.undoActionName ?? "")
                if let out = UserDefaults.standard.string(forKey: "DebugSaveTo"), let doc = wc.inpDocument {
                    try? Data(try doc.data(ofType: UTType.inpage.identifier)).write(to: URL(fileURLWithPath: out))
                }
            }
            // -DebugSheet character|paragraph: open that dialog and save its picture next to the snapshot.
            if let which = UserDefaults.standard.string(forKey: "DebugSheet"), let wc {
                let v = wc.pagesView
                switch which {
                case "paragraph": v.showParagraphDialog(nil)
                case "styles": v.showStyleSheets(nil)
                case "charstyles": v.showCharStyleSheets(nil)
                case "tabs": v.showTabsDialog(nil)
                case "borders": v.showBordersDialog(nil)
                case "hyphenation": v.showHyphenationDialog(nil)
                case "colours": v.showDefineColours(nil)
                case "colouredit":
                    if let main = wc.inpDocument?.file?.main, let window = wc.window, main.documentColours.count > 4 {
                        let host = NSWindow(contentViewController: NSHostingController(rootView:
                            ColourEditor(isNew: false, start: main.documentColours[4]) { _ in }))
                        window.beginSheet(host)
                    }
                case "docinfo": wc.showDocumentInfo(nil)    // -DebugInfoTab 0|1|2 picks the page
                case "epub": wc.inpDocument?.saveAsEPub(nil)
                case "mail": wc.inpDocument?.sendByMail(nil)
                case "find": break          // pictured by -DebugFind
                case "date": v.insertDateTime(nil)
                case "symbols": break       // pictured by -DebugSymbols
                case "fonts": break        // Substitute Fonts, shown on opening
                case "bullets": v.showBulletsDialog(nil)
                case "typography": wc.showTypographicPreferences(nil)
                case "insertpages": wc.showInsertPages(nil)
                case "document": wc.showDocumentSetup(nil)
                case "docprefs": wc.showDocumentPreferences(nil)
                case "masterobjects": wc.showMasterObjects(nil)
                case "deletepages": wc.showDeletePages(nil)
                case "tabmode", "formatbar":
                    if which == "tabmode", v.tabMode == nil { v.toggleTabMode(nil) }
                    if let rv = wc.tabsRibbonView {
                        rv.layoutSubtreeIfNeeded()
                        if let rep = rv.bitmapImageRepForCachingDisplay(in: rv.bounds) {
                            rv.cacheDisplay(in: rv.bounds, to: rep)
                            try? rep.representation(using: .png, properties: [:])?
                                .write(to: URL(fileURLWithPath: path.replacingOccurrences(of: ".png", with: "-sheet.png")))
                        }
                    }
                case "scroller":
                    let sv = wc.pageScroller
                    wc.updateLabels()
                    sv.setFrameSize(sv.fittingSize); sv.layoutSubtreeIfNeeded()
                    if let rep = sv.bitmapImageRepForCachingDisplay(in: sv.bounds) {
                        sv.cacheDisplay(in: sv.bounds, to: rep)
                        try? rep.representation(using: .png, properties: [:])?
                            .write(to: URL(fileURLWithPath: path.replacingOccurrences(of: ".png", with: "-sheet.png")))
                    }
                case "styleedit":
                    if let main = wc.inpDocument?.file?.main, let window = wc.window {
                        let model = StyleSheetsModel(main: main, current: 1)
                        let host = NSWindow(contentViewController: NSHostingController(rootView: StyleEditor(model: model, slot: 1) {}))
                        window.beginSheet(host)
                    }
                case "charstyleedit":
                    if let main = wc.inpDocument?.file?.main, let window = wc.window {
                        let model = CharStyleSheetsModel(main: main, current: 1)
                        let slot = main.charStyleList.contains { $0.slot == 1 } ? 1 : nil
                        let host = NSWindow(contentViewController: NSHostingController(rootView: CharStyleEditor(model: model, slot: slot) {}))
                        window.beginSheet(host)
                    }
                default: v.showCharacterDialog(nil)
                }
                if let sheet = wc.window?.attachedSheet, let sv = sheet.contentView {
                    sv.layoutSubtreeIfNeeded()
                    if let rep = sv.bitmapImageRepForCachingDisplay(in: sv.bounds) {
                        sv.cacheDisplay(in: sv.bounds, to: rep)
                        try? rep.representation(using: .png, properties: [:])?
                            .write(to: URL(fileURLWithPath: path.replacingOccurrences(of: ".png", with: "-sheet.png")))
                    }
                    wc.window?.endSheet(sheet)
                }
            }
            // -DebugTypography "0207=200;7f96=1000": Typographic Preferences › OK with these stored values (codes in
            // hex); logs the settings after and the undo name, then saves to -DebugTypographySaveTo if given.
            if let spec = UserDefaults.standard.string(forKey: "DebugTypography"), let doc = wc?.inpDocument,
               let main = doc.file?.main {
                var t = main.typography
                for pair in spec.split(separator: ";") {
                    let kv = pair.split(separator: "=")
                    if kv.count == 2, let c = UInt16(kv[0], radix: 16), let v = Int(kv[1]) { t[c] = v }
                }
                doc.setTypography(t)
                let now = doc.file?.main.typography
                NSLog("Typography: %@; undo '%@'", Typography.fields.map { String(format: "%04x=%d", $0.code, now?[$0.code] ?? -1) }
                        .joined(separator: " "), doc.undoManager?.undoActionName ?? "")
                if let out = UserDefaults.standard.string(forKey: "DebugTypographySaveTo") {
                    try? Data(try doc.data(ofType: UTType.inpage.identifier)).write(to: URL(fileURLWithPath: out))
                }
            }
            // -DebugToggleKashida YES: Format › Auto Kashida, as the menu does (logs the item's state before and after,
            // and the kashidas in the stored lines).
            if UserDefaults.standard.bool(forKey: "DebugToggleKashida"), let wc {
                let item = NSMenuItem(title: "", action: #selector(DocumentWindowController.toggleAutoKashida(_:)), keyEquivalent: "")
                let enabled = wc.validateMenuItem(item)
                let before = item.state == .on
                if enabled { wc.toggleAutoKashida(nil) }
                _ = wc.validateMenuItem(item)
                let n = wc.inpDocument?.file?.main.storedStories.flatMap(\.frames).flatMap(\.lines).flatMap(\.segments)
                    .filter { $0.kind == SegmentKind.rtl }.reduce(0) { $0 + Int($1.kashidas) } ?? -1
                NSLog("Auto Kashida menu: enabled %d, was %d, now %d; kashidas stored %d; undo '%@'", enabled ? 1 : 0,
                      before ? 1 : 0, item.state == .on ? 1 : 0, n, wc.inpDocument?.undoManager?.undoActionName ?? "")
            }
            // -DebugToggleFacing YES: View › Facing Pages, as the menu does (logs the menu item's state and enabling).
            if UserDefaults.standard.bool(forKey: "DebugToggleFacing"), let wc {
                let item = NSMenuItem(title: "", action: #selector(DocumentWindowController.toggleFacingPages(_:)), keyEquivalent: "")
                let enabled = wc.validateMenuItem(item)
                NSLog("Facing Pages menu: enabled %d, state %d", enabled ? 1 : 0, item.state == .on ? 1 : 0)
                if enabled { wc.toggleFacingPages(nil) }
                NSLog("Facing Pages now %d, rows %@", wc.pagesView.facing ? 1 : 0, "\(wc.pagesView.rows)")
            }
            // -DebugPages "insert:COUNT:after|middle|before" or "delete:FROM-TO" (page numbers as shown), as the
            // dialogs do; with -DebugUndo YES, undone again. Logs the page count and the chain's frames.
            if let cmd = UserDefaults.standard.string(forKey: "DebugPages"), let wc, let doc = wc.inpDocument {
                let parts = cmd.split(separator: ":").map(String.init)
                let first = doc.file?.main.pageSetup.firstPageNumber ?? 1
                if parts.first == "insert", parts.count >= 2, let n = Int(parts[1]) {
                    let place: PagePlacement = parts.count > 2 ? (parts[2] == "before" ? .before : parts[2] == "middle" ? .middle : .after) : .after
                    let index = wc.insertIndex(place)
                    doc.insertPages(n, at: index)
                    wc.pagesView.scroll(toPage: index)
                } else if parts.first == "delete", parts.count == 2 {
                    let r = parts[1].split(separator: "-").compactMap { Int($0) }
                    if r.count == 2 { doc.deletePages((r[0] - first)..<(r[1] - first + 1)) }
                }
                if UserDefaults.standard.bool(forKey: "DebugUndo") { doc.undoManager?.undo() }
                let m = doc.file?.main
                NSLog("Pages now %d; chain groups %@; overflow %d", m?.pageCount ?? -1,
                      "\(m?.automaticChainStory?.frames.map { m!.text.documentLists.frames[$0.entry].body.u16(at: 18) } ?? [])",
                      (m?.automaticChainOverflows ?? false) ? 1 : 0)
                wc.updateLabels()
            }
            // -DebugGoToPage "N;first;last;next" types into the page scroller (or runs the View menu's commands) and
            // logs the page shown and the scroller's text after each step.
            if let steps = UserDefaults.standard.string(forKey: "DebugGoToPage"), let wc {
                for step in steps.split(separator: ";").map(String.init) {
                    switch step {
                    case "first": wc.firstPage(nil)
                    case "last": wc.lastPage(nil)
                    case "next": wc.nextPage(nil)
                    case "focus": wc.focusPageScroller(nil)
                    default: wc.pageScroller.field.stringValue = step; wc.pageScroller.go(nil)
                    }
                    NSLog("page scroller: %@ → page index %d, field %@", step, wc.pagesView.currentPage,
                          wc.pageScroller.field.stringValue)
                }
            }
            // -DebugMasterObjects "hide:FROM-TO;show:FROM-TO;restore:FROM-TO" (page numbers) runs Format › Master Page
            // Objects… and logs, per page, the copies that are hidden.
            if let steps = UserDefaults.standard.string(forKey: "DebugMasterObjects"), let wc, let doc = wc.inpDocument {
                let first = doc.file?.main.pageSetup.firstPageNumber ?? 1
                for step in steps.split(separator: ";") {
                    let a = step.split(separator: ":").map(String.init)
                    let r = a.count == 2 ? a[1].split(separator: "-").compactMap { Int($0) } : []
                    guard r.count == 2, let action = ["hide": MasterObjectAction.hide, "show": .show, "restore": .restore][a[0]] else { continue }
                    doc.formatMasterObjects(pages: (r[0] - first)..<(r[1] - first + 1), action)
                    let m = doc.file?.main
                    NSLog("master objects %@: hidden per page %@", String(step),
                          "\(m?.pages.map { $0.objects.filter(\.isHidden).count } ?? [])")
                }
                if UserDefaults.standard.bool(forKey: "DebugUndo") { doc.undoManager?.undo() }
            }
            // -DebugDocumentPreferences "start=N;style=S;guides=front|behind;view=P" changes the document preferences as
            // Format › Document Preferences…'s OK does; logs them and the page numbers the pages now show.
            // -DebugObjects "arrow;click=PAGE:X,Y[;shift=PAGE:X,Y];drag=DX,DY;resize=H:DX,DY;nudge=DX,DY;delete;all;undo;
            // create=TOOL:PAGE:X,Y,W,H"
            // works the arrow tool as the mouse and keys would (page numbers from 1, points on the page) and logs
            // the picked objects' bounds after each step.
            if let cmd = UserDefaults.standard.string(forKey: "DebugObjects"), let wc {
                let v = wc.pagesView
                // Cut, Copy and Paste steps use a private pasteboard: the user's clipboard is left alone.
                PagesView.clipboard = NSPasteboard(name: NSPasteboard.Name("debug-objects-\(ProcessInfo.processInfo.processIdentifier)"))
                func viewPoint(_ s: String) -> CGPoint? {
                    let a = s.split(separator: ":"), xy = a.last?.split(separator: ",").compactMap { Double($0) } ?? []
                    guard a.count == 2, let p = Int(a[0]), xy.count == 2, v.pageRects.indices.contains(p - 1) else { return nil }
                    let r = v.pageRects[p - 1]
                    return CGPoint(x: r.minX + xy[0] * v.zoom, y: r.minY + xy[1] * v.zoom)
                }
                func log(_ step: String) {
                    let s = v.selectedObjectRects().map { String(format: "%d/%d %.1f,%.1f %.1fx%.1f", $0.ref.group, $0.ref.index,
                                                                   $0.rect.minX, $0.rect.minY, $0.rect.width, $0.rect.height) }
                    NSLog("Objects after %@: %@", step, s.joined(separator: "; "))
                }
                for step in cmd.split(separator: ";").map(String.init) {
                    let kv = step.split(separator: "=", maxSplits: 1).map(String.init)
                    let nums = kv.count == 2 ? kv[1].split(whereSeparator: { $0 == "," || $0 == ":" }).compactMap { Double($0) } : []
                    switch kv[0] {
                    case "arrow": v.tool = .arrow
                    case "masterview": wc.toggleMasterPage(nil)
                    case "copies":
                        // Logs each picked master object's copies on the pages and their own bounds records.
                        if let main = v.document?.file?.main {
                            for ref in v.selectedObjects {
                                let c = main.masterCopies(of: ref)
                                let own = c.filter { main.groups[$0.group].objects[$0.index].records.first(0x7E00) != nil }.count
                                NSLog("copies of %d/%d: %d, %d with a place of their own", ref.group, ref.index, c.count, own)
                            }
                        }
                    case "tool": if let t = nums.first.flatMap({ PageTool(rawValue: Int($0)) }) { v.tool = t }
                    case "click", "shift":
                        guard kv.count == 2, let p = viewPoint(kv[1]) else { continue }
                        if let hit = v.objectHit(at: p) {
                            let ref = hit.object.ref
                            if kv[0] == "click" { v.selectedObjects = [] }
                            v.pickObject(ref, shift: kv[0] == "shift")
                        } else if kv[0] == "click" { v.selectedObjects = [] }
                    case "drag", "resize":
                        let handle = kv[0] == "resize" ? Int(nums.first ?? 0) : nil
                        let d = kv[0] == "resize" ? Array(nums.dropFirst()) : nums
                        guard d.count == 2 else { continue }
                        v.startObjectDrag(at: .zero, handle: handle)
                        guard var drag = v.objectDrag else { continue }
                        let lines = Set(v.selectedObjectRects().filter { $0.object.kind == 4 }.map(\.ref))
                        for (ref, b) in drag.original {
                            drag.current[ref] = handle.map { lines.contains(ref) ? PagesView.movedEnd(b, end: $0, dx: d[0], dy: d[1], straight: false)
                                                                                 : PagesView.resized(b, handle: $0, dx: d[0], dy: d[1], keepShape: false) }
                                ?? ObjectBounds(x: b.x + d[0], y: b.y + d[1], width: b.width, height: b.height)
                        }
                        v.objectDrag = nil
                        drag.moved = true
                        v.finishObjectDrag(drag)
                    case "toolagain":
                        // toolagain=TAG chooses a Tools menu box tool twice (the second time makes a box).
                        let item = NSMenuItem(); item.tag = Int(kv.count == 2 ? kv[1] : "") ?? PageTool.rectangle.rawValue
                        v.chooseDrawingTool(item); v.chooseDrawingTool(item)
                        NSLog("toolagain: picked %@ bounds %@", "\(v.selectedObjects)",
                              v.selectedObjects.first.flatMap { v.document?.file?.main.placedObjects(group: $0.group)[$0.index].bounds }.map { "\($0)" } ?? "-")
                    case "create":
                        // create=TOOL:PAGE:X,Y,W,H (TOOL = the PageTool number; a line's W,H is its offset)
                        guard nums.count == 6, let t = PageTool(rawValue: Int(nums[0])), let kind = t.newObject,
                              let r = v.renderer, r.pages.indices.contains(Int(nums[1]) - 1) else { continue }
                        v.tool = t
                        v.finishCreation(kind, group: r.pages[Int(nums[1]) - 1].group,
                                         bounds: ObjectBounds(x: nums[2], y: nums[3], width: nums[4], height: nums[5]))
                    case "nudge": if nums.count == 2 { v.nudgeObjects(dx: nums[0], dy: nums[1]) }
                    case "sheet":
                        // sheet=object|runaround|inset: opens that dialog for the picked objects, pictures it
                        // next to the snapshot (-sheet-NAME.png) and closes it again.
                        guard kv.count == 2 else { continue }
                        switch kv[1] {
                        case "duplicate": v.showDuplicateDialog(nil)
                        case "runaround": v.showRunaroundDialog(nil)
                        case "inset": v.showInsetDialog(nil)
                        default: v.showObjectDialog(nil)
                        }
                        if let sv = v.objectSheet?.contentView {
                            sv.layoutSubtreeIfNeeded()
                            if let rep = sv.bitmapImageRepForCachingDisplay(in: sv.bounds) {
                                sv.cacheDisplay(in: sv.bounds, to: rep)
                                try? rep.representation(using: .png, properties: [:])?
                                    .write(to: URL(fileURLWithPath: path.replacingOccurrences(of: ".png", with: "-sheet-\(kv[1]).png")))
                            }
                            NSLog("Sheet %@: %.0fx%.0f", kv[1], sv.bounds.width, sv.bounds.height)
                        }
                        v.closeObjectSheet()
                    case "dialogok":
                        // dialogok=HEX:VALUE,… — the Object dialog's OK with these fields changed (dialog units).
                        guard kv.count == 2, let main = v.document?.file?.main, let picked = v.pickedForDialog() else { continue }
                        var changes = [UInt16: Double]()
                        for p in kv[1].split(separator: ",") {
                            let a = p.split(separator: ":")
                            if a.count == 2, let c = UInt16(a[0], radix: 16), let x = Double(a[1]) { changes[c] = x }
                        }
                        let first = ObjectDialogModel(objects: picked.objects, rects: picked.rects, setup: main.pageSetup, colours: main.colourList, codes: [])
                        let model = ObjectDialogModel(objects: picked.objects, rects: picked.rects, setup: main.pageSetup,
                                                      colours: main.colourList, codes: ObjectDialog.codes(for: first.kind))
                        v.applyObjectChanges(changes, refs: v.selectedObjectRects().map(\.ref), model: model, picked: picked.objects)
                        NSLog("dialogok: picked copies %d, undo '%@'", picked.objects.filter(\.isMasterCopy).count,
                              v.document?.undoManager?.undoActionName ?? "")
                    case "modify":
                        // modify=HEX:VALUE,HEX:VALUE (stored values), as the dialogs' OK writes them
                        guard kv.count == 2 else { continue }
                        var values = [UInt16: Int]()
                        for p in kv[1].split(separator: ",") {
                            let a = p.split(separator: ":")
                            if a.count == 2, let c = UInt16(a[0], radix: 16), let x = Int(a[1]) { values[c] = x }
                        }
                        wc.inpDocument?.modifyObjects(v.selectedObjectRects().map(\.ref), values, actionName: "Modify Object")
                        let o = v.selectedObjectRects().first?.object
                        NSLog("Modified: %@; frames %d", values.keys.sorted().map { c -> String in
                            let r = o?.records[c]
                            return String(format: "%04x=%d", c, r.map { $0.value.count >= 4 ? Int($0.i32 ?? 0) : Int($0.u16 ?? 0) } ?? -1) }
                                .joined(separator: " "), wc.inpDocument?.file?.main.text.documentLists.frames.count ?? -1)
                    case "delete": v.deleteSelectedObjects()
                    case "duplicate":
                        // duplicate=ROWS,COLUMNS,ROWGAP,COLUMNGAP, as Edit › Duplicate…'s OK
                        guard nums.count == 4 else { continue }
                        let picked = v.selectedObjectRects()
                        v.duplicate(picked.map(\.ref), rects: picked.map(\.rect),
                                    settings: DuplicateSettings(rows: Int(nums[0]), columns: Int(nums[1]), rowGap: nums[2], columnGap: nums[3]))
                    case "type":
                        // type=TEXT: types at the caret, as the keyboard does (after create=9:… the caret is in the box)
                        guard kv.count == 2 else { continue }
                        v.insertText(kv[1].replacingOccurrences(of: "⏎", with: "\r"), replacementRange: NSRange(location: NSNotFound, length: 0))
                        NSLog("Typed: tool %d, selection %@", v.tool.rawValue, "\(v.selection)")
                    case "link", "unlink":
                        // link=PAGE:X,Y;… clicks with the Linking tool (twice to link), unlink=PAGE:X,Y with the Delinking tool
                        guard kv.count == 2, let p = viewPoint(kv[1]), let h = v.textBoxHit(at: p) else { continue }
                        v.tool = kv[0] == "link" ? .link : .unlink
                        if kv[0] == "unlink" { NSLog("Unlink %@: %d", "\(h.ref)", wc.inpDocument?.delinkTextBox(h.ref) == true ? 1 : 0) }
                        else if let a = v.linkSource {
                            let result = wc.inpDocument?.linkTextBoxes(from: a, to: h.ref) ?? .refused
                            if result == .chainHasText { v.emptyChainOnly() }
                            NSLog("Link: %@", "\(result)"); v.linkSource = nil
                        }
                        else { v.linkSource = h.ref }
                        if let main = wc.inpDocument?.file?.main {
                            NSLog("Chains: %@", main.storyIndexes.indices.map { main.chainBoxes(story: $0) }.filter { $0.count > 1 }
                                    .map { $0.map { "\($0.group)/\($0.index)" }.joined(separator: ">") }.joined(separator: "; "))
                        }
                    case "import":
                        // import=PATH: File › Import Picture… into the picked picture box
                        guard kv.count == 2, let box = v.pickedPictureBox else { NSLog("Import: no picture box picked"); continue }
                        v.importPicture(URL(fileURLWithPath: kv[1]), into: box)
                    case "place":
                        // place=PAGE:X,Y@PATH: File › Place… then a click there
                        let a = kv.count == 2 ? kv[1].split(separator: "@", maxSplits: 1).map(String.init) : []
                        guard a.count == 2, let r = v.renderer else { continue }
                        let q = a[0].split(whereSeparator: { $0 == ":" || $0 == "," }).compactMap { Double($0) }
                        guard q.count == 3 else { continue }
                        v.place(URL(fileURLWithPath: a[1]), page: Int(q[0]) - 1, at: CGPoint(x: q[1], y: q[2]), rightToLeft: r.setup.rightToLeft)
                    case "scanned", "iphone":
                        // scanned=PAGE:X,Y@PATH hands a file to Scan Image's result (iphone= to Continuity Camera's,
                        // through a private pasteboard); with no picked picture box it is placed with a click there.
                        let a = kv.count == 2 ? kv[1].split(separator: "@", maxSplits: 1).map(String.init) : []
                        guard a.count == 2, let r = v.renderer else { continue }
                        let q = a[0].split(whereSeparator: { $0 == ":" || $0 == "," }).compactMap { Double($0) }
                        let url = URL(fileURLWithPath: a[1])
                        if kv[0] == "scanned" {
                            v.takeScannedPicture(url, actionName: "Scan Image")
                        } else {
                            let pb = NSPasteboard.withUniqueName()
                            pb.clearContents()
                            pb.setData(try? Data(contentsOf: url), forType: url.pathExtension.lowercased() == "png" ? .png : NSPasteboard.PasteboardType("public.jpeg"))
                            NSLog("Continuity Camera: %@", v.readSelection(from: pb) ? "taken" : "refused")
                            pb.releaseGlobally()
                        }
                        if let u = v.placing, q.count == 3 {
                            v.placing = nil
                            v.place(u, page: Int(q[0]) - 1, at: CGPoint(x: q[1], y: q[2]), rightToLeft: r.setup.rightToLeft)
                        }
                        NSLog("Scanned: picked %@, links %d, undo '%@'", "\(v.selectedObjects)", v.document?.file?.main.pictureLinks.filter { $0.path != nil }.count ?? -1,
                              v.document?.undoManager?.undoActionName ?? "")
                    case "corner":
                        // corner=K:DX,DY drags a picked polygon's corner K; corner=PAGE:X,Y@opt option-clicks there
                        if kv.count == 2, kv[1].hasSuffix("@opt"), let p = viewPoint(String(kv[1].dropLast(4))),
                           let s = v.selectedObjectRects().first, let pts = s.object.polygonPoints {
                            NSLog("Corner edit: %d", v.editPolygonPoint(s, pts, at: p) ? 1 : 0)
                        } else if nums.count == 3, let s = v.selectedObjectRects().first, var pts = s.object.polygonPoints,
                                  Int(nums[0]) < pts.count {
                            pts[Int(nums[0])].x += nums[1]; pts[Int(nums[0])].y += nums[2]
                            wc.inpDocument?.reshapePolygon(s.ref, pts, actionName: "Reshape")
                        }
                        if let o = v.selectedObjectRects().first?.object, let pts = o.polygonPoints {
                            NSLog("Corners: %@", pts.map { String(format: "%.0f,%.0f", $0.x, $0.y) }.joined(separator: " "))
                        }
                    case "turnkeys":
                        // turnkeys=up,down,opt-up,left,delete,…: keys pressed with the Rotation tool; logs the angles
                        v.tool = .rotate
                        let keys: [String: (Int, UInt16)] = ["left": (NSLeftArrowFunctionKey, 123), "right": (NSRightArrowFunctionKey, 124),
                                                             "down": (NSDownArrowFunctionKey, 125), "up": (NSUpArrowFunctionKey, 126),
                                                             "delete": (NSDeleteCharacter, 51)]
                        for k in (kv.count == 2 ? kv[1] : "").split(separator: ",") {
                            let name = k.hasPrefix("opt-") ? String(k.dropFirst(4)) : String(k)
                            guard let (ch, code) = keys[name], let u = UnicodeScalar(ch), let w = wc.window,
                                  let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: k.hasPrefix("opt-") ? [.option] : [],
                                                           timestamp: 0, windowNumber: w.windowNumber, context: nil, characters: String(u),
                                                           charactersIgnoringModifiers: String(u), isARepeat: false, keyCode: code) else { continue }
                            v.rotationKeyDown(e)
                        }
                        NSLog("Turned by keys: %@; undo '%@'", v.selectedObjectRects().map {
                            String(format: "%d/%d angle %.3f centre %.2f,%.2f", $0.ref.group, $0.ref.index, $0.object.angle, $0.rect.midX, $0.rect.midY)
                        }.joined(separator: "; "), v.document?.undoManager?.undoActionName ?? "")
                    case "rotate":
                        // rotate=PAGE:X,Y,DEG turns the picks about that pivot with the Rotation tool; with @show the
                        // turn is left being dragged (for the snapshot)
                        let show = kv.count == 2 && kv[1].hasSuffix("@show")
                        let q = kv.count == 2 ? kv[1].replacingOccurrences(of: "@show", with: "")
                            .split(whereSeparator: { $0 == ":" || $0 == "," }).compactMap { Double($0) } : []
                        guard q.count == 4 else { continue }
                        v.tool = .rotate
                        let pivot = CGPoint(x: q[1], y: q[2])
                        v.rotationDrag = RotationDrag(page: Int(q[0]) - 1, pivot: pivot, start: CGPoint(x: q[1] + 40, y: q[2]), degrees: q[3])
                        if !show { v.finishRotation() }
                        NSLog("Turned: %@", v.selectedObjectRects().map { String(format: "%d/%d angle %.3f", $0.ref.group, $0.ref.index, $0.object.angle) }
                                .joined(separator: "; "))
                    case "movepicture":
                        // movepicture=DX,DY drags the picked box's picture by that much (points); @show leaves the
                        // drag going, for the snapshot. picturemode / centre: the ribbon's Picture switch and Centre.
                        let show = kv.count == 2 && kv[1].hasSuffix("@show")
                        let q = kv.count == 2 ? kv[1].replacingOccurrences(of: "@show", with: "").split(separator: ",").compactMap { Double($0) } : []
                        guard q.count == 2, let s = v.selectedObjectRects().first else { continue }
                        v.pictureMode = true
                        v.startPictureDrag(s, at: .zero)
                        v.movePicture(to: CGPoint(x: q[0] * v.zoom, y: q[1] * v.zoom))
                        if !show { v.finishPictureDrag() }
                        if let o = v.selectedObjectRects().first?.object {
                            NSLog("Picture: offsets %.2f, %.2f scale %d %d", o.points(0x0501) ?? 0, o.points(0x0502) ?? 0,
                                  Int(o.records[0x0508]?.u16 ?? 1000), Int(o.records[0x0509]?.u16 ?? 1000))
                        }
                    case "picturemode": wc.objectBar.showPicture(true)
                    case "centre":
                        v.centrePicture()
                        if let o = v.selectedObjectRects().first?.object {
                            NSLog("Picture: offsets %.2f, %.2f", o.points(0x0501) ?? 0, o.points(0x0502) ?? 0)
                        }
                    case "copy": v.copy(nil)
                    case "cut": v.cut(nil)
                    case "paste":
                        // paste, then pasteat=PAGE:X,Y (a click with the paste cursor) or pasteoriginal
                        v.paste(nil)
                        NSLog("Pasting: %@", v.pastingObjects.map { "\($0.items.count) objects at \($0.rect)" } ?? "none")
                    case "pasteat":
                        guard nums.count == 3 else { continue }
                        v.placePastedObjects(page: Int(nums[0]) - 1, at: CGPoint(x: nums[1], y: nums[2]))
                    case "pasteoriginal": wc.objectBar.pasteAt(original: true)
                    case "textwrap":
                        v.toggleTextWrap(nil)
                        NSLog("Text Wrap: %@", v.textWrapTarget.flatMap { v.document?.file?.main.textWrap(at: $0) }.map { $0 ? "on" : "off" } ?? "none")
                    case "freehand", "bezier":
                        // freehand=PAGE:X,Y,X,Y,… draws a stroke through the points; bezier=PAGE:open|closed:X,Y,HX,HY,…
                        // clicks corners (a handle of -1,-1 means none). Both then finish as the tools do.
                        let a = kv.count == 2 ? kv[1].split(separator: ":").map(String.init) : []
                        guard a.count >= 2, let page = Int(a[0]) else { continue }
                        let n = a.last!.split(separator: ",").compactMap { Double($0) }
                        v.tool = kv[0] == "freehand" ? .freehand : .bezier
                        var d = PathDraft(page: page - 1)
                        if kv[0] == "freehand" {
                            d.stroke = stride(from: 0, to: n.count - 1, by: 2).map { PathPoint(n[$0], n[$0 + 1]) }
                        } else {
                            d.anchors = stride(from: 0, to: n.count - 3, by: 4).map {
                                (PathPoint(n[$0], n[$0 + 1]), n[$0 + 2] < 0 ? nil : PathPoint(n[$0 + 2], n[$0 + 3]))
                            }
                        }
                        v.pathDraft = d
                        if a.contains("show") { continue }
                        let closed = kv[0] == "freehand" ? d.stroke.first.map { f in d.stroke.last.map { hypot($0.x - f.x, $0.y - f.y) < 3 } ?? false } ?? false
                                                         : a.contains("closed")
                        v.finishPath(closed: closed)
                        if let o = v.selectedObjectRects().first?.object {
                            NSLog("Path: %d points, kinds %@", o.polygon?.count ?? 0, (o.polygon ?? []).map { String($0.kind) }.joined(separator: " "))
                        }
                    case "links", "updatelinks", "linkfolder", "relink", "linksheet":
                        // links logs Edit Links' rows; updatelinks runs Update Links; linkfolder=PATH is Locate
                        // Folder then OK; relink=ROW:PATH is Locate File for a row then OK; linksheet pictures the
                        // dialog (-links.png next to the snapshot).
                        guard let doc = v.document, let f = doc.file else { continue }
                        let model = EditLinksModel(rows: InpDocument.linkRows(f), folder: nil)
                        switch kv[0] {
                        case "updatelinks": doc.updateLinks(nil)
                        case "linkfolder" where kv.count == 2:
                            NSLog("Locate Folder: %d found", model.locate(in: URL(fileURLWithPath: kv[1])))
                            doc.relinkPictures(model.changes, actionName: "Edit Links")
                        case "relink" where kv.count == 2:
                            let a = kv[1].split(separator: ":", maxSplits: 1).map(String.init)
                            guard a.count == 2, let id = Int(a[0]) else { continue }
                            model.setLocation(URL(fileURLWithPath: a[1]), for: id)
                            NSLog("relink: %d unreadable", doc.relinkPictures(model.changes, actionName: "Edit Links").count)
                        case "linksheet":
                            let host = NSHostingView(rootView: EditLinksView(model: model) { _ in })
                            let win = NSWindow(contentRect: CGRect(x: -3000, y: 0, width: 640, height: 340),
                                               styleMask: [.titled], backing: .buffered, defer: false)
                            win.isReleasedWhenClosed = false
                            win.contentView = host
                            host.layoutSubtreeIfNeeded()
                            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
                            win.displayIfNeeded()
                            if let path = UserDefaults.standard.string(forKey: "SnapshotTo"),
                               let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                                host.cacheDisplay(in: host.bounds, to: rep)
                                try? rep.representation(using: .png, properties: [:])?
                                    .write(to: URL(fileURLWithPath: path.replacingOccurrences(of: ".png", with: "-links.png")))
                            }
                        default: break
                        }
                        for r in InpDocument.linkRows(doc.file ?? f) {
                            NSLog("link %d: %@ %@ [%@] %@ at %d/%d", r.id, r.fileName, r.status.title, r.sourceDirectory, r.link.name, r.link.group, r.link.object)
                        }
                    case "table", "texttotable", "tabletotext", "tablesheets", "tablelog", "tablelayout", "tableformat",
                         "splittable", "tab", "backtab", "deltext":
                        // table=ROWSxCOLUMNS[@WIDTH] inserts a table at the caret; texttotable=tabs|paragraphs over the
                        // selection; tabletotext=tabs|paragraphs for the table at the caret; tablesheets pictures the
                        // dialogs (-inserttable.png, -texttotable.png, -tabletotext.png, -tableformat.png,
                        // -tablelayout.png); tablelog logs the tables. tablelayout=insert|delete|merge|split[-row|-column]
                        // [-before|-after]; tableformat=fill:N,style:N,width:PT,colour:N,col:PT,gap:PT,indent:PT,align:N,
                        // ltr:0|1; splittable; tab and backtab press those keys; deltext presses Delete (type= types).
                        let value = kv.count == 2 ? kv[1] : ""
                        v.tool = .text
                        switch kv[0] {
                        case "table":
                            let a = value.split(separator: "@").map(String.init)
                            let n = a[0].split(separator: "x").compactMap { Int($0) }
                            if n.count == 2 { v.document?.insertTable(rows: n[0], columns: n[1], width: a.count > 1 ? Double(a[1]) : nil, at: v.selection.lowerBound) }
                        case "texttotable": v.document?.textToTable(v.selection, byTabs: value != "paragraphs")
                        case "tabletotext":
                            if case .tableToText(let id) = v.tableCommand { v.document?.tableToText(id, byTabs: value != "paragraphs") }
                        case "tablesheets":
                            v.debugPicture(AnyView(InsertTableSheet { _ in }), suffix: "inserttable")
                            v.debugPicture(AnyView(ConvertTableSheet(toText: false) { _ in }), suffix: "texttotable")
                            v.debugPicture(AnyView(ConvertTableSheet(toText: true) { _ in }), suffix: "tabletotext")
                            v.debugPicture(AnyView(TableFormatDialog(start: TableFormat(), columnWidth: 72,
                                                                     colours: v.document?.file?.main.colourList ?? []) { _ in }), suffix: "tableformat")
                            v.debugPicture(AnyView(TableLayoutDialog(canSplit: false) { _ in }), suffix: "tablelayout")
                        case "tablelayout":
                            let w = value.split(separator: "-").map(String.init)
                            let action: TableLayoutDialog.Action = ["delete": .delete, "merge": .merge, "split": .split][w.first ?? ""] ?? .insert
                            if let t = v.selectedTable {
                                v.document?.changeTableLayout(.init(action: action, columns: w.contains("column"), after: !w.contains("before")),
                                                              table: t.id, selection: v.selection)
                            }
                        case "tableformat":
                            var c = TableEdit.FormatChange()
                            for pair in value.split(separator: ",") {
                                let p = pair.split(separator: ":").map(String.init)
                                guard p.count == 2, let d = Double(p[1]) else { continue }
                                switch p[0] {
                                case "fill": c.fill = Int(d)
                                case "style": c.borderStyle = Int(d)
                                case "width": c.borderWidth = d
                                case "colour": c.borderColour = Int(d)
                                case "col": c.columnWidth = d
                                case "gap": c.gap = d
                                case "indent": c.indent = d
                                case "align": c.alignment = Int(d)
                                case "ltr": c.rightToLeft = d == 0
                                default: break
                                }
                            }
                            v.document?.formatTable(c, selection: v.selection)
                        case "splittable": v.splitTable(nil)
                        case "tab": v.insertTab(nil)
                        case "backtab": v.insertBacktab(nil)
                        case "deltext": v.deleteBackward(nil)
                        default: break
                        }
                        let item = NSMenuItem(title: "", action: #selector(PagesView.showTable(_:)), keyEquivalent: "")
                        _ = v.validateShowTable(item)
                        NSLog("table: selection %@, command '%@', undo '%@'", "\(v.selection)", item.title, v.document?.undoManager?.undoActionName ?? "")
                        if let main = v.document?.file?.main {
                            for id in Set(main.textTableCells.map(\.table)).sorted() {
                                let cells = main.textTableCells.filter { $0.table == id }
                                let g = TableEdit.context(id, in: main)?.grid
                                NSLog("table %d: %d cells %@..%@ spans %@ columns %@", id, cells.count, "\(cells.first!.range.lowerBound)",
                                      "\(cells.last!.range.upperBound)", "\(g?.rows.map { $0.map(\.span) } ?? [])", "\(g?.columnWidths ?? [])")
                            }
                        }
                    case "indexentry", "markall", "generateindex", "generatecontents", "indexflags", "indexsheet", "indexlog",
                         "autoindex", "tocmark", "hyphenate":
                        // indexentry=MAIN[:SUB] marks after the selection; markall=MAIN[:SUB]; autoindex=PATH reads a
                        // terms file; tocmark sets Add to Table of Contents on the selection's paragraphs;
                        // generateindex / generatecontents run the commands (answers as -DebugAlertAnswer; the
                        // clipboard is private); indexflags shows the flags; indexsheet pictures the dialog
                        // (-indexentry.png); indexlog logs the fields and what the clipboard holds.
                        let value = kv.count == 2 ? kv[1] : ""
                        let parts = value.split(separator: ":", maxSplits: 1).map(String.init)
                        v.tool = .text
                        switch kv[0] {
                        case "indexentry":
                            // Through the floating Index Entry window: opened from the selection (logs the main entry
                            // it starts with), then the entry typed and Mark pressed; indexentry alone only opens it.
                            IndexEntryPanel.shared.show(from: v)
                            if !parts.isEmpty {
                                IndexEntryModel.shared.main = parts[0]; IndexEntryModel.shared.sub = parts.count > 1 ? parts[1] : ""
                                IndexEntryModel.shared.mark()
                            }
                        case "markall":
                            if let doc = v.document, !parts.isEmpty { doc.markAllIndexEntries(main: parts[0], sub: parts.count > 1 ? parts[1] : "") }
                        case "autoindex": v.document?.autoIndex(URL(fileURLWithPath: value))
                        case "hyphenate":
                            // hyphenate=KIND[,MAX] as Format › Hyphenation…'s OK on the selection's paragraphs
                            let n = value.split(separator: ",").compactMap { Int($0) }
                            var c = ParaChange(); c.hyphenation = n.first ?? 2
                            if n.count > 1 { c.maxHyphenLines = n[1] }
                            v.document?.applyFormat(para: c, actionName: "Hyphenation")
                        case "tocmark":
                            var c = ParaChange(); c.contentsEntry = true
                            v.document?.applyFormat(para: c, actionName: "Paragraph")
                        case "generateindex": v.generateIndex(nil)
                        case "generatecontents": v.generateContents(nil)
                        case "indexflags": v.showIndexEntries = true
                        case "indexsheet":
                            IndexEntryModel.shared.main = "لاہور"; IndexEntryModel.shared.sub = ""
                            v.debugPicture(AnyView(IndexEntryView()), suffix: "indexentry")
                        default: break
                        }
                        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
                        if let main = v.document?.file?.main {
                            let m = IndexEntries.markers(in: main.textUnits)
                            NSLog("index: %d fields %@; undo '%@'", m.count, m.prefix(6).map { "\($0.range.lowerBound):\($0.main)|\($0.sub)" }.joined(separator: " "),
                                  v.document?.undoManager?.undoActionName ?? "")
                            NSLog("index: clipboard %@", PagesView.clipboard.string(forType: .string)?.replacingOccurrences(of: "\n", with: "⏎").replacingOccurrences(of: "\t", with: "→") ?? "(empty)")
                        }
                    case "spell", "spellchange", "spellchangeall", "spellignore", "spellignoreall", "spelladd", "spellsuggest",
                         "spellresume", "spellback", "spellagain", "spellunderline", "spellsheet", "spellopts", "spellmenu", "spellarrow",
                         "autosuggest", "complete", "completepick", "correctword", "wordcount", "wordcountwait", "sorttext", "sortsheet",
                         "quran", "quranstep", "quransheet", "saveto":
                        // spell opens the Spell Checker and finds the first word; spellchange[=TEXT] / spellchangeall[=TEXT]
                        // (default: the first suggestion), spellignore, spellignoreall, spelladd, spellsuggest=TEXT and
                        // spellresume press those buttons; spellarrow switches to the arrow tool first (whole document);
                        // spellopts=upper,numbers,uk,english|urdu|both sets the options (unsaved; listed ones are on);
                        // spellunderline turns on Check Spelling While Typing (unsaved); spellmenu=POS logs the
                        // right-click menu at text position POS; spellsheet pictures the panel and the options.
                        // The user's dictionary goes to -SpellingFolder, else a folder in /tmp.
                        let value = kv.count == 2 ? kv[1] : ""
                        if Spelling.folderOverride == nil && UserDefaults.standard.string(forKey: "SpellingFolder") == nil {
                            Spelling.folderOverride = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("spelling-debug")
                        }
                        let m = SpellModel.shared
                        switch kv[0] {
                        case "spellarrow": v.tool = .arrow
                        // autosuggest turns on Suggest Words While Typing (unsaved); complete is ⌥⎋; completepick=N
                        // presses ↓ N times and Return; correctword logs Correct Word's menu.
                        case "autosuggest": WordCompletion.autoOverride = true
                        case "complete": v.complete(nil)
                        case "completepick":
                            let down = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                                                        context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 125)!
                            let ret = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                                                       context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)!
                            for _ in 0..<max(1, Int(value) ?? 1) { _ = v.completionKeyDown(down) }
                            _ = v.completionKeyDown(ret)
                            NSLog("complete: text %@", String(decoding: v.units[max(0, v.selection.lowerBound - 12)..<v.selection.lowerBound], as: UTF16.self))
                        case "correctword": v.correctWord(nil)
                        // wordcount opens the Word Count window (logs its rows); wordcountwait logs the rows as they
                        // are (stars while the text is changing) and again once it has counted on its own.
                        case "wordcount": v.showWordCount(nil); v.debugPicture(AnyView(WordCountView()), suffix: "wordcount")
                        case "wordcountwait":
                            NSLog("word count now: %@ (shown %@)", WordCountModel.shared.values.joined(separator: " "), WordCountPanel.shared.isShown ? "yes" : "no")
                            RunLoop.current.run(until: Date().addingTimeInterval(WordCountRows.idleDelay + 0.6))
                            NSLog("word count later: %@", WordCountModel.shared.values.joined(separator: " "))
                        // sorttext[=colon][,keep] sorts the selection's paragraphs (keep: aeraab count); sortsheet pictures the dialog.
                        case "sorttext":
                            let o = Set(value.split(separator: ",").map(String.init))
                            v.document?.sortText(v.selection, delimiter: o.contains("colon") ? .urduColon : .none, ignoreAeraab: !o.contains("keep"))
                            NSLog("sort: text %@", String(decoding: v.units[v.selection.lowerBound..<min(v.units.count, v.selection.lowerBound + 60)].map { $0 == 0x0D ? 0x23 : $0 }, as: UTF16.self))
                        case "sortsheet": v.debugPicture(AnyView(SortTextDialog { _, _ in }), suffix: "sorttext")
                        // quran=SURA,AYA[,begin] is Quranic Search's Find; quranstep=previousSura|previousAya|nextAya|nextSura the arrows;
                        // quransheet pictures the panel.
                        case "quran":
                            let n = value.split(separator: ",").map(String.init)
                            let q = QuranModel.shared
                            q.sura = Int(n.first ?? "") ?? 1; q.aya = n.count > 1 ? Int(n[1]) ?? 1 : 1; q.fromBeginning = n.contains("begin")
                            q.find()
                        case "quranstep":
                            QuranModel.shared.arrow(QuranSearch.Arrow(rawValue: value) ?? .nextAya)
                        case "quransheet": v.debugPicture(AnyView(QuranicSearchView()), suffix: "quran")
                        case "saveto":    // saveto=PATH writes the document as it is now (a copy; the document stays as it was)
                            if let doc = v.document { try? Data(try doc.data(ofType: UTType.inpage.identifier)).write(to: URL(fileURLWithPath: value)) }
                        case "spell": SpellPanel.shared.show()
                        case "spellchange": if !value.isEmpty { m.changeTo = value }; m.change()
                        case "spellchangeall": if !value.isEmpty { m.changeTo = value }; m.changeAll()
                        case "spellignore": m.ignore()
                        case "spellignoreall": m.ignoreAll()
                        case "spelladd": m.add()
                        case "spellsuggest": m.changeTo = value; m.suggest(); NSLog("spell: suggest %@", m.suggestions.joined(separator: ", "))
                        case "spellresume": m.resume()
                        // spellback: the panel comes forward after the selection moved (pauses: Change reads Resume);
                        // spellagain: Edit › Spelling with the panel open. Both log the buttons.
                        case "spellback", "spellagain":
                            if kv[0] == "spellback" { m.panelBecameKey() } else { m.spellingChosenAgain() }
                            NSLog("spell: buttons %@; word '%@'", SpellPanelButtons.Button.allCases.map { b in
                                (b == .change && SpellPanelButtons.changeIsResume(paused: m.needsResume) ? "resume" : "\(b)")
                                    + (SpellPanelButtons.enabled(b, paused: m.needsResume) ? "" : "(off)") }.joined(separator: " "), m.word)
                        case "spellopts":
                            let on = Set(value.split(separator: ",").map(String.init))
                            var o = SpellChecker.Options()
                            o.ignoreUppercase = on.contains("upper"); o.ignoreNumbers = on.contains("numbers"); o.british = on.contains("uk")
                            o.languages = on.contains("english") ? .english : on.contains("urdu") ? .urdu : .both
                            Spelling.checker.options = o; Spelling.english.british = o.british
                            NotificationCenter.default.post(name: Spelling.changed, object: nil)
                        case "spellunderline":
                            Spelling.asYouTypeOverride = true
                            NotificationCenter.default.post(name: Spelling.changed, object: nil)
                            let f = v.misspelt()
                            NSLog("spell: %d words underlined: %@", f.count, f.prefix(12).map(\.word).joined(separator: " "))
                        case "spellmenu":
                            Spelling.asYouTypeOverride = Spelling.asYouTypeOverride ?? true
                            let pos = Int(value) ?? 0
                            if let f = v.misspelt().first(where: { $0.range.contains(pos) }) {
                                NSLog("spell: menu %@", v.spellingMenu(for: f).items.map(\.title).joined(separator: " | "))
                            } else { NSLog("spell: no flagged word at %d", pos) }
                        case "spellsheet":
                            v.debugPicture(AnyView(SpellCheckerView().frame(width: 560, height: 420)), suffix: "spelling")
                            v.debugPicture(AnyView(SpellingPreferencesView().padding(20).frame(width: 440)), suffix: "spellprefs")
                        default: break
                        }
                        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
                        NSLog("spell: word '%@' error '%@' change to '%@' status '%@' selection %@ undo '%@' user words %d",
                              m.word, m.error, m.changeTo, m.status, "\(v.selection)", v.document?.undoManager?.undoActionName ?? "",
                              Spelling.userWords.count)
                    case "press": v.pressDebugStep(kv.count == 2 ? String(kv[1]) : "")
                    case "shortcuts", "feedback", "sample", "fontcheck", "crashreports":
                        v.helpDebugStep(String(kv[0]), kv.count == 2 ? String(kv[1]) : "")
                    case "docdefaults", "fontsfolder", "stripclick":
                        v.preferencesDebugStep(String(kv[0]), kv.count == 2 ? String(kv[1]) : "")
                    case "printto", "pdfto", "pageto", "pictureto", "copyvector", "pdfinfo", "pdfpng", "printsheet", "pdfsheet", "pagesheet":
                        // Print and export (L): see PagesView.outputDebugStep.
                        v.outputDebugStep(String(kv[0]), kv.count == 2 ? String(kv[1]) : "")
                    case "zoomto", "zoomfield", "rightbutton", "rightzoom", "invisibles", "greek", "greekpics", "contextmenu",
                         "rulers", "userguide", "rulerdrop", "guidemove", "guidesheet", "gridguides", "lockguides", "snapguides", "guideswitches", "origin",
                         "originbox", "units", "direction", "toolstrip", "toolpick", "ribbonfocus", "cascade", "tile", "master":
                        // zoomto=PERCENT; zoomfield=TEXT types it in the view field and presses Return; rightbutton=menu|zoom
                        // (unsaved); rightzoom=PAGE:X,Y[,shift] right-clicks there; invisibles; greek=PT; greekpics;
                        // contextmenu logs the right-click menu; rulers logs them; userguide=v|h,POS adds one on the page in
                        // view; rulerdrop=v|h,PAGE:X,Y drops a guide dragged from a ruler; guidemove=PAGE:X,Y>PAGE:X,Y drags
                        // a user guide (an end outside the view removes it); guidesheet pictures Format › Guides and Grid;
                        // gridguides=ACROSS,DOWN[,keep] is Grid's OK; lockguides; origin=PAGE:X,Y drops the origin box's cross
                        // (origin=reset double-clicks it); units=N sets the document's general units.
                        let value = kv.count == 2 ? kv[1] : ""
                        func pt(_ s: Substring) -> CGPoint? { viewPoint(String(s)) }
                        let c = v.windowController
                        switch kv[0] {
                        case "zoomto": c?.setZoom((Double(value) ?? 100) / 100)
                        case "zoomfield":
                            if let c { c.zoomField.stringValue = value; c.zoomFieldEntered(c.zoomField) }
                        case "rightbutton": ViewSettings.rightButton = value == "zoom" ? .zoom : .menu
                        case "rightzoom":
                            let parts = value.split(separator: ",", maxSplits: 2)
                            if parts.count >= 2, let p = pt(parts[0] + "," + parts[1]) {
                                c?.rightButtonZoom(at: p, shift: parts.count == 3)
                            }
                        case "invisibles": v.showInvisibles = true
                        case "greek": ViewSettings.greekTextBelow = Double(value) ?? 0
                        case "greekpics": ViewSettings.greekPictures = true
                        case "contextmenu": NSLog("view: menu %@", v.contextMenu().items.map { $0.isSeparatorItem ? "—" : $0.title }.joined(separator: " | "))
                        case "rulers":
                            c?.scrollView.tile(); c?.scrollView.tile()      // laid out again: nothing may move twice
                            let h = c?.scrollView.horizontalRulerView, vr = c?.scrollView.verticalRulerView
                            NSLog("view: rulers visible %@ h %@ v %@ (%@ of the pages %@, scroll bar %@) origin box %@ scale %@", "\(c?.scrollView.rulersVisible ?? false)",
                                  "\(h?.frame ?? .zero)", "\(vr?.frame ?? .zero)", c?.scrollView.verticalRulerOnRight == true ? "right" : "left",
                                  "\(c?.scrollView.contentView.frame ?? .zero)", "\(c?.scrollView.verticalScroller?.frame ?? .zero)",
                                  "\((h as? PageRuler)?.originBox ?? .zero)" + " [v in \(vr?.superview.map { String(describing: type(of: $0)) } ?? "-") \(vr?.superview?.frame ?? .zero), clip \(c?.scrollView.contentView.frame ?? .zero) insets \(c.map { "\($0.scrollView.contentView.contentInsets.left),\($0.scrollView.contentView.contentInsets.top),\($0.scrollView.contentView.contentInsets.right) auto \($0.scrollView.automaticallyAdjustsContentInsets) style \($0.scrollView.scrollerStyle.rawValue) doc \($0.pagesView.frame)" } ?? ""), dir \(c?.scrollView.userInterfaceLayoutDirection.rawValue ?? -1)]",
                                  v.rulerScale().map { "\($0.perUnit) per unit, label every \($0.labelStep), \($0.ticks) ticks" } ?? "none")
                        case "userguide":
                            let a = value.split(separator: ",")
                            if a.count == 2, let pos = Double(a[1]), let r = v.renderer {
                                v.document?.addUserGuide(group: r.pages[v.currentPage].group, vertical: a[0] == "v", at: pos)
                            }
                        case "rulerdrop":
                            let a = value.split(separator: ",", maxSplits: 1)
                            if a.count == 2, let p = pt(a[1]) { v.dropGuideFromRuler(vertical: a[0] == "v", at: p) }
                        case "guidemove":
                            let a = value.split(separator: ">")
                            if a.count == 2, let p = pt(a[0]), let g = v.userGuideHit(at: p) {
                                let q = pt(a[1]) ?? CGPoint(x: -10_000, y: -10_000)
                                if !v.guidesLocked { v.finishGuideDrag(g, at: q) } else { NSLog("view: guides locked") }
                            } else { NSLog("view: no guide at %@", String(a.first ?? "")) }
                        case "guidesheet":
                            let r = v.renderer
                            v.debugPicture(AnyView(FormatGuidesDialog(sides: v.guideTargets().map(\.name), pageSize: r?.pageSize ?? .zero,
                                start: v.guideTargets().map { t in
                                    let g = v.document?.file?.main.userGuides(group: t.group) ?? []
                                    return GuideLists(vertical: g.filter(\.vertical).map(\.position).sorted(),
                                                      horizontal: g.filter { !$0.vertical }.map(\.position).sorted()) }) { _ in }),
                                suffix: "guides")
                            v.debugPicture(AnyView(GridDialog { _ in }), suffix: "grid")
                            v.debugPicture(AnyView(ViewPreferencesView().padding(20).frame(width: 600)), suffix: "viewprefs")
                        case "gridguides":
                            let a = value.split(separator: ",")
                            if a.count >= 2, let x = Double(a[0]), let y = Double(a[1]), let r = v.renderer, let main = v.document?.file?.main {
                                var lists: [Int: GuideLists] = [:]
                                for t in v.guideTargets() {
                                    let g = main.userGuides(group: t.group)
                                    lists[t.group] = GuideLists(vertical: g.filter(\.vertical).map(\.position).sorted(),
                                                                horizontal: g.filter { !$0.vertical }.map(\.position).sorted())
                                        .withGrid(across: x, down: y, pageSize: r.pageSize, replace: !a.contains("keep"))
                                }
                                v.document?.setUserGuides(lists)
                            }
                        case "lockguides": v.toggleLockGuides(nil)
                        case "snapguides": v.toggleSnapToGuides(nil)
                        // guideswitches: every document window's Show Guides, Snap to Guides and Lock Guides, and
                        // the menu ticks the front window gives.
                        case "guideswitches":
                            for case let other as DocumentWindowController in NSDocumentController.shared.documents.flatMap(\.windowControllers) {
                                let p = other.pagesView
                                NSLog("view: guides %@ shown %@ snap %@ locked %@", other.inpDocument?.displayName ?? "-",
                                      "\(p.showGuides)", "\(p.snapsToGuides)", "\(p.guidesLocked)")
                            }
                            for (title, sel) in [("Snap to Guides", #selector(PagesView.toggleSnapToGuides(_:))),
                                                 ("Lock Guides", #selector(PagesView.toggleLockGuides(_:)))] {
                                // The menus validate against the front window's page view (the responder chain).
                                let front = NSApp.orderedWindows.compactMap { $0.windowController as? DocumentWindowController }.first?.pagesView ?? v
                                let item = NSMenuItem(title: title, action: sel, keyEquivalent: "")
                                _ = front.validateMenuItem(item)
                                NSLog("view: menu %@ %@ for %@", title, item.state == .on ? "ticked" : "not ticked", front.document?.displayName ?? "-")
                            }
                        case "origin":
                            if value == "reset" { v.setRulerOrigin(nil) } else if let p = pt(Substring(value)) { v.setRulerOrigin(at: p) }
                        case "originbox": break
                        // direction=rtl|ltr (unsaved); toolstrip hides or shows it; toolpick=TAG presses a tool button;
                        // ribbonfocus is Window › Ribbon; cascade / tile arrange the document windows; master presses the
                        // status bar's Master button.
                        case "direction": ViewSettings.applicationRightToLeft = value == "rtl"
                        case "toolstrip": c?.toggleToolStrip(nil)
                        case "toolpick":
                            let b = NSButton(); b.tag = Int(value) ?? 1; c?.toolStrip.choose(b)
                        case "ribbonfocus":
                            c?.focusRibbon(nil)
                            NSLog("view: first responder %@", v.window?.firstResponder.map { String(describing: type(of: $0)) } ?? "none")
                        case "cascade": (NSApp.delegate as? AppDelegate)?.cascadeWindows(nil)
                        case "tile": (NSApp.delegate as? AppDelegate)?.tileWindows(nil)
                        case "master": if let c { c.masterButton.performClick(nil) }
                        case "units":
                            if let n = Int(value), var p = v.document?.file?.main.documentPreferences {
                                p.generalUnits = n
                                v.document?.setDocumentPreferences(p)
                            }
                        default: break
                        }
                        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
                        if let r = v.renderer, v.pageRects.indices.contains(v.currentPage) {
                            let guides = r.userGuides(onPage: v.currentPage)
                            let prefs = r.main.documentPreferences
                            NSLog("view: strip %@ tool %d ribbon %@ window %@ masters %@ toolbar %@", c?.toolStrip.isHidden == true ? "hidden" : "shown",
                                  v.tool.rawValue, "\(c?.objectBar.mode ?? .off)", "\(v.window?.frame ?? .zero)", "\(v.document?.showingMasters ?? false)",
                                  v.window?.toolbar?.items.map(\.itemIdentifier.rawValue).joined(separator: ",") ?? "")
                            NSLog("view: after %@ zoom %.0f%% field '%@' page %d guides %@ origin %.1f,%.1f units %d undo '%@'", kv[0],
                                  v.zoom * 100, c?.zoomField.stringValue ?? "", v.currentPage + 1,
                                  guides.map { "\($0.vertical ? "v" : "h")\(String(format: "%.1f", $0.position))@\($0.group)" }.joined(separator: " "),
                                  prefs.originX, prefs.originY, prefs.generalUnits, v.document?.undoManager?.undoActionName ?? "")
                        }
                    case "sel", "hyperlink", "bookmark", "follow", "goto", "linkpdf", "linkhtml", "showlinks":
                        // sel=A,B selects text; hyperlink=ADDRESS and bookmark=NAME set them on the selection (empty:
                        // remove); follow=POS command-clicks text position POS (opening is only logged); goto=NAME is
                        // the Bookmark dialog's Go To; linkpdf=PATH / linkhtml=PATH export; showlinks logs them all.
                        let value = kv.count == 2 ? kv[1] : ""
                        v.tool = .text
                        switch kv[0] {
                        case "sel":
                            let n = value.split(separator: ",").compactMap { Int($0) }
                            if n.count == 2 { v.select(n[0]..<n[1]) }
                        case "hyperlink": v.document?.setHyperlink(value, on: v.selection)
                        case "bookmark": v.document?.setBookmark(value, on: v.selection)
                        case "follow": NSLog("follow: %@", v.followLink(at: Int(value) ?? 0) ? "link" : "no link")
                        case "goto": v.goToBookmark(value); NSLog("goto: selection %@", "\(v.selection)")
                        case "linkpdf": if let r = v.renderer { try? PDFExport.write(r, to: URL(fileURLWithPath: value)) }
                        case "linkhtml": v.document?.writeHTML(to: URL(fileURLWithPath: value))
                        case "showlinks" where !value.isEmpty:
                            // showlinks=sheets pictures the Hyperlink and Bookmark dialogs (-hyperlink.png, -bookmark.png).
                            for (suffix, root) in [("hyperlink", AnyView(HyperlinkSheet(current: "www.example.org", bookmarks: v.bookmarkNames) { _ in })),
                                                   ("bookmark", AnyView(BookmarkSheet(bookmarks: v.bookmarkNames, canAdd: true) { _ in }))] {
                                let host = NSHostingView(rootView: root)
                                let win = NSWindow(contentRect: CGRect(x: -3000, y: 0, width: 10, height: 10), styleMask: [.titled], backing: .buffered, defer: false)
                                win.isReleasedWhenClosed = false
                                win.contentView = host
                                win.setContentSize(host.fittingSize)
                                RunLoop.current.run(until: Date().addingTimeInterval(0.3))
                                win.displayIfNeeded()
                                if let path = UserDefaults.standard.string(forKey: "SnapshotTo"), let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                                    host.cacheDisplay(in: host.bounds, to: rep)
                                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path.replacingOccurrences(of: ".png", with: "-\(suffix).png")))
                                }
                            }
                        default: break
                        }
                        for l in v.renderer?.hyperlinks ?? [] { NSLog("hyperlink %@: %@ areas %d", "\(l.range)", l.address, v.renderer?.selectionRects(l.range).count ?? 0) }
                        for b in v.renderer?.bookmarks ?? [] { NSLog("bookmark %@: %@", "\(b.range)", b.name) }
                    case "clipart", "clipartwindow":
                        // clipart=ID:COLOUR@PAGE:X,Y places a design (into the picked picture box, else with a click
                        // there); clipartwindow=CATEGORY pictures the window (-clipart.png).
                        let m = ClipArtModel()
                        m.target = v
                        if kv[0] == "clipart", kv.count == 2 {
                            let a = kv[1].split(separator: "@").map(String.init)
                            let d = a[0].split(separator: ":").map(String.init)
                            m.colour = d.count > 1 ? Int(d[1]) ?? 0 : 0
                            let q = a.count > 1 ? a[1].split(whereSeparator: { $0 == ":" || $0 == "," }).compactMap { Double($0) } : []
                            if q.count == 3 { v.selectedObjects = [] }
                            m.place(d[0])
                            if let u = v.placing, q.count == 3, let r = v.renderer {
                                v.placing = nil
                                v.place(u, page: Int(q[0]) - 1, at: CGPoint(x: q[1], y: q[2]), rightToLeft: r.setup.rightToLeft)
                            }
                            NSLog("clip art: picked %@, undo '%@'", "\(v.selectedObjects)", v.document?.undoManager?.undoActionName ?? "")
                        } else if kv[0] == "clipartwindow" {
                            m.category = ClipArt.Category.allCases.first { "\($0)" == (kv.count == 2 ? kv[1] : "") } ?? .stars
                            m.selected = m.items.first?.id
                            let host = NSHostingView(rootView: ClipArtView(model: m))
                            let win = NSWindow(contentRect: CGRect(x: -3000, y: 0, width: 620, height: 460), styleMask: [.titled], backing: .buffered, defer: false)
                            win.isReleasedWhenClosed = false
                            win.contentView = host
                            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
                            win.displayIfNeeded()
                            if let path = UserDefaults.standard.string(forKey: "SnapshotTo"), let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                                host.cacheDisplay(in: host.bounds, to: rep)
                                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path.replacingOccurrences(of: ".png", with: "-clipart-\(m.category).png")))
                            }
                        }
                    case "objectlock":
                        // objectlock=N types Insert › Object Lock's marker at the caret (text tool), then logs where
                        // object N is.
                        guard let n = nums.first.map({ Int($0) }) else { continue }
                        v.tool = .text
                        v.insertObjectLock(n)
                        if let m = v.document?.file?.main, let ref = UInt32(exactly: n).flatMap({ m.anchorableObject(numbered: $0) }),
                           let f = m.placedObjects(group: ref.group)[ref.index].bounds {
                            NSLog("Anchored %d: %d/%d at %.1f,%.1f", n, ref.group, ref.index, f.minX, f.minY)
                        } else {
                            NSLog("Object Lock %d: no object has it; markers %@", n,
                                  (v.document?.file?.main.objectLockMarkers.map { "\($0.number)" } ?? []).joined(separator: " "))
                        }
                    case "caret":
                        // caret=POS puts the caret at a text position, and `typed=TEXT` types there
                        if let p = nums.first.map({ Int($0) }) { v.tool = .text; v.select(p..<p) }
                    case "typed":
                        if kv.count == 2 { v.edit(v.selection, with: Array(kv[1].utf16), action: "Typing") }
                        if let m = v.document?.file?.main {
                            for (_, n) in m.objectLockMarkers {
                                if let ref = m.anchorableObject(numbered: n), let f = m.placedObjects(group: ref.group)[ref.index].bounds {
                                    NSLog("Anchored %d: %d/%d at %.1f,%.1f", n, ref.group, ref.index, f.minX, f.minY)
                                }
                            }
                        }
                    case "group": v.groupObjects(nil)
                    case "ungroup": v.ungroupObjects(nil)
                    case "back", "front", "topmost":
                        // Edit › Send to Back, Bring to Front, Top Most; logs the page's stacking order.
                        if kv[0] == "back" { v.sendObjectsToBack(nil) } else if kv[0] == "front" { v.bringObjectsToFront(nil) } else { v.toggleTopMost(nil) }
                        if let first = v.selectedObjects.first, let r = v.renderer, let page = r.pages.first(where: { $0.group == first.group }) {
                            NSLog("Stack: %@", page.objects.map { "\($0.index):\($0.kind)\($0.isTopMost ? "T" : "")" }.joined(separator: " "))
                        }
                    case "holdkeys":
                        // holdkeys=HANDLE:left|right|up|down,… presses arrow keys while that handle is held, then lets go
                        let a = kv.count == 2 ? kv[1].split(separator: ":", maxSplits: 1).map(String.init) : []
                        guard a.count == 2, let h = Int(a[0]), let w = wc.window else { continue }
                        v.startObjectDrag(at: .zero, handle: h)
                        let keys: [String: (Int, UInt16)] = ["left": (NSLeftArrowFunctionKey, 123), "right": (NSRightArrowFunctionKey, 124),
                                                             "down": (NSDownArrowFunctionKey, 125), "up": (NSUpArrowFunctionKey, 126)]
                        for k in a[1].split(separator: ",") {
                            guard let (ch, code) = keys[String(k)], let u = UnicodeScalar(ch),
                                  let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                                           windowNumber: w.windowNumber, context: nil, characters: String(u),
                                                           charactersIgnoringModifiers: String(u), isARepeat: false, keyCode: code) else { continue }
                            v.objectKeyDown(e)
                        }
                        if let d = v.objectDrag { v.objectDrag = nil; v.finishObjectDrag(d) }
                    case "ribbon":
                        // ribbon=HEX:VALUE,… types shown values into the Object Attributes ribbon and presses Return
                        let bar = wc.objectBar
                        bar.load(v)
                        for p in (kv.count == 2 ? kv[1] : "").split(separator: ",") {
                            let a = p.split(separator: ":")
                            if a.count == 2, let c = UInt16(a[0], radix: 16), let x = Double(a[1]) { bar.v[c] = x }
                        }
                        if kv.count == 2 { bar.commit() }
                        NSLog("Ribbon: mode %@ kind %@ %@", "\(bar.mode)", "\(bar.kind)",
                              bar.v.keys.sorted().map { String(format: "%04x=%g", $0, bar.v[$0] ?? 0) }.joined(separator: " "))
                    case "lock":
                        v.toggleObjectLock(nil)
                        NSLog("Locked: %@", v.selectedObjectRects().map { "\($0.ref.group)/\($0.ref.index)=\($0.locked ? 1 : 0)" }.joined(separator: " "))
                    case "all": v.selectAllObjects()
                    case "undo": wc.inpDocument?.undoManager?.undo()
                    default: break
                    }
                    log(step)
                }
            }
            if let cmd = UserDefaults.standard.string(forKey: "DebugDocumentPreferences"), let wc, let doc = wc.inpDocument,
               var p = doc.file?.main.documentPreferences {
                for kv in cmd.split(separator: ";") {
                    let a = kv.split(separator: "=").map(String.init)
                    guard a.count == 2 else { continue }
                    switch a[0] {
                    case "start": p.firstPageNumber = Int(a[1]) ?? p.firstPageNumber
                    case "style": p.pageNumberStyle = Int(a[1]) ?? p.pageNumberStyle
                    case "guides": p.guidesInFront = a[1] == "front"
                    case "view": p.viewPermille = Int((Double(a[1]) ?? 100) * 10)
                    default: break
                    }
                }
                doc.setDocumentPreferences(p)
                wc.setZoom(CGFloat(p.viewPermille) / 1000)
                wc.updateLabels()
                let q = doc.file?.main.documentPreferences
                let numbers = (doc.renderer?.pages ?? []).map { doc.renderer?.pageNumberText(group: $0.group) ?? "?" }
                NSLog("Document preferences: start %d style %d guides %@ view %d; pages show %@",
                      q?.firstPageNumber ?? -1, q?.pageNumberStyle ?? -1, q?.guidesInFront == true ? "front" : "behind",
                      q?.viewPermille ?? -1, numbers.joined(separator: " "))
            }
            // -DebugDocumentSetup "width=W;height=H;left=L;right=R;top=T;bottom=B;columns=N;gutter=G" (points) changes
            // the page setup as Format › Document…'s OK does; -DebugUndo YES undoes it. Logs the result.
            if let cmd = UserDefaults.standard.string(forKey: "DebugDocumentSetup"), let wc, let doc = wc.inpDocument,
               let p = doc.file?.main.pageSetup {
                var s = NewDocumentSettings()
                s.width = p.width; s.height = p.height; s.marginLeft = p.marginLeft; s.marginRight = p.marginRight
                s.marginTop = p.marginTop; s.marginBottom = p.marginBottom; s.columns = p.columns; s.gutter = p.gutter
                s.doubleSided = p.doubleSided; s.facingPages = p.facingPages
                for kv in cmd.split(separator: ";") {
                    let a = kv.split(separator: "=").map(String.init)
                    guard a.count == 2, let v = Double(a[1]) else { continue }
                    switch a[0] {
                    case "width": s.width = v
                    case "height": s.height = v
                    case "left": s.marginLeft = v
                    case "right": s.marginRight = v
                    case "top": s.marginTop = v
                    case "bottom": s.marginBottom = v
                    case "columns": s.columns = Int(v)
                    case "gutter": s.gutter = v
                    default: break
                    }
                }
                doc.changePageSetup(s)
                if UserDefaults.standard.bool(forKey: "DebugUndo") { doc.undoManager?.undo() }
                let m = doc.file?.main
                let q = m?.pageSetup
                NSLog("Document setup: %.1f×%.1f, margins %.1f %.1f %.1f %.1f, columns %d gutter %.1f; pages %d; objects per group %@",
                      q?.width ?? 0, q?.height ?? 0, q?.marginLeft ?? 0, q?.marginTop ?? 0, q?.marginRight ?? 0,
                      q?.marginBottom ?? 0, q?.columns ?? 0, q?.gutter ?? 0, m?.pageCount ?? 0,
                      "\(m?.groups.map(\.objects.count) ?? [])")
                wc.pagesView.needsLayout = true
                wc.updateLabels()
            }
            // -DebugClip "copy:A-B;paste:C;cut:A-B;delete:A-B;undo" runs Edit commands through the page view on a
            // private pasteboard (the user's clipboard is left alone). -DebugArrows "opt-cmd-down,shift-opt-down,..."
            // sends arrow keys with those modifiers through keyDown. Each step logs the selection.
            if let steps = UserDefaults.standard.string(forKey: "DebugClip") ?? UserDefaults.standard.string(forKey: "DebugArrows"),
               let wc, let doc = wc.inpDocument {
                let v = wc.pagesView
                wc.window?.makeFirstResponder(v)
                let board = NSPasteboard(name: NSPasteboard.Name("debug-clip-\(ProcessInfo.processInfo.processIdentifier)"))
                PagesView.clipboard = board
                let at = UserDefaults.standard.integer(forKey: "DebugTypeAt")
                v.select(at..<at)
                for step in steps.split(whereSeparator: { $0 == ";" || $0 == "," }).map(String.init) {
                    let parts = step.split(separator: ":").map(String.init)
                    let r = parts.count > 1 ? parts[1].split(separator: "-").compactMap { Int($0) } : []
                    if r.count == 2 { v.select(r[0]..<r[1]) } else if r.count == 1 { v.select(r[0]..<r[0]) }
                    switch parts[0] {
                    case "copy": v.copy(nil)
                    case "cut": v.cut(nil)
                    case "paste": v.paste(nil)
                    case "delete": v.delete(nil)
                    case "undo": doc.undoManager?.undo()
                    case "putrtf":
                        // Rich text from "another app": bold "RTF" then " text".
                        let a = NSMutableAttributedString(string: "RTF text")
                        a.addAttribute(.font, value: NSFont.boldSystemFont(ofSize: 12), range: NSRange(location: 0, length: 3))
                        board.clearContents()
                        if let d = a.rtf(from: NSRange(location: 0, length: a.length)) { board.setData(d, forType: .rtf) }
                        board.setString("RTF text (plain)", forType: .string)
                        NSLog("DebugClip kinds: %@", PasteKind.available(on: board).map(\.rawValue).joined(separator: ","))
                    case let k where k == "putpic" || k == "putpdf":
                        // A picture from "another app": a 200×100-pixel PNG at 72 dpi, or a 144×72-point PDF.
                        board.clearContents()
                        if k == "putpic" {
                            let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 200, pixelsHigh: 100, bitsPerSample: 8,
                                                       samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                                       bytesPerRow: 0, bitsPerPixel: 0)!
                            NSGraphicsContext.saveGraphicsState()
                            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
                            NSColor.systemRed.setFill(); NSRect(x: 0, y: 0, width: 200, height: 100).fill()
                            NSGraphicsContext.restoreGraphicsState()
                            if let d = rep.representation(using: .png, properties: [:]) { board.setData(d, forType: .png) }
                        } else {
                            let d = NSMutableData()
                            var box = CGRect(x: 0, y: 0, width: 144, height: 72)
                            if let c = CGDataConsumer(data: d), let ctx = CGContext(consumer: c, mediaBox: &box, nil) {
                                ctx.beginPDFPage(nil); ctx.setFillColor(NSColor.systemBlue.cgColor)
                                ctx.fillEllipse(in: box.insetBy(dx: 4, dy: 4)); ctx.endPDFPage(); ctx.closePDF()
                            }
                            board.setData(d as Data, forType: .pdf)
                        }
                        NSLog("DebugClip kinds: %@", PasteKind.available(on: board).map(\.rawValue).joined(separator: ","))
                    case let k where k.hasPrefix("special-"):
                        if let kind = PasteKind(rawValue: String(k.dropFirst(8))) { v.paste(as: kind) }
                    default:
                        let words = Set(parts[0].split(separator: "-").map(String.init))
                        var flags: NSEvent.ModifierFlags = []
                        if words.contains("opt") { flags.insert(.option) }
                        if words.contains("cmd") { flags.insert(.command) }
                        if words.contains("shift") { flags.insert(.shift) }
                        let up = words.contains("up")
                        let ch = String(UnicodeScalar(up ? NSUpArrowFunctionKey : NSDownArrowFunctionKey)!)
                        if let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags.union([.numericPad, .function]),
                                                    timestamp: 0, windowNumber: wc.window?.windowNumber ?? 0, context: nil,
                                                    characters: ch, charactersIgnoringModifiers: ch, isARepeat: false,
                                                    keyCode: up ? 126 : 125) { v.keyDown(with: e) }
                    }
                    NSLog("DebugClip %@: selection %@, text length %d, undo '%@', board %@", step, "\(v.selection)",
                          doc.file?.main.textUnits.count ?? -1, doc.undoManager?.undoActionName ?? "",
                          "\(board.types?.map(\.rawValue) ?? [])")
                }
                board.releaseGlobally()
                PagesView.clipboard = .general
                if let out = UserDefaults.standard.string(forKey: "DebugSaveTo") {
                    try? Data(try doc.data(ofType: UTType.inpage.identifier)).write(to: URL(fileURLWithPath: out))
                }
            }
            // -DebugPage n: scroll page n (from 1) to the top of the window before the picture.
            if let n = (UserDefaults.standard.object(forKey: "DebugPage") as? String).flatMap(Int.init)
                ?? UserDefaults.standard.object(forKey: "DebugPage") as? Int, let v = wc?.pagesView {
                let rects = v.pageRects
                if rects.indices.contains(n - 1) {
                    v.scroll(CGPoint(x: 0, y: rects[n - 1].minY - 8))
                    v.displayIfNeeded()
                }
            }
            // -DebugPagePNG "N@path": page N (from 1) drawn whole by the renderer at twice its size, without guides.
            if let spec = UserDefaults.standard.string(forKey: "DebugPagePNG"), let at = spec.firstIndex(of: "@"),
               let n = Int(spec[..<at]), let r = wc?.pagesView.renderer, r.pages.indices.contains(n - 1) {
                let size = r.pageSize, scale = 2.0
                if let ctx = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale),
                                       bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                       bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
                    ctx.translateBy(x: 0, y: size.height * scale)
                    ctx.scaleBy(x: scale, y: -scale)
                    r.draw(pageIndex: n - 1, in: ctx, showGuides: false)
                    if let img = ctx.makeImage() {
                        try? NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])?
                            .write(to: URL(fileURLWithPath: String(spec[spec.index(after: at)...])))
                    }
                }
            }
            if let view = NSApp.windows.first(where: { $0.windowController is DocumentWindowController })?.contentView,
               let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
            }
            // -DebugQuitAsks YES: File › Quit with the document changed; the question that appears is pictured
            // as <snapshot>-sheet.png and its text logged, then this test copy of the app ends without answering.
            if UserDefaults.standard.bool(forKey: "DebugQuitAsks") {
                for d in NSDocumentController.shared.documents { d.updateChangeCount(.changeDone) }
                // Quitting waits for the answer in a modal run loop mode, so the timer runs in that mode too.
                let timer = Timer(timeInterval: 1.5, repeats: false) { _ in MainActor.assumeIsolated {
                    let sheet = NSApp.windows.compactMap(\.attachedSheet).first
                    func texts(_ v: NSView) -> [String] {
                        ((v as? NSTextField).map { [$0.stringValue] } ?? []) + v.subviews.flatMap(texts)
                    }
                    func buttons(_ v: NSView) -> [String] {
                        ((v as? NSButton).map { [$0.title] } ?? []) + v.subviews.flatMap(buttons)
                    }
                    if let sheet, let sv = sheet.contentView {
                        if let rep = sv.bitmapImageRepForCachingDisplay(in: sv.bounds) {
                            sv.cacheDisplay(in: sv.bounds, to: rep)
                            try? rep.representation(using: .png, properties: [:])?
                                .write(to: URL(fileURLWithPath: path.replacingOccurrences(of: ".png", with: "-sheet.png")))
                        }
                        NSLog("quit: asked: %@ | buttons: %@", texts(sv).filter { !$0.isEmpty }.joined(separator: " | "),
                              buttons(sv).filter { !$0.isEmpty }.joined(separator: ", "))
                    } else {
                        NSLog("quit: nothing asked")
                    }
                    exit(0)
                } }
                RunLoop.main.add(timer, forMode: .common)
                RunLoop.main.add(timer, forMode: .modalPanel)
                NSApp.terminate(nil)
                return
            }
            // A debug edit must not leave a "save changes?" prompt in the way of quitting.
            let wait = UserDefaults.standard.bool(forKey: "DebugSave") || UserDefaults.standard.bool(forKey: "DebugAutoSave")
                || UserDefaults.standard.string(forKey: "DebugSaveAs") != nil ? 1.5 : 0
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) {
                for d in NSDocumentController.shared.documents { d.updateChangeCount(.changeCleared) }
                NSApp.terminate(nil)
            }
        }
    }
}
