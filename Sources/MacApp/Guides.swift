import AppKit
import Composer
import InpFormat
import SwiftUI

// Rulers, user guides, Format › Guides, the grid and Edit › Lock Guides.

/// A guide being dragged out of a ruler or moved: where its line is drawn, in the pages view.
struct GuideDraft {
    var vertical: Bool
    /// View x (vertical) or y (horizontal).
    var at: CGFloat
}

// MARK: rulers

/// The scroll view holding the pages. In a right-to-left application the Mac puts the vertical scroll bar on the
/// left and the vertical ruler between it and the pages; InPage has the ruler on the pages' right (K-17), so the
/// pages slide left and the ruler goes after them. The horizontal ruler's origin box follows it.
final class PagesScrollView: NSScrollView {
    override func tile() {
        super.tile()
        guard userInterfaceLayoutDirection == .rightToLeft else { return }
        let clip = contentView
        var insets = clip.contentInsets
        var changed = false
        // The vertical scroll bar to the left edge (the Mac leaves it on the right).
        if hasVerticalScroller, let s = verticalScroller, !s.isHidden {
            let p = ApplicationSides.scrollerOnLeft(scrollerX: s.frame.minX, scrollerWidth: s.frame.width, areaMinX: clip.frame.minX,
                                                    areaMaxX: clip.frame.maxX, takesRoom: scrollerStyle == .legacy,
                                                    leftInset: insets.left, rightInset: insets.right)
            if p.rulerX != s.frame.minX {
                s.frame.origin.x = p.rulerX
                insets.left = p.leftInset
                insets.right = p.rightInset
                changed = true
            }
        }
        // The vertical ruler after the pages, before a scroll bar that takes room.
        if rulersVisible, let v = verticalRulerView, v.superview === self {
            let p = ApplicationSides.rulerOnRight(rulerX: v.frame.minX, rulerWidth: v.frame.width, areaMinX: clip.frame.minX,
                                                  areaMaxX: clip.frame.maxX, leftInset: insets.left - (changed && scrollerStyle == .legacy ? verticalScroller?.frame.width ?? 0 : 0),
                                                  rightInset: insets.right)
            if p.rulerX != v.frame.minX {
                let scrollerRoom = changed && scrollerStyle == .legacy ? verticalScroller?.frame.width ?? 0 : 0
                v.frame.origin.x = p.rulerX
                insets.left = p.leftInset + scrollerRoom
                insets.right = p.rightInset
                changed = true
            }
        }
        guard changed else { return }
        clip.contentInsets = insets
        horizontalRulerView?.needsDisplay = true
    }

    /// Which side of the pages the vertical ruler is on (for the debug log and the ruler's own drawing).
    var verticalRulerOnRight: Bool {
        guard rulersVisible, let v = verticalRulerView, v.superview === self else { return false }
        return v.frame.midX > contentView.frame.midX
    }
}

/// The horizontal or vertical ruler over the pages: in the document's general units, counted from the ruler origin on
/// the page in view (Document Preferences › Origin Across/Down; across from the right edge in a right-to-left
/// document). Dragging from a ruler onto a page makes a user guide there; double-clicking a ruler opens Format ›
/// Guides. The corner where the rulers meet is the origin box: drag from it to set the origin, double-click it to put
/// the origin back at the page's corner.
final class PageRuler: NSRulerView {
    weak var pages: PagesView?
    static let thickness: CGFloat = 18

    override var requiredThickness: CGFloat { Self.thickness }
    var isVertical: Bool { orientation == .verticalRuler }

