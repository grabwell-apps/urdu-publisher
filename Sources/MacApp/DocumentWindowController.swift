import AppKit
import Composer
import InpFormat
import SwiftUI

final class DocumentWindowController: NSWindowController, NSToolbarDelegate, NSWindowDelegate, NSMenuItemValidation {
    let pagesView = PagesView()
    let scrollView = PagesScrollView()
    /// Holds the formatting bar above the pages, or the tabs ribbon while tab mode is on (zero height when neither).
    let ribbonBox = NSView()
    let formatBar = FormatBarModel()
    /// The Object Attributes ribbon, shown in the formatting bar's place while objects are picked.
    let objectBar = ObjectBarModel()
    /// The Story Editor, while it's on.
    var storyMode: StoryMode?
    lazy var ribbonHeight = ribbonBox.heightAnchor.constraint(equalToConstant: 0)
    /// InPage's tool strip beside the pages.
    lazy var toolStrip = ToolStrip(pages: pagesView)
    lazy var toolStripWidth = toolStrip.widthAnchor.constraint(equalToConstant: ToolStrip.width)
    /// Window › Ribbon: the ribbon field edited last.
    weak var lastRibbonField: NSTextField?
    var ribbonObservers: [NSObjectProtocol] = []
    /// Left-to-right and right-to-left placements of the tool strip and the pages.
    var sideConstraints: [[NSLayoutConstraint]] = []
    private var settingsObserver: NSObjectProtocol?
    /// The status bar's Master Page button.
    lazy var masterButton: NSButton = {
        let b = NSButton(title: String(localized: "Master"), target: self, action: #selector(toggleMasterPage(_:)))
        b.bezelStyle = .toolbar
        b.setButtonType(.pushOnPushOff)
        b.toolTip = String(localized: "Master pages (⌥↩)")
        return b
    }()
    /// The view field: shows the zoom; a percentage typed there and Return sets it.
    lazy var zoomField: NSTextField = {
        let f = NSTextField(string: "100%")
        f.alignment = .center
        f.target = self
        f.action = #selector(zoomFieldEntered(_:))
        f.toolTip = String(localized: "View percentage: type 10 to 800 and press Return")
        f.widthAnchor.constraint(equalToConstant: 56).isActive = true
        return f
    }()
    lazy var pageScroller: PageScroller = { let s = PageScroller(); s.controller = self; return s }()
    static let zoomSteps: [CGFloat] = [0.25, 0.33, 0.5, 0.67, 0.75, 1, 1.25, 1.5, 2, 3, 4]

    var inpDocument: InpDocument? { document as? InpDocument }

    init(document: InpDocument) {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 980, height: 820),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered,
                              defer: false)
        window.minSize = NSSize(width: 480, height: 360)
        if !Alerts.headless { window.setFrameAutosaveName("DocumentWindow") }   // a check saves no window place
        super.init(window: window)
        window.delegate = self
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = true
        scrollView.backgroundColor = .underPageBackgroundColor
        scrollView.documentView = pagesView
        pagesView.registerForDrops()
        scrollView.allowsMagnification = false
        // Rulers: ours, counting in the document's units from its ruler origin.
        NSScrollView.rulerViewClass = PageRuler.self
        scrollView.hasHorizontalRuler = true
        scrollView.hasVerticalRuler = true
        for r in [scrollView.horizontalRulerView, scrollView.verticalRulerView].compactMap({ $0 as? PageRuler }) {
            r.pages = pagesView
            r.reservedThicknessForMarkers = 0
            r.reservedThicknessForAccessoryView = 0
            r.ruleThickness = PageRuler.thickness
            r.clipsToBounds = true
        }
        scrollView.rulersVisible = !(document.file?.main.documentPreferences.rulersHidden ?? false)
        let content = NSView()
        for v in [ribbonBox, toolStrip, scrollView] { v.translatesAutoresizingMaskIntoConstraints = false; content.addSubview(v) }
        NSLayoutConstraint.activate([
            ribbonBox.topAnchor.constraint(equalTo: content.topAnchor),
            ribbonBox.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            ribbonBox.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            ribbonHeight,
            toolStrip.topAnchor.constraint(equalTo: ribbonBox.bottomAnchor),
            toolStrip.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            toolStripWidth,
            scrollView.topAnchor.constraint(equalTo: ribbonBox.bottomAnchor),
            scrollView.bottomAnchor.constraint(equalTo: content.bottomAnchor),
        ])
        // The tool strip on the left, or on the right in a right-to-left application.
        sideConstraints = [
            [toolStrip.leftAnchor.constraint(equalTo: content.leftAnchor), scrollView.leftAnchor.constraint(equalTo: toolStrip.rightAnchor),
             scrollView.rightAnchor.constraint(equalTo: content.rightAnchor)],
            [toolStrip.rightAnchor.constraint(equalTo: content.rightAnchor), scrollView.rightAnchor.constraint(equalTo: toolStrip.leftAnchor),
             scrollView.leftAnchor.constraint(equalTo: content.leftAnchor)],
        ]
        NSLayoutConstraint.activate(sideConstraints[0])
        window.contentView = content
        let toolbar = NSToolbar(identifier: "DocumentToolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        window.toolbar = toolbar
        window.toolbarStyle = .unified
        pagesView.renderer = document.renderer
        pagesView.document = document
        window.initialFirstResponder = pagesView
        watchRibbonFields()
        if !ViewSettings.showsToolStrip { setToolStripShown(false) }
        settingsObserver = NotificationCenter.default.addObserver(forName: ViewSettings.changed, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.applyDirection() }
        }
        NotificationCenter.default.addObserver(self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification,
                                               object: scrollView.contentView)
        scrollView.contentView.postsBoundsChangedNotifications = true
        DispatchQueue.main.async { [weak self] in
            self?.showFormatBar()
            self?.applyDirection()
            self?.fitWidth(nil)
            self?.pagesView.scroll(toPage: 0)
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    func windowDidResize(_ notification: Notification) { pagesView.relayout() }

    @objc func scrolled() { updateLabels(); refreshRulers() }

    func refreshRulers() {
        scrollView.horizontalRulerView?.needsDisplay = true
        scrollView.verticalRulerView?.needsDisplay = true
    }

    /// View › Hide/Show Rulers: for this window; Document Preferences › Rulers Visible sets how it opens.
    @IBAction func toggleRulers(_ sender: Any?) {
        scrollView.rulersVisible.toggle()
        pagesView.relayout()
        window?.invalidateCursorRects(for: scrollView.horizontalRulerView ?? pagesView)
    }

    func windowDidBecomeKey(_ notification: Notification) { useDocumentUnits() }

    /// Distance fields show the active document's units.
    func useDocumentUnits() {
        guard let p = inpDocument?.file?.main.documentPreferences else { return }
        Measure.displayUnit = p.generalUnits
        Measure.characterUnit = p.characterUnits
    }

    func updateLabels() {
        if zoomField.currentEditor() == nil { zoomField.stringValue = "\(Int((pagesView.zoom * 100).rounded()))%" }
        let n = pagesView.renderer?.pages.count ?? 0
        if inpDocument?.showingMasters == true {
            let doubleSided = pagesView.renderer?.setup.doubleSided ?? false
            let k = pagesView.currentPage
            pageScroller.showMaster(!doubleSided ? String(localized: "Master page")
                                    : k == 0 ? String(localized: "Right master") : String(localized: "Left master"))
        } else {
            pageScroller.update(current: n == 0 ? nil : pagesView.currentPage, count: n,
                                firstNumber: inpDocument?.file?.main.pageSetup.firstPageNumber ?? 1)
        }
        masterButton.state = inpDocument?.showingMasters == true ? .on : .off
        toolStrip.update()
    }

    func setZoom(_ z: CGFloat) {
        let page = pagesView.currentPage
        pagesView.zoom = min(8, max(0.1, z))
        pagesView.scroll(toPage: page)
        updateLabels()
        refreshRulers()
    }

    @IBAction func zoomIn(_ sender: Any?) {
        setZoom(Self.zoomSteps.first { $0 > pagesView.zoom + 0.001 } ?? pagesView.zoom)
    }

    @IBAction func zoomOut(_ sender: Any?) {
        setZoom(Self.zoomSteps.last { $0 < pagesView.zoom - 0.001 } ?? pagesView.zoom)
    }

    @IBAction func actualSize(_ sender: Any?) { setZoom(1) }

    @IBAction func fitWidth(_ sender: Any?) {
        guard let r = pagesView.renderer else { return }
        guard r.pageSize.width > 0 else { return }
        setZoom((scrollView.contentSize.width - 2 * pagesView.gap) / pagesView.rowWidth)
    }

    /// View › Fit in Window: one page, or a spread in facing pages, fills the window.
    @IBAction func fitPage(_ sender: Any?) {
        guard let z = fitZoom else { return }
        setZoom(z)
    }

    @IBAction func toggleGuides(_ sender: Any?) { pagesView.showGuides.toggle() }

    @IBAction func nextPage(_ sender: Any?) { pagesView.scrollRow(by: 1); updateLabels() }
    @IBAction func previousPage(_ sender: Any?) { pagesView.scrollRow(by: -1); updateLabels() }

    /// View › Master Page (InPage's Master Page button, Alt+Enter): shows the master pages, where objects
    /// common to every page are made and changed; choosing it again returns to the pages.
    @IBAction func toggleMasterPage(_ sender: Any?) {
        guard let doc = inpDocument else { return }
        doc.showingMasters.toggle()
        pagesView.scroll(toPage: 0)
        updateLabels()
    }

    /// View › Facing Pages: spreads side by side; only for double-sided documents.
    @IBAction func toggleFacingPages(_ sender: Any?) {
        guard let doc = inpDocument else { return }
        let page = pagesView.currentPage
        doc.setFacingPages(!pagesView.facing)
        fitWidth(nil)
        pagesView.scroll(toPage: page)
        updateLabels()
    }

    @IBAction func toggleAutoKashida(_ sender: Any?) {
        guard let doc = inpDocument, let main = doc.file?.main else { return }
        doc.setAutoKashida(!KashidaSettings(main).auto)
    }

    @IBAction func showTypographicPreferences(_ sender: Any?) {
        guard let doc = inpDocument, let main = doc.file?.main, doc.canEditText, let window else { NSSound.beep(); return }
        var sheet: NSWindow?
        let view = TypographyDialog(start: main.typography) { [weak doc] t in
            if let t { doc?.setTypography(t) }
            if let sheet { window.endSheet(sheet) }
        }
        sheet = NSWindow(contentViewController: NSHostingController(rootView: view))
        window.beginSheet(sheet!)
    }

    /// Format › Document Preferences…. The View % shown is the window's; OK sets it.
    @IBAction func showDocumentPreferences(_ sender: Any?) {
        guard let doc = inpDocument, doc.canEditText, let main = doc.file?.main, let window else { NSSound.beep(); return }
        var start = main.documentPreferences
        start.viewPermille = Int((pagesView.zoom * 1000).rounded())
        var sheet: NSWindow?
        let view = DocumentPreferencesDialog(start: start) { [weak self] p in
            if let sheet { window.endSheet(sheet) }
            guard let self, let p else { return }
            doc.setDocumentPreferences(p)
            self.setZoom(CGFloat(p.viewPermille) / 1000)
            if self.scrollView.rulersVisible == p.rulersHidden { self.toggleRulers(nil) }
            self.pagesView.needsDisplay = true
            self.updateLabels()
        }
        sheet = NSWindow(contentViewController: NSHostingController(rootView: view))
        window.beginSheet(sheet!)
    }

    /// The document's text changed: show the new layout, keeping the scroll position.
    func documentChanged() {
        let origin = scrollView.contentView.bounds.origin
        pagesView.renderer = inpDocument?.renderer
        scrollView.contentView.scroll(to: origin)
        scrollView.reflectScrolledClipView(scrollView.contentView)
        pagesView.needsDisplay = true
        pagesView.selectionDidChange(scroll: true)
        updateLabels()
        storyMode?.documentChanged()
        pagesView.validateObjectSelection()
        refreshRulers()
        useDocumentUnits()
    }

    /// Format › Tabs while the keyboard is in the ribbon (the page view isn't in the responder chain then).
    @IBAction func toggleTabMode(_ sender: Any?) { pagesView.toggleTabMode(sender) }

    @IBAction func editStoryText(_ sender: Any?) {
        editStory(at: pagesView.selection.isEmpty && pagesView.selection.lowerBound == 0 ? nil : pagesView.selection.lowerBound)
    }

    @IBAction func showDocumentInfo(_ sender: Any?) {
        guard let doc = inpDocument, let file = doc.file, let window else { return }
        var sheet: NSWindow?
        let start = UserDefaults.standard.object(forKey: "DebugInfoTab") != nil ? UserDefaults.standard.integer(forKey: "DebugInfoTab") : 1
        let view = DocumentInfoView(info: file.documentInfo, general: doc.generalFacts, statistics: doc.statisticsFacts,
                                    done: { [weak doc] result in
            if let result { doc?.setDocumentInfo(result) }
            if let sheet { window.endSheet(sheet) }
        }, tab: start)
        let hosting = NSHostingController(rootView: view)
        sheet = NSWindow(contentViewController: hosting)
        window.beginSheet(sheet!)
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(editStoryText(_:)) { return inpDocument?.file != nil }
        if item.action == #selector(toggleStoryEditor(_:)) {
            item.state = storyMode != nil ? .on : .off
            return inpDocument?.file != nil
        }
        if item.action == #selector(togglePrompting(_:)) {
            item.title = PromptingController.current?.controller === self ? String(localized: "Stop Prompting") : String(localized: "Start Prompting")
            return inpDocument?.renderer != nil
        }
        if item.action == #selector(printStory(_:)) { return storyMode != nil }
        if item.action == #selector(printAny(_:)) {
            item.title = storyMode != nil ? String(localized: "Print Story…") : String(localized: "Print…")
            return inpDocument?.renderer != nil
        }
        if item.action == #selector(exportText(_:)) {
            item.title = InpDocument.exportTitle(selected: !(inpDocument?.selection.isEmpty ?? true))
            return inpDocument?.exportRange != nil
        }
        if item.action == #selector(showInsertPages(_:)) || item.action == #selector(showDocumentSetup(_:))
            || item.action == #selector(showMasterObjects(_:)) { return inpDocument?.canEditText ?? false }
        if item.action == #selector(showDeletePages(_:)) {
            return (inpDocument?.canEditText ?? false) && (inpDocument?.file?.main.pageCount ?? 0) > 1
        }
        if item.action == #selector(toggleTabMode(_:)) { return pagesView.validateMenuItem(item) }
        if item.action == #selector(toggleFormatBar(_:)) {
            item.title = showsFormatBar ? String(localized: "Hide Formatting Bar") : String(localized: "Show Formatting Bar")
            return pagesView.tabMode == nil
        }
        if item.action == #selector(toggleMasterPage(_:)) {
            item.state = inpDocument?.showingMasters == true ? .on : .off
            return inpDocument?.file != nil
        }
        if item.action == #selector(toggleFacingPages(_:)) {
            item.state = pagesView.facing ? .on : .off
            return pagesView.renderer?.setup.doubleSided ?? false
        }
        if item.action == #selector(toggleAutoKashida(_:)) {
            guard let doc = inpDocument, let main = doc.file?.main else { return false }
            item.state = KashidaSettings(main).auto ? .on : .off
            return doc.canEditText
        }
        if item.action == #selector(showTypographicPreferences(_:)) { return inpDocument?.canEditText ?? false }
        if item.action == #selector(showDocumentPreferences(_:)) { return inpDocument?.canEditText ?? false }
        let zooms: [Selector: CGFloat] = [#selector(zoom50(_:)): 0.5, #selector(actualSize(_:)): 1, #selector(zoom200(_:)): 2,
                                          #selector(zoom300(_:)): 3]
        if let action = item.action, let z = zooms[action] {
            item.state = abs(pagesView.zoom - z) < 0.005 ? .on : .off
            return pagesView.renderer != nil
        }
        if item.action == #selector(toggleToolStrip(_:)) {
            item.title = toolStrip.isHidden ? String(localized: "Show Tools") : String(localized: "Hide Tools")
            return true
        }
        if item.action == #selector(toggleRulers(_:)) {
            item.title = scrollView.rulersVisible ? String(localized: "Hide Rulers") : String(localized: "Show Rulers")
            return pagesView.renderer != nil
        }
        if item.action == #selector(toggleGuides(_:)) {
            item.title = pagesView.showGuides ? String(localized: "Hide Guides") : String(localized: "Show Guides")
        }
        return true
    }

    // MARK: toolbar

    private let zoomOutID = NSToolbarItem.Identifier("zoomOut"), zoomInID = NSToolbarItem.Identifier("zoomIn")
    private let zoomID = NSToolbarItem.Identifier("zoomLabel"), pageID = NSToolbarItem.Identifier("pageLabel")
    private let languageID = NSToolbarItem.Identifier("language"), masterID = NSToolbarItem.Identifier("master")
    /// The entry language, as InPage shows "URDU" / "English"; clicking it toggles.
    private lazy var languageButton: NSButton = {
        let b = NSButton(title: EntryLanguage.current.label, target: nil, action: #selector(AppDelegate.toggleLanguage(_:)))
        b.bezelStyle = .toolbar
        b.toolTip = String(localized: "Typing language (⌃⇧Space to switch)")
        b.widthAnchor.constraint(greaterThanOrEqualToConstant: 64).isActive = true
        NotificationCenter.default.addObserver(forName: EntryLanguage.changed, object: nil, queue: .main) { [weak b] _ in
            MainActor.assumeIsolated { b?.title = EntryLanguage.current.label }
        }
        return b
    }()

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        // InPage's status bar: Master Page button, page scroller, view; mirrored in a right-to-left application.
        let ids: [NSToolbarItem.Identifier] = [masterID, pageID, .flexibleSpace, languageID, .space, zoomOutID, zoomID, zoomInID]
        return ViewSettings.applicationRightToLeft ? ids.reversed() : ids
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar) + [.space]
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        let item = NSToolbarItem(itemIdentifier: id)
        switch id {
        case zoomOutID:
            item.image = NSImage(systemSymbolName: "minus.magnifyingglass", accessibilityDescription: nil)
            item.label = String(localized: "Zoom Out"); item.action = #selector(zoomOut(_:)); item.target = self
        case zoomInID:
            item.image = NSImage(systemSymbolName: "plus.magnifyingglass", accessibilityDescription: nil)
            item.label = String(localized: "Zoom In"); item.action = #selector(zoomIn(_:)); item.target = self
        case zoomID:
            item.view = zoomField; item.label = String(localized: "Zoom")
        case pageID:
            item.view = pageScroller; item.label = String(localized: "Page")
        case languageID:
            item.view = languageButton; item.label = String(localized: "Language")
        case masterID:
            item.view = masterButton; item.label = String(localized: "Master Page")
        default:
            return nil
        }
        return item
    }
}

