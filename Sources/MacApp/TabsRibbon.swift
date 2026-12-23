import AppKit
import Composer
import SwiftUI

/// Format › Tabs: InPage's tab mode. The selected paragraphs show as a block; clicking in it sets a stop of the
/// chosen type, a stop can be dragged, dragged off to remove it, or double-clicked to type its position. The
/// ribbon above the pages holds the type, position, leader, default stop and the three indents. Escape, the Text
/// button or the command again go back to text.
final class TabModeModel: ObservableObject {
    /// The type the next click sets (0 left, 1 right, 2 centre, 3 decimal, 4 comma), or the selected stop's.
    @Published var alignment = 0
    @Published var leader: UInt16 = 0
    @Published var tabs: [TabStop] = []
    @Published var selected: Int?
    /// The selected stop's position, or the position the next stop typed in the ribbon gets.
    @Published var position: Double = 0
    @Published var defaultTab: Double = 36
    @Published var firstIndent: Double = 0
    @Published var startIndent: Double = 0
    @Published var endIndent: Double = 0
    /// Bumped to move the keyboard focus to the position field (double-click on a stop).
    @Published var focusRequest = 0
    var rightToLeft = true
    /// The stop being dragged off the block (drawn as gone until the mouse comes back or is released).
    var removing = false
    weak var view: PagesView?

    /// Reads the stops and indents of the selection's first paragraph, keeping the selected stop if it is still
    /// there.
    func load(_ p: ParaFormat) {
        let keep = selected.flatMap { tabs.indices.contains($0) ? tabs[$0].position : nil }
        tabs = p.tabs
        defaultTab = p.defaultTab > 0 ? p.defaultTab : 36
        firstIndent = p.firstIndent; startIndent = p.startIndent; endIndent = p.endIndent
        rightToLeft = p.rightToLeft
        selected = keep.flatMap { k in tabs.firstIndex { abs($0.position - k) < 0.01 } }
        if let s = selected { position = tabs[s].position }
    }

    func select(_ i: Int?) {
        selected = i
        guard let i, tabs.indices.contains(i) else { return }
        alignment = min(4, tabs[i].alignment); leader = tabs[i].leader; position = tabs[i].position
    }

    /// Puts the stops back in position order, keeping the selected one selected; a stop at the same position as
    /// the selected one gives way to it.
    func sortTabs() {
        let sel = selected.flatMap { tabs.indices.contains($0) ? tabs[$0] : nil }
        if let sel { tabs.removeAll { abs($0.position - sel.position) < 0.01 && $0 != sel } }
        tabs.sort { $0.position < $1.position }
        selected = sel.flatMap { s in tabs.firstIndex { $0 == s } }
    }

    // MARK: ribbon actions

    func setAlignment(_ a: Int) {
        alignment = a
        if let s = selected, tabs.indices.contains(s) { tabs[s].alignment = a; view?.commitTabs() }
    }

    func setLeader(_ l: UInt16) {
        leader = l
        if let s = selected, tabs.indices.contains(s) { tabs[s].leader = l; view?.commitTabs() }
    }

    /// The position field: moves the selected stop, or adds a stop there when none is selected.
    func commitPosition() {
        let p = max(0, position)
        if let s = selected, tabs.indices.contains(s) {
            tabs[s].position = p
        } else {
            guard tabs.count < TabRecords.limit else { NSSound.beep(); return }
            tabs.append(TabStop(position: p, alignment: alignment, leader: leader))
            selected = tabs.count - 1
        }
        sortTabs()
        view?.commitTabs()
    }

    func removeSelected() {
        guard let s = selected, tabs.indices.contains(s) else { NSSound.beep(); return }
        tabs.remove(at: s)
        selected = nil
        view?.commitTabs()
    }

    func clearAll() {
        tabs = []; selected = nil
        view?.commitTabs()
    }

    func commitDefaultTab() { view?.commitTabs(defaultTab: max(1, defaultTab)) }
    func commitIndents() { view?.commitIndents() }
    func exit() { view?.toggleTabMode(nil) }
}

struct TabsRibbon: View {
    @ObservedObject var model: TabModeModel
    @FocusState private var positionFocused: Bool
    static let types = ["Left", "Right", "Centre", "Decimal", "Comma"]
    static let leaders: [(String, UInt16)] = TabsDialog.leaders

