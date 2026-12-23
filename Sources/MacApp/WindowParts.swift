import AppKit
import Composer
import InpFormat

// The tool strip, the status bar's Master Page button, Window › Ribbon, Cascade, Tile and Close All and the
// application direction.

/// InPage's Tool Strip beside the pages: one button per tool, the current one pressed. It sits on the left in a
/// left-to-right application and on the right in a right-to-left one; View › Hide Tools hides it.
final class ToolStrip: NSView {
    weak var pages: PagesView?
    private var buttons: [(PageTool, NSButton)] = []
    static let width: CGFloat = 34

    static let tools: [(PageTool, String, String)] = [
        (.arrow, "cursorarrow", "Arrow"), (.text, "character.cursor.ibeam", "Text (I-Beam)"),
        (.rotate, "rotate.right", "Rotation"), (.link, "link", "Link Text Boxes"), (.unlink, "personalhotspot.slash", "Unlink Text Boxes"),
        (.textBox, "doc.plaintext", "Text Box"), (.titleBox, "textformat", "Title Text Box"),
        (.pictureBox, "photo", "Rectangular Picture Box"), (.ellipsePictureBox, "circle.dashed", "Elliptical Picture Box"),
        (.roundPictureBox, "app", "Rounded Picture Box"), (.rectangle, "rectangle", "Rectangle"), (.ellipse, "circle", "Ellipse"),
        (.roundRectangle, "rectangle.roundedtop", "Rounded Rectangle"), (.line, "line.diagonal", "Line"),
        (.polygon, "pentagon", "Polygon"), (.bezier, "point.topleft.down.to.point.bottomright.curvepath", "Bezier Polygon"),
        (.freehand, "scribble", "Freehand"),
    ]

    init(pages: PagesView) {
        self.pages = pages
        super.init(frame: .zero)
        clipsToBounds = true
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.spacing = 2
        stack.edgeInsets = NSEdgeInsets(top: 6, left: 3, bottom: 6, right: 3)
        stack.translatesAutoresizingMaskIntoConstraints = false
        for (k, (tool, symbol, name)) in Self.tools.enumerated() {
            let title = String(localized: String.LocalizationValue(name))
            let image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
                ?? NSImage(systemSymbolName: "square.dashed", accessibilityDescription: title)!
            let b = NSButton(image: image, target: self, action: #selector(choose(_:)))
            b.bezelStyle = .toolbar
            b.setButtonType(.pushOnPushOff)
            b.tag = tool.rawValue
            b.toolTip = title
            b.widthAnchor.constraint(equalToConstant: 28).isActive = true
            b.heightAnchor.constraint(equalToConstant: 24).isActive = true
            stack.addArrangedSubview(b)
            buttons.append((tool, b))
            // Gaps between the selection tools, the linking tools and the creation tools.
            if k == 2 || k == 4 { stack.setCustomSpacing(10, after: b) }
        }
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
        update()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        dirtyRect.intersection(bounds).fill()
        NSColor.separatorColor.setFill()
        let x = userInterfaceLayoutDirection == .rightToLeft ? bounds.minX : bounds.maxX - 1
        NSRect(x: x, y: bounds.minY, width: 1, height: bounds.height).fill()
    }

    @objc func choose(_ sender: NSButton) {
        guard let pages, let tool = PageTool(rawValue: sender.tag) else { return }
        let item = NSMenuItem()
        item.tag = tool.rawValue
        switch tool {
        case .arrow: pages.chooseArrowTool(item)
        case .text: pages.chooseTextTool(item)
        case .rotate: pages.chooseRotationTool(item)
        case .link, .unlink: pages.chooseLinkTool(item)
        default: pages.chooseDrawingTool(item)
        }
        pages.window?.makeFirstResponder(pages)
        update()
    }

    /// The current tool pressed; tools the page view can't use now greyed (as the Tools menu).
    func update() {
        guard let pages else { return }
        for (tool, b) in buttons {
            b.state = pages.tool == tool ? .on : .off
            let probe = NSMenuItem()
            probe.tag = tool.rawValue
            switch tool {
            case .arrow: probe.action = #selector(PagesView.chooseArrowTool(_:))
            case .text: probe.action = #selector(PagesView.chooseTextTool(_:))
            case .rotate: probe.action = #selector(PagesView.chooseRotationTool(_:))
            case .link, .unlink: probe.action = #selector(PagesView.chooseLinkTool(_:))
            default: probe.action = #selector(PagesView.chooseDrawingTool(_:))
            }
            b.isEnabled = pages.validateMenuItem(probe)
        }
    }
}

extension DocumentWindowController {
    /// Lays the window out for the application's direction and rebuilds the status bar in that order.
    func applyDirection() {
        let rtl = ViewSettings.applicationRightToLeft
        let dir: NSUserInterfaceLayoutDirection = rtl ? .rightToLeft : .leftToRight
        guard let content = window?.contentView else { return }
        let changed = scrollView.userInterfaceLayoutDirection != dir
        NSLayoutConstraint.deactivate(sideConstraints[rtl ? 0 : 1])
        NSLayoutConstraint.activate(sideConstraints[rtl ? 1 : 0])
        content.layoutSubtreeIfNeeded()
        scrollView.userInterfaceLayoutDirection = dir
        toolStrip.userInterfaceLayoutDirection = dir
        toolStrip.needsDisplay = true
        scrollView.tile()
        if changed, let window, let old = window.toolbar {
            let t = NSToolbar(identifier: old.identifier)
            t.delegate = self
            t.displayMode = .iconOnly
            t.isVisible = old.isVisible
            window.toolbar = t
            // The ribbon's hosting view doesn't redraw after the toolbar changes: put it back.
            if pagesView.tabMode == nil { showFormatBar() }
        }
        refreshRulers()
    }