    override func drawHashMarksAndLabels(in rect: NSRect) {
        guard let pages, let s = pages.rulerScale() else { return }
        NSColor.windowBackgroundColor.setFill()
        bounds.fill()
        let line = NSBezierPath()
        let font = NSFont.monospacedDigitSystemFont(ofSize: 8.5, weight: .regular)
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.secondaryLabelColor]
        // The ruler's visible stretch, in the pages view's coordinates.
        let shown = convert(bounds, to: pages)
        let lo = isVertical ? shown.minY : shown.minX, hi = isVertical ? shown.maxY : shown.maxX
        let zero = isVertical ? s.origin.y : s.origin.x
        let dir: CGFloat = !isVertical && s.rightToLeft ? -1 : 1
        let step = s.labelStep * s.perUnit
        guard step > 1 else { return }
        let ticks = s.ticks
        let first = Int(((min(lo, hi) - zero) / step * dir).rounded(.down)) - 1
        let last = Int(((max(lo, hi) - zero) / step * dir).rounded(.up)) + 1
        let k0 = min(first, last), k1 = max(first, last)
        let t = Self.thickness
        for k in k0...k1 {
            for j in 0..<ticks {
                let v = zero + dir * (CGFloat(k) + CGFloat(j) / CGFloat(ticks)) * step
                guard v >= lo - step, v <= hi + step else { continue }
                let p = isVertical ? convert(NSPoint(x: 0, y: v), from: pages).y : convert(NSPoint(x: v, y: 0), from: pages).x
                let len: CGFloat = j == 0 ? t : (ticks % 2 == 0 && j == ticks / 2 ? t * 0.45 : t * 0.25)
                if isVertical {
                    // Ticks grow from the edge next to the pages: the right edge, or the left when the ruler is on the right.
                    let edgeX: CGFloat = onRight ? 0 : t, x0 = onRight ? len : t - len
                    line.move(to: NSPoint(x: x0, y: p)); line.line(to: NSPoint(x: edgeX, y: p))
                } else {
                    line.move(to: NSPoint(x: p, y: isFlipped ? t : 0)); line.line(to: NSPoint(x: p, y: isFlipped ? t - len : len))
                }
                if j == 0 {
                    let value = Double(k) * s.labelStep
                    let label = value.formatted(.number.precision(.fractionLength(0...2)).grouping(.never)) as NSString
                    if isVertical {
                        let x = onRight ? max(1, t - label.size(withAttributes: attrs).width - 1) : 1
                        label.draw(at: NSPoint(x: x, y: p + (isFlipped ? 1 : -11)), withAttributes: attrs)
                    }
                    else { label.draw(at: NSPoint(x: p + 2, y: isFlipped ? 0 : t - 11), withAttributes: attrs) }
                }
            }
        }
        NSColor.tertiaryLabelColor.setStroke()
        line.lineWidth = 0.5
        line.stroke()
        // The edge next to the pages.
        let edge = NSBezierPath()
        if isVertical {
            let x: CGFloat = onRight ? 0.25 : t - 0.25
            edge.move(to: NSPoint(x: x, y: bounds.minY)); edge.line(to: NSPoint(x: x, y: bounds.maxY))
        }
        else { let y = isFlipped ? t - 0.25 : 0.25; edge.move(to: NSPoint(x: bounds.minX, y: y)); edge.line(to: NSPoint(x: bounds.maxX, y: y)) }
        NSColor.separatorColor.setStroke()
        edge.stroke()
        drawOriginBox()
    }

    /// The vertical ruler sits on the pages' right (a right-to-left application, K-17).
    var onRight: Bool { (scrollView as? PagesScrollView)?.verticalRulerOnRight ?? false }

    /// The origin box: the horizontal ruler's part over the vertical ruler (at its left end, or its right end when the
    /// vertical ruler is on the right), when it reaches that far.
    var originBox: NSRect? {
        guard !isVertical, let v = scrollView?.verticalRulerView, scrollView?.rulersVisible == true else { return nil }
        let corner = convert(v.frame, from: v.superview)
        let lo = max(bounds.minX, corner.minX), hi = min(bounds.maxX, corner.maxX)
        guard hi > lo + 1 else { return nil }
        return NSRect(x: lo, y: bounds.minY, width: hi - lo, height: bounds.height)
    }

    private func drawOriginBox() {
        guard let box = originBox else { return }
        NSColor.windowBackgroundColor.setFill()
        box.fill()
        let c = NSPoint(x: box.midX, y: box.midY)
        let p = NSBezierPath()
        p.move(to: NSPoint(x: c.x - 5, y: c.y)); p.line(to: NSPoint(x: c.x + 5, y: c.y))
        p.move(to: NSPoint(x: c.x, y: c.y - 5)); p.line(to: NSPoint(x: c.x, y: c.y + 5))
        NSColor.secondaryLabelColor.setStroke()
        p.lineWidth = 1
        p.stroke()
    }

    override func resetCursorRects() {
        if let box = originBox { addCursorRect(box, cursor: .crosshair) }
        addCursorRect(bounds, cursor: isVertical ? .resizeLeftRight : .resizeUpDown)
    }

    override func mouseDown(with event: NSEvent) {
        guard let pages, let window, pages.document?.canEditText == true else { return }
        let local = convert(event.locationInWindow, from: nil)
        let inOrigin = originBox?.contains(local) == true
        if event.clickCount == 2 {
            if inOrigin { pages.setRulerOrigin(nil) } else { pages.showFormatGuides(nil) }
            return
        }
        // Drag: a guide (from the ruler) or the cross of the origin (from the origin box).
        var last = event
        while let e = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            last = e
            let p = pages.convert(e.locationInWindow, from: nil)
            if inOrigin {
                pages.originDraft = p
            } else {
                // The top ruler makes horizontal guides, the side ruler vertical ones.
                pages.guideDraft = GuideDraft(vertical: isVertical, at: isVertical ? p.x : p.y)
            }
            pages.needsDisplay = true
            if e.type == .leftMouseUp { break }
            pages.autoscroll(with: e)
        }
        pages.guideDraft = nil
        pages.originDraft = nil
        pages.needsDisplay = true
        guard last.type == .leftMouseUp else { return }
        let p = pages.convert(last.locationInWindow, from: nil)
        if inOrigin { pages.setRulerOrigin(at: p) } else { pages.dropGuideFromRuler(vertical: isVertical, at: p) }
    }
}

