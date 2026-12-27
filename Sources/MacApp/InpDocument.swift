import AppKit
import Composer
import InpFormat
import UniformTypeIdentifiers

extension UTType {
    /// InPage documents (.inp). Declared as an imported type in Info.plist.
    static let inpage = UTType(importedAs: "com.inpage.document", conformingTo: .data)
    /// InPage templates (.int): opened as untitled copies.
    static let inpageTemplate = UTType(importedAs: "com.inpage.template", conformingTo: .data)
    /// InPage documents with the .qps extension, which InPage's Open lists as "InPage File" in some editions.
    static let inpageQPS = UTType(importedAs: "com.inpage.qps", conformingTo: .data)
}

/// One open .inp file.
@objc(InpDocument)
final class InpDocument: NSDocument {
    private(set) var file: InpFile?
    private(set) var renderer: PageRenderer?
    /// View › Master Page: the windows show and edit the master pages instead of the document's pages.
    var showingMasters = false {
        didSet {
            guard showingMasters != oldValue, let f = file else { return }
            let cal = renderer?.calibration
            renderer = PageRenderer(file: f, masters: showingMasters)
            renderer?.calibration = cal
            // The caret goes to the first story shown.
            let start = showingMasters ? (f.main.masterTextStart ?? 0) : f.main.firstPageTextStart
            selection = start..<start
            for wc in windowControllers { (wc as? DocumentWindowController)?.documentChanged() }
        }
    }

    override class var autosavesInPlace: Bool { false }
    override class var readableTypes: [String] {
        [UTType.inpage.identifier, UTType.inpageTemplate.identifier, UTType.inpageQPS.identifier]
    }
    override class var writableTypes: [String] {
        [UTType.inpage.identifier, UTType.inpageTemplate.identifier, UTType.inpageQPS.identifier]
    }
    override class func isNativeType(_ type: String) -> Bool { readableTypes.contains(type) }

    /// Save As offers InPage Document and InPage Template; .qps only for a file that already is one.
    override func writableTypes(for saveOperation: NSDocument.SaveOperationType) -> [String] {
        let all = super.writableTypes(for: saveOperation)
        return fileType == UTType.inpageQPS.identifier ? all : all.filter { $0 != UTType.inpageQPS.identifier }
    }

    /// The name of the file being read, for the open errors.
    private var readingName = ""

    /// The Statistics page's history, and when the time now being counted began.
    var stats = DocumentStats()
    /// Save as ePub: the sheet's fields for a document not saved yet, and the last build's page numbers.
    var epubKept: EPubMetadata?
    var epubPageMap: [Int: Int] = [:]
    var statsSince = Date()

    override func read(from url: URL, ofType typeName: String) throws {
        readingName = url.lastPathComponent
        stats = DocumentStats.read(url)
        statsSince = Date()
        try super.read(from: url, ofType: typeName)
    }

    override func read(from data: Data, ofType typeName: String) throws {
        do {
            var f = try InpFile(bytes: [UInt8](data))
            if f.main.needsUpgrade {
                // A file from before compound files opens untitled, as in InPage.
                olderFormat = f.openedMainName.isEmpty ? .untitled : .keepName
                recomposedOnOpening = olderFormat
                learnedCalibration = Self.upgrade(&f)
            }
            // A template (.int) is an InPage file like any other; InPage opens it as an untitled copy, going by the
            // extension alone.
            if typeName == UTType.inpageTemplate.identifier { openedTemplate = true }
            file = f
            renderer = PageRenderer(file: f, masters: showingMasters)
            openingChecksDue = true
            if let learnedCalibration { renderer?.calibration = learnedCalibration }
            let start = f.main.firstPageTextStart
            selection = start..<start
        } catch let e as InpError {
            throw OpenErrors.error(for: e, name: readingName.isEmpty ? String(localized: "The document") : readingName)
        }
    }

    override func data(ofType typeName: String) throws -> Data {
        guard let file else { throw CocoaError(.fileWriteUnknown) }
        do {
            return Data(try file.bytes())
        } catch let e as InpError {
            throw NSError(domain: NSCocoaErrorDomain, code: NSFileWriteUnknownError,
                          userInfo: [NSLocalizedDescriptionKey: String(localized: "The document can't be saved."),
                                     NSLocalizedRecoverySuggestionErrorKey: e.description])
        }
    }

    /// A new, untitled document made by our own writer from the New Document dialog's choices.
    convenience init(newWith settings: NewDocumentSettings) throws {
        self.init()
        var f = NewDocument.make(settings, typography: Typography.saved)
        if let p = DocumentPreferences.saved { f.main.setDocumentPreferences(p) }
        StoryComposer.composeAll(&f.main)
        // InPage fills in the author from the login name.
        var info = f.documentInfo
        info[field: 1] = NSFullUserName()
        f.documentInfo = info
        file = f
        renderer = PageRenderer(file: f, masters: showingMasters)
        fileType = UTType.inpage.identifier
        untitledNumber = Self.takeUntitledNumber()
        // The caret starts in the page story (unit 0 is the master page's story).
        let start = f.main.firstPageTextStart
        selection = start..<start
    }

    /// A document recovered from a damaged file: untitled, laid out afresh (its stored lines may be damaged) and
    /// marked as changed. A file of InPage 1 or 2 is converted as on opening.
    convenience init(recovered f: InpFile, textOnly: Bool) {
        self.init()
        var f = f
        if f.main.needsUpgrade {
            learnedCalibration = Self.upgrade(&f)
        } else if !textOnly {
            StoryComposer.composeAll(&f.main)
        }
        file = f
        renderer = PageRenderer(file: f, masters: showingMasters)
        if let learnedCalibration { renderer?.calibration = learnedCalibration }
        fileType = UTType.inpage.identifier
        untitledNumber = Self.takeUntitledNumber()
        let start = f.main.firstPageTextStart
        selection = start..<start
        updateChangeCount(.changeDone)
    }

