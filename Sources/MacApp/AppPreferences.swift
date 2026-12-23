import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Application Preferences: settings for the app as a whole, kept in the user defaults (InPage keeps them in
/// INPAGE.INI). Each feature adds its own settings here as it is built.
@MainActor enum AppPreferences {
    private static var d: UserDefaults { .standard }

    // MARK: Saving

    /// Previous versions kept on each save, as .B01, .B02… (0 = none).
    static var backupVersions: Int {
        get { max(0, min(99, d.integer(forKey: "BackupVersions"))) }
        set { d.set(max(0, min(99, newValue)), forKey: "BackupVersions") }
    }
    static var autoSave: Bool {
        get { d.bool(forKey: "AutoSave") }
        set { d.set(newValue, forKey: "AutoSave"); AutoSaver.shared.restart() }
    }
    /// Minutes between automatic saves (1–120; 10 when unset).
    static var autoSaveMinutes: Int {
        get { let m = d.integer(forKey: "AutoSaveMinutes"); return m == 0 ? 10 : max(1, min(120, m)) }
        set { d.set(max(1, min(120, newValue)), forKey: "AutoSaveMinutes"); AutoSaver.shared.restart() }
    }
    /// The folder automatic saves go to.
    static var autoSaveFolder: URL {
        get {
            if let p = d.string(forKey: "AutoSaveFolder"), !p.isEmpty { return URL(fileURLWithPath: p, isDirectory: true) }
            let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            return support.appendingPathComponent(AppInfo.name).appendingPathComponent("AutoSave", isDirectory: true)
        }
        set { d.set(newValue.path, forKey: "AutoSaveFolder") }
    }

    // MARK: Dropping files

    /// Text files dropped on a document go into its text (InPage: Drag Drop of Text). On unless turned off.
    static var dropTextFiles: Bool {
        get { d.object(forKey: "DropTextFiles") as? Bool ?? true }
        set { d.set(newValue, forKey: "DropTextFiles") }
    }

    static func restoreDefaults() {
        for k in ["BackupVersions", "AutoSave", "AutoSaveMinutes", "AutoSaveFolder", "OCREngine", "OCRLanguage", "OCRDataFolder",
                  "DropTextFiles", "CommandLog", "CommandLogFile", "UrduKeyboard", "EnableSindhi",
                  "StoryFontSize", "StoryPrintFontSize", "StoryPrintFooter", "PromptingSpeed",
                  "ArrowKeyStep", "ArrowKeySmallStep", "SpellIgnoreUppercase", "SpellIgnoreNumbers", "SpellBritish",
                  "SpellLanguages", "SpellAsYouType", "AutoSuggestion", "ExtraFontsFolder"] {
            d.removeObject(forKey: k)
        }
        AutoSaver.shared.restart()
        CommandLog.start()
        Spelling.options = Spelling.options
        ViewSettings.restoreDefaults()
        ExtraFonts.register()
    }
}

/// Backup versions: before a save replaces a file, the previous file is copied to the first free name.B01
/// … name.Bnn; when all are taken, the oldest of them is replaced (InPage's rule).
@MainActor enum Backups {
    static func backupURL(_ url: URL, _ k: Int) -> URL {
        url.deletingPathExtension().appendingPathExtension(String(format: "B%02d", k))
    }

    /// The slot the next backup of `url` goes to, given how many are kept.
    static func nextSlot(for url: URL, keeping n: Int) -> URL? {
        guard n > 0 else { return nil }
        let fm = FileManager.default
        var oldest: (URL, Date)?
        for k in 1...n {
            let b = backupURL(url, k)
            guard let attrs = try? fm.attributesOfItem(atPath: b.path) else { return b }
            let date = attrs[.modificationDate] as? Date ?? .distantPast
            if oldest == nil || date < oldest!.1 { oldest = (b, date) }
        }
        return oldest?.0
    }

    /// Copies the file about to be replaced; throws when the copy fails (the save itself still goes ahead).
    static func keep(_ url: URL) throws {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path), let slot = nextSlot(for: url, keeping: AppPreferences.backupVersions)
        else { return }
        if fm.fileExists(atPath: slot.path) { try fm.removeItem(at: slot) }
        try fm.copyItem(at: url, to: slot)
        // The copy keeps the original's date; the slot's date must say when it became a backup.
        try? fm.setAttributes([.modificationDate: Date()], ofItemAtPath: slot.path)
    }
}

