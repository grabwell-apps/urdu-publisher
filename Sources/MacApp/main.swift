import AppKit
import InpFormat

/// The product name, from Info.plist (set by scripts/build-app.sh from app.env).
enum AppInfo {
    static var name: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "Grabwell Urdu Publisher"
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Another copy of the app already running: this one hands its files over to it and quits, as InPage
    /// refuses to run twice. Launches for headless checks (-Snapshot…, -Debug… arguments) are left alone.
    private var runningCopy: NSRunningApplication?
    private var handedOver: [URL] = []
    static let openFilesNotification = Notification.Name("UrduPublisher.OpenFiles")
    /// For headless checks of the hand-over: neither copy comes to the front.
    static var quietHandOver: Bool { UserDefaults.standard.bool(forKey: "HandOverQuietly") }

    func applicationWillFinishLaunching(_ notification: Notification) {
        let me = NSRunningApplication.current
        let debug = ProcessInfo.processInfo.arguments.contains { $0.hasPrefix("-Snapshot") || $0.hasPrefix("-Debug") }
        if !debug, let id = Bundle.main.bundleIdentifier {
            runningCopy = NSRunningApplication.runningApplications(withBundleIdentifier: id)
                .first { $0.processIdentifier != me.processIdentifier && !$0.isTerminated }
        }
        // Files handed over by a second copy that was started.
        DistributedNotificationCenter.default().addObserver(forName: Self.openFilesNotification, object: nil, queue: .main) { [weak self] n in
            guard self?.runningCopy == nil, let paths = n.userInfo?["paths"] as? [String] else { return }
            if !Self.quietHandOver { NSApp.activate() }
            self?.application(NSApp, openFiles: paths)
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        ExtraFonts.register()
        // : missing fonts, and a crash since the last launch (not in self-tests' runs).
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            StartupChecks.fontCheck()
            if !Alerts.headless { StartupChecks.crashCheck() }
        }
        if let other = runningCopy {
            if !handedOver.isEmpty {
                DistributedNotificationCenter.default().postNotificationName(
                    Self.openFilesNotification, object: nil, userInfo: ["paths": handedOver.map(\.path)], deliverImmediately: true)
            }
            if !Self.quietHandOver { other.activate() }
            NSApp.terminate(nil)
            return
        }
        NSApp.mainMenu = MainMenu.build()
        CommandLog.start()
        // -DebugNew /path.json or '{}' (NewDocumentSettings as JSON; '{}' for the defaults): make a new
        // document without the dialog (headless checks).
        if let arg = UserDefaults.standard.object(forKey: "DebugNew") {
            launchedWithFiles = true
            // The argument may arrive as text or, when it looks like a property list, as a dictionary.
            // A path to a JSON file also works (JSON text on the command line can be eaten by argument parsing).
            let data = (arg as? String).map { FileManager.default.contents(atPath: $0) ?? Data($0.utf8) }
                ?? (try? JSONSerialization.data(withJSONObject: arg)) ?? Data()
            if arg as? String == "dialog" {
                NewDocumentFlow.start()
            } else {
                NewDocumentFlow.finish((try? JSONDecoder().decode(NewDocumentSettings.self, from: data)) ?? NewDocumentSettings())
            }
        }
        // -DebugOpen /path: open a file as Finder would (also one that doesn't exist, which `open` refuses).
        if let p = UserDefaults.standard.string(forKey: "DebugOpen") { application(NSApp, openFiles: [p]) }
        // -DebugImport /path: File › Import Text with that file, into the document opened with it (or a new one).
        if let p = UserDefaults.standard.string(forKey: "DebugImport") {
            launchedWithFiles = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                TextImporter.importFile(URL(fileURLWithPath: p),
                                        into: NSDocumentController.shared.documents.first as? InpDocument)
            }
        }
        // -DebugOCR /path/picture [-OCREngine 1|2]: File › Recognise Text in Picture with that picture, into the
        // document opened with it (or a new one).
        if let p = UserDefaults.standard.string(forKey: "DebugOCR") {
            launchedWithFiles = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                TextRecognition.recognise(URL(fileURLWithPath: p),
                                          into: NSDocumentController.shared.documents.first as? InpDocument)
            }
        }
        // -DebugRecover /path: File › Open in Recovery Mode on that file, without the Open panel.
        if let p = UserDefaults.standard.string(forKey: "DebugRecover") {
            launchedWithFiles = true
            RecoveryFlow.open(URL(fileURLWithPath: p))
        }
        AutoSaver.shared.restart()
        DebugSnapshot.runIfRequested()
        // Opening with no document shows the start window.
        if NSDocumentController.shared.documents.isEmpty && !launchedWithFiles {
            StartWindow.show()
        }
    }

    /// A click on the Dock icon with no window open brings the start window back.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag && NSDocumentController.shared.documents.isEmpty { StartWindow.show(); return false }
        return true
    }

    /// Format › Typographic Preferences… with no document open: the values new documents take (InPage's
    /// start-screen Preferences menu).
    @IBAction func showTypographicPreferences(_ sender: Any?) { TypographyDefaultsWindow.show() }

    var launchedWithFiles = false

    /// Settings… (⌘): Application Preferences.
    @IBAction func showPreferences(_ sender: Any?) { PreferencesWindow.show() }

    /// File › Import Text…: into the front document at its text cursor, or a new document when none is open.
    @IBAction func importText(_ sender: Any?) {
        TextImporter.choose(for: NSDocumentController.shared.currentDocument as? InpDocument)
    }

    /// File › Recognise Text in Picture…: into the front document at its text cursor, or a new document.
    @IBAction func recogniseText(_ sender: Any?) {
        TextRecognition.choose(for: NSDocumentController.shared.currentDocument as? InpDocument)
    }

    /// File › Open in Recovery Mode….
    @IBAction func openInRecoveryMode(_ sender: Any?) { RecoveryFlow.choose() }

    /// File › New: the New Document dialog, then an untitled document.
    @IBAction func newDocument(_ sender: Any?) { NewDocumentFlow.start() }

    func application(_ sender: NSApplication, openFiles filenames: [String]) {
        if runningCopy != nil { handedOver += filenames.map { URL(fileURLWithPath: $0) }; return }
        launchedWithFiles = true
        for f in filenames {
            NSDocumentController.shared.openDocument(withContentsOf: URL(fileURLWithPath: f), display: true) { _, _, error in
                if let error {
                    Alerts.present(error)
                    StartWindow.showIfNoDocuments()
                }
            }
        }
    }

    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool { false }
    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }
}

