import AppKit
import Composer

// Edit › Start Prompting (B-20, T-04): the story at the text cursor in a full-screen black window, scrolled by itself
// for a newsreader. The rules (keys, speeds, the 10 ms step) are Composer's Prompter.

/// The borderless window covering the document's screen. It takes the keyboard although it has no title bar.
final class PromptingWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

/// The black view under the text: it holds the keyboard and passes every key to the prompting.
final class PromptingView: NSView {
    weak var prompting: PromptingController?
    override var acceptsFirstResponder: Bool { true }
    override var isOpaque: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.setFill()
        dirtyRect.fill()
    }

    override func keyDown(with event: NSEvent) {
        MainActor.assumeIsolated { prompting?.key(event) }
    }

    override func keyUp(with event: NSEvent) {
        MainActor.assumeIsolated { prompting?.key(event) }
    }
}

/// One prompting session. Only one runs at a time; it ends on Escape, on choosing Start Prompting again (the menu
/// reads Stop Prompting), or when another window or app comes to the front.
@MainActor final class PromptingController: NSObject, NSWindowDelegate, NSMenuItemValidation {
    static private(set) var current: PromptingController?

    weak var controller: DocumentWindowController?
    /// Nil in headless checks: the views are laid out but never shown.
    private(set) var window: PromptingWindow?
    let view = PromptingView()
    let scrollView = NSScrollView()
    let textView = NSTextView()
    private(set) var model: Prompter
    private var timer: Timer?
    private var lastTick = Date()
    private var carried = 0.0
    private var ending = false
    private var savedOptions: NSApplication.PresentationOptions = []
    /// The screen size used by headless checks.
    static let headlessSize = NSSize(width: 1440, height: 900)

    /// Edit › Start Prompting for this document window: the story at `position`.
    @discardableResult
    static func start(for controller: DocumentWindowController, story: Range<Int>, at position: Int) -> PromptingController? {
        guard current == nil, let r = controller.inpDocument?.renderer, !story.isEmpty else { return nil }
        let p = PromptingController(controller: controller, renderer: r, story: story, at: position)
        current = p
        p.show()
        return p
    }

