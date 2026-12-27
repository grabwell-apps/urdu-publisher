import AppKit
import UniformTypeIdentifiers
import Composer
import InpFormat

/// The tools of InPage's tool strip that this app has: the I-beam edits text, the arrow picks objects.
enum PageTool: Int {
    case text = 0, arrow = 1
    case pictureBox, ellipsePictureBox, roundPictureBox, rectangle, ellipse, roundRectangle, line
    case textBox = 9, titleBox = 10
    /// Text Box Linking and Delinking tools.
    case link = 11, unlink = 12
    case polygon = 13
    /// The Rotation tool.
    case rotate = 14
    /// The Bezier polygon and freehand tools.
    case bezier = 15, freehand = 16

    /// What the tool draws, or nil for the I-beam and the arrow.
    var newObject: MainPart.NewObject? {
        switch self {
        case .text, .arrow, .link, .unlink, .rotate, .bezier, .freehand: return nil
        case .pictureBox: return .pictureBox(shape: 0)
        case .ellipsePictureBox: return .pictureBox(shape: 1)
        case .roundPictureBox: return .pictureBox(shape: 2)
        case .rectangle: return .graphicBox(shape: 0)
        case .ellipse: return .graphicBox(shape: 1)
        case .roundRectangle: return .graphicBox(shape: 2)
        case .line: return .line
        case .textBox: return .textBox
        case .titleBox: return .titleBox
        case .polygon: return .polygon
        }
    }
    var shape: Int {
        switch self {
        case .ellipsePictureBox, .ellipse: return 1
        case .roundPictureBox, .roundRectangle: return 2
        default: return 0
        }
    }
}

/// An object being drawn with one of the box or line tools, in page points.
struct ObjectCreation {
    var page: Int
    var start: CGPoint
    var end: CGPoint
}

/// A move or resize in progress with the arrow tool.
struct ObjectDrag {
    var start: CGPoint
    /// nil moves the selection; 0–7 is the handle being dragged, clockwise from the top-left corner.
    var handle: Int?
    var original: [ObjectRef: ObjectBounds]
    var current: [ObjectRef: ObjectBounds]
    var moved = false
    /// A polygon's corners while one of them is dragged.
    var points: [(x: Double, y: Double)]? = nil
    /// Where the pointer last was (view coordinates), for arrow keys pressed while the button is down.
    var last: CGPoint? = nil
    var shift = false
    /// Command held while a picture box's handle is dragged: the picture keeps its scale and is cropped.
    var crop = false
}

/// How far the arrow keys move objects (Application Preferences › Arrow Keys Movement), in points: 0–72 pt, 1 mm
/// and 0.1 mm when unset (InPage 4.1). The settings are kept under new keys; a value kept by an earlier version
/// under the old key counts unless it is still that version's default (1 pt, 0.1 pt). Reading never writes.
enum ArrowKeySteps {
    static let key = "ArrowKeyMovement", smallKey = "ArrowKeyMovementSmall"
    static let earlierKey = "ArrowKeyStep", earlierSmallKey = "ArrowKeySmallStep"
    private static func value(_ k: String) -> Double? { UserDefaults.standard.object(forKey: k) == nil ? nil : UserDefaults.standard.double(forKey: k) }
    static var normal: Double {
        get { ArrowKeyMovement.step(stored: value(key), earlier: value(earlierKey), small: false) }
        set { UserDefaults.standard.set(ArrowKeyMovement.clamped(newValue), forKey: key) }
    }
    static var small: Double {
        get { ArrowKeyMovement.step(stored: value(smallKey), earlier: value(earlierSmallKey), small: true) }
        set { UserDefaults.standard.set(ArrowKeyMovement.clamped(newValue), forKey: smallKey) }
    }
}

extension PagesView {
    // MARK: what's where

    /// The page whose rectangle, with the pasteboard around it, holds the point, and the point on that page.
    func pagePoint(_ viewPoint: CGPoint) -> (page: Int, point: CGPoint)? {
        let rects = pageRects
        let hit = rects.enumerated().first { $0.element.contains(viewPoint) }
            ?? rects.enumerated().first { $0.element.insetBy(dx: -sideMargin, dy: -rowGap / 2).contains(viewPoint) }
        guard let (i, r) = hit.map({ ($0.offset, $0.element) }) else { return nil }
        return (i, CGPoint(x: (viewPoint.x - r.minX) / zoom, y: (viewPoint.y - r.minY) / zoom))
    }

    /// The front-most object under a point. A drawn shape with no fill lets clicks through except on its
    /// edge; text boxes and pictures are picked anywhere inside.
    func objectHit(at viewPoint: CGPoint) -> (page: Int, object: PlacedObject, rect: CGRect)? {
        guard let r = renderer, let (i, p) = pagePoint(viewPoint) else { return nil }
        let slop = 3 / zoom
        for (o, rect) in r.pickableObjects(page: i).reversed() {
            if let e = o.lineEnds {
                if Self.distance(p, e.start, e.end) <= max(slop, o.borderWidth / 2 + 1 / zoom) { return (i, o, rect) }
                continue
            }
            // A turned box is hit where it is drawn.
            let q = o.angle != 0 ? p.applying(PageRenderer.turn(rect, degrees: o.angle).inverted()) : p
            let outer = rect.insetBy(dx: -slop, dy: -slop)
            guard outer.contains(q) else { continue }
            if o.kind == 4, (o.records[0x7E0E]?.u16 ?? 0) == 0, rect.width > 2 * slop, rect.height > 2 * slop,
               rect.insetBy(dx: slop, dy: slop).contains(q) { continue }
            return (i, o, rect)
        }
        return nil
    }

