import AppKit
import Composer
import InpFormat

/// A picture being moved inside its box: its offsets when the drag began and now, in points.
struct PictureDrag {
    var ref: ObjectRef
    var page: Int
    var start: CGPoint
    var across0: Double, down0: Double
    var across: Double, down: Double
    var moved = false
}

// MARK: picture edit mode

/// InPage's picture boxes: inside a picked box holding a picture the pointer is a hand, and dragging there moves the
/// picture within the box (cropping it), keeping at least 2 pt of it inside (InPage's rule). The box itself moves
/// from its edge. Picking a picture box from inside puts the ribbon in picture edit mode.
extension PagesView {
    /// How far in from a picture box's edge the picture, not the box, is under the pointer (view points).
    static let pictureEdge: CGFloat = 5

    /// The one picked picture box with a picture, when the point (view coordinates) is inside it, clear of its edge.
    func pictureHit(at viewPoint: CGPoint) -> PickedObject? {
        let picked = selectedObjectRects()
        guard picked.count == 1, let s = picked.first, s.object.isPictureBox, s.object.pictureName != nil,
              let (page, p) = pagePoint(viewPoint), page == s.page else { return nil }
        return Self.insidePicture(s.object, rect: s.rect, point: p, slop: Self.pictureEdge / zoom) ? s : nil
    }

    /// Whether a page point is inside a box, at least `slop` from its edge (a turned box is turned back first).
    static func insidePicture(_ o: PlacedObject, rect: CGRect, point p: CGPoint, slop: CGFloat) -> Bool {
        let q = o.angle != 0 ? p.applying(PageRenderer.turn(rect, degrees: o.angle).inverted()) : p
        return rect.insetBy(dx: slop, dy: slop).contains(q)
    }

    func startPictureDrag(_ s: PickedObject, at viewPoint: CGPoint) {
        guard !s.locked, !s.object.isMasterCopy else { return }
        let a = s.object.points(0x0501) ?? 0, d = s.object.points(0x0502) ?? 0
        pictureDrag = PictureDrag(ref: s.ref, page: s.page, start: viewPoint, across0: a, down0: d, across: a, down: d)
        NSCursor.closedHand.push()
    }

    func pictureMouseDragged(_ event: NSEvent) {
        movePicture(to: convert(event.locationInWindow, from: nil))
    }

    /// The picture's offsets with the pointer at `p` (view coordinates).
    func movePicture(to p: CGPoint) {
        guard var d = pictureDrag, let s = selectedObjectRects().first(where: { $0.ref == d.ref }) else { return }
        var dx = (p.x - d.start.x) / zoom, dy = (p.y - d.start.y) / zoom
        if !d.moved && hypot(dx, dy) * zoom < 2 { return }
        d.moved = true
        // In a turned box the drag is measured along the box's own sides.
        if s.object.angle != 0 {
            let v = CGPoint(x: dx, y: dy).applying(CGAffineTransform(rotationAngle: s.object.angle * .pi / 180))
            dx = v.x; dy = v.y
        }
        let rtl = renderer?.setup.rightToLeft ?? true
        let size = s.object.pictureBox(rightToLeft: rtl).map { CGSize(width: $0.width, height: $0.height) } ?? s.rect.size
        // At least 2 pt of the picture stays inside the box.
        d.across = max(2 - size.width, min(s.rect.width - 2, d.across0 + (rtl ? -dx : dx)))
        d.down = max(2 - size.height, min(s.rect.height - 2, d.down0 + dy))
        pictureDrag = d
        needsDisplay = true
        refreshObjectBar()
    }

    func pictureMouseUp(_ event: NSEvent) { finishPictureDrag() }

    /// Writes the picture's new offsets (one undo step).
    func finishPictureDrag() {
        guard let d = pictureDrag else { return }
        pictureDrag = nil
        NSCursor.pop()
        needsDisplay = true
        guard d.moved, d.across != d.across0 || d.down != d.down0 else { refreshObjectBar(); return }
        document?.modifyObjects([d.ref], [0x0501: ObjectValues.raw(0x0501, d.across), 0x0502: ObjectValues.raw(0x0502, d.down)],
                                actionName: String(localized: "Move Picture"))
        refreshObjectBar()
    }

