import AppKit
import Composer
import UniformTypeIdentifiers

/// Dropping files on a document window (InPage: drag and drop from the file manager, and Application Preferences ›
/// Drag Drop of Text). Documents the app opens (InPage documents, templates, QPS) open in their own windows; text
/// files go into the text where they are dropped (or at the text cursor), as File › Import Text does, when Settings
/// › Dropped text files is on; text dragged from another app goes in the same way. A picture file dropped on an
/// empty picture box goes into it (File › Import Picture); dropped anywhere else on a page it comes in a box of its
/// own size there (File › Place),.
extension PagesView {
    static let dropTypes: [NSPasteboard.PasteboardType] = [.fileURL, .string]

    func registerForDrops() { registerForDraggedTypes(Self.dropTypes) }

    enum DropKind { case open([URL]), importFile(URL), text(String), picture(URL) }

    /// What a drag would do here, or nil when it would be refused.
    func dropKind(_ info: NSDraggingInfo) -> DropKind? {
        let pb = info.draggingPasteboard
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           !urls.isEmpty {
            let documents = urls.filter(Self.opensAsDocument)
            if !documents.isEmpty { return .open(documents) }
            if urls.count == 1, AppPreferences.dropTextFiles, document?.canEditText == true,
               Self.isTextFile(urls[0]) { return .importFile(urls[0]) }
            if urls.count == 1, document?.canEditText == true, Self.isPictureFile(urls[0]) { return .picture(urls[0]) }
            return nil
        }
        if let s = pb.string(forType: .string), !s.isEmpty, document?.canEditText == true,
           info.draggingSource as? PagesView !== self { return .text(s) }
        return nil
    }

    static func opensAsDocument(_ url: URL) -> Bool {
        guard let type = try? url.resourceValues(forKeys: [.contentTypeKey]).contentType else { return false }
        return [UTType.inpage, .inpageTemplate, .inpageQPS].contains { type.conforms(to: $0) }
    }

    static func isPictureFile(_ url: URL) -> Bool {
        guard let type = try? url.resourceValues(forKeys: [.contentTypeKey]).contentType else { return false }
        return pictureTypes.contains { type.conforms(to: $0) }
    }

    static func isTextFile(_ url: URL) -> Bool {
        guard let type = try? url.resourceValues(forKeys: [.contentTypeKey]).contentType else { return false }
        return TextImporter.types.contains { type.conforms(to: $0) }
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { dragOperation(sender) }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { dragOperation(sender) }

    func dragOperation(_ info: NSDraggingInfo) -> NSDragOperation {
        switch dropKind(info) {
        case .open?: return .generic
        case .importFile?, .text?, .picture?: return .copy
        case nil: return []
        }
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let kind = dropKind(sender) else { return false }
        performDrop(kind, at: convert(sender.draggingLocation, from: nil))
        return true
    }

    /// Also used by the self-test (`-DebugDrop`).
    func performDrop(_ kind: DropKind, at point: CGPoint?) {
        switch kind {
        case .open(let urls):
            for url in urls {
                NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { _, _, error in
                    if let error { Alerts.present(error) }
                }
            }
            NSLog("drop: open %@", urls.map(\.lastPathComponent).joined(separator: ", "))
        case .importFile(let url):
            placeCaret(at: point)
            TextImporter.importFile(url, into: document)
            NSLog("drop: import %@ at %d", url.lastPathComponent, document?.selection.lowerBound ?? -1)
        case .picture(let url):
            guard let point, let r = renderer, let (i, p) = pagePoint(point) else { NSSound.beep(); return }
            if let hit = objectHit(at: point), hit.object.isPictureBox, !hit.object.isMasterCopy, hit.object.pictureName == nil {
                importPicture(url, into: hit.object.ref)
            } else {
                place(url, page: i, at: p, rightToLeft: r.setup.rightToLeft)
            }
            NSLog("drop: picture %@ → %@", url.lastPathComponent, "\(selectedObjects)")
        case .text(let s):
            placeCaret(at: point)
            TextImporter.insert(Array(s.utf16), into: document, actionName: String(localized: "Drop Text"))
            NSLog("drop: text of %d characters, caret at %d", s.utf16.count, document?.selection.lowerBound ?? -1)
        }
    }

    /// The text cursor goes where the drop lands when that is in text; otherwise it stays.
    private func placeCaret(at point: CGPoint?) {
        window?.makeFirstResponder(self)
        if let point, let i = textIndex(at: point) { select(i..<i) }
    }
}