    static func distance(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y, len2 = dx * dx + dy * dy
        let t = len2 == 0 ? 0 : max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / len2))
        return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
    }

    typealias PickedObject = (ref: ObjectRef, page: Int, rect: CGRect, locked: Bool, object: PlacedObject)

    /// Where each selected object is now, by page index.
    func selectedObjectRects() -> [PickedObject] {
        guard let r = renderer else { return [] }
        var out: [PickedObject] = []
        for (i, page) in r.pages.enumerated() {
            let wanted = selectedObjects.filter { $0.group == page.group }
            guard !wanted.isEmpty else { continue }
            for (o, rect) in r.pickableObjects(page: i) where wanted.contains(o.ref) {
                out.append((o.ref, i, rect, o.isLocked, o))
            }
        }
        return out
    }

    /// The values a move or resize works on: a box's rectangle, or a line's start and signed offset to its end.
    static func stored(_ s: PickedObject) -> ObjectBounds {
        if let e = s.object.lineEnds {
            return ObjectBounds(x: e.start.x, y: e.start.y, width: e.end.x - e.start.x, height: e.end.y - e.start.y)
        }
        return ObjectBounds(x: s.rect.minX, y: s.rect.minY, width: s.rect.width, height: s.rect.height)
    }

    /// Handles in view coordinates: a line's two ends, or a box's eight.
    func handles(_ s: PickedObject, bounds b: ObjectBounds? = nil, size: CGFloat = 7) -> [CGRect] {
        let b = b ?? Self.stored(s)
        // A polygon's handles are its corners, moved and stretched with its frame while it is dragged.
        if let pts = polygonCorners(s, bounds: b) {
            return pts.map {
                let v = viewRect(page: s.page, CGRect(x: $0.x, y: $0.y, width: 0, height: 0)).origin
                return CGRect(x: v.x - size / 2, y: v.y - size / 2, width: size, height: size)
            }
        }
        if s.object.kind == 4 {
            return [CGPoint(x: b.x, y: b.y), CGPoint(x: b.x + b.width, y: b.y + b.height)].map {
                let v = viewRect(page: s.page, CGRect(origin: $0, size: .zero)).origin
                return CGRect(x: v.x - size / 2, y: v.y - size / 2, width: size, height: size)
            }
        }
        var all = Self.handleRects(viewRect(page: s.page, CGRect(x: b.x, y: b.y, width: b.width, height: b.height)), size: size)
        // A turned box's handles turn with it.
        if s.object.angle != 0 {
            let t = PageRenderer.turn(CGRect(x: b.x, y: b.y, width: b.width, height: b.height), degrees: s.object.angle)
            all = all.map {
                let c = pageCoordinates(page: s.page, CGPoint(x: $0.midX, y: $0.midY)).applying(t)
                let v = viewRect(page: s.page, CGRect(origin: c, size: .zero)).origin
                return CGRect(x: v.x - size / 2, y: v.y - size / 2, width: size, height: size)
            }
        }
        // A title text box only changes width: its side handles. The others are left empty.
        if s.object.isTitleBox { return all.enumerated().map { $0.offset == 3 || $0.offset == 7 ? $0.element : .zero } }
        return all
    }

    /// A polygon's corners as shown: being dragged, or fitted into `b` (its frame, or where a drag puts it).
    func polygonCorners(_ s: PickedObject, bounds b: ObjectBounds) -> [(x: Double, y: Double)]? {
        guard let pts = s.object.polygonPoints, let f = s.object.frame else { return nil }
        if let d = objectDrag, d.original[s.ref] != nil, let moving = d.points { return moving }
        let sx = f.width > 0 ? b.width / f.width : 1, sy = f.height > 0 ? b.height / f.height : 1
        return pts.map { (x: b.x + ($0.x - f.x) * sx, y: b.y + ($0.y - f.y) * sy) }
    }

    /// Drops picks that no longer exist (after an undo, a deletion or a new layout).
    func validateObjectSelection() {
        let live = Set(selectedObjectRects().map(\.ref))
        if selectedObjects.contains(where: { !live.contains($0) }) { selectedObjects.removeAll { !live.contains($0) } }
        needsDisplay = true
        refreshObjectBar()
    }

    /// A view point on a page, in page points.
    func pageCoordinates(page: Int, _ v: CGPoint) -> CGPoint {
        let r = pageRects[page]
        return CGPoint(x: (v.x - r.minX) / zoom, y: (v.y - r.minY) / zoom)
    }

    /// A box's outline in view coordinates, turned when the object is.
    func boxOutline(page: Int, _ rect: CGRect, degrees: Double) -> NSBezierPath {
        let t = PageRenderer.turn(rect, degrees: degrees)
        let path = NSBezierPath()
        for (k, q) in [CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY),
                       CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.maxY)].enumerated() {
            let v = viewRect(page: page, CGRect(origin: q.applying(t), size: .zero)).origin
            if k == 0 { path.move(to: v) } else { path.line(to: v) }
        }
        path.close()
        return path
    }

    static func handleRects(_ r: CGRect, size: CGFloat = 7) -> [CGRect] {
        let xs = [r.minX, r.midX, r.maxX], ys = [r.minY, r.midY, r.maxY]
        let points = [(0, 0), (1, 0), (2, 0), (2, 1), (2, 2), (1, 2), (0, 2), (0, 1)].map { CGPoint(x: xs[$0.0], y: ys[$0.1]) }
        return points.map { CGRect(x: $0.x - size / 2, y: $0.y - size / 2, width: size, height: size) }
    }

    // MARK: drawing

    /// Outlines and handles of the picked objects (grey handles when locked), at their dragged place while a drag
    /// is in progress.
    func drawObjectSelection() {
        for s in selectedObjectRects() {
            let b = objectDrag?.current[s.ref] ?? Self.stored(s)
            NSColor.controlAccentColor.setStroke()
            let outline: NSBezierPath
            if s.object.kind == 4 {
                let a = viewRect(page: s.page, CGRect(x: b.x, y: b.y, width: 0, height: 0)).origin
                let e = viewRect(page: s.page, CGRect(x: b.x + b.width, y: b.y + b.height, width: 0, height: 0)).origin
                outline = NSBezierPath()
                outline.move(to: a); outline.line(to: e)
            } else if let pts = polygonCorners(s, bounds: b), pts.count > 2 {
                outline = NSBezierPath()
                for (k, q) in pts.enumerated() {
                    let v = viewRect(page: s.page, CGRect(x: q.x, y: q.y, width: 0, height: 0)).origin
                    if k == 0 { outline.move(to: v) } else { outline.line(to: v) }
                }
                outline.close()
            } else if s.object.angle != 0 {
                outline = boxOutline(page: s.page, CGRect(x: b.x, y: b.y, width: b.width, height: b.height), degrees: s.object.angle)
            } else {
                outline = NSBezierPath(rect: viewRect(page: s.page, CGRect(x: b.x, y: b.y, width: b.width, height: b.height)).insetBy(dx: -0.5, dy: -0.5))
            }
            outline.lineWidth = 1
            if objectDrag?.moved == true { outline.setLineDash([3, 2], count: 2, phase: 0) }
            outline.stroke()
            for h in handles(s, bounds: b) {
                (s.locked ? NSColor.systemGray : NSColor.controlAccentColor).setFill()
                h.fill()
                NSColor.white.setStroke()
                NSBezierPath(rect: h).stroke()
            }
        }
    }

    // MARK: mouse

    func objectMouseDown(_ event: NSEvent) {
        window?.makeFirstResponder(self)
        if guideMouseDown(event) { return }      // a user guide
        let p = convert(event.locationInWindow, from: nil)
        let shift = event.modifierFlags.contains(.shift)
        // A handle of the one picked object: resize.
        let current = selectedObjectRects()
        // Option-click on a picked polygon: on a corner removes it, on an edge adds one there.
        if event.modifierFlags.contains(.option), current.count == 1, !current[0].locked,
           let pts = current[0].object.polygonPoints, editPolygonPoint(current[0], pts, at: p) { return }
        if current.count == 1, !current[0].locked,
           let h = handles(current[0], size: 11).firstIndex(where: { $0.contains(p) }) {
            startObjectDrag(at: p, handle: h)
            return
        }
        // Inside the picked picture box: the hand moves the picture within it.
        if event.clickCount == 1, !shift, let s = pictureHit(at: p) {
            pictureMode = true
            startPictureDrag(s, at: p)
            refreshObjectBar()
            return
        }
        guard let hit = objectHit(at: p) else {
            if !shift { selectedObjects = [] }
            needsDisplay = true
            return
        }
        let ref = hit.object.ref
        // A picture box picked from inside is in picture edit mode, and the press doesn't move it (InPage: the
        // dotted hand picks it, then the hand moves the picture).
        let insidePicture = !shift && event.clickCount == 1 && hit.object.isPictureBox && hit.object.pictureName != nil
            && pagePoint(p).map { Self.insidePicture(hit.object, rect: hit.rect, point: $0.point, slop: Self.pictureEdge / zoom) } == true
        pictureMode = insidePicture
        if insidePicture {
            selectedObjects = [ref]
            refreshObjectBar()
            needsDisplay = true
            return
        }
        if event.clickCount == 2 {
            selectedObjects = [ref]
            needsDisplay = true
            // An empty picture box takes a picture (InPage: double-click imports); anything else opens its dialog.
            if hit.object.isPictureBox, hit.object.pictureName == nil { importPicture(nil) } else { showObjectDialog(nil) }
            return
        }
        pickObject(ref, shift: shift)
        needsDisplay = true
        if selectedObjects.contains(ref) { startObjectDrag(at: p, handle: nil) }
    }

    /// A click on an object: picks it (Shift adds or removes it); a grouped object brings its whole group.
    func pickObject(_ ref: ObjectRef, shift: Bool) {
        let members = document?.file?.main.groupMembers(of: ref) ?? [ref]
        if shift {
            if selectedObjects.contains(ref) { selectedObjects.removeAll { members.contains($0) } }
            else { selectedObjects += members.filter { !selectedObjects.contains($0) } }
        } else if !selectedObjects.contains(ref) {
            selectedObjects = members
        }
    }

    func startObjectDrag(at p: CGPoint, handle: Int?) {
        var original = [ObjectRef: ObjectBounds]()
        for s in selectedObjectRects() where !s.locked { original[s.ref] = Self.stored(s) }
        objectDrag = original.isEmpty ? nil : ObjectDrag(start: p, handle: handle, original: original, current: original)
    }

    func objectMouseDragged(_ event: NSEvent) {
        guard objectDrag != nil else { return }
        autoscroll(with: event)
        objectDrag?.crop = event.modifierFlags.contains(.command)
        updateObjectDrag(to: convert(event.locationInWindow, from: nil), shift: event.modifierFlags.contains(.shift))
    }

    /// The move or resize with the pointer at `p` (view coordinates).
    func updateObjectDrag(to p: CGPoint, shift: Bool) {
        guard var d = objectDrag else { return }
        d.last = p; d.shift = shift
        var dx = (p.x - d.start.x) / zoom, dy = (p.y - d.start.y) / zoom
        if !d.moved && hypot(dx, dy) * zoom < 3 { objectDrag = d; return }
        d.moved = true
        if let h = d.handle, let (ref, b) = d.original.first,
           let pts = selectedObjectRects().first(where: { $0.ref == ref })?.object.polygonPoints, h < pts.count {
            // A polygon's corner follows the mouse.
            var moved = pts
            moved[h] = (x: pts[h].x + dx, y: pts[h].y + dy)
            d.points = moved
            let x0 = moved.map(\.x).min()!, y0 = moved.map(\.y).min()!
            d.current[ref] = ObjectBounds(x: x0, y: y0, width: moved.map(\.x).max()! - x0, height: moved.map(\.y).max()! - y0)
            _ = b
        } else if let h = d.handle, let (ref, b) = d.original.first {
            let picked = selectedObjectRects().first { $0.ref == ref }?.object
            let isLine = picked?.kind == 4
            // A turned box is stretched along its own sides.
            if let a = picked?.angle, a != 0, !isLine {
                let v = CGPoint(x: dx, y: dy).applying(CGAffineTransform(rotationAngle: a * .pi / 180))
                dx = v.x; dy = v.y
            }
            d.current[ref] = isLine ? Self.movedEnd(b, end: h, dx: dx, dy: dy, straight: shift)
                                    : Self.resized(b, handle: h, dx: dx, dy: dy, keepShape: shift)
        } else {
            // Shift keeps the move horizontal or vertical.
            if shift { if abs(dx) > abs(dy) { dy = 0 } else { dx = 0 } }
            let snapped = snapToGuides(d.original.values.map { $0 }, dx: dx, dy: dy)
            dx = snapped.dx; dy = snapped.dy
            for (ref, b) in d.original {
                d.current[ref] = ObjectBounds(x: b.x + dx, y: b.y + dy, width: b.width, height: b.height)
            }
        }
        objectDrag = d
        needsDisplay = true
        refreshObjectBar()
    }

    func objectMouseUp(_ event: NSEvent) {
        guard let d = objectDrag else { return }
        objectDrag = nil
        needsDisplay = true
        finishObjectDrag(d)
        refreshObjectBar()
    }

    /// Writes a finished move or resize (one undo step).
    func finishObjectDrag(_ d: ObjectDrag) {
        guard d.moved, d.current != d.original || d.points != nil else { return }
        if let pts = d.points, let ref = d.original.keys.first {
            document?.reshapePolygon(ref, pts, actionName: String(localized: "Reshape"))
            return
        }
        // Dragging a template object peels off a copy and leaves the template where it was.
        let templates = d.handle == nil ? selectedObjectRects().filter { $0.object.isTemplate && d.original[$0.ref] != nil }.map(\.ref) : []
        guard let t = templates.first, let doc = document, let a = d.original[t], let b = d.current[t] else {
            confirmMasterChange(d.current.keys, deleting: false) { [weak self] in
                self?.document?.setObjectBounds(d.current, actionName: d.handle == nil ? String(localized: "Move") : String(localized: "Resize"),
                                                scalePictures: d.handle != nil && !d.crop)
            }
            return
        }
        let um = doc.undoManager
        um?.beginUndoGrouping()
        var rest = d.current
        for t in templates { rest[t] = nil }
        if !rest.isEmpty { doc.setObjectBounds(rest, actionName: String(localized: "Move")) }
        let copies = doc.duplicateObjects(templates, dx: b.x - a.x, dy: b.y - a.y, keepTemplate: false,
                                          actionName: String(localized: "Copy from Template"))
        um?.endUndoGrouping()
        um?.setActionName(String(localized: "Copy from Template"))
        selectedObjects = selectedObjects.filter { !templates.contains($0) } + copies
    }

    /// Edit › Lock Objects / Unlock Objects (InPage 4.1's Lock/Unlock): locks the picked objects when none is
    /// locked, else unlocks them all (a mix included). Every picked object is set, copies of master objects too.
    @IBAction func toggleObjectLock(_ sender: Any?) {
        let picked = selectedObjectRects()
        guard tool == .arrow, !picked.isEmpty, let doc = document, doc.canEditText else { NSSound.beep(); return }
        let lock = ObjectLocking.locks(picked.map(\.object.isLocked))
        doc.modifyObjects(picked.map(\.ref), [0x7E04: lock ? 1 : 0],
                          actionName: lock ? String(localized: "Lock Objects") : String(localized: "Unlock Objects"))
        needsDisplay = true
    }

    /// Edit › Send to Back / Bring to Front: the picked objects go behind or in front of the others on their
    /// page, and stay picked.
    @IBAction func sendObjectsToBack(_ sender: Any?) { restackObjects(toFront: false) }
    @IBAction func bringObjectsToFront(_ sender: Any?) { restackObjects(toFront: true) }

    func restackObjects(toFront: Bool) {
        let picked = selectedObjectRects().filter { !$0.object.isMasterCopy && $0.object.kind != 6 }
        guard tool == .arrow || tool == .rotate, !picked.isEmpty, let doc = document, doc.canEditText else { NSSound.beep(); return }
        let moved = doc.restackObjects(picked.map(\.ref), toFront: toFront)
        let others = selectedObjects.filter { ref in !picked.contains { $0.ref == ref } }
        selectedObjects = others + moved
        needsDisplay = true
    }

    /// Edit › Top Most: the picked objects draw above everything, the facing page included; again takes it off.
    @IBAction func toggleTopMost(_ sender: Any?) {
        let picked = selectedObjectRects().filter { !$0.object.isMasterCopy && $0.object.kind != 6 }
        guard tool == .arrow || tool == .rotate, !picked.isEmpty, let doc = document, doc.canEditText else { NSSound.beep(); return }
        doc.toggleTopMost(picked.map(\.ref))
        needsDisplay = true
    }

    /// Utilities › Group / Ungroup: the picked objects become one group, picked and moved together, or leave
    /// their groups.
    @IBAction func groupObjects(_ sender: Any?) {
        let picked = selectedObjectRects().filter { [3, 4, 5].contains($0.object.kind) && !$0.object.isMasterCopy }
        guard tool == .arrow || tool == .rotate, picked.count >= 2, let doc = document, doc.canEditText else { NSSound.beep(); return }
        doc.groupObjects(picked.map(\.ref))
        needsDisplay = true
    }

    @IBAction func ungroupObjects(_ sender: Any?) {
        let picked = selectedObjectRects().filter { $0.object.groupNumber != nil && !$0.object.isMasterCopy }
        guard tool == .arrow || tool == .rotate, !picked.isEmpty, let doc = document, doc.canEditText else { NSSound.beep(); return }
        doc.ungroupObjects(picked.map(\.ref))
        needsDisplay = true
    }

    /// The move, changed so that the nearest edge of the moved objects within the snap distance (Document
    /// Preferences) lands on a margin, column or user guide of the page.
    func snapToGuides(_ boxes: [ObjectBounds], dx: Double, dy: Double) -> (dx: Double, dy: Double) {
        guard snapsToGuides, showGuides, let r = renderer, let first = selectedObjectRects().first, !boxes.isEmpty else { return (dx, dy) }
        let group = r.pages[first.page].group
        let m = r.setup.marginBox(group: group)
        let cols = max(1, r.setup.columns), gutter = r.setup.gutter
        let colWidth = (m.width - gutter * Double(cols - 1)) / Double(cols)
        var xs = [m.x, m.x + m.width]
        for k in 1..<cols { let x = m.x + Double(k) * (colWidth + gutter); xs += [x - gutter, x] }
        var ys = [m.y, m.y + m.height]
        // User guides too.
        for g in r.userGuides(onPage: first.page) { if g.vertical { xs.append(g.position) } else { ys.append(g.position) } }
        let reach = r.main.documentPreferences.snapDistance
        func edges(_ b: ObjectBounds, across: Bool) -> [Double] {
            across ? [min(b.x, b.x + b.width), max(b.x, b.x + b.width)] : [min(b.y, b.y + b.height), max(b.y, b.y + b.height)]
        }
        func snap(_ delta: Double, _ guides: [Double], across: Bool) -> Double {
            var best: Double?
            for b in boxes {
                for e in edges(b, across: across) {
                    for g in guides {
                        let off = g - (e + delta)
                        if abs(off) <= reach, abs(off) < abs(best ?? .infinity) { best = off }
                    }
                }
            }
            return delta + (best ?? 0)
        }
        return (snap(dx, xs, across: true), snap(dy, ys, across: false))
    }

    /// View › Snap to Guides (F9): for this window only, on whenever a document opens; not saved (K-11).
    @IBAction func toggleSnapToGuides(_ sender: Any?) { snapsToGuides.toggle() }

    /// A line with one end dragged (0 the start, 1 the end); Shift keeps it horizontal, vertical or at 45°.
    static func movedEnd(_ b: ObjectBounds, end: Int, dx: Double, dy: Double, straight: Bool) -> ObjectBounds {
        var start = CGPoint(x: b.x, y: b.y), stop = CGPoint(x: b.x + b.width, y: b.y + b.height)
        if end == 0 { start.x += dx; start.y += dy } else { stop.x += dx; stop.y += dy }
        if straight {
            let fixed = end == 0 ? stop : start, moving = end == 0 ? start : stop
            let a = atan2(moving.y - fixed.y, moving.x - fixed.x), len = hypot(moving.x - fixed.x, moving.y - fixed.y)
            let snapped = (a / (.pi / 4)).rounded() * (.pi / 4)
            let p = CGPoint(x: fixed.x + cos(snapped) * len, y: fixed.y + sin(snapped) * len)
            if end == 0 { start = p } else { stop = p }
        }
        return ObjectBounds(x: start.x, y: start.y, width: stop.x - start.x, height: stop.y - start.y)
    }

    /// A rectangle with one handle dragged by (dx, dy); never smaller than 1 pt, never turned inside out.
    static func resized(_ b: ObjectBounds, handle h: Int, dx: Double, dy: Double, keepShape: Bool) -> ObjectBounds {
        var minX = b.x, minY = b.y, maxX = b.x + b.width, maxY = b.y + b.height
        if [0, 6, 7].contains(h) { minX = min(maxX - 1, minX + dx) }
        if [2, 3, 4].contains(h) { maxX = max(minX + 1, maxX + dx) }
        if [0, 1, 2].contains(h) { minY = min(maxY - 1, minY + dy) }
        if [4, 5, 6].contains(h) { maxY = max(minY + 1, maxY + dy) }
        var r = ObjectBounds(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
        // Shift on a corner keeps the proportions.
        if keepShape, [0, 2, 4, 6].contains(h), b.width > 0, b.height > 0 {
            let s = max(r.width / b.width, r.height / b.height)
            let w = b.width * s, hgt = b.height * s
            if [0, 6].contains(h) { r.x = maxX - w }
            if [0, 2].contains(h) { r.y = maxY - hgt }
            r.width = w; r.height = hgt
        }
        return r
    }

    // MARK: keyboard

    /// Arrow keys nudge (Option: the smaller step), Delete removes, Escape puts a drag back or drops the picks.
    func objectKeyDown(_ event: NSEvent) {
        if pictureKeyDown(event) { return }
        if event.keyCode == 53 {    // Escape
            if pastingObjects != nil { cancelPaste(); return }
            if objectDrag != nil { objectDrag = nil } else { selectedObjects = [] }
            needsDisplay = true
            return
        }
        if let key = event.specialKey {
            let step = event.modifierFlags.contains(.option) ? ArrowKeySteps.small : ArrowKeySteps.normal
            var dx = 0.0, dy = 0.0
            switch key {
            case .leftArrow: dx = -step
            case .rightArrow: dx = step
            case .upArrow: dy = -step
            case .downArrow: dy = step
            case .delete, .deleteForward, .backspace: if objectDrag == nil { deleteSelectedObjects() }; return
            default: NSSound.beep(); return
            }
            // With the button still down, the arrow keys move the handle (or the objects) being dragged.
            if var d = objectDrag {
                let pointer = d.last ?? d.start
                d.start.x -= dx * zoom; d.start.y -= dy * zoom; d.moved = true
                objectDrag = d
                updateObjectDrag(to: pointer, shift: d.shift)
                return
            }
            nudgeObjects(dx: dx, dy: dy)
            return
        }
        if event.charactersIgnoringModifiers == "\u{7F}" { deleteSelectedObjects(); return }
        NSSound.beep()
    }

    func nudgeObjects(dx: Double, dy: Double) {
        var changes = [ObjectRef: ObjectBounds]()
        for s in selectedObjectRects() where !s.locked {
            var b = Self.stored(s)
            b.x += dx; b.y += dy
            changes[s.ref] = b
        }
        guard !changes.isEmpty else { NSSound.beep(); return }
        guard dx != 0 || dy != 0 else { return }       // Arrow Keys Movement set to 0
        confirmMasterChange(changes.keys, deleting: false) { [weak self] in
            self?.document?.setObjectBounds(changes, actionName: String(localized: "Move"))
        }
    }

    func deleteSelectedObjects() {
        let refs = Set(selectedObjectRects().filter { !$0.locked }.map(\.ref))
        guard !refs.isEmpty, document != nil else { NSSound.beep(); return }
        confirmMasterChange(refs, deleting: true) { [weak self] in
            guard let self, let doc = self.document, doc.deleteObjects(refs) else { NSSound.beep(); return }
            self.selectedObjects = []
            self.needsDisplay = true
        }
    }

    /// : moving or deleting an object of a master page that has copies on the pages asks first, as InPage does
    /// ("You are moving a Master Page Object…", "You are deleting a Master Page Object…"). The move warning can be
    /// turned off with its check box (setting "NoMasterMoveWarning").
    func confirmMasterChange(_ refs: some Sequence<ObjectRef>, deleting: Bool, then go: @escaping () -> Void) {
        guard let main = document?.file?.main, refs.contains(where: { !main.masterCopies(of: $0).isEmpty }) else { go(); return }
        if !deleting && UserDefaults.standard.bool(forKey: "NoMasterMoveWarning") { go(); return }
        let a = NSAlert()
        if deleting {
            a.messageText = String(localized: "You are deleting a master page object.")
            a.informativeText = String(localized: "It will be removed from every page of the document. Continue?")
            a.addButton(withTitle: String(localized: "Delete"))
        } else {
            a.messageText = String(localized: "You are moving a master page object.")
            a.informativeText = String(localized: "Its copies on the pages follow it, and any place or size they were given on a page is lost. Continue?")
            a.addButton(withTitle: String(localized: "Move"))
            a.showsSuppressionButton = true
        }
        a.addButton(withTitle: String(localized: "Cancel"))
        Alerts.run(a, for: window) { [weak self] r in
            if !deleting, !Alerts.headless, a.suppressionButton?.state == .on {
                UserDefaults.standard.set(true, forKey: "NoMasterMoveWarning")
            }
            if r == .alertFirstButtonReturn { go() } else { self?.needsDisplay = true }
        }
    }

    /// : what can be changed only on the master page, said when it's tried on a page's copy.
    func masterOnly(_ text: String) {
        let a = NSAlert()
        a.messageText = text
        a.informativeText = String(localized: "Use View › Master Page to change it there.")
        a.addButton(withTitle: String(localized: "OK"))
        Alerts.run(a, for: window) { _ in }
    }

    /// Edit › Select All with the arrow tool: every object on the pages in view.
    func selectAllObjects() {
        guard let r = renderer else { return }
        let visible = pageRects.enumerated().filter { $0.element.intersects(visibleRect) }.map(\.offset)
        selectedObjects = visible.flatMap { i in r.pickableObjects(page: i).map(\.object.ref) }
        needsDisplay = true
    }

    // MARK: drawing new objects

    /// The box or line being drawn: Shift makes a square or circle; a line stays horizontal, vertical or at 45°
    /// unless Shift is held (InPage's rule).
    func creationBounds(_ c: ObjectCreation, shift: Bool) -> ObjectBounds {
        var dx = c.end.x - c.start.x, dy = c.end.y - c.start.y
        if tool == .line {
            if !shift {
                let a = (atan2(dy, dx) / (.pi / 4)).rounded() * (.pi / 4), len = hypot(dx, dy)
                dx = cos(a) * len; dy = sin(a) * len
                if abs(dx) < 1e-6 { dx = 0 }
                if abs(dy) < 1e-6 { dy = 0 }
            }
            return ObjectBounds(x: c.start.x, y: c.start.y, width: dx, height: dy)
        }
        if shift { let m = max(abs(dx), abs(dy)); dx = dx < 0 ? -m : m; dy = dy < 0 ? -m : m }
        return ObjectBounds(x: min(c.start.x, c.start.x + dx), y: min(c.start.y, c.start.y + dy), width: abs(dx), height: abs(dy))
    }

    func creationMouseDown(_ event: NSEvent) {
        window?.makeFirstResponder(self)
        guard let (page, p) = pagePoint(convert(event.locationInWindow, from: nil)) else { NSSound.beep(); return }
        creation = ObjectCreation(page: page, start: p, end: p)
    }

    func creationMouseDragged(_ event: NSEvent) {
        guard var c = creation else { return }
        autoscroll(with: event)
        let v = convert(event.locationInWindow, from: nil), r = pageRects[c.page]
        c.end = CGPoint(x: (v.x - r.minX) / zoom, y: (v.y - r.minY) / zoom)
        creation = c
        creationShift = event.modifierFlags.contains(.shift)
        needsDisplay = true
        refreshObjectBar()
    }

    func creationMouseUp(_ event: NSEvent) {
        guard let c = creation, let kind = tool.newObject, let r = renderer else { return }
        creation = nil
        needsDisplay = true
        let b = creationBounds(c, shift: event.modifierFlags.contains(.shift))
        // A click without a drag makes nothing.
        guard max(abs(b.width), abs(b.height)) >= 2 else { return }
        finishCreation(kind, group: r.pages[c.page].group, bounds: b)
    }

    func finishCreation(_ kind: MainPart.NewObject, group: Int, bounds b: ObjectBounds) {
        guard let ref = document?.addObject(kind, group: group, bounds: b) else { NSSound.beep(); return }
        if kind.isTextBox, let start = document?.file?.main.storyIndexes.last?.textRange.lowerBound {
            // A new text box: the I-beam with the caret in it, ready for typing.
            tool = .text
            select(start..<start)
            needsDisplay = true
            return
        }
        // The new object is picked, with the arrow tool, ready to move or format.
        tool = .arrow
        selectedObjects = [ref]
        needsDisplay = true
    }

    /// The outline of the object being drawn.
    func drawCreation() {
        guard let c = creation else { return }
        let b = creationBounds(c, shift: creationShift)
        NSColor.controlAccentColor.setStroke()
        let path: NSBezierPath
        if tool == .line {
            path = NSBezierPath()
            path.move(to: viewRect(page: c.page, CGRect(x: b.x, y: b.y, width: 0, height: 0)).origin)
            path.line(to: viewRect(page: c.page, CGRect(x: b.x + b.width, y: b.y + b.height, width: 0, height: 0)).origin)
        } else {
            let v = viewRect(page: c.page, CGRect(x: b.x, y: b.y, width: b.width, height: b.height))
            switch tool.shape {
            case 1: path = NSBezierPath(ovalIn: v)
            case 2: path = NSBezierPath(roundedRect: v, xRadius: min(18 * zoom, v.width / 2), yRadius: min(18 * zoom, v.height / 2))
            default: path = NSBezierPath(rect: v)
            }
        }
        path.lineWidth = 1
        path.stroke()
    }

    // MARK: commands

    @IBAction func chooseArrowTool(_ sender: Any?) { tool = .arrow }
    @IBAction func chooseTextTool(_ sender: Any?) { tool = .text }
    /// Tools › the box and line tools: the menu item's tag is the tool.
    @IBAction func chooseDrawingTool(_ sender: Any?) {
        guard let t = (sender as? NSMenuItem).flatMap({ PageTool(rawValue: $0.tag) }) else { return }
        // Choosing a box tool that is already chosen makes a box at once (InPage: double-click the tool).
        if tool == t, t.newObject != nil, t != .line { makeDefaultBox(); return }
        tool = t
    }

    /// A box of the current tool, 2 by 1 inches, in the middle of the page most in view.
    func makeDefaultBox() {
        guard let kind = tool.newObject, let r = renderer, !r.pages.isEmpty else { NSSound.beep(); return }
        let vis = visibleRect
        let k = pageRects.indices.max { pageRects[$0].intersection(vis).height < pageRects[$1].intersection(vis).height } ?? 0
        let pr = pageRects[k], mid = pr.intersection(vis)
        let c = mid.isNull ? CGPoint(x: pr.midX, y: pr.midY) : CGPoint(x: mid.midX, y: mid.midY)
        let p = CGPoint(x: (c.x - pr.minX) / zoom, y: (c.y - pr.minY) / zoom)
        finishCreation(kind, group: r.pages[k].group, bounds: ObjectBounds(x: p.x - 72, y: p.y - 36, width: 144, height: 72))
    }
}

