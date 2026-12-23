import AppKit
import Composer
import InpFormat
import UniformTypeIdentifiers

/// The app's document controller: its Open panel has a preview pane, as InPage Professional's Open dialog does.
/// InPage shows a preview stored in the file by some editions; ours draws the first page of any InPage file with
/// our own renderer.
final class AppDocumentController: NSDocumentController {
    private var preview: OpenPreview?

    /// File › Open Recent lists the last 8 documents, as InPage's File menu does.
    override var maximumRecentDocumentCount: Int { 8 }

    override func beginOpenPanel(_ openPanel: NSOpenPanel, forTypes inTypes: [String]?,
                                 completionHandler: @escaping (Int) -> Void) {
        let p = OpenPreview()
        preview = p
        openPanel.accessoryView = p.view
        openPanel.isAccessoryViewDisclosed = true
        openPanel.delegate = p
        // Story Editor files are listed too: opening one imports its text.
        let types = inTypes.map { $0 + [UTType.inpageStory.identifier] }
        super.beginOpenPanel(openPanel, forTypes: types) { [weak self] r in
            self?.preview = nil
            completionHandler(r)
        }
    }

    /// A file that isn't there (from Finder, the Dock or Open Recent) gets InPage's offer of a new document with the
    /// same name instead of an error.
    override func openDocument(withContentsOf url: URL, display displayDocument: Bool,
                               completionHandler: @escaping (NSDocument?, Bool, Error?) -> Void) {
        if url.pathExtension.lowercased() == "ins", FileManager.default.fileExists(atPath: url.path) {
            TextImporter.openStoryFile(url)
            completionHandler(nil, false, CocoaError(.userCancelled))
            return
        }
        if url.isFileURL, !FileManager.default.fileExists(atPath: url.path) {
            OpenErrors.offerNewDocument(for: url)
            completionHandler(nil, false, CocoaError(.userCancelled))
            return
        }
        super.openDocument(withContentsOf: url, display: displayDocument, completionHandler: completionHandler)
    }
}

/// The pane: the selected file's first page, and its page count and size.
final class OpenPreview: NSObject, NSOpenSavePanelDelegate {
    let view: NSView
    private let image = NSImageView()
    private let caption = NSTextField(labelWithString: "")
    private var generation = 0
    static let size = NSSize(width: 200, height: 260)

    override init() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 420, height: Self.size.height + 40))
        super.init()
        image.imageScaling = .scaleProportionallyUpOrDown
        image.imageFrameStyle = .none
        caption.alignment = .center
        caption.textColor = .secondaryLabelColor
        caption.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        let stack = NSStackView(views: [image, caption])
        stack.orientation = .vertical
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            image.widthAnchor.constraint(equalToConstant: Self.size.width),
            image.heightAnchor.constraint(equalToConstant: Self.size.height),
            stack.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            stack.topAnchor.constraint(equalTo: view.topAnchor, constant: 8),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: view.bottomAnchor, constant: -8),
        ])
        show(nil)
    }

    func panelSelectionDidChange(_ sender: Any?) {
        show((sender as? NSOpenPanel)?.url)
    }

    /// Draws the preview away from the main thread; a newer selection wins.
    func show(_ url: URL?) {
        generation += 1
        let g = generation
        image.image = nil
        guard let url, (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) != true else {
            caption.stringValue = String(localized: "No file selected")
            return
        }
        caption.stringValue = String(localized: "Drawing preview…")
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Self.render(url)
            DispatchQueue.main.async { [weak self] in
                guard let self, g == self.generation else { return }
                self.image.image = result?.image
                self.caption.stringValue = result?.caption ?? String(localized: "No preview: not an InPage file this app can read")
            }
        }
    }

    /// The first page as an image, and a caption, or nil when the file can't be read.
    static func render(_ url: URL, maxSize: NSSize = size) -> (image: NSImage, caption: String)? {
        guard let data = try? Data(contentsOf: url), var f = try? InpFile(bytes: [UInt8](data)) else { return nil }
        var calibration: Calibration?
        if f.main.needsUpgrade { calibration = InpDocument.upgrade(&f) }
        let r = PageRenderer(file: f)
        if let calibration { r.calibration = calibration }
        guard !r.pages.isEmpty else { return nil }
        let page = r.pageSize
        let scale = min(maxSize.width / page.width, maxSize.height / page.height) * 2   // drawn at 2× for sharpness
        let w = Int((page.width * scale).rounded()), h = Int((page.height * scale).rounded())
        guard w > 0, h > 0, let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: scale, y: -scale)
        r.draw(pageIndex: 0, in: ctx, showGuides: false)
        // A thin grey edge, so a white page shows against the panel.
        ctx.resetClip()
        ctx.scaleBy(x: 1 / scale, y: 1 / scale)
        ctx.setStrokeColor(CGColor(gray: 0.6, alpha: 1))
        ctx.setLineWidth(2)
        ctx.stroke(CGRect(x: 1, y: 1, width: w - 2, height: h - 2))
        guard let cg = ctx.makeImage() else { return nil }
        let img = NSImage(cgImage: cg, size: NSSize(width: CGFloat(w) / 2, height: CGFloat(h) / 2))
        let mm = { (pt: CGFloat) in Int((pt / 72 * 25.4).rounded()) }
        let n = r.pages.count
        let pages = n == 1 ? String(localized: "1 page") : String(localized: "\(n) pages")
        let caption = pages + String(localized: ", \(mm(page.width)) × \(mm(page.height)) mm")
        return (img, caption)
    }
}