extension PagesView {
    /// How the rulers count: the origin in the view, view points per unit, the labelled step in units and the ticks
    /// between labels.
    struct RulerScale {
        var origin: CGPoint
        var perUnit: CGFloat
        var labelStep: Double
        var ticks: Int
        var rightToLeft: Bool
    }

    func rulerScale() -> RulerScale? {
        guard let r = renderer, !pageRects.isEmpty else { return nil }
        let rect = pageRects[min(currentPage, pageRects.count - 1)]
        let prefs = r.main.documentPreferences
        let rtl = r.setup.rightToLeft
        let origin = CGPoint(x: rtl ? rect.maxX - prefs.originX * zoom : rect.minX + prefs.originX * zoom,
                             y: rect.minY + prefs.originY * zoom)
        let unitIndex = Measure.documentUnits.indices.contains(prefs.generalUnits) ? prefs.generalUnits : 0
        let perUnit = Measure.documentUnits[unitIndex].points * zoom
        // Labels at least 40 view points apart.
        let steps: [Double] = [0.25, 0.5, 1, 2, 5, 10, 20, 50, 100, 200, 500, 1000, 2000]
        let labelStep = steps.first { $0 * perUnit >= 40 } ?? 2000
        var ticks: Int
        switch unitIndex {
        case 0: ticks = labelStep <= 1 ? 8 : 4          // inches: eighths
        case 1, 5: ticks = labelStep <= 1 ? 6 : 4       // picas and ciceros: 2 points
        default: ticks = labelStep.truncatingRemainder(dividingBy: 5) == 0 ? 5 : 2
        }
        if labelStep >= 10, labelStep.truncatingRemainder(dividingBy: 10) == 0 { ticks = 10 }
        while ticks > 1 && labelStep * perUnit / Double(ticks) < 5 { ticks /= 2 }
        return RulerScale(origin: origin, perUnit: perUnit, labelStep: labelStep, ticks: max(1, ticks), rightToLeft: rtl)
    }