// MARK: linking text boxes

extension PagesView {
    @IBAction func chooseLinkTool(_ sender: Any?) {
        guard let t = (sender as? NSMenuItem).flatMap({ PageTool(rawValue: $0.tag) }) else { return }
        tool = t
    }

    /// The text box under a point (its own box, not a master's copy), on the page shown there.
    func textBoxHit(at viewPoint: CGPoint) -> (page: Int, ref: ObjectRef)? {
        guard let r = renderer, let (i, p) = pagePoint(viewPoint) else { return nil }
        for (o, rect) in r.pickableObjects(page: i).reversed() where o.kind == 3 && rect.contains(p) {
            return (i, o.ref)
        }
        return nil
    }

    /// Linking: the first click picks the box to link from, the second the box to follow it. Delinking: a click
    /// breaks the chain before that box. A click that can't be done beeps.
    func linkMouseDown(_ event: NSEvent) {
        window?.makeFirstResponder(self)
        guard let doc = document, doc.canEditText else { NSSound.beep(); return }
        let hit = textBoxHit(at: convert(event.locationInWindow, from: nil))
        if tool == .unlink {
            guard let h = hit, doc.delinkTextBox(h.ref) else { NSSound.beep(); return }
            needsDisplay = true
            return
        }
        guard let h = hit else { linkSource = nil; needsDisplay = true; return }
        if let a = linkSource, a != h.ref {
            switch doc.linkTextBoxes(from: a, to: h.ref) {
            case .linked: break
            case .chainHasText: emptyChainOnly()
            case .refused: NSSound.beep()
            }
            linkSource = nil
        } else {
            linkSource = doc.file?.main.storyIndex(of: h.ref) != nil ? h.ref : nil
            if linkSource == nil { NSSound.beep() }
        }
        needsDisplay = true
    }