    /// View › Hide/Show Tools.
    @IBAction func toggleToolStrip(_ sender: Any?) {
        setToolStripShown(toolStrip.isHidden)
        ViewSettings.showsToolStrip = !toolStrip.isHidden
    }

    func setToolStripShown(_ on: Bool) {
        toolStrip.isHidden = !on
        toolStripWidth.constant = on ? ToolStrip.width : 0
        window?.contentView?.layoutSubtreeIfNeeded()
        pagesView.relayout()
    }

    /// Window › Ribbon (InPage's F12): the keyboard goes to the ribbon field last edited, else the first one. Tab
    /// moves between the fields; Return in a field goes back to the document.
    @IBAction func focusRibbon(_ sender: Any?) {
        if !showsFormatBar && pagesView.tabMode == nil { toggleFormatBar(nil) }
        func fields(in v: NSView) -> [NSTextField] {
            v.subviews.flatMap { s -> [NSTextField] in
                if let f = s as? NSTextField, f.isEditable, !f.isHidden { return [f] }
                return fields(in: s)
            }
        }
        let all = fields(in: ribbonBox)
        let target = lastRibbonField.flatMap { f in all.first { $0 === f } } ?? all.first
        guard let target else { NSSound.beep(); return }
        window?.makeFirstResponder(target)
        target.selectText(nil)
    }

    /// Remembers the ribbon field edited last, and sends Return back to the document.
    func watchRibbonFields() {
        let nc = NotificationCenter.default
        ribbonObservers = [
            nc.addObserver(forName: NSControl.textDidBeginEditingNotification, object: nil, queue: .main) { [weak self] n in
                MainActor.assumeIsolated {
                    guard let self, let f = n.object as? NSTextField, f.isDescendant(of: self.ribbonBox) else { return }
                    self.lastRibbonField = f
                }
            },
            nc.addObserver(forName: NSControl.textDidEndEditingNotification, object: nil, queue: .main) { [weak self] n in
                MainActor.assumeIsolated {
                    guard let self, let f = n.object as? NSTextField, f.isDescendant(of: self.ribbonBox),
                          (n.userInfo?["NSTextMovement"] as? Int) == NSTextMovement.return.rawValue else { return }
                    DispatchQueue.main.async { self.window?.makeFirstResponder(self.pagesView) }
                }
            },
        ]
    }
}

// MARK: Window › Cascade, Tile, Close All

extension AppDelegate {
    /// The document windows on screen, front to back.
    var documentWindows: [NSWindow] {
        NSApp.orderedWindows.filter { $0.windowController is DocumentWindowController && $0.isVisible && !$0.isMiniaturized }
    }

    /// Window › Cascade: the document windows overlapping down and across from the screen's top-left corner, the
    /// front one last.
    @IBAction func cascadeWindows(_ sender: Any?) {
        guard let screen = NSScreen.main?.visibleFrame else { return }
        let wins = Array(documentWindows.reversed())
        let size = NSSize(width: min(980, screen.width * 0.8), height: min(820, screen.height * 0.85))
        var top = NSPoint(x: screen.minX, y: screen.maxY)
        for w in wins {
            w.setFrame(NSRect(x: top.x, y: top.y - size.height, width: size.width, height: size.height), display: true)
            top = NSPoint(x: top.x + 26, y: top.y - 26)
            if top.x + size.width > screen.maxX || top.y - size.height < screen.minY { top = NSPoint(x: screen.minX, y: screen.maxY) }
            w.orderFront(nil)
        }
    }

    /// Window › Tile: the document windows side by side in rows filling the screen.
    @IBAction func tileWindows(_ sender: Any?) {
        guard let screen = NSScreen.main?.visibleFrame else { return }
        let wins = documentWindows
        guard !wins.isEmpty else { return }
        let cols = Int(Double(wins.count).squareRoot().rounded(.up)), rows = (wins.count + cols - 1) / cols
        let w = screen.width / CGFloat(cols), h = screen.height / CGFloat(rows)
        for (k, win) in wins.enumerated() {
            let c = k % cols, r = k / cols
            let frame = NSRect(x: screen.minX + CGFloat(c) * w, y: screen.maxY - CGFloat(r + 1) * h, width: w, height: h)
            win.setFrame(frame.intersection(screen), display: true)
        }
    }

    /// Window › Close All: every document closes, asking first about each one with unsaved changes.
    @IBAction func closeAllDocuments(_ sender: Any?) {
        NSDocumentController.shared.closeAllDocuments(withDelegate: nil, didCloseAllSelector: nil, contextInfo: nil)
    }
}