    /// Draws a guide being dragged or the origin's cross being placed (over everything, on screen only).
    func drawGuideDraft() {
        let v = visibleRect
        if let d = guideDraft {
            let p = NSBezierPath()
            if d.vertical { p.move(to: NSPoint(x: d.at, y: v.minY)); p.line(to: NSPoint(x: d.at, y: v.maxY)) }
            else { p.move(to: NSPoint(x: v.minX, y: d.at)); p.line(to: NSPoint(x: v.maxX, y: d.at)) }
            p.setLineDash([4, 3], count: 2, phase: 0)
            p.lineWidth = 1
            ViewSettings.colour(.user).setStroke()
            p.stroke()
        }
        if let o = originDraft {
            let p = NSBezierPath()
            p.move(to: NSPoint(x: o.x, y: v.minY)); p.line(to: NSPoint(x: o.x, y: v.maxY))
            p.move(to: NSPoint(x: v.minX, y: o.y)); p.line(to: NSPoint(x: v.maxX, y: o.y))
            p.setLineDash([2, 2], count: 2, phase: 0)
            NSColor.secondaryLabelColor.setStroke()
            p.stroke()
        }
    }

    /// The page whose own rectangle holds a view point (not its pasteboard), and the point on it.
    func pageUnder(_ p: CGPoint) -> (page: Int, point: CGPoint)? {
        guard let i = pageRects.firstIndex(where: { $0.contains(p) }) else { return nil }
        let r = pageRects[i]
        return (i, CGPoint(x: (p.x - r.minX) / zoom, y: (p.y - r.minY) / zoom))
    }

    /// A guide dropped from a ruler: on a page it becomes that page's user guide; elsewhere nothing happens.
    func dropGuideFromRuler(vertical: Bool, at p: CGPoint) {
        guard let r = renderer, let (i, q) = pageUnder(p) else { return }
        document?.addUserGuide(group: r.pages[i].group, vertical: vertical, at: vertical ? q.x : q.y)
    }

    /// The origin box's cross dropped on a page: the rulers count from there (from the right edge across in a
    /// right-to-left document). Nil puts the origin back at the page's corner.
    func setRulerOrigin(at p: CGPoint) {
        guard let r = renderer, let (_, q) = pageUnder(p) else { return }
        let across = r.setup.rightToLeft ? r.pageSize.width - q.x : q.x
        setRulerOrigin(CGPoint(x: across, y: q.y))
    }

    func setRulerOrigin(_ origin: CGPoint?) {
        guard let doc = document, var prefs = doc.file?.main.documentPreferences else { return }
        prefs.originX = Double(origin?.x ?? 0)
        prefs.originY = Double(origin?.y ?? 0)
        doc.setDocumentPreferences(prefs, actionName: String(localized: "Ruler Origin"))
    }

    // MARK: moving guides with the arrow

    /// The user guide of the page itself (not its master's) within 3 view points of a view point.
    func userGuideHit(at p: CGPoint) -> UserGuide? {
        guard let r = renderer else { return nil }
        for (i, rect) in pageRects.enumerated() where rect.insetBy(dx: -4, dy: -4).contains(p) {
            for g in r.userGuides(onPage: i) where g.group == r.pages[i].group {
                let at = g.vertical ? rect.minX + g.position * zoom : rect.minY + g.position * zoom
                if abs((g.vertical ? p.x : p.y) - at) <= 3 { return g }
            }
        }
        return nil
    }