    /// InPage's message when the box clicked second belongs to a chain holding text.
    func emptyChainOnly() {
        let a = NSAlert()
        a.messageText = String(localized: "You can link only to an empty Text Chain.")
        a.addButton(withTitle: String(localized: "OK"))
        Alerts.run(a, for: window) { _ in }
    }

    /// With the linking tools, each chain on the pages in view shows an arrow from every box to the next, and the
    /// box picked to link from is outlined.
    func drawChainLinks() {
        guard let r = renderer, let main = document?.file?.main else { return }
        var place: [ObjectRef: (page: Int, rect: CGRect)] = [:]
        for (i, _) in r.pages.enumerated() where pageRects.indices.contains(i) && pageRects[i].intersects(visibleRect) {
            for (o, rect) in r.pickableObjects(page: i) where o.kind == 3 { place[o.ref] = (i, viewRect(page: i, rect)) }
        }
        NSColor.controlAccentColor.withAlphaComponent(0.9).set()
        for si in main.storyIndexes.indices {
            let boxes = main.chainBoxes(story: si)
            guard boxes.count > 1 else { continue }
            for (a, b) in zip(boxes, boxes.dropFirst()) {
                guard let pa = place[a]?.rect, let pb = place[b]?.rect else { continue }
                let from = CGPoint(x: pa.midX, y: pa.maxY - 4), to = CGPoint(x: pb.midX, y: pb.minY + 4)
                let path = NSBezierPath()
                path.move(to: from); path.line(to: to)
                path.lineWidth = 1.5
                path.stroke()
                // The arrow head.
                let ang = atan2(to.y - from.y, to.x - from.x), len: CGFloat = 9
                let head = NSBezierPath()
                head.move(to: to)
                head.line(to: CGPoint(x: to.x - len * cos(ang - 0.4), y: to.y - len * sin(ang - 0.4)))
                head.line(to: CGPoint(x: to.x - len * cos(ang + 0.4), y: to.y - len * sin(ang + 0.4)))
                head.close()
                head.fill()
            }
        }
        if let s = linkSource, let p = place[s]?.rect {
            let path = NSBezierPath(rect: p.insetBy(dx: -2, dy: -2))
            path.lineWidth = 2
            path.stroke()
        }
    }
}