    /// The picture at the place it is being dragged to, over its box.
    func drawPictureDrag() {
        guard let d = pictureDrag, d.moved, let r = renderer, pageRects.indices.contains(d.page),
              let s = selectedObjectRects().first(where: { $0.ref == d.ref }),
              let ctx = NSGraphicsContext.current?.cgContext else { return }
        let page = pageRects[d.page]
        ctx.saveGState()
        ctx.clip(to: page)
        ctx.translateBy(x: page.minX, y: page.minY)
        ctx.scaleBy(x: zoom, y: zoom)
        r.drawPicturePreview(s.object, across: d.across, down: d.down, in: ctx)
        ctx.restoreGState()
    }

    /// The ribbon's Centre button: the picture's middle on the box's middle.
    func centrePicture() {
        guard let s = selectedObjectRects().first, s.object.isPictureBox, s.object.pictureName != nil,
              let b = s.object.pictureBox(rightToLeft: renderer?.setup.rightToLeft ?? true) else { NSSound.beep(); return }
        let across = (s.rect.width - b.width) / 2, down = (s.rect.height - b.height) / 2
        document?.modifyObjects([s.ref], [0x0501: ObjectValues.raw(0x0501, across), 0x0502: ObjectValues.raw(0x0502, down)],
                                actionName: String(localized: "Centre Picture"))
        refreshObjectBar()
    }

    /// The hand over the picked picture box's picture.
    func addPictureCursorRects() {
        let picked = selectedObjectRects()
        guard picked.count == 1, let s = picked.first, s.object.isPictureBox, s.object.pictureName != nil, !s.locked else { return }
        let inner = s.rect.insetBy(dx: Self.pictureEdge / zoom, dy: Self.pictureEdge / zoom)
        guard inner.width > 0, inner.height > 0 else { return }
        // A turned box: the hand over the upright box's middle part that stays inside it.
        addCursorRect(viewRect(page: s.page, s.object.angle == 0 ? inner : inner.insetBy(dx: inner.width / 4, dy: inner.height / 4)),
                      cursor: .openHand)
    }
}

// MARK: picture mode keys

extension PagesView {
    /// In picture mode, the arrow keys move the picture inside its box (Option: the smaller step) and Delete takes the
    /// picture out of the box. True when the key was taken.
    func pictureKeyDown(_ event: NSEvent) -> Bool {
        if pictureMode, let s = pictureForClipboard, s.object.isMasterCopy,
           [.delete, .deleteForward, .backspace].contains(event.specialKey) {
            masterOnly(String(localized: "A master object's picture can be deleted only on the master page."))
            return true
        }
        guard pictureMode, let s = pictureForClipboard, !s.locked, !s.object.isMasterCopy, let key = event.specialKey else { return false }
        let step = event.modifierFlags.contains(.option) ? ArrowKeySteps.small : ArrowKeySteps.normal
        var dx = 0.0, dy = 0.0
        switch key {
        case .leftArrow: dx = -step
        case .rightArrow: dx = step
        case .upArrow: dy = -step
        case .downArrow: dy = step
        case .delete, .deleteForward, .backspace:
            document?.clearPicture(s.ref)
            return true
        default: return false
        }
        let rtl = renderer?.setup.rightToLeft ?? true
        let size = s.object.pictureBox(rightToLeft: rtl).map { CGSize(width: $0.width, height: $0.height) } ?? s.rect.size
        let a0 = s.object.points(0x0501) ?? 0, d0 = s.object.points(0x0502) ?? 0
        // Across counts from the box's right edge in right-to-left documents; at least 2 pt stays inside.
        let a = max(2 - size.width, min(s.rect.width - 2, a0 + (rtl ? -dx : dx)))
        let d = max(2 - size.height, min(s.rect.height - 2, d0 + dy))
        if a != a0 || d != d0 {
            document?.modifyObjects([s.ref], [0x0501: ObjectValues.raw(0x0501, a), 0x0502: ObjectValues.raw(0x0502, d)],
                                    actionName: String(localized: "Move Picture"))
            refreshObjectBar()
        }
        return true
    }
}