    /// With the arrow: dragging a user guide moves it; dropping it outside the pages' view (on a ruler) removes it.
    /// Margin and column guides don't move; nothing moves while guides are locked. True when a guide was taken.
    func guideMouseDown(_ event: NSEvent) -> Bool {
        guard !guidesLocked, showGuides, document?.canEditText == true, let window,
              let g = userGuideHit(at: convert(event.locationInWindow, from: nil)) else { return false }
        var last = event
        while let e = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            last = e
            let p = convert(e.locationInWindow, from: nil)
            guideDraft = GuideDraft(vertical: g.vertical, at: g.vertical ? p.x : p.y)
            needsDisplay = true
            if e.type == .leftMouseUp { break }
        }
        guideDraft = nil
        needsDisplay = true
        if last.type == .leftMouseUp { finishGuideDrag(g, at: convert(last.locationInWindow, from: nil)) }
        return true
    }

    func finishGuideDrag(_ g: UserGuide, at p: CGPoint) {
        guard let r = renderer, let i = r.pages.firstIndex(where: { $0.group == g.group }) ?? (pageRects.indices.contains(currentPage) ? currentPage : nil) else { return }
        if !visibleRect.contains(p) { document?.removeUserGuides([g]); return }
        let rect = pageRects[i]
        let v = g.vertical ? (p.x - rect.minX) / zoom : (p.y - rect.minY) / zoom
        let limit = g.vertical ? r.pageSize.width : r.pageSize.height
        guard v > 0, v < limit else { return }       // off its page: it stays where it was
        document?.moveUserGuide(g, to: v)
    }

    /// Guide cursors over the page's own user guides, with the arrow (InPage's guide cursors).
    func addGuideCursorRects() {
        guard let r = renderer, showGuides, !guidesLocked else { return }
        for (i, rect) in pageRects.enumerated() where rect.intersects(visibleRect) {
            for g in r.userGuides(onPage: i) where g.group == r.pages[i].group {
                if g.vertical { addCursorRect(CGRect(x: rect.minX + g.position * zoom - 3, y: rect.minY, width: 6, height: rect.height), cursor: .resizeLeftRight) }
                else { addCursorRect(CGRect(x: rect.minX, y: rect.minY + g.position * zoom - 3, width: rect.width, height: 6), cursor: .resizeUpDown) }
            }
        }
    }

    // MARK: Format › Guides

    /// The groups Format › Guides works on: the page in view, or both pages of the spread in facing pages (left
    /// first), with their names.
    func guideTargets() -> [(name: String, group: Int)] {
        guard let r = renderer, !r.pages.isEmpty else { return [] }
        let page = min(currentPage, r.pages.count - 1)
        let row = rows.first { $0.contains(page) } ?? [page]
        if facing && row.count == 2 {
            let ordered = row.sorted { pageRects[$0].minX < pageRects[$1].minX }
            return [(String(localized: "Left Page"), r.pages[ordered[0]].group), (String(localized: "Right Page"), r.pages[ordered[1]].group)]
        }
        return [("", r.pages[page].group)]
    }

    @IBAction func showFormatGuides(_ sender: Any?) {
        guard let r = renderer, let doc = document, doc.canEditText, let main = doc.file?.main, let window else { NSSound.beep(); return }
        let targets = guideTargets()
        guard !targets.isEmpty else { NSSound.beep(); return }
        let start = targets.map { t in
            GuideLists(vertical: main.userGuides(group: t.group).filter(\.vertical).map(\.position).sorted(),
                       horizontal: main.userGuides(group: t.group).filter { !$0.vertical }.map(\.position).sorted())
        }
        var sheet: NSWindow?
        let view = FormatGuidesDialog(sides: targets.map(\.name), pageSize: r.pageSize, start: start) { [weak doc] lists in
            if let sheet { window.endSheet(sheet) }
            guard let lists else { return }
            doc?.setUserGuides(Dictionary(uniqueKeysWithValues: zip(targets.map(\.group), lists)))
        }
        sheet = NSWindow(contentViewController: NSHostingController(rootView: view))
        window.beginSheet(sheet!)
    }

    /// Edit › Lock Guides: for this window only, off whenever a document opens (K-10).
    @IBAction func toggleLockGuides(_ sender: Any?) { guidesLocked.toggle() }
}