// MARK: pictures

extension PlacedObject {
    /// A box made for a picture (kind 5, not a drawn graphic box, 0x050C).
    var isPictureBox: Bool { kind == 5 && !frameOnly && (records[0x0505]?.u16 ?? 0) < 6 }
}

extension PagesView {
    static var pictureTypes: [UTType] {
        [.image, .pdf] + ["wmf", "dib", "pcx", "dcx", "eps", "ai", "pcd"].compactMap { UTType(filenameExtension: $0) }
    }

    /// The one picked picture box, when exactly one is picked with the arrow tool.
    var pickedPictureBox: ObjectRef? {
        let s = selectedObjectRects()
        guard tool == .arrow, s.count == 1, s[0].object.isPictureBox, !s[0].object.isMasterCopy else { return nil }
        return s[0].ref
    }

    /// File › Import Picture… (InPage: Ctrl+Y, or double-click an empty picture box): a picture into the picked box.
    @IBAction func importPicture(_ sender: Any?) {
        guard let box = pickedPictureBox, let window, document?.canEditText == true else { NSSound.beep(); return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = Self.pictureTypes
        panel.message = String(localized: "Choose a picture for the picture box.")
        panel.beginSheetModal(for: window) { [weak self] r in
            guard r == .OK, let url = panel.url else { return }
            self?.importPicture(url, into: box)
        }
    }

    func importPicture(_ url: URL, into box: ObjectRef) {
        guard let doc = document, doc.importPicture(url, into: box) else {
            Alerts.run(Self.unreadablePicture(url), for: window) { _ in }
            return
        }
        selectedObjects = [box]
        needsDisplay = true
    }

    /// The message for a picture file that can't be used (InPage: "File %s contains invalid picture format.", or
    /// "EPSF Picture file %s does not have a associated preview.").
    static func unreadablePicture(_ url: URL) -> NSAlert {
        let a = NSAlert()
        let noPreview = (try? Data(contentsOf: url)).map(PictureFiles.hasNoPreview) ?? false
        a.messageText = noPreview ? String(localized: "The picture has no preview to show.") : String(localized: "The picture can't be read.")
        a.informativeText = noPreview
            ? String(localized: "“\(url.lastPathComponent)” is PostScript without a preview picture. Save it from its program with a TIFF preview, or as PDF.")
            : url.lastPathComponent
        return a
    }

    /// File › Place…: choose a picture, then click where it goes; it comes in a box of its own size.
    @IBAction func placePicture(_ sender: Any?) {
        guard let window, document?.canEditText == true else { NSSound.beep(); return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = Self.pictureTypes
        panel.message = String(localized: "Choose a picture, then click on a page where it goes.")
        panel.beginSheetModal(for: window) { [weak self] r in
            guard r == .OK, let url = panel.url, let self else { return }
            self.tool = .arrow
            self.placing = url
            self.placingLinked = true
            self.window?.invalidateCursorRects(for: self)
        }
    }

    /// The click after Place…: the picture's top corner goes there (its top right in right-to-left documents).
    func placeMouseDown(_ event: NSEvent) {
        guard let url = placing else { return }
        placing = nil
        window?.invalidateCursorRects(for: self)
        guard let r = renderer, let (i, p) = pagePoint(convert(event.locationInWindow, from: nil)) else { NSSound.beep(); return }
        place(url, page: i, at: p, rightToLeft: r.setup.rightToLeft)
    }

    func place(_ url: URL, page: Int, at p: CGPoint, rightToLeft: Bool) {
        guard let doc = document, let r = renderer, r.pages.indices.contains(page),
              let ref = doc.placePicture(url, group: r.pages[page].group, at: p, rightToLeft: rightToLeft,
                                         linked: placingLinked,
                                         actionName: placingLinked ? String(localized: "Place Picture") : placingActionName ?? String(localized: "Scan Image")) else {
            Alerts.run(Self.unreadablePicture(url), for: window) { _ in }
            return
        }
        tool = .arrow
        selectedObjects = [ref]
        needsDisplay = true
    }
}

// MARK: polygon corners

extension PagesView {
    /// Option-click on a picked polygon: a corner goes (while at least three stay), or a corner is added where the
    /// click lands on an edge. Returns whether the click did either.
    func editPolygonPoint(_ s: PickedObject, _ pts: [(x: Double, y: Double)], at viewPoint: CGPoint) -> Bool {
        guard let (_, p) = pagePoint(viewPoint), let doc = document else { return false }
        // Corners can't be added to or taken from a path with curves (Bezier polygon, freehand): its points come
        // in threes.
        if s.object.polygon?.contains(where: { $0.kind & 6 == 4 }) == true { NSSound.beep(); return true }
        let slop = 5 / zoom
        if let k = pts.firstIndex(where: { hypot($0.x - p.x, $0.y - p.y) <= slop }) {
            guard pts.count > 3 else { NSSound.beep(); return true }
            var q = pts; q.remove(at: k)
            doc.reshapePolygon(s.ref, q, actionName: String(localized: "Remove Corner"))
            return true
        }
        for k in pts.indices {
            let a = pts[k], b = pts[(k + 1) % pts.count]
            if Self.distance(p, CGPoint(x: a.x, y: a.y), CGPoint(x: b.x, y: b.y)) <= slop {
                var q = pts; q.insert((x: p.x, y: p.y), at: k + 1)
                doc.reshapePolygon(s.ref, q, actionName: String(localized: "Add Corner"))
                return true
            }
        }
        return false
    }
}