/// File › Document Info: InPage's three pages. General shows the file's facts, Summary the five fields kept in the
/// file, Statistics the document's history and counts.
struct DocumentInfoView: View {
    @State var info: DocumentInfo
    let general: [(String, String)]
    let statistics: [(String, String)]
    let done: (DocumentInfo?) -> Void
    @State var tab = 1
    private let labels = [String(localized: "Title"), String(localized: "Author"), String(localized: "Company"),
                          String(localized: "Keywords"), String(localized: "Template")]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Document Info").font(.headline)
            Picker("", selection: $tab) {
                Text("General").tag(0)
                Text("Summary").tag(1)
                Text("Statistics").tag(2)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            Group {
                switch tab {
                case 0: facts(general)
                case 2: facts(statistics)
                default:
                    Form {
                        ForEach(0..<5, id: \.self) { i in
                            TextField(labels[i], text: Binding(get: { info[field: i] }, set: { info[field: i] = $0 }))
                        }
                        Text("Saved in the document.").font(.footnote).foregroundStyle(.secondary)
                    }
                    .padding(8)
                }
            }
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.06)))
            .frame(height: 230)
            HStack {
                Spacer()
                Button("Cancel") { done(nil) }.keyboardShortcut(.cancelAction)
                Button("OK") { done(info) }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 460)
    }

    private func facts(_ rows: [(String, String)]) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
            ForEach(rows.indices, id: \.self) { i in
                GridRow {
                    Text(rows[i].0).foregroundStyle(.secondary).gridColumnAlignment(.trailing)
                    Text(rows[i].1).textSelection(.enabled).lineLimit(2).truncationMode(.middle)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