    /// An InPage 1 or 2 file is brought up to InPage 3 as InPage does on opening, so it edits like any other.
    /// InPage composes every story afresh; ours first learns the fonts' widths from the old lines. Returns the
    /// calibration used.
    static func upgrade(_ f: inout InpFile) -> Calibration {
        f.main.upgradeToInPage3(flatFile: f.openedMainName.isEmpty)
        let r = FormatResolver(f.main)
        let learned = Calibration.learn(main: f.main, measurer: TextMeasurer(f.main, r))
        let c = learned.isEmpty ? Calibration.defaults(fontNames: r.fontNames) : learned
        StoryComposer.composeAll(&f.main, calibration: c)
        return c
    }

    /// The start window comes back when the last document closes (InPage returns to its start screen).
    override func close() {
        super.close()
        StartWindow.showIfNoDocuments()
    }

    override func makeWindowControllers() {
        StartWindow.hide()
        if olderFormat == .untitled || openedTemplate {
            // InPage opens these "as Untitled": saving asks for a name and never replaces the old file or the
            // template. The copy saves as a document unless another type is picked.
            fileURL = nil
            fileModificationDate = nil
            fileType = UTType.inpage.identifier
            olderFormat = nil
            openedTemplate = false
            untitledNumber = Self.takeUntitledNumber()
        }
        addWindowController(DocumentWindowController(document: self))
    }

    /// Untitled documents are named "Untitled-1", "Untitled-2"… until saved. As in InPage, one counter serves
    /// new documents and untitled copies (templates, files from before InPage 3); it starts at 1 and a number
    /// is never given out twice while the app runs.
    private static var nextUntitled = 1
    private var untitledNumber: Int?
    private static func takeUntitledNumber() -> Int {
        defer { nextUntitled += 1 }
        return nextUntitled
    }

    override var displayName: String! {
        get {
            if fileURL == nil, let n = untitledNumber { return String(localized: "Untitled-\(n)") }
            return super.displayName
        }
        set { super.displayName = newValue }
    }

    /// Set while a template is being opened, until its window makes it an untitled copy.
    private var openedTemplate = false

