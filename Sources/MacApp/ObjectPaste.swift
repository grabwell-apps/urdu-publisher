import AppKit
import Composer
import InpFormat

// MARK: cut, copy and paste of objects and pictures

/// InPage's object clipboard: Cut and Copy with the arrow tool put the picked objects on the clipboard; Paste then
/// shows the paste cursor, and a click places them (their top-left corner at the click in left-to-right documents,
/// their top-right corner in right-to-left ones); the Paste ribbon puts them at their original position or at a
/// typed one. In picture edit mode Cut, Copy and Paste act on the picture itself.
extension PagesView {
    static let objectClipType = NSPasteboard.PasteboardType((Bundle.main.bundleIdentifier ?? "local.urdupublisher") + ".objects")

    /// The picked picture box's picture, when picture edit mode is on.
    var pictureForClipboard: PickedObject? {
        guard pictureMode, let s = selectedObjectRects().first, selectedObjects.count == 1, s.object.isPictureBox,
              s.object.pictureName != nil else { return nil }
        return s
    }

    /// The picture box a pasted picture goes into: the one being edited in picture mode, or a single picked empty
    /// picture box.
    var pictureTarget: PickedObject? {
        pictureForClipboard ?? (selectedObjects.count == 1 ? selectedObjectRects().first.flatMap {
            $0.object.isPictureBox && $0.object.pictureName == nil ? $0 : nil
        } : nil)
    }

    func copyObjects() -> Bool {
        let pb = Self.clipboard
        if let s = pictureForClipboard, let name = s.object.pictureName, let pic = renderer?.picture(named: name) {
            pb.clearContents()
            if case .image(let img) = pic {
                let rep = NSBitmapImageRep(cgImage: img)
                if let png = rep.representation(using: .png, properties: [:]) { pb.setData(png, forType: .png) }
                if let tiff = rep.tiffRepresentation { pb.setData(tiff, forType: .tiff) }
            } else if let part = document?.file?.container[String(name.drop { $0 == "*" })] {
                // A metafile goes as the picture file it is, for our own Paste.
                pb.setData(Data(part), forType: Self.metafileType)
            }
            return true
        }
        guard let f = document?.file, let clip = f.objectClip(selectedObjects), let data = try? JSONEncoder().encode(clip) else {
            return false
        }
        pb.clearContents()
        // Also as a PDF of outlines, which drawing apps paste as vector shapes.
        let pdf = pickedObjectsPDF()
        pb.declareTypes([Self.objectClipType] + (pdf != nil ? [.pdf] : []), owner: nil)
        pb.setData(data, forType: Self.objectClipType)
        if let pdf { pb.setData(pdf, forType: .pdf) }
        return true
    }

    static let metafileType = NSPasteboard.PasteboardType("com.microsoft.wmf")

    func cutObjects() {
        guard copyObjects() else { NSSound.beep(); return }
        if pictureForClipboard != nil {
            // The picture leaves its box; the box stays.
            if let s = pictureForClipboard {
                if s.object.isMasterCopy {
                    masterOnly(String(localized: "A master object's picture can be deleted only on the master page."))
                } else { document?.clearPicture(s.ref) }
            }
            return
        }
        deleteSelectedObjects()
    }

    /// Paste with the arrow tool: a picture into the picked box in picture edit mode, else objects at the paste
    /// cursor. Returns false when the clipboard holds neither.
    func pasteObjects() -> Bool {
        let pb = Self.clipboard
        if let s = pictureTarget,
           let data = pb.data(forType: Self.metafileType) ?? pb.data(forType: .png) ?? pb.data(forType: .tiff) {
            if document?.importPicture(data, into: s.ref) != true { NSSound.beep() }
            return true
        }
        guard let data = pb.data(forType: Self.objectClipType), let clip = try? JSONDecoder().decode(ObjectClip.self, from: data) else {
            return false
        }
        if tool != .arrow { tool = .arrow }
        pastingObjects = clip
        window?.invalidateCursorRects(for: self)
        refreshObjectBar()
        return true
    }

    /// A click with the paste cursor.
    func pasteMouseDown(_ event: NSEvent) {
        guard pastingObjects != nil, let (page, p) = pagePoint(convert(event.locationInWindow, from: nil)) else { NSSound.beep(); return }
        placePastedObjects(page: page, at: p)
    }

    /// Puts the clip's objects with their corner at `p` on a page (top-left, or top-right in a right-to-left
    /// document); nil puts them where they were copied from, on that page.
    func placePastedObjects(page: Int, at p: CGPoint?) {
        guard let clip = pastingObjects, let r = renderer, r.pages.indices.contains(page) else { return }
        pastingObjects = nil
        window?.invalidateCursorRects(for: self)
        let b = clip.rect
        var dx = 0.0, dy = 0.0
        if let p {
            dx = (r.setup.rightToLeft ? p.x - b.width : p.x) - b.minX
            dy = p.y - b.minY
        }
        let made = document?.pasteObjects(clip, group: r.pages[page].group, offsets: [CGSize(width: dx, height: dy)],
                                          actionName: String(localized: "Paste")) ?? []
        tool = .arrow
        selectedObjects = made
        needsDisplay = true
    }

    func cancelPaste() {
        pastingObjects = nil
        window?.invalidateCursorRects(for: self)
        refreshObjectBar()
    }
}

extension InpDocument {
    /// Edit › Paste in picture edit mode: picture data into the box, at 100% from its corner. One undo step.
    func importPicture(_ data: Data, into box: ObjectRef) -> Bool {
        guard let p = PictureFiles.prepare(data) else { return false }
        return changeFile(actionName: String(localized: "Paste Picture")) { f, _ in
            guard f.putPicture(p.bytes, metafile: p.metafile, natural: p.natural, path: nil, into: box) != nil else {
                throw InpError.unsupported("not a picture box")
            }
        }
    }

    /// Cut in picture edit mode: the box keeps its place and looks, without its picture.
    func clearPicture(_ box: ObjectRef) {
        changeMain(actionName: String(localized: "Cut Picture")) { main, _ in
            main.removeObjectRecords(box, [0x0500, 0x0501, 0x0502, 0x0503, 0x0504, 0x050A])
        }
    }
}
