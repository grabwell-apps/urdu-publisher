import AppKit
import Composer
import InpFormat
import SwiftUI

/// Application-wide view settings (Preferences; InPage's Application Preferences): what the right mouse button
/// does, greeking and the guides' colours.
@MainActor enum ViewSettings {
    enum RightButton: Int { case menu = 0, zoom = 1 }
    private static var d: UserDefaults { .standard }
    static let changed = Notification.Name("ViewSettingsChanged")

    /// Settings changed by self-test runs stay here and are never saved.
    static var overrides: [String: Any] = [:]
    private static func value(_ key: String) -> Any? { overrides[key] ?? d.object(forKey: key) }
    private static func store(_ v: Any, _ key: String) {
        if Alerts.headless { overrides[key] = v } else { d.set(v, forKey: key) }
        post()
    }

    static var rightButton: RightButton {
        get { RightButton(rawValue: value("RightButton") as? Int ?? 0) ?? .menu }
        set { store(newValue.rawValue, "RightButton") }
    }
    /// The view Shift+right-click toggles with Actual Size, in percent (InPage's Zoom %).
    static var rightZoomPercent: Int {
        get { let v = value("RightButtonZoom") as? Int ?? 0; return v > 0 ? v : 200 }
        set { store(newValue, "RightButtonZoom") }
    }
    /// Text smaller than this on screen (points at the view's scale) shows as grey bars; 0 is off.
    static var greekTextBelow: Double {
        get { value("GreekTextBelow") as? Double ?? 0 }
        set { store(max(0, newValue), "GreekTextBelow") }
    }
    static var greekPictures: Bool {
        get { value("GreekPictures") as? Bool ?? false }
        set { store(newValue, "GreekPictures") }
    }

    /// Application Preferences › Application Type: right to left puts the tool strip, the vertical ruler, the scroll
    /// bar and the status bar's parts on the other side.
    static var applicationRightToLeft: Bool {
        get { value("ApplicationRightToLeft") as? Bool ?? false }
        set { store(newValue, "ApplicationRightToLeft") }
    }
    /// View › Show/Hide Tools.
    static var showsToolStrip: Bool {
        get { value("ShowToolStrip") as? Bool ?? true }
        set { store(newValue, "ShowToolStrip") }
    }

    /// Edit › Lock Guides: user guides can't be moved with the mouse.
    static var lockGuides: Bool {
        get { value("LockGuides") as? Bool ?? false }
        set { store(newValue, "LockGuides") }
    }

    enum GuideKind: String, CaseIterable { case margin = "Margin", column = "Column", user = "User" }
    static let defaultColours: [GuideKind: NSColor] = [
        .margin: NSColor(srgbRed: 0.85, green: 0.55, blue: 0.85, alpha: 1),
        .column: NSColor(srgbRed: 0.6, green: 0.75, blue: 0.95, alpha: 1),
        .user: NSColor(srgbRed: 0.2, green: 0.75, blue: 0.75, alpha: 1),
    ]
    static func colour(_ k: GuideKind) -> NSColor {
        guard let s = value("GuideColour\(k.rawValue)") as? String else { return defaultColours[k]! }
        let v = s.split(separator: ",").compactMap { Double($0) }
        guard v.count == 3 else { return defaultColours[k]! }
        return NSColor(srgbRed: v[0], green: v[1], blue: v[2], alpha: 1)
    }
    static func setColour(_ k: GuideKind, _ c: NSColor) {
        guard let s = c.usingColorSpace(.sRGB) else { return }
        store("\(s.redComponent),\(s.greenComponent),\(s.blueComponent)", "GuideColour\(k.rawValue)")
    }

    static func restoreDefaults() {
        for k in ["RightButton", "RightButtonZoom", "GreekTextBelow", "GreekPictures", "LockGuides", "ApplicationRightToLeft", "ShowToolStrip"] + GuideKind.allCases.map({ "GuideColour\($0.rawValue)" }) {
            d.removeObject(forKey: k)
        }
        overrides = [:]
        post()
    }

    static func post() { NotificationCenter.default.post(name: changed, object: nil) }