    /// File › Save as Template…: saves a copy of the document as a template (.int), by default in the templates
    /// folder that File › New offers. The document itself stays as it is.
    @IBAction func saveAsTemplate(_ sender: Any?) {
        guard let window = windowForSheet else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.inpageTemplate]
        panel.directoryURL = TemplateLibrary.folder(create: true)
        panel.nameFieldStringValue = (displayName as NSString).deletingPathExtension
        panel.message = String(localized: "Templates in this folder (or a folder inside it) are offered by File › New.")
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url, let self else { return }
            self.save(to: url, ofType: UTType.inpageTemplate.identifier, for: .saveToOperation) { error in
                if let error { Alerts.present(error, for: window) }
            }
        }
    }

    /// A new document that stands in for a file that couldn't be found: it carries that file's name and place,
    /// and its first Save writes it there.
    func takeName(of url: URL) {
        fileURL = url
        fileType = UTType.inpage.identifier
        updateChangeCount(.changeDone)
    }

    /// A file we may not write to: it opens for editing, but changes must be saved under another name (InPage
    /// opens such a file "without write access"). Checked each time, as a Save As makes it writable.
    var isReadOnlyFile: Bool {
        guard let fileURL, FileManager.default.fileExists(atPath: fileURL.path) else { return false }
        return !FileManager.default.isWritableFile(atPath: fileURL.path)
    }
    private var readOnlyNoticeShown = false

    /// Set when an InPage 1 or 2 file was converted and laid out afresh on opening, until the notice shows.
    private var recomposedOnOpening: OlderFormat?

    /// Set when a file was read, until the checks made on opening it have run.
    private var openingChecksDue = false

    override func showWindows() {
        super.showWindows()
        guard openingChecksDue, let window = windowForSheet else { return }
        openingChecksDue = false
        // On opening: the older-version notice, then the read-only notice, then Substitute Fonts, one after another.
        let fonts: () -> Void = { [weak self] in self?.checkMissingFonts(in: window) {} }
        let readOnly: () -> Void = { [weak self] in self?.showReadOnlyNotice(in: window, then: fonts) }
        if let older = recomposedOnOpening {
            recomposedOnOpening = nil
            // InPage tells the user the document was composed afresh and must be saved to keep the new layout; the
            // document counts as changed, so closing it asks about saving.
            updateChangeCount(.changeDone)
            let alert = NSAlert()
            alert.messageText = String(localized: "This document was laid out by an older version of InPage.")
            alert.informativeText = older == .untitled
                ? String(localized: "It comes from a very early version, so it opens as a new, untitled document. Its pages have been laid out again, so lines may break differently from before. Save it under a name to keep it.")
                : String(localized: "Its pages have been laid out again, so lines may break differently from before. Save the document to keep the new layout and to open it without this message.")
            alert.addButton(withTitle: String(localized: "OK"))
            Alerts.run(alert, for: window) { _ in readOnly() }
            return
        }
        readOnly()
    }

    private func showReadOnlyNotice(in window: NSWindow, then next: @escaping () -> Void) {
        guard isReadOnlyFile, !readOnlyNoticeShown else { return next() }
        readOnlyNoticeShown = true
        let alert = NSAlert()
        alert.messageText = String(localized: "“\(displayName ?? "")” is read-only.")
        alert.informativeText = String(localized: "You can't save changes to this file. You can still edit it and save your changes under another name (File › Save As…).")
        alert.addButton(withTitle: String(localized: "OK"))
        Alerts.run(alert, for: window) { _ in next() }
    }

    /// Set when the file was made by InPage 1 or 2 and converted on opening.
    enum OlderFormat { case keepName, untitled }
    private(set) var olderFormat: OlderFormat?

    /// The first Save of a converted InPage 1 or 2 file asks first: saving replaces it with an InPage 3 file, which
    /// the older InPage can't open. (InPage itself saves without asking.)
    override func save(_ sender: Any?) {
        if isReadOnlyFile {
            // Save on a read-only file goes to Save As, as the notice on opening said.
            if Alerts.headless { NSLog("save: read-only file, Save As offered"); return }
            return saveAs(sender)
        }
        guard olderFormat == .keepName, fileURL != nil, let window = windowForSheet else { return super.save(sender) }
        let alert = NSAlert()
        alert.messageText = String(localized: "This document was made with an older version of InPage.")
        alert.informativeText = String(localized: "Saving it replaces it with a file in the current InPage format, which the older version can't open. To keep the original, save a copy under a new name instead.")
        alert.addButton(withTitle: String(localized: "Save"))
        alert.addButton(withTitle: String(localized: "Save As…"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        Alerts.run(alert, for: window) { [weak self] response in
            guard let self else { return }
            switch response {
            case .alertFirstButtonReturn:
                self.olderFormat = nil
                self.saveAfterAsking(sender)
            case .alertSecondButtonReturn:
                self.saveAs(sender)
            default: break
            }
        }
    }

    private func saveAfterAsking(_ sender: Any?) { super.save(sender) }

    /// Save failures get messages naming the cause, with Save Elsewhere….
    override func willPresentError(_ error: Error) -> Error {
        let e = super.willPresentError(error)
        return SaveErrors.error(for: e, name: displayName ?? "", document: self)
    }

    override func save(to url: URL, ofType typeName: String, for saveOperation: NSDocument.SaveOperationType,
                       completionHandler: @escaping (Error?) -> Void) {
        // Backup versions: the file about to be replaced is kept as .B01, .B02… (in the backup folder when one is
        // set). When that copy fails the document isn't saved: File › Save says so; auto save stays silent.
        do { try Backups.keep(url) } catch {
            let backup = (error as? BackupFiles.Failure)?.backup ?? url
            let reason = ((error as? BackupFiles.Failure)?.underlying ?? error).localizedDescription
            NSLog("save: backup %@ failed, %@ not saved", backup.path, url.lastPathComponent)
            if autoSaving {
                completionHandler(error)
            } else {
                let alert = NSAlert()
                alert.messageText = String(localized: "Unable to save backup file \(backup.lastPathComponent).")
                alert.informativeText = String(localized: "\(reason)\n\nThe document hasn't been saved. Choose another folder for previous versions in Settings › Saving, keep fewer of them, or save the document under another name.")
                Alerts.run(alert, for: windowForSheet) { _ in }
                // Already explained: the save ends without a second message.
                completionHandler(CocoaError(.userCancelled))
            }
            return
        }
        super.save(to: url, ofType: typeName, for: saveOperation) { [weak self] error in
            if error == nil, saveOperation != .autosaveElsewhereOperation { self?.recordSave(to: url) }
            // Once saved under a new name, the document is an InPage 3 file like any other.
            if error == nil, saveOperation == .saveAsOperation { self?.olderFormat = nil }
            completionHandler(error)
        }
    }

    /// Set while auto save is saving this document: a failed backup then shows nothing.
    private(set) var autoSaving = false

    /// Auto save: an ordinary Save in place, through the same path as File › Save (backups included), with no
    /// questions or messages.
    func saveInPlaceForAutoSave(_ done: @escaping (Error?) -> Void) {
        guard let url = fileURL else { return done(nil) }
        autoSaving = true
        save(to: url, ofType: fileType ?? UTType.inpage.identifier, for: .saveOperation) { [weak self] error in
            self?.autoSaving = false
            done(error)
        }
    }

    // MARK: edits

    func setDocumentInfo(_ info: DocumentInfo) {
        guard var f = file, f.documentInfo != info else { return }
        let old = f.documentInfo
        f.documentInfo = info
        file = f
        undoManager?.registerUndo(withTarget: self) { $0.setDocumentInfo(old) }
        undoManager?.setActionName(String(localized: "Document Info"))
        updateChangeCount(.changeDone)
    }

    /// Font metrics learned from the lines InPage stored, when the file was opened (kept for every later edit).
    var calibration: Calibration {
        if let learnedCalibration { return learnedCalibration }
        guard let f = file else { return Calibration() }
        let r = FormatResolver(f.main)
        let learned = Calibration.learn(main: f.main, measurer: TextMeasurer(f.main, r))
        // Nothing to learn from (a new document, or one with too few lines): InPage's defaults.
        let c = learned.isEmpty ? Calibration.defaults(fontNames: r.fontNames) : learned
        learnedCalibration = c
        renderer?.calibration = c
        return c
    }
    /// Learned on the first edit (it takes a moment), then kept.
    private var learnedCalibration: Calibration?

    var canEditText: Bool { file?.main.isUnicodeText ?? false }

    /// The selection in the document's text (UTF-16 units), shared by the window's views.
    var selection: Range<Int> = 0..<0
    /// End of the current run of typing: further typing there joins the same undo step.
    private var typingEnd: Int?

    func endTypingRun() { typingEnd = nil; pendingCharChange = nil }

    /// Character formatting chosen with no text selected: it applies to the next text typed at the caret
    /// (dropped when the caret moves).
    private(set) var pendingCharChange: (at: Int, change: CharChange)?

    /// Replaces text [range) (UTF-16 units in the whole text) and re-composes the story holding it. `typing`
    /// joins consecutive insertions into one undo step.
    func replaceText(_ range: Range<Int>, with new: [UInt16], actionName: String, typing: Bool = false) throws {
        guard var f = file else { return }
        // A master page's text box takes no text: its copies on the pages do.
        if f.main.isMasterTextBoxStory(at: range.lowerBound) { throw InpError.unsupported("master text box") }
        let before = f
        let anchors = ObjectAnchors.places(f.main)
        try StoryComposer().edit(&f.main, replacing: range, with: new, calibration: calibration)
        if let p = pendingCharChange, p.at == range.lowerBound, !new.isEmpty {
            try Formatter.apply(p.change, to: range.lowerBound..<range.lowerBound + new.count, in: &f.main,
                                calibration: calibration)
        }
        pendingCharChange = nil
        StoryComposer.addPagesForOverflow(&f.main, calibration: calibration)
        ObjectAnchors.follow(&f.main, from: anchors, calibration: calibration)
        let coalesce = typing && range.isEmpty && typingEnd == range.lowerBound && isDocumentEdited
        let end = range.lowerBound + new.count
        let selectionBefore = selection
        setFile(f, selection: end..<end)
        if !coalesce {
            undoManager?.registerUndo(withTarget: self) { doc in
                doc.restore(before, selection: selectionBefore, actionName: actionName)
            }
            undoManager?.setActionName(actionName)
            updateChangeCount(.changeDone)
        }
        typingEnd = typing ? end : nil
    }

    /// Applies character and/or paragraph formatting to the selection (paragraph formatting to every paragraph it
    /// touches) as one undo step. Character formatting with nothing selected waits for the next typing.
    func applyFormat(char: CharChange? = nil, para: ParaChange? = nil, actionName: String) {
        guard canEditText, var f = file else { NSSound.beep(); return }
        let sel = selection
        if let c = char, !c.isEmpty, sel.isEmpty {
            var merged = pendingCharChange?.at == sel.lowerBound ? pendingCharChange!.change : CharChange()
            merged.merge(c)
            pendingCharChange = (sel.lowerBound, merged)
            if para == nil { return }
        }
        changeMain(actionName: actionName) { main, cal in
            if let c = char, !c.isEmpty, !sel.isEmpty { try Formatter.apply(c, to: sel, in: &main, calibration: cal) }
            if let p = para, !p.isEmpty { try Formatter.apply(p, to: sel, in: &main, calibration: cal) }
        }
    }

    /// Changes the main part as one undo step, keeping the selection (and any formatting waiting at the caret).
    /// Returns false (after a beep, unless `quiet`) if the change failed or changed nothing.
    @discardableResult
    func changeMain(actionName: String, quiet: Bool = false,
                    _ body: (inout MainPart, Calibration) throws -> Void) -> Bool {
        changeFile(actionName: actionName, quiet: quiet) { f, cal in try body(&f.main, cal) }
    }

    /// Like `changeMain`, for changes that also touch other parts of the file (pictures). Text pushed past the
    /// automatic chain's last frame adds pages, as typing does.
    @discardableResult
    func changeFile(actionName: String, quiet: Bool = false, selection newSelection: ((InpFile) -> Range<Int>)? = nil,
                    _ body: (inout InpFile, Calibration) throws -> Void) -> Bool {
        guard canEditText, var f = file else { NSSound.beep(); return false }
        let before = f, original = selection
        var sel = selection
        let anchors = ObjectAnchors.places(f.main)
        do { try body(&f, calibration) } catch { if !quiet { NSSound.beep() }; return false }
        StoryComposer.addPagesForOverflow(&f.main, calibration: calibration)
        ObjectAnchors.follow(&f.main, from: anchors, calibration: calibration)
        guard f != before else { return false }
        if let newSelection { sel = newSelection(f) }
        let pending = pendingCharChange
        typingEnd = nil
        setFile(f, selection: sel)
        pendingCharChange = pending
        undoManager?.registerUndo(withTarget: self) { doc in doc.restore(before, selection: original, actionName: actionName) }
        undoManager?.setActionName(actionName)
        updateChangeCount(.changeDone)
        return true
    }

    /// Auto Kashida on or off (a setting of the document's first style, 0x021B); every story is composed again.
    /// One undo step.
    func setAutoKashida(_ on: Bool) {
        changeMain(actionName: String(localized: "Auto Kashida")) { main, cal in
            try main.setTypographySetting(0x021B, to: on ? 1 : 0)
            StoryComposer.recompose(&main, storiesStartingAt: Set(main.storyIndexes.map(\.textRange.lowerBound)),
                                    calibration: cal)
        }
    }

    /// Typographic Preferences › OK: the changed settings go into the Normal style, then every story is composed
    /// again. One undo step.
    func setTypography(_ t: Typography) {
        changeMain(actionName: String(localized: "Typographic Preferences")) { main, cal in
            guard try !main.setTypography(t).isEmpty else { return }
            StoryComposer.recompose(&main, storiesStartingAt: Set(main.storyIndexes.map(\.textRange.lowerBound)),
                                    calibration: cal)
        }
    }

    /// Pastes text copied in our app, with its formatting, over [range); the caret goes after it. One undo step.
    func paste(_ clip: TextClip, over range: Range<Int>) {
        var end = range.lowerBound
        changeFile(actionName: String(localized: "Paste"), selection: { _ in end..<end }) { f, cal in
            end = try Formatter.paste(clip, over: range, in: &f.main, calibration: cal).upperBound
        }
    }

    /// Insert › Page…: `count` pages before page `index` (0-based); their text boxes join the automatic chain and
    /// the text flows on. One undo step (InPage can't undo it).
    func insertPages(_ count: Int, at index: Int) {
        changeFile(actionName: String(localized: "Insert Pages")) { f, cal in
            let starts = f.main.insertPages(count, at: index)
            StoryComposer.recompose(&f.main, storiesStartingAt: starts, calibration: cal)
        }
    }

    /// Format › Master Page Objects…: hide, show or restore the master's objects on pages [range).
    func formatMasterObjects(pages range: Range<Int>, _ action: MasterObjectAction) {
        changeFile(actionName: String(localized: "Master Page Objects")) { f, cal in
            guard f.main.formatMasterObjects(pages: range, action) > 0 else { return }
            StoryComposer.recompose(&f.main, storiesStartingAt: Set(f.main.storyIndexes.map(\.textRange.lowerBound)),
                                    calibration: cal)
        }
    }

    /// Arrow tool: moves or resizes objects, then composes again every story on the pages they're on (all of them
    /// when a master page's object changed, as its copies follow). One undo step.
    func setObjectBounds(_ changes: [ObjectRef: ObjectBounds], actionName: String, scalePictures: Bool = false) {
        changeMain(actionName: actionName) { main, cal in
            // A picture box resized with a handle takes its picture with it, unless cropping.
            var ratios = [ObjectRef: (Double, Double)]()
            if scalePictures {
                for (ref, b) in changes where ref.group < main.groups.count && ref.index < main.groups[ref.group].objects.count {
                    if let f = main.placedObjects(group: ref.group)[ref.index].frame, f.width > 0, f.height > 0 {
                        ratios[ref] = (b.width / f.width, b.height / f.height)
                    }
                }
            }
            main.setObjectBounds(changes)
            main.resetCopyGeometry(of: changes.keys.filter { $0.group < main.firstPageGroup })
            for (ref, r) in ratios where r != (1, 1) { main.scalePicture(ref, by: r.0, r.1) }
            let groups = Set(changes.keys.map(\.group))
            let starts = groups.contains { $0 < main.firstPageGroup }
                ? Set(main.storyIndexes.map(\.textRange.lowerBound)) : main.storiesOn(groups: groups)
            StoryComposer.recompose(&main, storiesStartingAt: starts, calibration: cal)
        }
    }

    /// The object dialogs: the changed values on every picked object, and moves; then the stories on their
    /// pages (every story, for a master page) are composed again. One undo step.
    func modifyObjects(_ refs: [ObjectRef], _ values: [UInt16: Int], bounds: [ObjectRef: ObjectBounds] = [:], actionName: String) {
        changeMain(actionName: actionName) { main, cal in
            if !bounds.isEmpty { main.setObjectBounds(bounds) }
            main.modifyObjects(refs, values)
            let groups = Set(refs.map(\.group))
            let starts = groups.contains { $0 < main.firstPageGroup }
                ? Set(main.storyIndexes.map(\.textRange.lowerBound)) : main.storiesOn(groups: groups)
            StoryComposer.recompose(&main, storiesStartingAt: starts, calibration: cal)
        }
    }

    /// The box and line tools: adds the object (one undo step). A picture box wraps text (runaround on), so the
    /// stories on its page, or every story for a master page, are composed again.
    func addObject(_ kind: MainPart.NewObject, group: Int, bounds: ObjectBounds) -> ObjectRef? {
        var ref: ObjectRef?
        changeMain(actionName: String(localized: "New Object")) { main, cal in
            ref = main.addObject(kind, group: group, bounds: bounds)
            if ref != nil, kind.isTextBox, let s = main.storyIndexes.last {
                // The new box's empty story: one line for its paragraph mark.
                StoryComposer.recompose(&main, storiesStartingAt: [s.textRange.lowerBound], calibration: cal)
                return
            }
            guard ref != nil, case .pictureBox = kind else { return }
            let starts = group < main.firstPageGroup ? Set(main.storyIndexes.map(\.textRange.lowerBound)) : main.storiesOn(groups: [group])
            StoryComposer.recompose(&main, storiesStartingAt: starts, calibration: cal)
        }
        return ref
    }

    /// Copies objects moved by (dx, dy) (Edit › Duplicate…, a template's peeled-off copy); `move` also moves the
    /// copies (the drag that peels a copy off a template). One undo step. Returns the copies.
    func duplicateObjects(_ refs: [ObjectRef], dx: Double, dy: Double, keepTemplate: Bool = true,
                          actionName: String) -> [ObjectRef] {
        duplicateObjects(refs, offsets: [CGSize(width: dx, height: dy)], keepTemplate: keepTemplate, actionName: actionName)
    }

    /// One set of copies per offset (Edit › Duplicate…'s grid), in one undo step.
    func duplicateObjects(_ refs: [ObjectRef], offsets: [CGSize], keepTemplate: Bool = true,
                          actionName: String) -> [ObjectRef] {
        // Text boxes are copied with their text, as pasting does.
        let boxes = refs.filter { r in file.map { r.group < $0.main.groups.count && r.index < $0.main.groups[r.group].objects.count
            && $0.main.groups[r.group].objects[r.index].kind == 3 } ?? false }
        if !boxes.isEmpty, let clip = file?.objectClip(refs), let g = refs.first?.group {
            return pasteObjects(clip, group: g, offsets: offsets, actionName: actionName)
        }
        var copies: [ObjectRef] = []
        changeMain(actionName: actionName) { main, cal in
            copies = offsets.flatMap { main.duplicateObjects(refs, dx: $0.width, dy: $0.height, keepTemplate: keepTemplate) }
            let groups = Set(copies.map(\.group))
            guard copies.contains(where: { main.placedObjects(group: $0.group)[$0.index].wraps }) else { return }
            let starts = groups.contains { $0 < main.firstPageGroup }
                ? Set(main.storyIndexes.map(\.textRange.lowerBound)) : main.storiesOn(groups: groups)
            StoryComposer.recompose(&main, storiesStartingAt: starts, calibration: cal)
        }
        return copies
    }

    /// Edit › Paste with objects on the clipboard, and Duplicate for text boxes: the clip's objects moved by each
    /// offset into `group`, text boxes with their text; the stories around them are laid out again. One undo
    /// step. Returns the new objects.
    @discardableResult
    func pasteObjects(_ clip: ObjectClip, group: Int, offsets: [CGSize], actionName: String) -> [ObjectRef] {
        var made: [ObjectRef] = []
        changeFile(actionName: actionName) { f, cal in
            var pasted: [PastedObject] = []
            for o in offsets { pasted += f.pasteObjects(clip, group: group, dx: o.width, dy: o.height) }
            guard !pasted.isEmpty else { throw InpError.unsupported("nothing to paste") }
            made = pasted.map(\.ref)
            // New stories first get their text, the last one first so the earlier starts stay put.
            var starts = Set<Int>()
            for p in pasted.reversed() {
                guard let start = p.storyStart else { continue }
                if let text = p.text { try Formatter.paste(text, over: start..<start, in: &f.main, calibration: cal) }
            }
            for p in pasted where p.storyStart != nil {
                if let s = f.main.storyIndex(of: p.ref) { starts.insert(f.main.storyIndexes[s].textRange.lowerBound) }
            }
            starts.formUnion(group < f.main.firstPageGroup ? Set(f.main.storyIndexes.map(\.textRange.lowerBound)) : f.main.storiesOn(groups: [group]))
            StoryComposer.recompose(&f.main, storiesStartingAt: starts, calibration: cal)
        }
        return made
    }

    /// File › Import Picture…: the picture into the picture box, at 100% from its corner. One undo step.
    /// `linked` false (a scan) keeps no file path: the picture lives only in the document.
    func importPicture(_ url: URL, into box: ObjectRef, linked: Bool = true,
                       actionName: String = String(localized: "Import Picture")) -> Bool {
        guard let data = try? Data(contentsOf: url), let p = PictureFiles.prepare(data) else { return false }
        return changeFile(actionName: actionName) { f, _ in
            guard f.putPicture(p.bytes, metafile: p.metafile, natural: p.natural, path: linked ? url.path : nil, into: box) != nil else {
                throw InpError.unsupported("not a picture box")
            }
        }
    }

    /// File › Place…: a new picture box the picture's own size, its top corner at `at`. One undo step.
    func placePicture(_ url: URL, group: Int, at pt: CGPoint, rightToLeft: Bool, linked: Bool = true,
                      actionName: String = String(localized: "Place Picture")) -> ObjectRef? {
        guard let data = try? Data(contentsOf: url), let p = PictureFiles.prepare(data) else { return nil }
        return placePicture(p, path: linked ? url.path : nil, group: group, at: pt, rightToLeft: rightToLeft, actionName: actionName)
    }

    /// A prepared picture in a new picture box its own size (Place, and Paste Special's Picture). One undo step.
    func placePicture(_ p: PictureFiles.Prepared, path: String?, group: Int, at pt: CGPoint, rightToLeft: Bool,
                      actionName: String) -> ObjectRef? {
        var ref: ObjectRef?
        changeFile(actionName: actionName) { f, cal in
            let x = rightToLeft ? pt.x - p.natural.width : pt.x
            guard let r = f.main.addObject(.pictureBox(shape: 0), group: group,
                                           bounds: ObjectBounds(x: x, y: pt.y, width: p.natural.width, height: p.natural.height)),
                  f.putPicture(p.bytes, metafile: p.metafile, natural: p.natural, path: path, into: r) != nil else {
                throw InpError.unsupported("placing")
            }
            ref = r
            let starts = group < f.main.firstPageGroup ? Set(f.main.storyIndexes.map(\.textRange.lowerBound)) : f.main.storiesOn(groups: [group])
            StoryComposer.recompose(&f.main, storiesStartingAt: starts, calibration: cal)
        }
        return ref
    }

    /// A polygon's new corners. One undo step; text around it is laid out again.
    func reshapePolygon(_ ref: ObjectRef, _ pts: [(x: Double, y: Double)], actionName: String) {
        changeMain(actionName: actionName) { main, cal in
            main.reshapePolygon(ref, pts)
            guard main.placedObjects(group: ref.group)[ref.index].wraps else { return }
            let starts = ref.group < main.firstPageGroup ? Set(main.storyIndexes.map(\.textRange.lowerBound)) : main.storiesOn(groups: [ref.group])
            StoryComposer.recompose(&main, storiesStartingAt: starts, calibration: cal)
        }
    }

    /// Rotation tool: the objects turn about a pivot; the stories on their pages are composed again (every story,
    /// for a master page). One undo step.
    func rotateObjects(_ refs: [ObjectRef], about pivot: CGPoint, by degrees: Double) {
        rotateObjects([(refs, pivot)], by: degrees)
    }

    /// Several sets of objects, each turned about its own pivot (the Rotation tool's arrow keys, one set per
    /// page), in one undo step.
    func rotateObjects(_ turns: [(refs: [ObjectRef], pivot: CGPoint)], by degrees: Double) {
        let refs = turns.flatMap(\.refs)
        guard !refs.isEmpty, degrees != 0 else { return }
        changeMain(actionName: String(localized: "Rotate")) { main, cal in
            for t in turns { main.rotateObjects(t.refs, about: (t.pivot.x, t.pivot.y), by: degrees) }
            let groups = Set(refs.map(\.group))
            let starts = groups.contains { $0 < main.firstPageGroup }
                ? Set(main.storyIndexes.map(\.textRange.lowerBound)) : main.storiesOn(groups: groups)
            StoryComposer.recompose(&main, storiesStartingAt: starts, calibration: cal)
        }
    }

    /// Edit › Send to Back / Bring to Front. Returns where the objects are now. One undo step.
    func restackObjects(_ refs: [ObjectRef], toFront: Bool) -> [ObjectRef] {
        var moved = refs
        changeMain(actionName: toFront ? String(localized: "Bring to Front") : String(localized: "Send to Back")) { main, _ in
            moved = main.restackObjects(refs, toFront: toFront)
        }
        return moved
    }

    /// Edit › Top Most. One undo step.
    func toggleTopMost(_ refs: [ObjectRef]) {
        changeMain(actionName: String(localized: "Top Most")) { main, _ in main.toggleTopMost(refs) }
    }

    /// Utilities › Group / Ungroup. One undo step each.
    func groupObjects(_ refs: [ObjectRef]) {
        changeMain(actionName: String(localized: "Group")) { main, _ in main.groupObjects(refs) }
    }

    func ungroupObjects(_ refs: [ObjectRef]) {
        changeMain(actionName: String(localized: "Ungroup")) { main, _ in main.ungroupObjects(refs) }
    }

    /// Linking tool: `to` (a box of an empty chain; detached from it first when in the middle) follows `from`;
    /// the text flows on. One undo step; nothing changes unless it links.
    @discardableResult
    func linkTextBoxes(from a: ObjectRef, to b: ObjectRef) -> MainPart.LinkResult {
        var result = MainPart.LinkResult.refused
        changeMain(actionName: String(localized: "Link Text Boxes")) { main, cal in
            result = main.linkTextBoxes(from: a, to: b)
            guard case .linked(let starts) = result else { return }
            StoryComposer.recompose(&main, storiesStartingAt: starts, calibration: cal)
        }
        return result
    }

    /// Delinking tool: the chain breaks before `box`. One undo step.
    @discardableResult
    func delinkTextBox(_ box: ObjectRef) -> Bool {
        var done = false
        changeMain(actionName: String(localized: "Unlink Text Boxes")) { main, cal in
            guard let s = main.delinkTextBox(box) else { return }
            done = true
            StoryComposer.recompose(&main, storiesStartingAt: [s.kept, s.new], calibration: cal)
        }
        return done
    }

    /// Arrow tool › Delete: removes pictures, shapes and lines (a master copy is hidden). One undo step.
    @discardableResult
    func deleteObjects(_ refs: Set<ObjectRef>) -> Bool {
        var done = 0
        let ok = changeMain(actionName: String(localized: "Delete")) { main, cal in
            let groups = Set(refs.map(\.group))
            // A text box in a chain passes its text on to the chain's other boxes, which may be on other pages:
            // remember one kept box of each such chain, and where it will be once the deleted objects are gone.
            let removed = refs.filter { r in
                let o = main.placedObjects(group: r.group)[r.index]
                return o.kind != 1 && o.kind != 6 && !o.isMasterCopy && o.records[0x0301] == nil
            }
            var chains: [ObjectRef] = []
            let lists = main.text.documentLists
            for r in refs where main.placedObjects(group: r.group)[r.index].kind == 3 {
                func box(_ k: Int) -> ObjectRef {
                    let b = lists.frames[k].body
                    return ObjectRef(group: Int(b.u16(at: 18)), index: Int(b.u16(at: 16)))
                }
                guard let s = main.storyIndexes.first(where: { $0.frames.contains { box($0.entry) == r } }),
                      let kept = s.frames.map({ box($0.entry) }).first(where: { !refs.contains($0) }) else { continue }
                let shift = removed.filter { $0.group == kept.group && $0.index < kept.index }.count
                chains.append(ObjectRef(group: kept.group, index: kept.index - shift))
            }
            done = main.deleteObjects(refs)
            guard done > 0 else { return }
            var starts = groups.contains { $0 < main.firstPageGroup }
                ? Set(main.storyIndexes.map(\.textRange.lowerBound)) : main.storiesOn(groups: groups)
            let after = main.text.documentLists
            for k in chains {
                if let s = main.storyIndexes.first(where: { $0.frames.contains { f in
                    let b = after.frames[f.entry].body
                    return Int(b.u16(at: 18)) == k.group && Int(b.u16(at: 16)) == k.index } }) {
                    starts.insert(s.textRange.lowerBound)
                }
            }
            StoryComposer.recompose(&main, storiesStartingAt: starts, calibration: cal)
        }
        return ok && done > 0
    }

    /// Format › Document Preferences…: one undo step; nothing happens when nothing changed.
    func setDocumentPreferences(_ p: DocumentPreferences, actionName: String = String(localized: "Document Preferences")) {
        changeMain(actionName: actionName) { main, _ in main.setDocumentPreferences(p) }
    }

    /// Format › Document…: the new page setup, then every story composed again.
    func changePageSetup(_ s: NewDocumentSettings) {
        changeFile(actionName: String(localized: "Document Setup")) { f, cal in
            guard f.main.changePageSetup(s) else { return }
            StoryComposer.recompose(&f.main, storiesStartingAt: Set(f.main.storyIndexes.map(\.textRange.lowerBound)),
                                    calibration: cal)
        }
    }

    /// Edit › Delete Page…: pages [range) (0-based). Text in their boxes flows on; stories left with no frame go.
    func deletePages(_ range: Range<Int>) {
        let length = file?.main.textUnits.count
        let keep = selection
        changeFile(actionName: String(localized: "Delete Pages"), selection: { f in
            // Text removed with a story moves positions: start again at the first page's text.
            f.main.textUnits.count == length ? keep : f.main.firstPageTextStart..<f.main.firstPageTextStart
        }) { f, cal in
            let starts = try f.deletePages(range)
            StoryComposer.recompose(&f.main, storiesStartingAt: starts, calibration: cal)
        }
    }

    /// View › Facing Pages: stored in the document (0x010F) and saved with it, as InPage does. A view choice, so not
    /// an undo step.
    func setFacingPages(_ on: Bool) {
        guard var f = file, f.main.pageSetup.doubleSided else { return }
        f.main.setFacingPages(on)
        guard f.main != file?.main else { return }
        setFile(f, selection: selection)
        updateChangeCount(.changeDone)
    }

    /// Sets the tab stops (and default interval) of the selection's paragraphs.
    func setTabs(_ tabs: [TabStop], defaultTab: Double?) {
        let sel = selection
        changeMain(actionName: String(localized: "Tabs")) { main, cal in
            try Formatter.setTabs(tabs, defaultTab: defaultTab, on: sel, in: &main, calibration: cal)
        }
    }

    /// Adds, changes or removes bullets or numbers on the selection's paragraphs.
    func setBullets(_ change: BulletChange) {
        let sel = selection
        var newSel = sel
        let name = change.type == 0 ? String(localized: "Remove Bullets") : String(localized: "Bullets and Numbering")
        if changeMain(actionName: name, { main, cal in
            newSel = try Formatter.setBullets(change, on: sel, in: &main, calibration: cal)
        }) {
            let n = renderer?.units.count ?? 0
            selection = min(newSel.lowerBound, n)..<min(newSel.upperBound, n)
            for wc in windowControllers { (wc as? DocumentWindowController)?.documentChanged() }
        }
    }

    func changeListLevel(by step: Int) {
        let sel = selection, defaults = ListDefaults.saved
        changeMain(actionName: step > 0 ? String(localized: "Increase Level") : String(localized: "Decrease Level")) { main, cal in
            try Formatter.changeLevel(by: step, defaults: defaults, on: sel, in: &main, calibration: cal)
        }
    }

    /// Turns a kind of list on for the selection's paragraphs, or off when they all have it already.
    func toggleList(_ kind: ListKind) {
        let sel = selection, defaults = ListDefaults.saved
        var newSel = sel
        if changeMain(actionName: String(localized: "List"), { main, cal in
            newSel = try Formatter.toggleList(kind, defaults: defaults, on: sel, in: &main, calibration: cal)
        }) {
            let n = renderer?.units.count ?? 0
            selection = min(newSel.lowerBound, n)..<min(newSel.upperBound, n)
            for wc in windowControllers { (wc as? DocumentWindowController)?.documentChanged() }
        }
    }

    /// Applies paragraph style `slot` to the paragraphs of the selection.
    func applyStyle(_ slot: Int, clearCharacter: Bool = false) {
        let sel = selection
        var newSel = sel
        if changeMain(actionName: String(localized: "Apply Style Sheet"), { main, cal in
            newSel = try Formatter.applyStyle(slot, to: sel, clearCharacter: clearCharacter, in: &main, calibration: cal)
        }), newSel != sel {
            let n = renderer?.units.count ?? 0
            selection = min(newSel.lowerBound, n)..<min(newSel.upperBound, n)
            for wc in windowControllers { (wc as? DocumentWindowController)?.documentChanged() }
        }
    }

    /// Names character style `slot` on the selection; with nothing selected, on the next text typed at the caret.
    /// The text's own character formatting stays (as in InPage).
    func applyCharStyle(_ slot: Int) {
        guard formatAtSelection()?.charStyle != slot || !selection.isEmpty else { return }
        var c = CharChange()
        c.charStyle = slot
        applyFormat(char: c, actionName: String(localized: "Apply Character Style Sheet"))
        for wc in windowControllers { (wc as? DocumentWindowController)?.documentChanged() }
    }

    /// Takes the character style sheets edited in their dialog and re-composes the text whose styles changed.
    func commitCharStyleSheets(_ edited: MainPart, changed: Set<Int>) {
        changeMain(actionName: String(localized: "Character Style Sheets")) { main, cal in
            main = edited
            Formatter.charRestyled(changed, in: &main, calibration: cal)
        }
    }

    /// Takes the style sheets edited in the Style Sheets dialog (a changed copy of the main part) and re-composes
    /// the text whose styles changed.
    func commitStyleSheets(_ edited: MainPart, changed: Set<Int>) {
        changeMain(actionName: String(localized: "Style Sheets")) { main, cal in
            main = edited
            Formatter.restyled(changed, in: &main, calibration: cal)
        }
    }

    /// The formatting at the selection start (the character there; at a caret, the one before it), with any
    /// pending typing format on top, and the font names it uses.
    func formatAtSelection() -> SelectionFormat? {
        guard let r = renderer, !r.units.isEmpty else { return nil }
        let n = r.units.count
        // A caret shows the format typing there gets (the character before it); a selection shows its first
        // character, skipping paragraph marks at its start.
        var i = selection.isEmpty ? max(0, selection.lowerBound - 1) : selection.lowerBound
        // At the start of a story, typing takes the story's own format (the character after the caret).
        if selection.isEmpty, selection.lowerBound > 0, selection.lowerBound < n,
           file?.main.storyIndexes.contains(where: { $0.textRange.lowerBound == selection.lowerBound }) == true {
            i = selection.lowerBound
        }
        while !selection.isEmpty, i + 1 < min(selection.upperBound, n), r.units[i] == 0x0D { i += 1 }
        guard let run = r.run(at: min(i, n - 1)) else { return nil }
        func name(_ k: Int) -> String { r.fontNames.indices.contains(k) ? r.fontNames[k] : "" }
        let paraRun = r.run(at: min(selection.lowerBound, n - 1)) ?? run
        var out = SelectionFormat(char: run.char, para: paraRun.para,
                                  urduFont: name(run.char.urduFont), latinFont: name(run.char.latinFont),
                                  style: paraRun.style, charStyle: run.charStyle)
        if let p = pendingCharChange, p.at == selection.lowerBound, selection.isEmpty {
            if let cs = p.change.charStyle, let main = file?.main {
                // The style's values as they would be after typing (the run's own values aren't layered here).
                out.charStyle = cs
                if cs != 0 {
                    var c = CharFormat(), unused = ParaFormat()
                    FormatResolver.apply(FormatResolver(main).charStyleRecords(cs).filter { MainPart.characterCodes.contains($0.key) },
                                         char: &c, para: &unused)
                    out.char = c
                    out.urduFont = name(c.urduFont); out.latinFont = name(c.latinFont)
                }
            }
            out.char = p.change.applied(to: out.char)
            out.urduFont = p.change.urduFont ?? out.urduFont
            out.latinFont = p.change.latinFont ?? out.latinFont
        }
        return out
    }

    private func restore(_ f: InpFile, selection sel: Range<Int>, actionName: String) {
        guard let current = file else { return }
        let currentSelection = selection
        typingEnd = nil
        setFile(f, selection: sel)
        undoManager?.registerUndo(withTarget: self) { doc in
            doc.restore(current, selection: currentSelection, actionName: actionName)
        }
        undoManager?.setActionName(actionName)
    }

    private func setFile(_ f: InpFile, selection sel: Range<Int>) {
        file = f
        renderer = PageRenderer(file: f, masters: showingMasters)
        renderer?.calibration = learnedCalibration
        let n = renderer?.units.count ?? 0
        selection = min(sel.lowerBound, n)..<min(sel.upperBound, n)
        for wc in windowControllers { (wc as? DocumentWindowController)?.documentChanged() }
    }
}

/// What the Format menu and dialogs show for the selection.
struct SelectionFormat {
    var char: CharFormat
    var para: ParaFormat
    var urduFont: String
    var latinFont: String
    /// The paragraph style slot at the selection start.
    var style = 0
    /// The character style slot at the selection start (0 = "None").
    var charStyle = 0
}
