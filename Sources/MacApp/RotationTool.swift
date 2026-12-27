import AppKit
import Composer
import InpFormat

/// A turn in progress with the Rotation tool: the pivot clicked, where the drag started, and the angle so far
/// (degrees, positive anticlockwise), all in page points.
struct RotationDrag {
    var page: Int
    var pivot: CGPoint
    var start: CGPoint?
    var degrees: Double = 0
}

// MARK: the Rotation tool

/// InPage's Rotation tool (help: "Rotation Tool"): objects picked with the arrow are turned by pressing at the pivot
/// and dragging round it; letting go turns them. Shift turns in steps of 15° (our choice).
extension PagesView {
    @IBAction func chooseRotationTool(_ sender: Any?) { tool = .rotate }

    /// The picked objects the tool can turn: not locked, not copies of master objects.
    var turnableObjects: [PickedObject] {
        selectedObjectRects().filter { !$0.locked && !$0.object.isMasterCopy }
    }

    func rotationMouseDown(_ event: NSEvent) {
        window?.makeFirstResponder(self)
        let v = convert(event.locationInWindow, from: nil)
        guard let (page, p) = pagePoint(v), !turnableObjects.isEmpty else { NSSound.beep(); return }
        rotationDrag = RotationDrag(page: page, pivot: p)
        needsDisplay = true
    }

    func rotationMouseDragged(_ event: NSEvent) {
        guard var d = rotationDrag else { return }
        let v = convert(event.locationInWindow, from: nil)
        let r = pageRects[d.page]
        let p = CGPoint(x: (v.x - r.minX) / zoom, y: (v.y - r.minY) / zoom)
        // The angle is measured once the pointer is a little way from the pivot.
        guard hypot(p.x - d.pivot.x, p.y - d.pivot.y) * zoom >= 6 else { return }
        guard let s = d.start else { d.start = p; rotationDrag = d; return }
        // Page y runs down: anticlockwise as seen is the negative of the angle in page coordinates.
        let a0 = atan2(s.y - d.pivot.y, s.x - d.pivot.x), a1 = atan2(p.y - d.pivot.y, p.x - d.pivot.x)
        var deg = MainPart.normalisedAngle(-(a1 - a0) * 180 / .pi)
        if event.modifierFlags.contains(.shift) { deg = (deg / 15).rounded() * 15 }
        d.degrees = deg
        rotationDrag = d
        needsDisplay = true
    }

    func rotationMouseUp(_ event: NSEvent) { finishRotation() }

    /// Keys with the Rotation tool (InPage 4.1): Up and Down turn the picked objects about the centre of the box
    /// around them, 1° a press (Option: 0.1°; InPage's Control), Up anticlockwise; Left, Right and Delete do
    /// nothing. Escape drops a turn being dragged, else goes back to the arrow with the picks kept. Each press is one
    /// undo step, as each arrow-key nudge is.
    func rotationKeyDown(_ event: NSEvent) {
        if event.keyCode == 53 {
            if rotationDrag != nil { rotationDrag = nil; needsDisplay = true } else { tool = .arrow }
            return
        }
        let key: RotationKeys.Key?
        switch event.specialKey {
        case .upArrow?: key = .up
        case .downArrow?: key = .down
        case .leftArrow?: key = .left
        case .rightArrow?: key = .right
        case .delete?, .deleteForward?, .backspace?: key = .delete
        default: key = event.charactersIgnoringModifiers == "\u{7F}" ? .delete : nil
        }
        guard let key else { NSSound.beep(); return }
        guard let deg = RotationKeys.degrees(for: key, fine: event.modifierFlags.contains(.option)) else { return }
        turnPickedObjects(by: deg)
    }

    /// Turns the picked objects by `degrees` about the centre of the box around those on each page (one undo step).
    func turnPickedObjects(by degrees: Double) {
        guard rotationDrag == nil else { return }
        let picks = turnableObjects
        guard !picks.isEmpty, let doc = document, doc.canEditText else { NSSound.beep(); return }
        var turns: [(refs: [ObjectRef], pivot: CGPoint)] = []
        for page in Set(picks.map(\.page)).sorted() {
            let here = picks.filter { $0.page == page }
            if let c = RotationKeys.pivot(of: here.map(\.rect)) { turns.append((here.map(\.ref), c)) }
        }
        doc.rotateObjects(turns, by: degrees)
        needsDisplay = true
    }

    /// Writes the turn dragged so far (one undo step).
    func finishRotation() {
        guard let d = rotationDrag else { return }
        rotationDrag = nil
        needsDisplay = true
        let refs = turnableObjects.map(\.ref)
        guard abs(d.degrees) >= 0.05 else { return }
        document?.rotateObjects(refs, about: d.pivot, by: (d.degrees * 1000).rounded() / 1000)
    }

    /// The picked objects' outlines, turned as far as the drag has gone, with the pivot and the arm to the pointer.
    func drawRotation() {
        drawObjectSelection()
        guard let d = rotationDrag else { return }
        func view(_ q: CGPoint) -> CGPoint { viewRect(page: d.page, CGRect(origin: q, size: .zero)).origin }
        func turned(_ q: CGPoint) -> CGPoint {
            let t = MainPart.turned((q.x, q.y), about: (d.pivot.x, d.pivot.y), by: d.degrees)
            return CGPoint(x: t.x, y: t.y)
        }
        NSColor.controlAccentColor.setStroke()
        for s in turnableObjects where s.page == d.page {
            let path = NSBezierPath()
            if let e = s.object.lineEnds {
                path.move(to: view(turned(e.start))); path.line(to: view(turned(e.end)))
            } else if let pts = s.object.polygonPoints {
                for (k, q) in pts.enumerated() {
                    if k == 0 { path.move(to: view(turned(CGPoint(x: q.x, y: q.y)))) } else { path.line(to: view(turned(CGPoint(x: q.x, y: q.y)))) }
                }
                path.close()
            } else {
                let c = turned(CGPoint(x: s.rect.midX, y: s.rect.midY))
                let rect = CGRect(x: c.x - s.rect.width / 2, y: c.y - s.rect.height / 2, width: s.rect.width, height: s.rect.height)
                path.append(boxOutline(page: d.page, rect, degrees: s.object.angle + d.degrees))
            }
            path.lineWidth = 1
            path.setLineDash([3, 2], count: 2, phase: 0)
            path.stroke()
        }
        // The pivot: a small ring with a cross; the arm from it to where the drag began, turned.
        let c = view(d.pivot)
        let ring = NSBezierPath(ovalIn: CGRect(x: c.x - 5, y: c.y - 5, width: 10, height: 10))
        ring.move(to: CGPoint(x: c.x - 8, y: c.y)); ring.line(to: CGPoint(x: c.x + 8, y: c.y))
        ring.move(to: CGPoint(x: c.x, y: c.y - 8)); ring.line(to: CGPoint(x: c.x, y: c.y + 8))
        ring.lineWidth = 1
        ring.stroke()
        if let s = d.start {
            let arm = NSBezierPath()
            arm.move(to: c); arm.line(to: view(turned(s)))
            arm.lineWidth = 1
            arm.stroke()
        }
        let label = String(format: "%.1f°", d.degrees) as NSString
        label.draw(at: CGPoint(x: c.x + 10, y: c.y + 6),
                   withAttributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.controlAccentColor])
    }
}
