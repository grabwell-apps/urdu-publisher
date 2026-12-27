import AppKit
import Composer

import InpFormat

/// All pages of a document, one under the other, at a zoom factor; in facing pages, spreads one under the other.
final class PagesView: NSView {
    var renderer: PageRenderer? { didSet { relayout() } }
    var zoom: CGFloat = 1 { didSet { relayout() } }
    /// View › Show/Hide Guides, Snap to Guides and Edit › Lock Guides: this window's own, as every window starts
    /// whenever a document opens (guides shown, snap on, unlocked); never saved (K-05, K-10, K-11).
    var showGuides = WindowGuides.onOpen.shown { didSet { needsDisplay = true } }
    var snapsToGuides = WindowGuides.onOpen.snap
    var guidesLocked = WindowGuides.onOpen.locked { didSet { window?.invalidateCursorRects(for: self) } }
    /// View › Show Index Entries: flags at the index fields, on screen only.
    var showIndexEntries = false { didSet { needsDisplay = true } }
    /// View › Show Invisibles: spaces, tabs and paragraph ends marked, on screen only.
    var showInvisibles = false { didSet { needsDisplay = true } }
    /// A guide being dragged from a ruler or moved, and the origin's cross being placed.
    var guideDraft: GuideDraft?
    var originDraft: CGPoint?
    private var viewObserver: NSObjectProtocol?
    /// Words flagged by Check Spelling While Typing, for the text they were found in.
    var spellCache: SpellCache?
    private var spellObserver: NSObjectProtocol?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil, spellObserver == nil else { return }
        viewObserver = NotificationCenter.default.addObserver(forName: ViewSettings.changed, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.needsDisplay = true }
        }
        spellObserver = NotificationCenter.default.addObserver(forName: Spelling.changed, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.spellCache = nil; self?.needsDisplay = true }
        }
    }
    let gap: CGFloat = 24
    /// The document whose text is typed into (see PageEditing.swift).
    weak var document: InpDocument?
    /// Where the selection started; the other end moves.
    var anchor = 0
    /// Horizontal page position kept while moving up and down.
    var desiredX: Double?
    /// Text an input method is composing, not yet in the document.
    var markedText: NSAttributedString?
    let caretView = NSTextInsertionIndicator(frame: .zero)
    /// Tab mode (Format › Tabs): the ribbon's state while it is on.
    var tabMode: TabModeModel?
    /// A stop is being dragged: don't re-read the stops from the document meanwhile.
    var trackingTab = false
    /// The tool in use: the I-beam edits text, the arrow picks, moves and resizes objects.
    var tool: PageTool = .text {
        didSet {
            guard tool != oldValue else { return }
            // The Rotation tool turns what the arrow picked: the picks stay between the two.
            if !([tool, oldValue].allSatisfy { $0 == .arrow || $0 == .rotate }) { selectedObjects = [] }
            objectDrag = nil; creation = nil; linkSource = nil; placing = nil; rotationDrag = nil; pastingObjects = nil; pathDraft = nil
            updateCaret()
            windowController?.toolStrip.update()
            window?.invalidateCursorRects(for: self)
            needsDisplay = true
            refreshObjectBar()
        }
    }
    /// Objects picked with the arrow tool, in the order picked.
    var selectedObjects: [ObjectRef] = [] {
        didSet {
            guard selectedObjects != oldValue else { return }
            if selectedObjects.count != 1 { pictureMode = false }
            refreshObjectBar()
            window?.invalidateCursorRects(for: self)
        }
    }
    /// A picture box picked from inside: the ribbon shows the picture's values.
    var pictureMode = false
    /// Edit › Paste with objects on the clipboard: they wait for the click that places them.
    var pastingObjects: ObjectClip?
    /// The picture being moved inside its box.
    var pictureDrag: PictureDrag?
    var objectDrag: ObjectDrag?
    var creation: ObjectCreation?
    /// The object dialog shown as a sheet.
    var objectSheet: NSWindow?
    var creationShift = false
    /// File › Place…: the picture waiting for the click that places it.
    var placing: URL?
    /// Whether the placed picture keeps its file path (not for scans, whose files are temporary).
    var placingLinked = true
    /// The undo name for a picture placed with a click when it isn't a file's (Scan Image, Clip Art).
    var placingActionName: String?
    /// Linking tool: the box picked first, which the next box clicked will follow.
    var linkSource: ObjectRef?
    /// Rotation tool: the turn being dragged.
    var rotationDrag: RotationDrag?
    /// A path being drawn with the Bezier polygon or freehand tool.
    var pathDraft: PathDraft?

    override var isFlipped: Bool { true }

    /// View › Facing Pages: the document's setting, honoured only when it is double sided (as InPage does).
    var facing: Bool { renderer.map { $0.setup.doubleSided && $0.setup.facingPages } ?? false }

    /// Rows of the view: one spread each in facing pages, otherwise one page each. Indexes into the pages.
    var rows: [[Int]] {
        guard let r = renderer else { return [] }
        return facing ? MainPart.spreads(pageCount: r.pages.count, firstNumber: r.setup.firstPageNumber)
                      : r.pages.indices.map { [$0] }
    }

    /// Width of one row at zoom 1: a page, or two pages side by side.
    var rowWidth: CGFloat { (renderer?.pageSize.width ?? 0) * (facing ? 2 : 1) }

    /// The pasteboard: its size across beside each row and down between rows, never less than the gap.
    var sideMargin: CGFloat { max(gap, (renderer?.pasteboardSize.width ?? 0) * zoom) }
    var rowGap: CGFloat { max(gap, (renderer?.pasteboardSize.height ?? 0) * zoom) }

    var pageRects: [CGRect] {
        guard let r = renderer else { return [] }
        let w = r.pageSize.width * zoom, h = r.pageSize.height * zoom
        let gap = rowGap
        let width = max(bounds.width, rowWidth * zoom + 2 * sideMargin)
        var rects = [CGRect](repeating: .zero, count: r.pages.count)
        let rtl = r.setup.rightToLeft
        for (k, row) in rows.enumerated() {
            let y = gap + CGFloat(k) * (h + gap)
            for i in row {
                if facing {
                    // The spine stays in the middle. Even-numbered pages sit on the left in a left-to-right document
                    // and on the right in a right-to-left one; a page alone keeps its side.
                    let even = (r.setup.firstPageNumber + i) % 2 == 0
                    rects[i] = CGRect(x: width / 2 - (even != rtl ? w : 0), y: y, width: w, height: h)
                } else {
                    rects[i] = CGRect(x: (width - w) / 2, y: y, width: w, height: h)
                }
            }
        }
        return rects
    }

    func relayout() {
        guard let r = renderer else { return }
        defer { updateCaret() }
        let w = rowWidth * zoom + 2 * sideMargin
        let h = rowGap + CGFloat(rows.count) * (r.pageSize.height * zoom + rowGap)
        let width = max(w, enclosingScrollView?.contentSize.width ?? w)
        setFrameSize(NSSize(width: width, height: h))
        needsDisplay = true
        window?.invalidateCursorRects(for: self)
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.underPageBackgroundColor.setFill()
        dirtyRect.fill()
        guard let r = renderer, let ctx = NSGraphicsContext.current?.cgContext else { return }
        let rects = pageRects
        let screen = ViewSettings.screen(zoom: zoom, invisibles: showInvisibles)
        // Paper and shadows first, so a facing page's shadow doesn't fall on its neighbour's text.
        for rect in rects where rect.insetBy(dx: -8, dy: -8).intersects(dirtyRect) {
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: 2), blur: 6, color: NSColor.black.withAlphaComponent(0.25).cgColor)
            ctx.setFillColor(.white)
            ctx.fill(rect)
            ctx.restoreGState()
        }
        // Objects hanging off a page show on the pasteboard around it (not on a facing neighbour).
        let side = sideMargin, half = rowGap / 2
        var spreadOf = [Int: [Int]]()
        for row in rows { for i in row { spreadOf[i] = row } }
        for (i, rect) in rects.enumerated() where rect.insetBy(dx: -side, dy: -half).intersects(dirtyRect) {
            var clip = rect.insetBy(dx: -side, dy: -half)
            if let row = spreadOf[i], row.count == 2, let other = row.first(where: { $0 != i }) {
                if rects[other].minX >= rect.maxX - 0.5 { clip.size.width = rect.maxX - clip.minX }
                else { clip = CGRect(x: rect.minX, y: clip.minY, width: clip.maxX - rect.minX, height: clip.height) }
            }
            ctx.saveGState()
            ctx.clip(to: clip)
            ctx.translateBy(x: rect.minX, y: rect.minY)
            ctx.scaleBy(x: zoom, y: zoom)
            r.draw(pageIndex: i, in: ctx, showGuides: showGuides, screen: screen)
            if showIndexEntries { r.drawIndexFlags(pageIndex: i, in: ctx) }
            ctx.restoreGState()
        }
        // Top Most objects also show over the facing page of their spread.
        for (i, rect) in rects.enumerated() {
            guard let row = spreadOf[i], row.count == 2, let other = row.first(where: { $0 != i }),
                  r.pages[i].objects.contains(where: \.isTopMost) else { continue }
            let o = rects[other]
            let clip = o.minX >= rect.maxX - 0.5 ? CGRect(x: rect.maxX, y: o.minY - half, width: o.maxX + side - rect.maxX, height: o.height + 2 * half)
                                                 : CGRect(x: o.minX - side, y: o.minY - half, width: rect.minX - o.minX + side, height: o.height + 2 * half)
            guard clip.intersects(dirtyRect) else { continue }
            ctx.saveGState()
            ctx.clip(to: clip)
            ctx.translateBy(x: rect.minX, y: rect.minY)
            ctx.scaleBy(x: zoom, y: zoom)
            r.drawTopMost(pageIndex: i, in: ctx, screen: screen)
            ctx.restoreGState()
        }
        if let m = tabMode { drawTabMode(m) }
        else if tool == .arrow { drawPictureDrag(); drawObjectSelection() }
        else if tool == .rotate { drawRotation() }
        else if tool == .link || tool == .unlink { drawChainLinks() }
        else if tool.newObject != nil { drawCreation() }
        else if tool == .bezier || tool == .freehand { drawPathDraft() }
        else { drawChainOutline(); drawSelection() }
        drawMisspelt()
        drawMarkedText()
        drawGuideDraft()
    }

    /// Index of the page nearest the middle of the visible area.
    var currentPage: Int {
        let mid = CGPoint(x: visibleRect.midX, y: visibleRect.midY)
        func d(_ r: CGRect) -> CGFloat { abs(r.midY - mid.y) * 4 + abs(r.midX - mid.x) }
        return pageRects.enumerated().min { d($0.element) < d($1.element) }?.offset ?? 0
    }

    func scroll(toPage i: Int) {
        let rects = pageRects
        guard rects.indices.contains(i) else { return }
        // Centre the page's row across: the pasteboard is on both sides.
        let row = rows.first { $0.contains(i) } ?? [i]
        let midX = row.map { rects[$0] }.reduce(rects[i]) { $0.union($1) }.midX
        let x = min(max(0, midX - visibleRect.width / 2), max(0, bounds.width - visibleRect.width))
        scroll(CGPoint(x: x, y: rects[i].minY - rowGap / 2))
    }

    /// Next or previous page, or spread in facing pages (InPage's page scroller steps two pages there).
    func scrollRow(by step: Int) {
        let rows = self.rows, page = currentPage
        guard let k = rows.firstIndex(where: { $0.contains(page) }) else { return }
        let target = min(max(k + step, 0), rows.count - 1)
        scroll(toPage: rows[target][0])
    }
}