    static func screen(zoom: CGFloat, invisibles: Bool) -> ScreenOptions {
        var o = ScreenOptions()
        o.zoom = Double(zoom)
        o.greekTextBelow = greekTextBelow
        o.greekPictures = greekPictures
        o.showInvisibles = invisibles
        o.marginGuideColour = colour(.margin).cgColor
        o.columnGuideColour = colour(.column).cgColor
        o.userGuideColour = colour(.user).cgColor
        return o
    }
}

/// Preferences › View: the right button, greeking and the guides' colours.
struct ViewPreferencesView: View {
    @State private var right = ViewSettings.rightButton
    @State private var rtl = ViewSettings.applicationRightToLeft
    @State private var zoom = ViewSettings.rightZoomPercent
    @State private var greek = ViewSettings.greekTextBelow
    @State private var greekPictures = ViewSettings.greekPictures
    @State private var margin = Color(nsColor: ViewSettings.colour(.margin))
    @State private var column = Color(nsColor: ViewSettings.colour(.column))
    @State private var user = Color(nsColor: ViewSettings.colour(.user))

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("Right mouse button:", selection: $right) {
                Text("Shows a menu").tag(ViewSettings.RightButton.menu)
                Text("Zooms").tag(ViewSettings.RightButton.zoom)
            }
            .fixedSize()
            .onChange(of: right) { _, v in ViewSettings.rightButton = v }
            HStack(spacing: 6) {
                Text("Shift with the right button goes to")
                TextField("", value: $zoom, format: .number).frame(width: 50)
                    .onChange(of: zoom) { _, v in if (10...800).contains(v) { ViewSettings.rightZoomPercent = v } }
                Text("%")
            }
            .padding(.leading, 20)
            .disabled(right != .zoom)
            Text("Zooms: a right-click toggles Actual Size and Fit in Window; with Shift, the zoom above (again: Actual Size).")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Picker("Application type:", selection: $rtl) {
                Text("Left to right").tag(false)
                Text("Right to left").tag(true)
            }
            .pickerStyle(.radioGroup).horizontalRadioGroupLayout()
            .onChange(of: rtl) { _, v in ViewSettings.applicationRightToLeft = v }
            Text("Right to left puts the tool strip, the vertical scroll bar and the status bar's parts on the other side.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Divider()
            HStack(spacing: 6) {
                Text("Greek text below:")
                TextField("", value: $greek, format: .number.precision(.fractionLength(0...1))).frame(width: 50)
                    .onChange(of: greek) { _, v in ViewSettings.greekTextBelow = v }
                Text("pt on screen (0: never)")
            }
            Toggle("Greek pictures (grey boxes)", isOn: $greekPictures)
                .onChange(of: greekPictures) { _, v in ViewSettings.greekPictures = v }
            Text("Greeking shows small text as grey bars and pictures as grey boxes, on screen only.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Divider()
            HStack(spacing: 16) {
                Text("Guide colours:")
                ColorPicker("Margins", selection: $margin, supportsOpacity: false)
                    .onChange(of: margin) { _, c in ViewSettings.setColour(.margin, NSColor(c)) }
                ColorPicker("Columns", selection: $column, supportsOpacity: false)
                    .onChange(of: column) { _, c in ViewSettings.setColour(.column, NSColor(c)) }
                ColorPicker("User", selection: $user, supportsOpacity: false)
                    .onChange(of: user) { _, c in ViewSettings.setColour(.user, NSColor(c)) }
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: zoom

extension DocumentWindowController {
    @IBAction func zoom50(_ sender: Any?) { setZoom(0.5) }
    @IBAction func zoom200(_ sender: Any?) { setZoom(2) }
    @IBAction func zoom300(_ sender: Any?) { setZoom(3) }

    /// The zoom that fits a page (or a spread in facing pages) in the window.
    var fitZoom: CGFloat? {
        guard let r = pagesView.renderer, r.pageSize.width > 0 else { return nil }
        return min((scrollView.contentSize.width - 2 * pagesView.gap) / pagesView.rowWidth,
                   (scrollView.contentSize.height - 2 * pagesView.gap) / r.pageSize.height)
    }

    /// Sets the zoom keeping the document point `p` (in the pages view) where it is in the window.
    func setZoom(_ z: CGFloat, keeping p: CGPoint) {
        let rects = pagesView.pageRects
        guard let i = rects.firstIndex(where: { $0.insetBy(dx: -pagesView.sideMargin, dy: -pagesView.rowGap / 2).contains(p) }) else {
            setZoom(z); return
        }
        let inView = CGPoint(x: p.x - pagesView.visibleRect.minX, y: p.y - pagesView.visibleRect.minY)
        let pagePoint = CGPoint(x: (p.x - rects[i].minX) / pagesView.zoom, y: (p.y - rects[i].minY) / pagesView.zoom)
        pagesView.zoom = min(8, max(0.1, z))
        let r = pagesView.pageRects[i]
        let q = CGPoint(x: r.minX + pagePoint.x * pagesView.zoom, y: r.minY + pagePoint.y * pagesView.zoom)
        pagesView.scroll(CGPoint(x: max(0, q.x - inView.x), y: max(0, q.y - inView.y)))
        updateLabels()
    }

    /// The right button as a zoom tool: a right-click toggles Actual Size and Fit in Window (from any other view it
    /// goes to Actual Size); Shift+right-click goes to the chosen zoom (200%), or from there to Actual Size. The
    /// point clicked stays in place.
    func rightButtonZoom(at p: CGPoint, shift: Bool) {
        let z = pagesView.zoom, chosen = CGFloat(ViewSettings.rightZoomPercent) / 100
        // Help: Shift+right-click goes to 200% from any view, and back to Actual from there.
        let target: CGFloat = shift ? (abs(z - chosen) < 0.005 ? 1 : chosen)
                                    : (abs(z - 1) < 0.005 ? (fitZoom ?? 1) : 1)
        setZoom(target, keeping: p)
    }

    /// The view field: a percentage typed and Return.
    @objc func zoomFieldEntered(_ sender: NSTextField) {
        let t = sender.stringValue.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "%", with: "")
        guard let v = Double(t.replacingOccurrences(of: ",", with: ".")) else {
            refuse(String(localized: "Value not typed properly.")); return
        }
        guard (10...800).contains(v) else {
            refuse(String(format: String(localized: "Value out of range. Minimum allowed is %@ and Maximum allowed is %@."), "10%", "800%"))
            return
        }
        setZoom(v / 100)
        window?.makeFirstResponder(pagesView)
    }

    private func refuse(_ message: String) {
        updateLabels()
        let a = NSAlert()
        a.messageText = message
        a.addButton(withTitle: String(localized: "OK"))
        Alerts.run(a, for: window) { _ in }
    }

    /// Window › View Percentage (InPage's Window › View, Ctrl+F12): the keyboard goes to the view field.
    @IBAction func focusZoomField(_ sender: Any?) {
        window?.makeFirstResponder(zoomField)
        zoomField.selectText(nil)
    }
}

// MARK: right button, context menu, scrolling

extension PagesView {
    var windowController: DocumentWindowController? { window?.windowController as? DocumentWindowController }

    @objc func toggleInvisibles(_ sender: Any?) { showInvisibles.toggle() }

    override func rightMouseDown(with event: NSEvent) {
        CompletionPanel.shared.hide()
        if ViewSettings.rightButton == .zoom, let c = windowController {
            c.rightButtonZoom(at: convert(event.locationInWindow, from: nil), shift: event.modifierFlags.contains(.shift))
            return
        }
        super.rightMouseDown(with: event)
    }

    /// Right-click: a misspelt word's suggestions, else the common commands for the tool in use, then the view
    /// sizes.
    override func menu(for event: NSEvent) -> NSMenu? {
        if let m = spellingMenu(at: event) { return m }
        return contextMenu()
    }

    func contextMenu() -> NSMenu {
        let m = NSMenu()
        func add(_ title: String, _ action: Selector) {
            m.addItem(NSMenuItem(title: title, action: action, keyEquivalent: ""))
        }
        add(String(localized: "Cut"), #selector(NSText.cut(_:)))
        add(String(localized: "Copy"), #selector(NSText.copy(_:)))
        add(String(localized: "Paste"), #selector(NSText.paste(_:)))
        if tool == .arrow {
            add(String(localized: "Delete"), #selector(PagesView.delete(_:)))
            m.addItem(.separator())
            add(String(localized: "Object Attributes…"), #selector(PagesView.showObjectDialog(_:)))
            add(String(localized: "Bring to Front"), #selector(PagesView.bringObjectsToFront(_:)))
            add(String(localized: "Send to Back"), #selector(PagesView.sendObjectsToBack(_:)))
            add(String(localized: "Group"), #selector(PagesView.groupObjects(_:)))
            add(String(localized: "Ungroup"), #selector(PagesView.ungroupObjects(_:)))
            add(String(localized: "Lock Objects"), #selector(PagesView.toggleObjectLock(_:)))
        } else {
            m.addItem(.separator())
            add(String(localized: "Character…"), #selector(PagesView.showCharacterDialog(_:)))
            add(String(localized: "Paragraph…"), #selector(PagesView.showParagraphDialog(_:)))
            add(String(localized: "Style Sheets…"), #selector(PagesView.showStyleSheets(_:)))
        }
        m.addItem(.separator())
        add(String(localized: "Fit in Window"), #selector(DocumentWindowController.fitPage(_:)))
        add("50%", #selector(DocumentWindowController.zoom50(_:)))
        add(String(localized: "Actual Size"), #selector(DocumentWindowController.actualSize(_:)))
        add("200%", #selector(DocumentWindowController.zoom200(_:)))
        add("300%", #selector(DocumentWindowController.zoom300(_:)))
        return m
    }

    /// Shift+Page Up/Down scroll a line; Control+Page Up/Down scroll left and right by a window's width, with Shift
    /// by a line (InPage's Ctrl keys). True when the key was taken.
    func scrollKey(_ event: NSEvent) -> Bool {
        guard let key = event.specialKey else { return false }
        let flags = event.modifierFlags.intersection([.shift, .control, .option, .command])
        // InPage's view keys: F5 Fit in Window and F7 Actual Size, beside the menu's F6 (50%) and F8 (200%).
        if flags.isEmpty, key == .f5 || key == .f7 {
            if key == .f5 { windowController?.fitPage(nil) } else { windowController?.actualSize(nil) }
            return true
        }
        guard key == .pageUp || key == .pageDown else { return false }
        // InPage's Alt+Page Up/Down: the previous or next page, as the menu's Page Up/Down.
        if flags == [.option] {
            if key == .pageDown { windowController?.nextPage(nil) } else { windowController?.previousPage(nil) }
            return true
        }
        guard flags == [.shift] || flags == [.control] || flags == [.control, .shift] else { return false }
        let line = 16 * zoom, sign: CGFloat = key == .pageDown ? 1 : -1
        let v = visibleRect
        var o = v.origin
        if flags.contains(.control) { o.x += sign * (flags.contains(.shift) ? line : v.width * 0.9) }
        else { o.y += sign * line }
        o.x = min(max(0, o.x), max(0, bounds.width - v.width))
        o.y = min(max(0, o.y), max(0, bounds.height - v.height))
        scroll(o)
        return true
    }

    /// Option+Command+drag moves the view like a hand (InPage's Ctrl+drag). True when the drag was taken.
    func handScroll(_ event: NSEvent) -> Bool {
        guard event.modifierFlags.contains([.option, .command]), let window else { return false }
        NSCursor.closedHand.push()
        defer { NSCursor.pop() }
        var last = event.locationInWindow
        while let e = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            if e.type == .leftMouseUp { break }
            let p = e.locationInWindow
            var o = visibleRect.origin
            o.x -= p.x - last.x
            o.y += p.y - last.y
            o.x = min(max(0, o.x), max(0, bounds.width - visibleRect.width))
            o.y = min(max(0, o.y), max(0, bounds.height - visibleRect.height))
            scroll(o)
            last = p
        }
        return true
    }
}