    var body: some View {
        // Two rows; a narrow window scrolls them sideways so nothing is out of reach.
        ScrollView(.horizontal) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 14) {
                    Picker("Tab", selection: Binding(get: { model.alignment }, set: { model.setAlignment($0) })) {
                        ForEach(Self.types.indices, id: \.self) { i in Text(LocalizedStringKey(Self.types[i])).tag(i) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    .help("The type of the stop the next click sets, or of the selected stop")
                    field("Position", $model.position, focus: true) { model.commitPosition() }
                        .help("The selected stop's position from the column's start edge; with no stop selected, Return adds one")
                    HStack(spacing: 4) {
                        Text("Leader").foregroundStyle(.secondary)
                        Picker("Leader", selection: Binding(get: { model.leader }, set: { model.setLeader($0) })) {
                            ForEach(Self.leaders, id: \.1) { l in Text(LocalizedStringKey(l.0)).tag(l.1) }
                        }
                        .labelsHidden()
                        .fixedSize()
                    }
                    .fixedSize()
                    Button("Remove") { model.removeSelected() }
                        .disabled(model.selected == nil)
                    Button("Clear All Tab Stops") { model.clearAll() }
                        .disabled(model.tabs.isEmpty)
                    Spacer(minLength: 0)
                    Button("Text") { model.exit() }
                        .keyboardShortcut(.cancelAction)
                        .help("Back to the text (Esc)")
                }
                HStack(spacing: 14) {
                    field("Default stop", $model.defaultTab) { model.commitDefaultTab() }
                    Divider().frame(height: 16)
                    Text("Indents").foregroundStyle(.secondary)
                    field("First line", $model.firstIndent) { model.commitIndents() }
                    field("Start", $model.startIndent) { model.commitIndents() }
                    field("End", $model.endIndent) { model.commitIndents() }
                    Spacer(minLength: 0)
                    Text("\(model.tabs.count) of \(TabRecords.limit) stops").foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .controlSize(.small)
            .frame(minWidth: Self.width - 24)
        }
        .frame(height: Self.height)
        .onChange(of: model.focusRequest) { positionFocused = true }
    }

    static let height: CGFloat = 62, width: CGFloat = 700

    private func field(_ title: LocalizedStringKey, _ value: Binding<Double>, focus: Bool = false,
                       commit: @escaping () -> Void) -> some View {
        HStack(spacing: 4) {
            Text(title).foregroundStyle(.secondary)
            if focus {
                TextField(title, value: value, format: .number.precision(.fractionLength(0...2)))
                    .focused($positionFocused)
                    .labelsHidden().frame(width: 52).onSubmit(commit)
            } else {
                TextField(title, value: value, format: .number.precision(.fractionLength(0...2)))
                    .labelsHidden().frame(width: 52).onSubmit(commit)
            }
            Text("pt").foregroundStyle(.secondary)
        }
        .fixedSize()
    }
}

extension DocumentWindowController {
    /// Shows the tabs ribbon above the pages, or (nil) puts the formatting bar back.
    func showTabsRibbon(_ model: TabModeModel?) {
        guard let model else { showFormatBar(); return }
        let host = NSHostingView(rootView: TabsRibbon(model: model))
        host.sizingOptions = []
        installRibbon(host, height: TabsRibbon.height)
    }

    var tabsRibbonView: NSView? { ribbonBox.subviews.first }
}

// MARK: the page in tab mode

extension PagesView {
    @IBAction func toggleTabMode(_ sender: Any?) {
        let wc = window?.windowController as? DocumentWindowController
        if tabMode != nil {
            tabMode = nil
            wc?.showTabsRibbon(nil)
            window?.makeFirstResponder(self)
        } else {
            guard document?.canEditText == true, let f = currentFormat else { NSSound.beep(); return }
            let m = TabModeModel()
            m.view = self
            m.load(f.para)
            tabMode = m
            wc?.showTabsRibbon(m)
        }
        updateCaret()
        needsDisplay = true
    }

    /// Re-reads the stops after the document changed (an edit, undo or redo) or the selection moved.
    func refreshTabMode() {
        guard let m = tabMode, !trackingTab, let f = currentFormat else { return }
        m.load(f.para)
    }

    func commitTabs(defaultTab: Double? = nil) {
        guard let m = tabMode else { return }
        m.sortTabs()
        document?.setTabs(m.tabs, defaultTab: defaultTab)
        refreshTabMode()
        needsDisplay = true
    }