    private init(controller: DocumentWindowController, renderer r: PageRenderer, story: Range<Int>, at position: Int) {
        self.controller = controller
        let screen = controller.window?.screen ?? NSScreen.main
        let frame = Alerts.headless ? NSRect(origin: .zero, size: Self.headlessSize) : (screen?.frame ?? NSRect(origin: .zero, size: Self.headlessSize))
        model = Prompter(speedSetting: StoryEditorSettings.promptingSpeed, contentHeight: 0, viewHeight: frame.height)
        super.init()
        view.frame = NSRect(origin: .zero, size: frame.size)
        view.prompting = self
        scrollView.frame = view.bounds
        scrollView.autoresizingMask = [.width, .height]
        scrollView.hasVerticalScroller = false
        scrollView.hasHorizontalScroller = false
        scrollView.drawsBackground = true
        scrollView.backgroundColor = .black
        scrollView.borderType = .noBorder
        textView.isEditable = false
        textView.isSelectable = false
        textView.drawsBackground = true
        textView.backgroundColor = .black
        // The sides keep a tenth of the screen each; the last line can come up to the middle of the screen.
        textView.textContainerInset = NSSize(width: frame.width * 0.1, height: 40)
        textView.isVerticallyResizable = true
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.minSize = .zero
        textView.frame = NSRect(x: 0, y: 0, width: frame.width, height: 0)
        scrollView.documentView = textView
        view.addSubview(scrollView)
        // The story's text as the Story Editor shows it (Nastaliq in a Naskh font), twice its size, white on black.
        let size = Prompter.textSize(storyEditorSize: StoryEditorSettings.fontSize)
        let text = NSMutableAttributedString(attributedString: StoryText.attributed(r, story, size: size))
        text.addAttribute(.foregroundColor, value: NSColor.white, range: NSRange(location: 0, length: text.length))
        for (k, u) in r.units[story].enumerated() where StoryText.isObjectMarker(u) {
            text.addAttribute(.foregroundColor, value: NSColor.gray, range: NSRange(location: k, length: 1))
        }
        textView.textStorage?.setAttributedString(text)
        if let lm = textView.layoutManager, let tc = textView.textContainer { lm.ensureLayout(for: tc) }
        textView.sizeToFit()
        textView.frame.size.height += frame.height / 2
        model.contentHeight = textView.frame.height
        model.viewHeight = scrollView.contentView.bounds.height
        // It starts with the line holding the text cursor at the top.
        let offset = min(max(0, position - story.lowerBound), max(0, text.length - 1))
        var start = 0.0
        if offset > 0, let lm = textView.layoutManager {
            let glyph = lm.glyphIndexForCharacter(at: offset)
            start = Double(lm.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).minY)
        }
        model = Prompter(speedSetting: StoryEditorSettings.promptingSpeed, contentHeight: model.contentHeight,
                         viewHeight: model.viewHeight, position: start)
        moveText()
    }

    private func show() {
        NSLog("prompting: started, story %d characters, position %.0f of %.0f, %.0f pt/s a step%@", textView.string.utf16.count,
              model.position, model.maxPosition, model.step, Alerts.headless ? " (headless: not shown)" : "")
        guard !Alerts.headless else { return }
        let screen = controller?.window?.screen ?? NSScreen.main
        let w = PromptingWindow(contentRect: screen?.frame ?? view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.backgroundColor = .black
        w.contentView = view
        w.delegate = self
        w.collectionBehavior = [.fullScreenNone, .moveToActiveSpace]
        window = w
        // The menu bar and Dock step aside and come back when the pointer goes to the screen's edge.
        savedOptions = NSApp.presentationOptions
        NSApp.presentationOptions = [.autoHideDock, .autoHideMenuBar]
        w.setFrame(screen?.frame ?? view.frame, display: true)
        w.makeKeyAndOrderFront(nil)
        w.makeFirstResponder(view)
    }

    /// A key pressed or released in the prompting window.
    func key(_ event: NSEvent) {
        let up = event.type == .keyUp
        let k = Prompter.key(keyCode: event.keyCode, control: event.modifierFlags.contains(.control), keyUp: up)
        if up && k == .other { return }
        if event.isARepeat && k == .spaceDown { return }
        press(k)
    }

    func press(_ k: Prompter.Key) {
        if model.press(k) == .end { end(reason: "escape"); return }
        moveText()
        syncTimer()
    }

    /// The 10 ms timer runs only while the text is moving. Each firing moves the text by the 10 ms steps that have
    /// passed, so a late firing doesn't slow it down.
    private func syncTimer() {
        if model.moving, timer == nil {
            lastTick = Date()
            carried = 0
            let t = Timer(timeInterval: Prompter.tickSeconds, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.timerFired() }
            }
            t.tolerance = 0
            RunLoop.main.add(t, forMode: .common)
            timer = t
        } else if !model.moving, let t = timer {
            t.invalidate()
            timer = nil
        }
    }

    private func timerFired() {
        let now = Date()
        carried += now.timeIntervalSince(lastTick)
        lastTick = now
        let steps = Int(carried / Prompter.tickSeconds)
        guard steps > 0 else { return }
        carried -= Double(steps) * Prompter.tickSeconds
        tick(steps)
    }

    /// `count` steps of the timer at once (headless checks drive them this way).
    func tick(_ count: Int) {
        model.tick(count)
        moveText()
    }

    private func moveText() {
        let clip = scrollView.contentView
        clip.scroll(to: NSPoint(x: 0, y: model.position))
        scrollView.reflectScrolledClipView(clip)
    }

    /// Ends prompting: the window closes and the document window comes back to the front.
    func end(reason: String) {
        guard !ending else { return }
        ending = true
        timer?.invalidate()
        timer = nil
        if let w = window {
            w.delegate = nil
            w.orderOut(nil)
            NSApp.presentationOptions = savedOptions
            w.close()
            if reason != "switched away" { controller?.window?.makeKeyAndOrderFront(nil) }
        }
        window = nil
        if Self.current === self { Self.current = nil }
        NSLog("prompting: ended (%@) at %.0f", reason, model.position)
    }

    // Another window or app came to the front.
    func windowDidResignKey(_ notification: Notification) { end(reason: "switched away") }

    /// Edit › Stop Prompting, from the prompting window itself (the window's delegate is in the menus' path).
    @IBAction func togglePrompting(_ sender: Any?) { end(reason: "menu") }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(togglePrompting(_:)) { item.title = String(localized: "Stop Prompting") }
        return true
    }

    func describe() -> String {
        String(format: "position %.1f of %.1f, speed %.1f pt/s (%d half steps), %@, %@%@", model.position, model.maxPosition,
               model.speed, model.halfSteps, model.running ? "running" : "stopped", model.forward ? "forward" : "back",
               model.paused ? ", paused" : "")
    }

    /// -DebugPrompting steps after Edit › Start Prompting: keys sent as key events to the prompting view (`v` Down,
    /// `^` Up, `+`/`-` keypad, `mainplus`/`mainminus` the main keys' = and −, `pgup`, `pgdn`, `ctrl-pgup`, `ctrl-pgdn`, `space`
    /// held, `spaceup` released, `esc`), `ticks=N` steps of the timer at once, `wait=S` seconds of the real timer,
    /// `switch` (another window comes to the front), `menu` (Start Prompting chosen again), `menutitle` (logs the
    /// Edit menu's title) and `picture=PATH` (the screen as a PNG). Each step is logged.
    static func debug(_ spec: String, controller wc: DocumentWindowController) {
        for step in spec.split(separator: ";").map(String.init) where !step.isEmpty {
            let parts = step.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            let value = parts.count > 1 ? parts[1] : ""
            let p = current
            switch parts[0] {
            case "start", "menu": wc.togglePrompting(nil)
            case "ticks": p?.tick(Int(value) ?? 0)
            case "wait":
                let y0 = p?.model.position ?? 0
                RunLoop.main.run(until: Date().addingTimeInterval(Double(value) ?? 1))
                NSLog("prompting: moved %.1f pt in %@ s", (p?.model.position ?? 0) - y0, value)
            case "switch": p?.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification))
            case "menutitle":
                let item = NSMenuItem(title: "", action: #selector(DocumentWindowController.togglePrompting(_:)), keyEquivalent: "")
                _ = wc.validateMenuItem(item)
                NSLog("prompting: menu reads %@", item.title)
            case "picture":
                // The prompting screen drawn into a PNG (never shown).
                if let v = p?.view, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
                    v.cacheDisplay(in: v.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: value))
                }
            default:
                let keys: [String: (UInt16, String, NSEvent.ModifierFlags, NSEvent.EventType)] = [
                    "v": (0x7D, String(UnicodeScalar(NSDownArrowFunctionKey)!), [.function, .numericPad], .keyDown),
                    "^": (0x7E, String(UnicodeScalar(NSUpArrowFunctionKey)!), [.function, .numericPad], .keyDown),
                    "+": (0x45, "+", [.numericPad], .keyDown), "-": (0x4E, "-", [.numericPad], .keyDown),
                    "mainplus": (0x18, "=", [], .keyDown), "mainminus": (0x1B, "-", [], .keyDown),
                    "pgup": (0x74, String(UnicodeScalar(NSPageUpFunctionKey)!), [.function], .keyDown),
                    "pgdn": (0x79, String(UnicodeScalar(NSPageDownFunctionKey)!), [.function], .keyDown),
                    "ctrl-pgup": (0x74, String(UnicodeScalar(NSPageUpFunctionKey)!), [.function, .control], .keyDown),
                    "ctrl-pgdn": (0x79, String(UnicodeScalar(NSPageDownFunctionKey)!), [.function, .control], .keyDown),
                    "space": (0x31, " ", [], .keyDown), "spaceup": (0x31, " ", [], .keyUp), "esc": (0x35, "\u{1B}", [], .keyDown),
                ]
                guard let (code, chars, flags, type) = keys[parts[0]] else { NSLog("prompting: unknown step %@", step); continue }
                if let e = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags, timestamp: 0,
                                            windowNumber: p?.window?.windowNumber ?? 0, context: nil, characters: chars,
                                            charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code) {
                    if type == .keyUp { p?.view.keyUp(with: e) } else { p?.view.keyDown(with: e) }
                }
            }
            NSLog("prompting step %@: %@", step, current.map { $0.describe() } ?? "not prompting")
        }
    }
}

extension DocumentWindowController {
    /// Edit › Start Prompting: the story at the text cursor (or the Story Editor's story) in a full-screen black
    /// window; choosing it again (Stop Prompting) ends it.
    @IBAction func togglePrompting(_ sender: Any?) {
        if let p = PromptingController.current { p.end(reason: "menu"); return }
        guard let r = inpDocument?.renderer else { NSSound.beep(); return }
        storyMode?.pushSelection()
        let sel = pagesView.selection
        let pos = storyMode?.story.lowerBound == nil && sel.isEmpty && sel.lowerBound == 0
            ? firstTextPositionOnCurrentPage() ?? 0 : sel.lowerBound
        guard let story = storyMode?.story ?? r.storyRange(at: pos), !story.isEmpty,
              PromptingController.start(for: self, story: story, at: max(pos, story.lowerBound)) != nil else { NSSound.beep(); return }
    }
}
