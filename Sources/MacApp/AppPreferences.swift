import AppKit
import Composer
import SwiftUI
import UniformTypeIdentifiers

/// Application Preferences: settings for the app as a whole, kept in the user defaults (InPage keeps them in
/// INPAGE.INI). Each feature adds its own settings here as it is built.
@MainActor enum AppPreferences {
    private static var d: UserDefaults { .standard }

    // MARK: Saving

    /// Previous versions kept on each save, as .B01, .B02… (0–20, 1 when unset; InPage's Maintain N versions).
    static var backupVersions: Int {
        get { SavingRules.backups(stored: d.object(forKey: "BackupVersions") == nil ? nil : d.integer(forKey: "BackupVersions")) }
        set { d.set(SavingRules.backups(stored: newValue), forKey: "BackupVersions") }
    }
    static var autoSave: Bool {
        get { d.bool(forKey: "AutoSave") }
        set { d.set(newValue, forKey: "AutoSave"); AutoSaver.shared.restart() }
    }
    /// Minutes between automatic saves (1–60; 10 when unset).
    static var autoSaveMinutes: Int {
        get { SavingRules.autoSaveMinutes(stored: d.integer(forKey: "AutoSaveMinutes")) }
        set { d.set(SavingRules.autoSaveMinutes(stored: max(1, newValue)), forKey: "AutoSaveMinutes"); AutoSaver.shared.restart() }
    }
    /// Where previous versions go (InPage's AutoSave Path); nil: beside each document. The setting keeps its old
    /// key, so a folder chosen for the automatic copies of earlier versions becomes the backup folder.
    static var backupFolder: URL? {
        get {
            guard let p = d.string(forKey: "AutoSaveFolder"), !p.isEmpty else { return nil }
            return URL(fileURLWithPath: p, isDirectory: true)
        }
        set {
            if let newValue { d.set(newValue.path, forKey: "AutoSaveFolder") } else { d.removeObject(forKey: "AutoSaveFolder") }
        }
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
                  "ArrowKeyStep", "ArrowKeySmallStep", ArrowKeySteps.key, ArrowKeySteps.smallKey, "SpellIgnoreUppercase", "SpellIgnoreNumbers", "SpellBritish",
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

/// Backup versions with the saved settings (the rules are in Composer's BackupFiles).
@MainActor enum Backups {
    /// Copies the file about to be replaced; throws BackupFiles.Failure when the copy can't be made, and then the
    /// save must not go ahead.
    @discardableResult
    static func keep(_ url: URL) throws -> URL? {
        try BackupFiles.keep(url, keeping: AppPreferences.backupVersions, folder: AppPreferences.backupFolder)
    }
}

/// Auto save (InPage's): every N minutes, each open document with unsaved changes is saved in place, exactly as
/// File › Save does (previous versions included). Documents never saved under a name, read-only files and files
/// whose Save asks first are left alone, so a timer never brings up a panel. A run doesn't start while the last
/// one is still saving, and a failed save shows nothing.
@MainActor final class AutoSaver {
    static let shared = AutoSaver()
    private var timer: Timer?
    private var gate = AutoSavePlan.Gate()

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

    /// One run; `done` (for self-tests) is called when every save it started has finished.
    func saveAll(done: (() -> Void)? = nil) {
        guard gate.begin() else { NSLog("autosave: the last run is still saving; skipped"); return }
        var pending = 1
        let finish = { [weak self] in
            pending -= 1
            if pending == 0 { self?.gate.end(); done?() }
        }
        for doc in NSDocumentController.shared.documents.compactMap({ $0 as? InpDocument }) {
            let state = AutoSavePlan.Document(edited: doc.isDocumentEdited, hasFile: doc.fileURL != nil,
                                              readOnly: doc.isReadOnlyFile, asksFirst: doc.olderFormat == .keepName)
            let name = doc.displayName ?? ""
            switch AutoSavePlan.decide(state) {
            case .save:
                pending += 1
                doc.saveInPlaceForAutoSave { error in
                    if let error { NSLog("autosave: %@ not saved: %@", name, error.localizedDescription) }
                    else { NSLog("autosave: %@ saved", name) }
                    finish()
                }
            case .unchanged: break
            case .untitled: NSLog("autosave: %@ left alone (never saved)", name)
            case .readOnly: NSLog("autosave: %@ left alone (read-only)", name)
            case .asksFirst: NSLog("autosave: %@ left alone (its first Save asks)", name)
            }
        }
        finish()
    }
}

/// A Story Editor size: typed (1–1,024 pt, InPage 4.1's limit; Return applies it) or picked from the list.
struct StorySizeField: View {
    let title: LocalizedStringKey
    @Binding var size: Double
    @State private var typed: Double = 0

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 4) {
                TextField("", value: $typed, format: .number.precision(.fractionLength(0...2)))
                    .labelsHidden().frame(width: 60)
                    .onSubmit { typed = SizeList.clamped(typed); size = typed }
                SizeListMenu(size: size) { size = $0; typed = $0 }
                Text("pt").foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: 240, alignment: .leading)
        .onAppear { typed = size }
        .onChange(of: size) { _, v in typed = v }
    }
}