/// One page's user guides, as Format › Guides lists them.
struct GuideLists: Equatable {
    var vertical: [Double]
    var horizontal: [Double]

    /// Guides every cell across and down, from the page's corner; with `replace`, instead of the guides there.
    func withGrid(across: Double, down: Double, pageSize: CGSize, replace: Bool) -> GuideLists {
        func steps(_ cell: Double, _ limit: Double) -> [Double] {
            guard cell > 0.5 else { return [] }
            return stride(from: cell, to: limit - 0.01, by: cell).map { $0 }
        }
        let v = steps(across, pageSize.width), h = steps(down, pageSize.height)
        if replace { return GuideLists(vertical: v, horizontal: h) }
        func merged(_ a: [Double], _ b: [Double]) -> [Double] {
            (a + b.filter { x in !a.contains { abs($0 - x) < 0.01 } }).sorted()
        }
        return GuideLists(vertical: merged(vertical, v), horizontal: merged(horizontal, h))
    }
}

/// Format › Guides…: the page's vertical and horizontal user guides, with Add, Modify, Remove and Grid…. In
/// facing pages, Left Page and Right Page (InPage's Left and Right Page Guides). Nothing changes until OK.
struct FormatGuidesDialog: View {
    let sides: [String]
    let pageSize: CGSize
    let done: ([GuideLists]?) -> Void
    @State private var lists: [GuideLists]
    @State private var side = 0
    @State private var vText = ""
    @State private var hText = ""
    @State private var vPick: Int?
    @State private var hPick: Int?
    @State private var problem: String?
    @State private var grid = false

    init(sides: [String], pageSize: CGSize, start: [GuideLists], done: @escaping ([GuideLists]?) -> Void) {
        self.sides = sides; self.pageSize = pageSize; self.done = done
        _lists = State(initialValue: start)
    }

    var title: String {
        sides.count == 2 ? String(format: String(localized: "Format %@ Guides"), sides[side]) : String(localized: "Format Guides")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline)
            if sides.count == 2 {
                Picker("", selection: $side) { ForEach(sides.indices, id: \.self) { Text(sides[$0]).tag($0) } }
                    .pickerStyle(.segmented).labelsHidden().frame(width: 260)
                    .onChange(of: side) { vPick = nil; hPick = nil; problem = nil }
            }
            HStack(alignment: .top, spacing: 16) {
                column("Vertical Guides", vertical: true)
                column("Horizontal Guides", vertical: false)
            }
            Text(problem ?? " ").font(.footnote).foregroundStyle(.red)
            HStack {
                Button("Grid…") { grid = true }
                Spacer()
                Button("Cancel") { done(nil) }.keyboardShortcut(.cancelAction)
                Button("OK") { done(lists) }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 520)
        .sheet(isPresented: $grid) {
            GridDialog { cell in
                grid = false
                guard let cell else { return }
                lists[side] = lists[side].withGrid(across: cell.across, down: cell.down, pageSize: pageSize, replace: cell.replace)
                vPick = nil; hPick = nil
            }
        }
    }

    private func values(_ vertical: Bool) -> [Double] { vertical ? lists[side].vertical : lists[side].horizontal }

    private func setValues(_ vertical: Bool, _ v: [Double]) {
        if vertical { lists[side].vertical = v.sorted() } else { lists[side].horizontal = v.sorted() }
    }

    private func column(_ title: LocalizedStringKey, vertical: Bool) -> some View {
        let text = vertical ? $vText : $hText
        let pick = vertical ? $vPick : $hPick
        let items = values(vertical)
        return GroupBox(title) {
            VStack(alignment: .leading, spacing: 6) {
                TextField("", text: text).labelsHidden()
                HStack {
                    Button("Add") { if let v = read(text.wrappedValue, vertical: vertical) { setValues(vertical, items + [v]); pick.wrappedValue = nil } }
                    Button("Modify") {
                        guard let i = pick.wrappedValue, items.indices.contains(i), let v = read(text.wrappedValue, vertical: vertical) else { return }
                        var all = items; all[i] = v; setValues(vertical, all); pick.wrappedValue = nil
                    }
                    .disabled(pick.wrappedValue == nil)
                    Button("Remove") {
                        guard let i = pick.wrappedValue, items.indices.contains(i) else { return }
                        var all = items; all.remove(at: i); setValues(vertical, all); pick.wrappedValue = nil
                    }
                    .disabled(pick.wrappedValue == nil)
                }
                List(selection: pick) {
                    ForEach(items.indices, id: \.self) { i in Text(Measure.format(items[i])).tag(i) }
                }
                .frame(height: 170)
                .onChange(of: pick.wrappedValue) { _, i in
                    if let i, items.indices.contains(i) { text.wrappedValue = Measure.format(items[i]) }
                }
            }
            .padding(4)
        }
    }

    /// A position typed: refused when it can't be read or isn't on the page.
    private func read(_ t: String, vertical: Bool) -> Double? {
        guard let v = Measure.parse(t) else { problem = String(localized: "Value not typed properly."); return nil }
        let limit = vertical ? pageSize.width : pageSize.height
        guard v > 0, v < limit else { problem = String(localized: "This guide does not lie in the designated page."); return nil }
        problem = nil
        return v
    }
}