/// Auto save: every N minutes, each document with unsaved changes is written as a copy into the auto-save
/// folder (the documents themselves are untouched). Named after the document; untitled ones by their
/// Untitled-N name.
@MainActor final class AutoSaver {
    static let shared = AutoSaver()
    private var timer: Timer?

    func restart() {
        timer?.invalidate()
        timer = nil
        guard AppPreferences.autoSave else { return }
        let seconds = UserDefaults.standard.double(forKey: "DebugAutoSaveSeconds")
        let interval = seconds > 0 ? seconds : Double(AppPreferences.autoSaveMinutes) * 60
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { _ in
            MainActor.assumeIsolated { AutoSaver.shared.saveAll() }
        }
    }

    func saveAll() {
        let folder = AppPreferences.autoSaveFolder
        let docs = NSDocumentController.shared.documents.compactMap { $0 as? InpDocument }.filter(\.isDocumentEdited)
        guard !docs.isEmpty else { return }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for doc in docs {
                let base = ((doc.displayName ?? "Untitled") as NSString).deletingPathExtension
                let url = folder.appendingPathComponent(base).appendingPathExtension("inp")
                try doc.data(ofType: UTType.inpage.identifier).write(to: url, options: .atomic)
                NSLog("autosave: %@", url.path)
            }
        } catch {
            NSLog("autosave failed: %@", error.localizedDescription)
        }
    }
}