enum MainMenu {
    static func item(_ title: String, _ action: Selector?, _ key: String = "", _ mods: NSEvent.ModifierFlags = .command) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
        i.keyEquivalentModifierMask = mods
        return i
    }

    static func build() -> NSMenu {
        let main = NSMenu()
        let name = AppInfo.name

        let app = NSMenu(title: name)
        app.addItem(item(String(localized: "About \(name)"), #selector(AppDelegate.showAbout(_:))))
        app.addItem(.separator())
        // InPage: Edit › Preferences › Application….
        app.addItem(item(String(localized: "Settings…"), #selector(AppDelegate.showPreferences(_:)), ","))
        app.addItem(.separator())
        let services = NSMenu()
        let servicesItem = item(String(localized: "Services"), nil)
        servicesItem.submenu = services
        NSApp.servicesMenu = services
        app.addItem(servicesItem)
        app.addItem(.separator())
        app.addItem(item(String(localized: "Hide \(name)"), #selector(NSApplication.hide(_:)), "h"))
        app.addItem(item(String(localized: "Hide Others"), #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]))
        app.addItem(item(String(localized: "Show All"), #selector(NSApplication.unhideAllApplications(_:))))
        app.addItem(.separator())
        app.addItem(item(String(localized: "Quit \(name)"), #selector(NSApplication.terminate(_:)), "q"))
        add(app, to: main)

        let file = NSMenu(title: String(localized: "File"))
        file.addItem(item(String(localized: "New…"), #selector(AppDelegate.newDocument(_:)), "n"))
        file.addItem(item(String(localized: "Open…"), #selector(NSDocumentController.openDocument(_:)), "o"))
        let recent = NSMenu(title: String(localized: "Open Recent"))
        recent.addItem(item(String(localized: "Clear Menu"), #selector(NSDocumentController.clearRecentDocuments(_:))))
        let recentItem = item(String(localized: "Open Recent"), nil)
        recentItem.submenu = recent
        file.addItem(recentItem)
        file.addItem(item(String(localized: "Open in Recovery Mode…"), #selector(AppDelegate.openInRecoveryMode(_:))))
        file.addItem(.separator())
        // InPage: File › Import… (Ctrl+Y).
        file.addItem(item(String(localized: "Import Text…"), #selector(AppDelegate.importText(_:)), "i", [.command, .shift]))
        // InPage: File › Import Picture (Ctrl+Y) into the picked picture box, and Place….
        file.addItem(item(String(localized: "Import Picture…"), #selector(PagesView.importPicture(_:)), "y"))
        file.addItem(item(String(localized: "Place…"), #selector(PagesView.placePicture(_:))))
        // InPage: Utilities › Scan Image…; on the Mac also Continuity Camera's Import from iPhone or iPad.
        file.addItem(item(String(localized: "Scan Image…"), #selector(PagesView.scanImage(_:))))
        let fromDevice = NSMenuItem(title: String(localized: "Import from iPhone or iPad"), action: nil, keyEquivalent: "")
        fromDevice.identifier = NSMenuItem.importFromDeviceIdentifier
        file.addItem(fromDevice)
        // InPage: File › InPage OCR…
        file.addItem(item(String(localized: "Recognise Text in Picture…"), #selector(AppDelegate.recogniseText(_:))))
        // InPage: File › Export Selected Text / Export All Text (Ctrl+Alt+Y); the title follows the selection.
        file.addItem(item(InpDocument.exportTitle(selected: false), #selector(DocumentWindowController.exportText(_:)), "e", [.command, .option]))
        file.addItem(.separator())
        file.addItem(item(String(localized: "Close"), #selector(NSWindow.performClose(_:)), "w"))
        file.addItem(item(String(localized: "Save"), #selector(NSDocument.save(_:)), "s"))
        file.addItem(item(String(localized: "Save As…"), #selector(NSDocument.saveAs(_:)), "s", [.command, .shift]))
        file.addItem(item(String(localized: "Save a Copy…"), #selector(NSDocument.saveTo(_:)), "s", [.command, .option, .shift]))
        file.addItem(item(String(localized: "Save as Template…"), #selector(InpDocument.saveAsTemplate(_:))))
        file.addItem(item(String(localized: "Save a Copy for InPage 3…"), #selector(InpDocument.saveCopyForInPage3(_:))))
        file.addItem(item(String(localized: "Collect for Output…"), #selector(InpDocument.collectForOutput(_:))))
        // InPage: Utilities › Edit Links… / Update Links (the files pictures were placed from).
        file.addItem(item(String(localized: "Edit Links…"), #selector(InpDocument.editLinks(_:))))
        file.addItem(item(String(localized: "Update Links"), #selector(InpDocument.updateLinks(_:))))
        file.addItem(item(String(localized: "Revert to Saved"), #selector(NSDocument.revertToSaved(_:))))
        file.addItem(.separator())
        // InPage: File › Save as PDF… / Save as Searchable PDF… / Export Page….
        file.addItem(item(String(localized: "Save as PDF…"), #selector(InpDocument.exportPDF(_:)), "e", [.command, .shift]))
        file.addItem(item(String(localized: "Save as Searchable PDF…"), #selector(InpDocument.exportSearchablePDF(_:))))
        file.addItem(item(String(localized: "Export Page…"), #selector(InpDocument.exportPage(_:))))
        // InPage: Export Picture (Ctrl+Alt+Y in picture mode); ⌘Y is Import Picture here.
        file.addItem(item(String(localized: "Export Picture…"), #selector(PagesView.exportPicture(_:)), "y", [.command, .option]))
        file.addItem(item(String(localized: "Save as HTML…"), #selector(InpDocument.saveAsHTML(_:))))
        file.addItem(item(String(localized: "Save as ePub…"), #selector(InpDocument.saveAsEPub(_:))))
        file.addItem(item(String(localized: "Save as Box File…"), #selector(InpDocument.saveAsBoxFile(_:))))
        file.addItem(item(String(localized: "Check for Table of Contents…"), #selector(InpDocument.checkForContents(_:))))
        file.addItem(item(String(localized: "Document Info…"), #selector(DocumentWindowController.showDocumentInfo(_:)), "i", [.command, .option]))
        // InPage: Send Mail (Ctrl+M in its help).
        file.addItem(item(String(localized: "Send by Mail…"), #selector(InpDocument.sendByMail(_:)), "m", [.command, .control]))
        file.addItem(.separator())
        // InPage: File › Printer Setup (Ctrl+Alt+P): the Mac's Page Setup.
        file.addItem(item(String(localized: "Page Setup…"), #selector(NSDocument.runPageLayout(_:)), "p", [.command, .shift]))
        // InPage: File › Print (Ctrl+P); Print Story… (also Ctrl+P) in the Story Editor. The title follows the mode.
        file.addItem(item(String(localized: "Print…"), #selector(DocumentWindowController.printAny(_:)), "p"))
        add(file, to: main)

        let edit = NSMenu(title: String(localized: "Edit"))
        edit.addItem(item(String(localized: "Undo"), Selector(("undo:")), "z"))
        edit.addItem(item(String(localized: "Redo"), Selector(("redo:")), "z", [.command, .shift]))
        edit.addItem(.separator())
        edit.addItem(item(String(localized: "Cut"), #selector(NSText.cut(_:)), "x"))
        edit.addItem(item(String(localized: "Copy"), #selector(NSText.copy(_:)), "c"))
        edit.addItem(item(String(localized: "Paste"), #selector(NSText.paste(_:)), "v"))
        edit.addItem(item(String(localized: "Paste and Match Style"), #selector(PagesView.pasteAsPlainText(_:)), "v", [.command, .option, .shift]))
        edit.addItem(item(String(localized: "Paste Special…"), #selector(PagesView.pasteSpecial(_:)), "v", [.command, .control]))
        // InPage's Edit › Clear: deletes the selection without touching the clipboard (the Delete key does the same).
        edit.addItem(item(String(localized: "Delete"), #selector(NSText.delete(_:))))
        edit.addItem(item(String(localized: "Select All"), #selector(NSText.selectAll(_:)), "a"))
        edit.addItem(.separator())
        // InPage: Edit › Lock/Unlock Objects (Ctrl+U); ⌘L as in Mac page-layout apps (⌘U is Underline).
        edit.addItem(item(String(localized: "Duplicate…"), #selector(PagesView.showDuplicateDialog(_:)), "d"))
        // InPage: Edit › Send To Back, Bring To Front, Top Most, with no shortcut; ours are the Mac's usual ones.
        edit.addItem(item(String(localized: "Send to Back"), #selector(PagesView.sendObjectsToBack(_:)), "b", [.command, .option, .shift]))
        edit.addItem(item(String(localized: "Bring to Front"), #selector(PagesView.bringObjectsToFront(_:)), "f", [.command, .option, .shift]))
        edit.addItem(item(String(localized: "Top Most"), #selector(PagesView.toggleTopMost(_:))))
        // InPage: Utilities › Group (Ctrl+Alt+G) / Ungroup (Ctrl+Alt+U); here with the other object commands, on
        // Control-Command (Option-Command-G is Go to Page).
        edit.addItem(item(String(localized: "Group"), #selector(PagesView.groupObjects(_:)), "g", [.command, .control]))
        edit.addItem(item(String(localized: "Ungroup"), #selector(PagesView.ungroupObjects(_:)), "u", [.command, .control]))
        edit.addItem(item(String(localized: "Lock Objects"), #selector(PagesView.toggleObjectLock(_:)), "l"))
        // InPage: Edit › Lock Guides.
        edit.addItem(item(String(localized: "Lock Guides"), #selector(PagesView.toggleLockGuides(_:))))
        edit.addItem(.separator())
        // Find and Replace.
        let find = NSMenu(title: String(localized: "Find"))
        find.addItem(item(String(localized: "Find and Replace…"), #selector(AppDelegate.showFindReplace(_:)), "f"))
        find.addItem(item(String(localized: "Find Next"), #selector(AppDelegate.findNextMatch(_:)), "g"))
        find.addItem(item(String(localized: "Find Previous"), #selector(AppDelegate.findPreviousMatch(_:)), "g", [.command, .shift]))
        find.addItem(item(String(localized: "Use Selection for Find"), #selector(AppDelegate.useSelectionForFind(_:)), "e"))
        // InPage: Edit › Quranic Search (Ctrl+Q; ⌘Q quits on a Mac).
        find.addItem(.separator())
        find.addItem(item(String(localized: "Quranic Search…"), #selector(AppDelegate.showQuranicSearch(_:))))
        let findItem = NSMenuItem(title: String(localized: "Find"), action: nil, keyEquivalent: "")
        findItem.submenu = find
        edit.addItem(findItem)
        // InPage: Utilities › Spelling (Ctrl+L) and Edit › Preferences › Spelling.
        let spelling = NSMenu(title: String(localized: "Spelling"))
        spelling.addItem(item(String(localized: "Check Spelling…"), #selector(PagesView.showSpelling(_:)), ":"))
        spelling.addItem(item(String(localized: "Check Spelling While Typing"), #selector(PagesView.toggleSpellAsYouType(_:))))
        spelling.addItem(.separator())
        // InPage: Format › Correct Word… and Application Preferences › Auto Suggestion.
        spelling.addItem(item(String(localized: "Correct Word"), #selector(PagesView.correctWord(_:))))
        spelling.addItem(item(String(localized: "Complete Word"), #selector(PagesView.complete(_:)), "\u{1b}", [.option]))
        spelling.addItem(item(String(localized: "Suggest Words While Typing"), #selector(PagesView.toggleAutoSuggestion(_:))))
        let spellingItem = NSMenuItem(title: String(localized: "Spelling"), action: nil, keyEquivalent: "")
        spellingItem.submenu = spelling
        edit.addItem(spellingItem)
        // InPage: Utilities › Word Count.
        edit.addItem(item(String(localized: "Word Count…"), #selector(PagesView.showWordCount(_:))))
        // Typing language.
        let language = NSMenu(title: String(localized: "Language"))
        language.delegate = LanguageMenuDelegate.shared
        language.addItem(item(String(localized: "Toggle Language"), #selector(AppDelegate.toggleLanguage(_:)), " ", [.control, .shift]))
        language.addItem(.separator())
        for l in EntryLanguage.allCases {
            let i = item(l.title, #selector(AppDelegate.chooseLanguage(_:)))
            i.tag = l.rawValue
            language.addItem(i)
        }
        let languageItem = NSMenuItem(title: String(localized: "Language"), action: nil, keyEquivalent: "")
        languageItem.submenu = language
        edit.addItem(languageItem)
        edit.addItem(.separator())
        edit.addItem(item(String(localized: "Delete Page…"), #selector(DocumentWindowController.showDeletePages(_:)),
                          String(UnicodeScalar(NSBackspaceCharacter)!), [.command, .option]))
        // InPage: Edit › Story Editor (F2) toggles between the story's text and the pages.
        edit.addItem(item(String(localized: "Story Editor"), #selector(DocumentWindowController.toggleStoryEditor(_:)), String(UnicodeScalar(NSF2FunctionKey)!), []))
        edit.addItem(item(String(localized: "Start Prompting"), #selector(DocumentWindowController.togglePrompting(_:))))
        add(edit, to: main)

        let insert = NSMenu(title: String(localized: "Insert"))
        insert.addItem(item(String(localized: "Page…"), #selector(DocumentWindowController.showInsertPages(_:)), "p", [.command, .option]))
        insert.addItem(item(String(localized: "Page Number"), #selector(PagesView.insertPageNumber(_:))))
        insert.addItem(item(String(localized: "Date & Time…"), #selector(PagesView.insertDateTime(_:))))
        // InPage: Insert › Table… (Text To Table… over a selection, Table To Text… inside a table).
        insert.addItem(item(String(localized: "Table…"), #selector(PagesView.showTable(_:))))
        // InPage: Insert › Split Table (Split Selection over merged cells).
        insert.addItem(item(String(localized: "Split Table"), #selector(PagesView.splitTable(_:))))
        // InPage Professional: Insert › Index Entry… and Utilities › Generate Index, Auto Index…, Table of
        // Contents; there is no Utilities menu here, so they follow Index Entry.
        insert.addItem(.separator())
        // InPage: Ctrl+Alt+I Index Entry, Ctrl+Alt+0 Table of Contents.
        insert.addItem(item(String(localized: "Index Entry…"), #selector(PagesView.showIndexEntry(_:)), "i", [.command, .control]))
        insert.addItem(item(String(localized: "Generate Index"), #selector(PagesView.generateIndex(_:))))
        insert.addItem(item(String(localized: "Auto Index…"), #selector(PagesView.showAutoIndex(_:))))
        insert.addItem(item(String(localized: "Table of Contents"), #selector(PagesView.generateContents(_:)), "0", [.command, .control]))
        insert.addItem(.separator())
        // InPage: Insert › Object Lock….
        insert.addItem(item(String(localized: "Object Lock…"), #selector(PagesView.showObjectLock(_:))))
        // InPage Professional: the Hyperlink and Bookmark dialogs.
        insert.addItem(item(String(localized: "Hyperlink…"), #selector(PagesView.showHyperlink(_:)), "k"))
        insert.addItem(item(String(localized: "Bookmark…"), #selector(PagesView.showBookmark(_:))))
        insert.addItem(item(String(localized: "Open Hyperlink"), #selector(PagesView.openHyperlink(_:))))
        // InPage 4.1: a library of Islamic clip art (ours is our own art).
        insert.addItem(item(String(localized: "Clip Art…"), #selector(PagesView.showClipArt(_:))))
        // InPage: Utilities › Symbols (Ctrl+.); ⌘. is the Mac's Cancel, so Control-Command-period.
        insert.addItem(item(String(localized: "Symbols…"), #selector(PagesView.showSymbols(_:)), ".", [.command, .control]))
        add(insert, to: main)

        let format = NSMenu(title: String(localized: "Format"))
        format.addItem(item(String(localized: "Character…"), #selector(PagesView.showCharacterDialog(_:)), "t"))
        format.addItem(item(String(localized: "Paragraph…"), #selector(PagesView.showParagraphDialog(_:)), "t", [.command, .option]))
        format.addItem(item(String(localized: "Style Sheets…"), #selector(PagesView.showStyleSheets(_:)), "t", [.command, .shift]))
        format.addItem(item(String(localized: "Character Style Sheets…"), #selector(PagesView.showCharStyleSheets(_:)), "t", [.command, .option, .shift]))
        format.addItem(item(String(localized: "Tabs"), #selector(PagesView.toggleTabMode(_:)), "t", [.command, .control]))
        format.addItem(item(String(localized: "Tab Stops…"), #selector(PagesView.showTabsDialog(_:)), "", []))
        format.addItem(item(String(localized: "Borders…"), #selector(PagesView.showBordersDialog(_:))))
        // InPage: Format › Hyphenation….
        format.addItem(item(String(localized: "Hyphenation…"), #selector(PagesView.showHyphenationDialog(_:))))
        // InPage: Format › Sort Text….
        format.addItem(item(String(localized: "Sort Text…"), #selector(PagesView.showSortText(_:))))
        // InPage: Format › Guides (or Left / Right Page Guides in facing pages).
        format.addItem(item(String(localized: "Guides…"), #selector(PagesView.showFormatGuides(_:))))
        // InPage: Format › Table Format (Ctrl+Alt+F; Option-Command-F here) and Table Layout….
        format.addItem(item(String(localized: "Table Format…"), #selector(PagesView.showTableFormat(_:)), "f", [.command, .option]))
        format.addItem(item(String(localized: "Table Layout…"), #selector(PagesView.showTableLayout(_:))))
        format.addItem(item(String(localized: "Define Colours…"), #selector(PagesView.showDefineColours(_:))))
        let bullets = item(String(localized: "Bullets…"), #selector(PagesView.showBulletsDialog(_:)), "b", [.command, .option])
        let numbers = item(String(localized: "Numbering…"), #selector(PagesView.showBulletsDialog(_:)), "n", [.command, .option])
        numbers.tag = 1
        format.addItem(bullets); format.addItem(numbers)
        for (i, title) in [String(localized: "Bulleted List"), String(localized: "Numbered List"),
                           String(localized: "Multi-level List")].enumerated() {
            let t = item(title, #selector(PagesView.toggleList(_:)))
            t.tag = i
            format.addItem(t)
        }
        format.addItem(item(String(localized: "Increase List Level"), #selector(PagesView.increaseListLevel(_:)), "]", [.command, .control]))
        format.addItem(item(String(localized: "Decrease List Level"), #selector(PagesView.decreaseListLevel(_:)), "[", [.command, .control]))
        let styles = NSMenu(title: String(localized: "Style"))
        styles.addItem(item(String(localized: "Redefine Style from Selection…"), #selector(PagesView.redefineStyleFromSelection(_:))))
        styles.addItem(item(String(localized: "Clear Local Formatting"), #selector(PagesView.clearLocalFormatting(_:))))
        styles.addItem(.separator())
        styles.delegate = StyleMenuDelegate.shared
        let stylesItem = NSMenuItem(title: styles.title, action: nil, keyEquivalent: "")
        stylesItem.submenu = styles
        format.addItem(stylesItem)
        let charStyles = NSMenu(title: String(localized: "Character Style"))
        charStyles.delegate = CharStyleMenuDelegate.shared
        let charStylesItem = NSMenuItem(title: charStyles.title, action: nil, keyEquivalent: "")
        charStylesItem.submenu = charStyles
        format.addItem(charStylesItem)
        format.addItem(.separator())
        format.addItem(item(String(localized: "Bold"), #selector(PagesView.toggleBold(_:)), "b"))
        format.addItem(item(String(localized: "Italic"), #selector(PagesView.toggleItalic(_:)), "i"))
        format.addItem(item(String(localized: "Underline"), #selector(PagesView.toggleUnderline(_:)), "u"))
        format.addItem(item(String(localized: "Outline"), #selector(PagesView.toggleOutline(_:))))
        format.addItem(item(String(localized: "Keep Characters Together"), #selector(PagesView.keepCharactersTogether(_:))))
        format.addItem(.separator())
        format.addItem(item(String(localized: "Bigger"), #selector(PagesView.biggerText(_:)), ">", [.command, .shift]))
        format.addItem(item(String(localized: "Smaller"), #selector(PagesView.smallerText(_:)), "<", [.command, .shift]))
        format.addItem(item(String(localized: "Tighten Spacing"), #selector(PagesView.tighterSpacing(_:)), "[", [.command, .option]))
        format.addItem(item(String(localized: "Loosen Spacing"), #selector(PagesView.looserSpacing(_:)), "]", [.command, .option]))
        // InPage: Ctrl+Shift+F7 / F8 scaling, Ctrl+F7 / F8 baseline shift, Ctrl+Shift+F5 / F6 line height.
        format.addItem(item(String(localized: "Narrower"), #selector(PagesView.narrowerText(_:)), "[", [.command, .option, .control]))
        format.addItem(item(String(localized: "Wider"), #selector(PagesView.widerText(_:)), "]", [.command, .option, .control]))
        format.addItem(item(String(localized: "Raise Baseline"), #selector(PagesView.raiseBaseline(_:)),
                            String(UnicodeScalar(NSUpArrowFunctionKey)!), [.command, .option, .control]))
        format.addItem(item(String(localized: "Lower Baseline"), #selector(PagesView.lowerBaseline(_:)),
                            String(UnicodeScalar(NSDownArrowFunctionKey)!), [.command, .option, .control]))
        format.addItem(item(String(localized: "Decrease Line Height"), #selector(PagesView.tighterLeading(_:)), "-", [.command, .option, .control]))
        format.addItem(item(String(localized: "Increase Line Height"), #selector(PagesView.looserLeading(_:)), "=", [.command, .option, .control]))
        let shapes = NSMenu(title: String(localized: "Number Shapes"))
        for (i, t) in [String(localized: "Urdu"), String(localized: "Arabic"), String(localized: "Persian"), String(localized: "English")].enumerated() {
            let it = item(t, #selector(PagesView.setNumberShapes(_:))); it.tag = i; shapes.addItem(it)
        }
        let shapesItem = NSMenuItem(title: shapes.title, action: nil, keyEquivalent: ""); shapesItem.submenu = shapes
        format.addItem(shapesItem)
        format.addItem(.separator())
        let aligns: [(String, Int, String, NSEvent.ModifierFlags)] = [
            ("Align Left", 0, "{", [.command, .shift]), ("Align Centre", 2, "|", [.command, .shift]),
            ("Align Right", 1, "}", [.command, .shift]), ("Justify", 3, "j", [.command, .option]),
            ("Justify All Lines", 4, "j", [.command, .option, .control]),
        ]
        for (title, tag, key, mods) in aligns {
            let i = item(String(localized: String.LocalizationValue(title)), #selector(PagesView.alignParagraph(_:)), key, mods)
            i.tag = tag
            format.addItem(i)
        }
        // InPage's Typographic Preferences › Auto Kashida (a document setting): justified non-Nastaliq text
        // stretches with kashidas.
        format.addItem(item(String(localized: "Auto Kashida"), #selector(DocumentWindowController.toggleAutoKashida(_:))))
        // InPage: Edit › Preferences › Typographic… (F11); a document setting, so here with the other formatting.
        format.addItem(item(String(localized: "Typographic Preferences…"),
                            #selector(DocumentWindowController.showTypographicPreferences(_:)),
                            String(UnicodeScalar(NSF11FunctionKey)!), []))
        // InPage: Edit › Preferences › Document… (Ctrl+F11): units, guides, page numbers, pasteboard, rulers, view %.
        format.addItem(item(String(localized: "Document Preferences…"),
                            #selector(DocumentWindowController.showDocumentPreferences(_:)),
                            String(UnicodeScalar(NSF11FunctionKey)!), [.control]))
        // InPage: Format › Document…: page size, margins, column guides of the open document.
        format.addItem(item(String(localized: "Document…"), #selector(DocumentWindowController.showDocumentSetup(_:))))
        format.addItem(item(String(localized: "Master Page Objects…"), #selector(DocumentWindowController.showMasterObjects(_:))))
        // InPage: Format › Object… (or a double-click), Element › Runaround… and Inset…: the picked objects.
        format.addItem(item(String(localized: "Object…"), #selector(PagesView.showObjectDialog(_:)), "o", [.command, .shift]))
        format.addItem(item(String(localized: "Runaround…"), #selector(PagesView.showRunaroundDialog(_:))))
        format.addItem(item(String(localized: "Inset…"), #selector(PagesView.showInsetDialog(_:))))
        // InPage: Format › Text Wrap, a check mark for the current text chain.
        format.addItem(item(String(localized: "Text Wrap"), #selector(PagesView.toggleTextWrap(_:))))
        format.addItem(.separator())
        let rtl = item(String(localized: "Right to Left"), #selector(PagesView.setParagraphDirection(_:))); rtl.tag = 1
        let ltr = item(String(localized: "Left to Right"), #selector(PagesView.setParagraphDirection(_:))); ltr.tag = 0
        format.addItem(rtl); format.addItem(ltr)
        add(format, to: main)

        // InPage's tool strip, as a menu: Shift+F2 arrow, Shift+F3 I-beam (InPage's keys).
        let tools = NSMenu(title: String(localized: "Tools"))
        tools.addItem(item(String(localized: "Arrow"), #selector(PagesView.chooseArrowTool(_:))))
        tools.addItem(item(String(localized: "Text (I-Beam)"), #selector(PagesView.chooseTextTool(_:))))
        tools.addItem(item(String(localized: "Rotation"), #selector(PagesView.chooseRotationTool(_:))))
        // InPage's tool keys (help, Short Cuts › Tool Selection): Shift+F2 text box … Shift+F12 line; Shift+F4 links
        // text boxes. Unlinking, the arrow, the I-beam and the newer shapes have none.
        for (title, t, key) in [("Link Text Boxes", PageTool.link, NSF4FunctionKey), ("Unlink Text Boxes", .unlink, 0)] {
            let i = item(String(localized: String.LocalizationValue(title)), #selector(PagesView.chooseLinkTool(_:)),
                         key == 0 ? "" : String(UnicodeScalar(key)!), key == 0 ? [] : [.shift])
            i.tag = t.rawValue
            tools.addItem(i)
        }
        tools.addItem(.separator())
        let drawing: [(String, PageTool, Int)] = [
            ("Text Box", .textBox, NSF2FunctionKey), ("Title Text Box", .titleBox, NSF3FunctionKey),
            ("Rectangular Picture Box", .pictureBox, NSF5FunctionKey), ("Elliptical Picture Box", .ellipsePictureBox, NSF6FunctionKey),
            ("Rounded Picture Box", .roundPictureBox, NSF7FunctionKey), ("Rectangle", .rectangle, NSF9FunctionKey),
            ("Ellipse", .ellipse, NSF10FunctionKey), ("Rounded Rectangle", .roundRectangle, NSF11FunctionKey),
            ("Line", .line, NSF12FunctionKey), ("Polygon", .polygon, 0), ("Bezier Polygon", .bezier, 0), ("Freehand", .freehand, 0),
        ]
        for (title, t, key) in drawing {
            let i = item(String(localized: String.LocalizationValue(title)), #selector(PagesView.chooseDrawingTool(_:)),
                         key == 0 ? "" : String(UnicodeScalar(key)!), key == 0 ? [] : [.shift])
            i.tag = t.rawValue
            tools.addItem(i)
        }
        add(tools, to: main)

        let view = NSMenu(title: String(localized: "View"))
        view.addItem(item(String(localized: "Zoom In"), #selector(DocumentWindowController.zoomIn(_:)), "+"))
        view.addItem(item(String(localized: "Zoom Out"), #selector(DocumentWindowController.zoomOut(_:)), "-"))
        view.addItem(item(String(localized: "Actual Size"), #selector(DocumentWindowController.actualSize(_:)), "0"))
        view.addItem(item(String(localized: "Fit Width"), #selector(DocumentWindowController.fitWidth(_:)), "9"))
        view.addItem(item(String(localized: "Fit in Window"), #selector(DocumentWindowController.fitPage(_:)), "8"))
        // InPage's View › 50% (F6) and 200% (F8).
        view.addItem(item("50%", #selector(DocumentWindowController.zoom50(_:)), String(UnicodeScalar(NSF6FunctionKey)!), []))
        view.addItem(item("200%", #selector(DocumentWindowController.zoom200(_:)), String(UnicodeScalar(NSF8FunctionKey)!), []))
        view.addItem(.separator())
        view.addItem(item(String(localized: "Master Page"), #selector(DocumentWindowController.toggleMasterPage(_:)), "\r", [.option]))
        view.addItem(item(String(localized: "Facing Pages"), #selector(DocumentWindowController.toggleFacingPages(_:))))
        view.addItem(item(String(localized: "Hide Guides"), #selector(DocumentWindowController.toggleGuides(_:)), ";"))
        // InPage: View › Hide/Show Rulers.
        view.addItem(item(String(localized: "Hide Rulers"), #selector(DocumentWindowController.toggleRulers(_:)), "r", [.command, .control]))
        // InPage: View › Show/Hide Index Entries.
        view.addItem(item(String(localized: "Show Index Entries"), #selector(PagesView.toggleIndexEntries(_:))))
        // InPage: View › Show/Hide Invisibles.
        view.addItem(item(String(localized: "Show Invisibles"), #selector(PagesView.toggleInvisibles(_:))))
        // InPage: View › Snap To Guides (F9): moved objects snap to the margin and column guides.
        view.addItem(item(String(localized: "Snap to Guides"), #selector(PagesView.toggleSnapToGuides(_:)),
                          String(UnicodeScalar(NSF9FunctionKey)!), []))
        // InPage: View › Hide/Show Tools, and the status bar (the toolbar).
        view.addItem(item(String(localized: "Hide Tools"), #selector(DocumentWindowController.toggleToolStrip(_:))))
        view.addItem(item(String(localized: "Hide Toolbar"), #selector(NSWindow.toggleToolbarShown(_:)), "t", [.command, .option, .control]))
        view.addItem(item(String(localized: "Hide Formatting Bar"), #selector(DocumentWindowController.toggleFormatBar(_:)), "r", [.command, .option]))
        view.addItem(.separator())
        view.addItem(item(String(localized: "Next Page"), #selector(DocumentWindowController.nextPage(_:)), String(UnicodeScalar(NSPageDownFunctionKey)!), []))
        view.addItem(item(String(localized: "Previous Page"), #selector(DocumentWindowController.previousPage(_:)), String(UnicodeScalar(NSPageUpFunctionKey)!), []))
        view.addItem(item(String(localized: "First Page"), #selector(DocumentWindowController.firstPage(_:)), String(UnicodeScalar(NSHomeFunctionKey)!), [.option]))
        view.addItem(item(String(localized: "Last Page"), #selector(DocumentWindowController.lastPage(_:)), String(UnicodeScalar(NSEndFunctionKey)!), [.option]))
        view.addItem(item(String(localized: "Go to Page…"), #selector(DocumentWindowController.focusPageScroller(_:)), "g", [.command, .option]))
        view.addItem(.separator())
        view.addItem(item(String(localized: "Enter Full Screen"), #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control]))
        add(view, to: main)

        let window = NSMenu(title: String(localized: "Window"))
        window.addItem(item(String(localized: "Minimize"), #selector(NSWindow.performMiniaturize(_:)), "m"))
        window.addItem(item(String(localized: "Zoom"), #selector(NSWindow.performZoom(_:))))
        window.addItem(.separator())
        // InPage: Window › Cascade, Tile, Close All and Ribbon (F12).
        window.addItem(item(String(localized: "Cascade"), #selector(AppDelegate.cascadeWindows(_:))))
        window.addItem(item(String(localized: "Tile"), #selector(AppDelegate.tileWindows(_:))))
        window.addItem(item(String(localized: "Close All"), #selector(AppDelegate.closeAllDocuments(_:)), "w", [.command, .option]))
        window.addItem(.separator())
        window.addItem(item(String(localized: "Ribbon"), #selector(DocumentWindowController.focusRibbon(_:)), String(UnicodeScalar(NSF12FunctionKey)!), []))
        // InPage: Window › View (Ctrl+F12) puts the keyboard in the status bar's view field.
        window.addItem(item(String(localized: "View Percentage"), #selector(DocumentWindowController.focusZoomField(_:)), String(UnicodeScalar(NSF12FunctionKey)!), [.control]))
        window.addItem(item(String(localized: "On-Screen Keyboard"), #selector(AppDelegate.toggleOnScreenKeyboard(_:)), "k", [.command, .option]))
        window.addItem(.separator())
        window.addItem(item(String(localized: "Bring All to Front"), #selector(NSApplication.arrangeInFront(_:))))
        add(window, to: main)
        NSApp.windowsMenu = window

        let help = NSMenu(title: String(localized: "Help"))
        // InPage: Help › Index (F1), Short Cuts…, How To pages, Sample, Feedback….
        help.addItem(item(String(localized: "\(name) Help"), #selector(AppDelegate.showHelpPages(_:)), "?"))
        help.addItem(item(String(localized: "How To…"), #selector(AppDelegate.showHowTo(_:))))
        help.addItem(item(String(localized: "Keyboard Shortcuts"), #selector(AppDelegate.showShortcuts(_:)), "/", [.command, .option]))
        help.addItem(.separator())
        help.addItem(item(String(localized: "Sample Document"), #selector(AppDelegate.openSampleDocument(_:))))
        help.addItem(item(String(localized: "Install InPage Keyboards…"), #selector(AppDelegate.installKeyboards(_:))))
        help.addItem(.separator())
        help.addItem(item(String(localized: "Send Feedback…"), #selector(AppDelegate.sendFeedback(_:))))
        add(help, to: main)
        NSApp.helpMenu = help
        return main
    }

    static func add(_ menu: NSMenu, to main: NSMenu) {
        let i = NSMenuItem(title: menu.title, action: nil, keyEquivalent: "")
        i.submenu = menu
        main.addItem(i)
    }
}

let delegate = AppDelegate()
let app = NSApplication.shared
// The first document controller made becomes the shared one: ours adds the Open panel's preview.
_ = AppDocumentController()
app.delegate = delegate
app.setActivationPolicy(.regular)
_ = NSDocumentController.shared
app.run()