/// Grid…: the cell's size across and down (0.5 inch to start) and whether the grid replaces the guides there.
struct GridDialog: View {
    struct Cell { var across: Double, down: Double, replace: Bool }
    let done: (Cell?) -> Void
    @State private var across = 36.0
    @State private var down = 36.0
    @State private var replace = true

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Define Grid").font(.headline)
            GroupBox("Cell Size") {
                VStack(alignment: .leading, spacing: 6) {
                    MeasureField(title: "Horizontal", points: $across)
                    MeasureField(title: "Vertical", points: $down)
                }
                .padding(4)
            }
            Toggle("Replace Existing Guides", isOn: $replace)
            HStack {
                Spacer()
                Button("Cancel") { done(nil) }.keyboardShortcut(.cancelAction)
                Button("OK") { done(Cell(across: across, down: down, replace: replace)) }.keyboardShortcut(.defaultAction)
                    .disabled(across <= 0.5 && down <= 0.5)
            }
        }
        .padding(20)
        .frame(width: 300)
    }
}

// MARK: document changes

extension InpDocument {
    func addUserGuide(group: Int, vertical: Bool, at position: Double) {
        changeMain(actionName: String(localized: "New Guide")) { main, _ in main.addUserGuide(group: group, vertical: vertical, at: position) }
    }

    func moveUserGuide(_ g: UserGuide, to position: Double) {
        changeMain(actionName: String(localized: "Move Guide")) { main, _ in main.moveUserGuide(g, to: position) }
    }

    func removeUserGuides(_ guides: [UserGuide]) {
        changeMain(actionName: String(localized: "Remove Guide")) { main, _ in main.removeUserGuides(guides) }
    }

    /// Format › Guides' OK: each group's user guides become the lists given (one undo step).
    func setUserGuides(_ lists: [Int: GuideLists]) {
        changeMain(actionName: String(localized: "Format Guides")) { main, _ in
            for (g, l) in lists.sorted(by: { $0.key < $1.key }) {
                let old = main.userGuides(group: g)
                let same = old.filter(\.vertical).map(\.position).sorted() == l.vertical
                    && old.filter { !$0.vertical }.map(\.position).sorted() == l.horizontal
                guard !same else { continue }
                main.removeUserGuides(old)
                for v in l.vertical { main.addUserGuide(group: g, vertical: true, at: v) }
                for h in l.horizontal { main.addUserGuide(group: g, vertical: false, at: h) }
            }
        }
    }
}