    func commitIndents() {
        guard let m = tabMode, let f = currentFormat else { return }
        var c = ParaChange()
        if m.startIndent != f.para.startIndent { c.startIndent = m.startIndent }
        if m.firstIndent != f.para.firstIndent { c.firstIndent = m.firstIndent }
        if m.endIndent != f.para.endIndent { c.endIndent = m.endIndent }
        if !c.isEmpty { document?.applyFormat(para: c, actionName: String(localized: "Indents")) }
        refreshTabMode()
        needsDisplay = true
    }

    /// The block under a view point, and the position there from the column's start edge (points, 0 to the
    /// column's width).
    func tabBlock(at p: CGPoint, slop: CGFloat = 6) -> (page: Int, rect: CGRect, column: CGRect, position: Double)? {
        guard let r = renderer, let m = tabMode else { return nil }
        for b in r.paragraphBlocks(selection) {
            let vr = viewRect(page: b.page, b.rect).insetBy(dx: -slop, dy: -slop)
            guard vr.contains(p) else { continue }
            let pageRect = pageRects[b.page]
            let x = (p.x - pageRect.minX) / zoom
            let pos = m.rightToLeft ? b.column.maxX - x : x - b.column.minX
            return (b.page, b.rect, b.column, min(max(0, pos), b.column.width))
        }
        return nil
    }

    static func snap(_ v: Double) -> Double { (v * 2).rounded() / 2 }   // half points