/// The Preferences window (⌘).
struct PreferencesView: View {
    @State private var backups = AppPreferences.backupVersions
    @State private var autoSave = AppPreferences.autoSave
    @State private var minutes = AppPreferences.autoSaveMinutes
    @State private var folder = AppPreferences.backupFolder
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
                            Stepper("", value: $backups, in: SavingRules.backupRange).labelsHidden()
                            Text("previous versions of each document when saving (.B01, .B02 …)")
                        }
                        HStack(spacing: 6) {
                            Text("in:")
                            Text(folder?.path ?? String(localized: "the document’s own folder")).lineLimit(1)
                                .truncationMode(.middle).foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Button("Choose…") { chooseFolder() }
                            Button("Beside the Document") { AppPreferences.backupFolder = nil; folder = nil }
                                .disabled(folder == nil)
                        }
                        .padding(.leading, 20)
                        .disabled(backups == 0)
                        Toggle("Save changed documents automatically", isOn: $autoSave)
                        HStack(spacing: 6) {
                            Text("Every")
                            TextField("", value: $minutes, format: .number).frame(width: 44).labelsHidden()
                            Stepper("", value: $minutes, in: SavingRules.autoSaveMinutesRange).labelsHidden()
                            Text("minutes")
                        }
                        .padding(.leading, 20)
                        .disabled(!autoSave)
                        Text("Automatic saving saves each changed document in its own file, as File › Save does, keeping its previous versions. Documents not yet saved under a name are left alone until you save them.")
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
                        StorySizeField(title: "Font size:", size: $storySize)
                            .onChange(of: storySize) { _, v in
                                UserDefaults.standard.set(v, forKey: "StoryFontSize")
                                StoryMode.settingsChanged()
                            }
                        StorySizeField(title: "Print font size:", size: $storyPrintSize)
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
                            .onChange(of: arrowStep) { _, v in if abs(v - ArrowKeySteps.normal) > 1e-9 { ArrowKeySteps.normal = v; arrowStep = ArrowKeySteps.normal } }
                        MeasureField(title: "With Option held", points: $arrowSmall)
                            .onChange(of: arrowSmall) { _, v in if abs(v - ArrowKeySteps.small) > 1e-9 { ArrowKeySteps.small = v; arrowSmall = ArrowKeySteps.small } }
                        Text("With the Arrow tool (Tools › Arrow), the arrow keys move the picked objects: 0 to 72 pt, 1 mm and 0.1 mm at first.")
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
                        minutes = AppPreferences.autoSaveMinutes; folder = AppPreferences.backupFolder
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
        p.message = String(localized: "Choose the folder that keeps the previous versions of your documents.")
        guard p.runModal() == .OK, let url = p.url else { return }
        AppPreferences.backupFolder = url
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