/// The Preferences window (⌘).
struct PreferencesView: View {
    @State private var backups = AppPreferences.backupVersions
    @State private var autoSave = AppPreferences.autoSave
    @State private var minutes = AppPreferences.autoSaveMinutes
    @State private var folder = AppPreferences.autoSaveFolder
    @State private var dropText = AppPreferences.dropTextFiles
    @State private var storySize = StoryEditorSettings.fontSize
    @State private var storyPrintSize = StoryEditorSettings.printFontSize
    @State private var storyFooter = StoryEditorSettings.printFooter
    @State private var promptSpeed = StoryEditorSettings.promptingSpeed
    @State private var keyboard = EntryLanguage.keyboardName
    @State private var sindhi = EntryLanguage.sindhiEnabled
    @State private var logOn = CommandLog.isOn
    @State private var logFile = CommandLog.file
    @State private var ocrEngine = TextRecognition.engine
    @State private var ocrLanguage = TextRecognition.language
    @State private var ocrFolder = TextRecognition.dataFolder
    @State private var arrowStep = ArrowKeySteps.normal
    @State private var arrowSmall = ArrowKeySteps.small
    @State private var spellingID = UUID()
    @State private var viewID = UUID()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                GroupBox("Saving") {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 6) {
                            Text("Keep")
                            TextField("", value: $backups, format: .number).frame(width: 44).labelsHidden()
                            Stepper("", value: $backups, in: 0...99).labelsHidden()
                            Text("previous versions of each document when saving (.B01, .B02 …)")
                        }
                        Toggle("Save a copy of changed documents automatically", isOn: $autoSave)
                        HStack(spacing: 6) {
                            Text("Every")
                            TextField("", value: $minutes, format: .number).frame(width: 44).labelsHidden()
                            Stepper("", value: $minutes, in: 1...120).labelsHidden()
                            Text("minutes, into:")
                            Text(folder.path).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Button("Choose…") { chooseFolder() }
                        }
                        .padding(.leading, 20)
                        .disabled(!autoSave)
                        Text("Automatic saves are copies named after each document; your documents are only saved when you choose Save.")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                GroupBox("Keyboard") {
                    VStack(alignment: .leading, spacing: 6) {
                        Picker("Urdu keyboard:", selection: $keyboard) {
                            ForEach(InPageKeyboard.builtIn.map(\.name).filter { $0 != "Sindhi" }, id: \.self) { Text($0).tag($0) }
                            if !UserKeyboards.saved.isEmpty {
                                Divider()
                                ForEach(UserKeyboards.saved.map(\.name), id: \.self) { Text($0).tag($0) }
                            }
                            Divider()
                            Text("The Mac’s own keyboard").tag(EntryLanguage.macKeyboard)
                        }
                        .onChange(of: keyboard) { _, v in EntryLanguage.keyboardName = v }
                        HStack {
                            Button("View…") { if let k = InPageKeyboard.named(keyboard) { KeyboardViewerWindow.show(k) } }
                                .disabled(InPageKeyboard.named(keyboard) == nil)
                            Button("View Sindhi…") { if let k = InPageKeyboard.named("Sindhi") { KeyboardViewerWindow.show(k) } }
                                .disabled(!sindhi)
                            Button("On-Screen Keyboard") { OnScreenKeyboardPanel.toggle() }
                        }
                        .fixedSize()
                        HStack {
                            Button("User Keyboards…") { UserKeyboardWindow.show() }
                            Button("Install in macOS…") { KeyboardInstallWindow.show() }
                        }
                        .fixedSize()
                        Toggle("Enable Sindhi (typed with InPage’s Sindhi keyboard)", isOn: $sindhi)
                            .onChange(of: sindhi) { _, v in EntryLanguage.sindhiEnabled = v }
                        Text("In Urdu, keys type with the chosen InPage keyboard whatever the Mac’s keyboard is; in English, with the Mac’s keyboard. Switch with Edit › Language or ⌃⇧Space.")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                GroupBox("Spelling") {
                    SpellingPreferencesView().id(spellingID)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                GroupBox("Story Editor") {
                    VStack(alignment: .leading, spacing: 6) {
                        Picker("Font size:", selection: $storySize) {
                            ForEach(StoryEditorSettings.sizes, id: \.self) { Text("\($0.formatted()) pt").tag($0) }
                        }
                        .frame(maxWidth: 240)
                        .onChange(of: storySize) { _, v in
                            UserDefaults.standard.set(v, forKey: "StoryFontSize")
                            StoryMode.settingsChanged()
                        }
                        Picker("Print font size:", selection: $storyPrintSize) {
                            ForEach(StoryEditorSettings.sizes, id: \.self) { Text("\($0.formatted()) pt").tag($0) }
                        }
                        .frame(maxWidth: 240)
                        .onChange(of: storyPrintSize) { _, v in UserDefaults.standard.set(v, forKey: "StoryPrintFontSize") }
                        Picker("Prompting speed:", selection: $promptSpeed) {
                            ForEach(0..<3) { Text(StoryEditorSettings.speedNames[$0]).tag($0) }
                        }
                        .pickerStyle(.segmented).frame(maxWidth: 320)
                        .onChange(of: promptSpeed) { _, v in UserDefaults.standard.set(v, forKey: "PromptingSpeed") }
                        Toggle("Print Footer (the title and page number on each page of Print Story)", isOn: $storyFooter)
                            .onChange(of: storyFooter) { _, v in UserDefaults.standard.set(v, forKey: "StoryPrintFooter") }
                        Text("The Story Editor (Edit › Story Editor, F2) shows a story’s text at this size, with Nastaliq in a Naskh font.")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                GroupBox("View") { ViewPreferencesView().id(viewID) }
                GroupBox("Arrow Keys Movement") {
                    VStack(alignment: .leading, spacing: 6) {
                        MeasureField(title: "Arrow keys move objects by", points: $arrowStep)
                            .onChange(of: arrowStep) { _, v in if v > 0 { UserDefaults.standard.set(v, forKey: "ArrowKeyStep") } }
                        MeasureField(title: "With Option held", points: $arrowSmall)
                            .onChange(of: arrowSmall) { _, v in if v > 0 { UserDefaults.standard.set(v, forKey: "ArrowKeySmallStep") } }
                        Text("With the Arrow tool (Tools › Arrow), the arrow keys move the picked objects.")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: 420, alignment: .leading)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                GroupBox("Dropping Files") {
                    VStack(alignment: .leading, spacing: 6) {
                        Toggle("Text files dropped on a document go into its text", isOn: $dropText)
                            .onChange(of: dropText) { _, v in AppPreferences.dropTextFiles = v }
                        Text("Dropped InPage documents always open in their own windows.")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                GroupBox("Fonts") { ExtraFontsView().id(viewID).padding(8).frame(maxWidth: .infinity, alignment: .leading) }
                GroupBox("Command Log") {
                    VStack(alignment: .leading, spacing: 6) {
                        Toggle("Keep a log of the commands used", isOn: $logOn)
                            .onChange(of: logOn) { _, v in CommandLog.isOn = v }
                        HStack(spacing: 6) {
                            Text("In:")
                            Text(logFile.path).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Button("Choose…") { chooseLogFile() }
                        }
                        .padding(.leading, 20)
                        .disabled(!logOn)
                        Text("Each menu command adds a line with the time, the Mac user, the document and the command. Useful on a shared Mac.")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                GroupBox("Text Recognition") {
                    VStack(alignment: .leading, spacing: 10) {
                        Picker("Read pictures with:", selection: $ocrEngine) {
                            Text("Automatic").tag(TextRecognition.Engine.automatic)
                            Text("macOS text recognition (Arabic script)").tag(TextRecognition.Engine.macOS)
                            Text("Tesseract").tag(TextRecognition.Engine.tesseract)
                        }
                        HStack(spacing: 6) {
                            Text("Tesseract language:")
                            TextField("urd", text: $ocrLanguage).frame(width: 90)
                            Text("data folder:")
                            Text(ocrFolder.isEmpty ? String(localized: "Tesseract's own") : ocrFolder).lineLimit(1)
                                .truncationMode(.middle).foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Button("Choose…") { chooseDataFolder() }
                        }
                        .disabled(ocrEngine == .macOS)
                        Text("Automatic uses Tesseract when it and its data for the language are installed, otherwise macOS. Neither reads Nastaliq well without a model trained on it.")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                HStack {
                    Spacer()
                    Button("Restore Defaults") {
                        AppPreferences.restoreDefaults()
                        backups = AppPreferences.backupVersions; autoSave = AppPreferences.autoSave
                        minutes = AppPreferences.autoSaveMinutes; folder = AppPreferences.autoSaveFolder
                        ocrEngine = TextRecognition.engine; ocrLanguage = TextRecognition.language; ocrFolder = TextRecognition.dataFolder
                        dropText = AppPreferences.dropTextFiles
                        logOn = CommandLog.isOn; logFile = CommandLog.file
                        keyboard = EntryLanguage.keyboardName; sindhi = EntryLanguage.sindhiEnabled
                        arrowStep = ArrowKeySteps.normal; arrowSmall = ArrowKeySteps.small
                        spellingID = UUID(); viewID = UUID()
                    }
                }
            }
            .padding(20)
        }
        .frame(minWidth: 560, idealWidth: 600, minHeight: 280, idealHeight: 640)
        .onChange(of: backups) { AppPreferences.backupVersions = backups }
        .onChange(of: autoSave) { AppPreferences.autoSave = autoSave }
        .onChange(of: minutes) { AppPreferences.autoSaveMinutes = minutes }
        .onChange(of: ocrEngine) { TextRecognition.engine = ocrEngine }
        .onChange(of: ocrLanguage) { TextRecognition.language = ocrLanguage }
    }

    private func chooseDataFolder() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.message = String(localized: "Choose the folder holding Tesseract's .traineddata files.")
        guard p.runModal() == .OK, let url = p.url else { return }
        TextRecognition.dataFolder = url.path
        ocrFolder = url.path
    }

    private func chooseLogFile() {
        let p = NSSavePanel()
        p.directoryURL = logFile.deletingLastPathComponent()
        p.nameFieldStringValue = logFile.lastPathComponent
        p.allowedContentTypes = [.log, .plainText]
        p.message = String(localized: "Commands are added to the end of this file.")
        guard p.runModal() == .OK, let url = p.url else { return }
        CommandLog.file = url
        logFile = url
    }

    private func chooseFolder() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.canCreateDirectories = true
        p.directoryURL = folder
        guard p.runModal() == .OK, let url = p.url else { return }
        AppPreferences.autoSaveFolder = url
        folder = url
    }
}

@MainActor enum PreferencesWindow {
    private(set) static var window: NSWindow?

    static func show() {
        if window == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: PreferencesView()))
            w.title = String(localized: "Preferences")
            w.styleMask = [.titled, .closable, .resizable]
            w.isReleasedWhenClosed = false
            // Start tall enough for most groups; on a small screen the rest scrolls.
            let room = (NSScreen.main?.visibleFrame.height ?? 800) - 80
            w.setContentSize(NSSize(width: 600, height: max(280, min(640, room))))
            w.center()
            window = w
        }
        window?.makeKeyAndOrderFront(nil)
    }
}
