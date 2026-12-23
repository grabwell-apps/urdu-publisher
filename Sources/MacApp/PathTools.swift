import AppKit
import InpFormat

/// A path being drawn with the Bezier polygon or freehand tool, in page points.
struct PathDraft {
    var page: Int
    /// Freehand: the stroke so far.
    var stroke: [PathPoint] = []
    /// Bezier polygon: the corners clicked so far, each with the handle dragged out of it.
    var anchors: [(point: PathPoint, handle: PathPoint?)] = []
}

/// Tools › Bezier Polygon and Freehand. InPage Lite only names these tools, so how they work is ours:
/// - Freehand: press and drag to draw; on release the stroke becomes smooth curves (closed when it ends within a
///   few points of where it began).
/// - Bezier Polygon: each click adds a corner; dragging before letting go pulls out a curve handle. A click on the
///   first corner closes the shape; a double-click or Return ends it open; Escape drops it.
/// The result is a polygon object like the Polygon tool's, which the arrow tool moves, resizes and reshapes.
extension PagesView {
    /// How close, in view points, a click must be to the first corner to close the shape.
    static let pathCloseDistance: CGFloat = 6

    func pathMouseDown(_ event: NSEvent) {
        window?.makeFirstResponder(self)
        let v = convert(event.locationInWindow, from: nil)
        guard let (page, p) = pagePoint(v) else { NSSound.beep(); return }
        let point = PathPoint(p.x, p.y)
        if tool == .freehand {
            pathDraft = PathDraft(page: page, stroke: [point])
            needsDisplay = true
            return
        }
        guard var d = pathDraft, d.page == page else {
            pathDraft = PathDraft(page: page, anchors: [(point, nil)])
            needsDisplay = true
            return
        }
        let slop = Double(Self.pathCloseDistance / zoom)
        if d.anchors.count >= 3, let first = d.anchors.first, hypot(first.point.x - p.x, first.point.y - p.y) <= slop {
            finishPath(closed: true)
            return
        }
        if event.clickCount >= 2 {
            // The double-click's first click already added this corner.
            finishPath(closed: false)
            return
        }
        d.anchors.append((point, nil))
        pathDraft = d
        needsDisplay = true
    }

    func pathMouseDragged(_ event: NSEvent) {
        guard var d = pathDraft else { return }
        autoscroll(with: event)
        let v = convert(event.locationInWindow, from: nil), r = pageRects[d.page]
        let p = PathPoint(Double((v.x - r.minX) / zoom), Double((v.y - r.minY) / zoom))
        if tool == .freehand {
            if let last = d.stroke.last, hypot(last.x - p.x, last.y - p.y) * Double(zoom) < 2 { return }
            d.stroke.append(p)
        } else if let k = d.anchors.indices.last {
            let a = d.anchors[k].point
            d.anchors[k].handle = hypot(a.x - p.x, a.y - p.y) * Double(zoom) < 3 ? nil : p
        }
        pathDraft = d
        needsDisplay = true
    }

    func pathMouseUp(_ event: NSEvent) {
        guard tool == .freehand, let d = pathDraft else { return }
        guard d.stroke.count >= 3, let a = d.stroke.first, let b = d.stroke.last else { pathDraft = nil; needsDisplay = true; return }
        finishPath(closed: hypot(a.x - b.x, a.y - b.y) * Double(zoom) <= Double(Self.pathCloseDistance) * 2)
    }

    func pathKeyDown(_ event: NSEvent) {
        switch event.keyCode {
        case 53:        // Escape: drop the path, or go back to the arrow
            if pathDraft != nil { pathDraft = nil; needsDisplay = true } else { tool = .arrow }
        case 36, 76:    // Return, Enter: end the Bezier polygon open
            if tool == .bezier, pathDraft != nil { finishPath(closed: false) } else { NSSound.beep() }
        default: NSSound.beep()
        }
    }

    /// The draft as stored points and kinds.
    func pathShape(_ d: PathDraft, closed: Bool) -> (points: [PathPoint], kinds: [UInt8])? {
        if tool == .freehand { return MainPart.smoothPath(d.stroke, closed: closed) }
        return MainPart.bezierPath(d.anchors, closed: closed)
    }

    func finishPath(closed: Bool) {
        guard let d = pathDraft, let r = renderer else { return }
        pathDraft = nil
        needsDisplay = true
        guard let shape = pathShape(d, closed: closed), r.pages.indices.contains(d.page),
              let ref = document?.addPath(group: r.pages[d.page].group, points: shape.points, kinds: shape.kinds) else { NSSound.beep(); return }
        tool = .arrow
        selectedObjects = [ref]
    }

    /// The path being drawn, with its corners and handles.
    func drawPathDraft() {
        guard let d = pathDraft else { return }
        func view(_ p: PathPoint) -> CGPoint { viewRect(page: d.page, CGRect(x: p.x, y: p.y, width: 0, height: 0)).origin }
        let path = NSBezierPath()
        if tool == .freehand {
            for (k, p) in d.stroke.enumerated() { if k == 0 { path.move(to: view(p)) } else { path.line(to: view(p)) } }
        } else if let shape = MainPart.bezierPath(d.anchors, closed: false) ?? (d.anchors.first.map { ([$0.point], [6]) }) {
            var curve: [CGPoint] = []
            for (p, k) in zip(shape.points, shape.kinds) {
                switch k & 6 {
                case 6: path.move(to: view(p))
                case 4:
                    curve.append(view(p))
                    if curve.count == 3 { path.curve(to: curve[2], controlPoint1: curve[0], controlPoint2: curve[1]); curve = [] }
                default: path.line(to: view(p))
                }
            }
        }
        NSColor.controlAccentColor.setStroke()
        path.lineWidth = 1
        path.stroke()
        guard tool == .bezier else { return }
        for (k, a) in d.anchors.enumerated() {
            let c = view(a.point)
            let dot = NSBezierPath(rect: NSRect(x: c.x - 3, y: c.y - 3, width: 6, height: 6))
            (k == 0 ? NSColor.controlAccentColor : NSColor.white).setFill()
            dot.fill(); NSColor.controlAccentColor.setStroke(); dot.stroke()
            if let h = a.handle {
                let hv = view(h), mirror = CGPoint(x: 2 * c.x - hv.x, y: 2 * c.y - hv.y)
                let arm = NSBezierPath(); arm.move(to: mirror); arm.line(to: hv); arm.lineWidth = 0.5; arm.stroke()
                NSBezierPath(ovalIn: NSRect(x: hv.x - 2.5, y: hv.y - 2.5, width: 5, height: 5)).fill()
            }
        }
    }
}

extension InpDocument {
    /// The Bezier polygon and freehand tools: the drawn path as a new polygon (one undo step).
    func addPath(group: Int, points: [PathPoint], kinds: [UInt8]) -> ObjectRef? {
        var ref: ObjectRef?
        changeMain(actionName: String(localized: "New Object")) { main, _ in
            ref = main.addPath(group: group, points: points, kinds: kinds)
        }
        return ref
    }
}