    func tabModeMouseDown(_ event: NSEvent, _ m: TabModeModel) {
        window?.makeFirstResponder(self)
        let p = convert(event.locationInWindow, from: nil)
        guard let hit = tabBlock(at: p) else { m.select(nil); needsDisplay = true; return }   // outside: deselect
        var changed = false
        let tolerance = 4 / zoom
        if let i = m.tabs.indices.min(by: { abs(m.tabs[$0].position - hit.position) < abs(m.tabs[$1].position - hit.position) }),
           abs(m.tabs[i].position - hit.position) <= tolerance {
            m.select(i)
            if event.clickCount >= 2 { m.focusRequest += 1; needsDisplay = true; return }
        } else {
            guard m.tabs.count < TabRecords.limit else { NSSound.beep(); return }
            m.tabs.append(TabStop(position: Self.snap(hit.position), alignment: m.alignment, leader: m.leader))
            m.select(m.tabs.count - 1)
            changed = true
        }
        needsDisplay = true
        // Drag the stop along the block; off the block it goes.
        trackingTab = true
        defer { trackingTab = false; m.removing = false; NSCursor.arrow.set() }
        let block = viewRect(page: hit.page, hit.rect)
        while let e = window?.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]), e.type == .leftMouseDragged {
            let q = convert(e.locationInWindow, from: nil)
            guard let s = m.selected else { break }
            m.removing = !block.insetBy(dx: -24, dy: -24).contains(q)
            (m.removing ? NSCursor.disappearingItem : NSCursor.resizeLeftRight).set()
            let pageRect = pageRects[hit.page]
            let x = (q.x - pageRect.minX) / zoom
            let pos = m.rightToLeft ? hit.column.maxX - x : x - hit.column.minX
            let snapped = Self.snap(min(max(0, pos), hit.column.width))
            if snapped != m.tabs[s].position { m.tabs[s].position = snapped; m.position = snapped; changed = true }
            needsDisplay = true
        }
        if m.removing, let s = m.selected {
            m.tabs.remove(at: s); m.selected = nil
            changed = true
        }
        trackingTab = false
        if changed { commitTabs() }
    }

    /// Keys in tab mode: Escape leaves it, Delete removes the selected stop, ← → move it by 1pt (⇧ 10pt).
    func tabModeKeyDown(_ event: NSEvent, _ m: TabModeModel) {
        switch event.keyCode {
        case 53: toggleTabMode(nil)
        case 51, 117: m.removeSelected()
        case 123, 124:
            guard let s = m.selected else { NSSound.beep(); return }
            let step = event.modifierFlags.contains(.shift) ? 10.0 : 1.0
            let towardsEnd = (event.keyCode == 124) != m.rightToLeft
            m.tabs[s].position = max(0, m.tabs[s].position + (towardsEnd ? step : -step))
            m.position = m.tabs[s].position
            commitTabs()
        default: NSSound.beep()
        }
    }

    // MARK: drawing

    func drawTabMode(_ m: TabModeModel) {
        guard let r = renderer, let ctx = NSGraphicsContext.current?.cgContext else { return }
        let accent = NSColor.controlAccentColor
        let rtl = m.rightToLeft
        for b in r.paragraphBlocks(selection) {
            let rect = viewRect(page: b.page, b.rect)
            ctx.saveGState()
            ctx.setFillColor(accent.withAlphaComponent(0.14).cgColor)
            ctx.fill(rect)
            ctx.setStrokeColor(accent.withAlphaComponent(0.7).cgColor)
            ctx.setLineWidth(1)
            ctx.stroke(rect.insetBy(dx: 0.5, dy: 0.5))
            func viewX(_ pos: Double) -> CGFloat {
                let pageX = rtl ? b.column.maxX - pos : b.column.minX + pos
                return pageRects[b.page].minX + pageX * zoom
            }
            // Indents: ▼ first line at the top edge, ▲ start and end at the foot.
            ctx.setFillColor(NSColor.secondaryLabelColor.cgColor)
            func triangle(_ x: CGFloat, top: Bool) {
                let y = top ? rect.minY : rect.maxY, s: CGFloat = 5
                ctx.move(to: CGPoint(x: x - s, y: y)); ctx.addLine(to: CGPoint(x: x + s, y: y))
                ctx.addLine(to: CGPoint(x: x, y: top ? y + s : y - s)); ctx.closePath(); ctx.fillPath()
            }
            triangle(viewX(max(0, m.startIndent + m.firstIndent)), top: true)
            triangle(viewX(m.startIndent), top: false)
            triangle(viewX(b.column.width - m.endIndent), top: false)
            // Default stops after the last set stop: small ticks at the foot.
            let last = m.tabs.map(\.position).max() ?? 0
            let step = max(1, m.defaultTab)
            var d = ((last / step).rounded(.down) + 1) * step
            ctx.setStrokeColor(accent.withAlphaComponent(0.6).cgColor)
            while d < b.column.width {
                let x = viewX(d)
                ctx.move(to: CGPoint(x: x, y: rect.maxY - 4)); ctx.addLine(to: CGPoint(x: x, y: rect.maxY))
                d += step
            }
            ctx.strokePath()
            // Set stops: a line across the block, two for the selected stop, and a mark for the type.
            for (i, t) in m.tabs.enumerated() {
                if i == m.selected && m.removing { continue }
                let x = viewX(t.position)
                let colour = (i == m.selected ? NSColor.labelColor : accent).cgColor
                ctx.setStrokeColor(colour); ctx.setFillColor(colour)
                ctx.setLineWidth(i == m.selected ? 1 : 2)
                for dx in (i == m.selected ? [-1.5, 1.5] : [0.0]) {
                    ctx.move(to: CGPoint(x: x + dx, y: rect.minY)); ctx.addLine(to: CGPoint(x: x + dx, y: rect.maxY))
                }
                ctx.strokePath()
                drawTabMark(t.alignment, at: CGPoint(x: x, y: rect.minY), rtl: rtl, in: ctx)
            }
            ctx.restoreGState()
        }
    }

    /// The ruler mark of a stop's type: a foot pointing where the text runs (left), against it (right), both ways
    /// (centre), with a dot (decimal) or a comma-like tick (comma).
    private func drawTabMark(_ a: Int, at p: CGPoint, rtl: Bool, in ctx: CGContext) {
        let h: CGFloat = 8, w: CGFloat = 6
        let forward: CGFloat = rtl ? -1 : 1
        ctx.setLineWidth(2)
        ctx.move(to: CGPoint(x: p.x, y: p.y - h)); ctx.addLine(to: CGPoint(x: p.x, y: p.y))
        switch a {
        case 0: ctx.move(to: CGPoint(x: p.x, y: p.y - 1)); ctx.addLine(to: CGPoint(x: p.x + forward * w, y: p.y - 1))
        case 1: ctx.move(to: CGPoint(x: p.x, y: p.y - 1)); ctx.addLine(to: CGPoint(x: p.x - forward * w, y: p.y - 1))
        default: ctx.move(to: CGPoint(x: p.x - w, y: p.y - 1)); ctx.addLine(to: CGPoint(x: p.x + w, y: p.y - 1))
        }
        ctx.strokePath()
        if a == 3 || a == 4 {
            ctx.fillEllipse(in: CGRect(x: p.x + forward * 3 - 1.5, y: p.y - h + 1, width: 3, height: 3))
            if a == 4 {
                ctx.move(to: CGPoint(x: p.x + forward * 3, y: p.y - h + 3))
                ctx.addLine(to: CGPoint(x: p.x + forward * 2, y: p.y - h + 6)); ctx.setLineWidth(1); ctx.strokePath()
            }
        }
    }
}
