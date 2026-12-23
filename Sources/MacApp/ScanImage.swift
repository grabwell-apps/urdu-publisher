import AppKit
import ImageCaptureCore
import Quartz

/// File › Scan Image… (InPage: Utilities › Scan Image…, from a TWAIN scanner). Here the Mac's own scanner
/// controls (Image Capture's): pick a scanner, scan, and the picture goes into the picked picture box, or else is
/// placed with a click as Place… does. File › Import from iPhone or iPad (Continuity Camera) brings a photo or a
/// scanned page the same way. Scanned pictures keep no file path; they live only in the document.
final class ScanImageWindowController: NSWindowController, NSWindowDelegate, IKDeviceBrowserViewDelegate, IKScannerDeviceViewDelegate {
    static var shared: ScanImageWindowController?

    private let browser = IKDeviceBrowserView()
    private let scanner = IKScannerDeviceView()
    private let empty = NSTextField(wrappingLabelWithString: String(localized: "Choose a scanner on the left. Scanners connected to this Mac or shared on the network are listed."))
    private let folder: URL
    /// The page view the scan goes to (the front document's).
    weak var target: PagesView?

    init(target: PagesView) {
        self.target = target
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("Scans", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 860, height: 560),
                         styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: true)
        w.title = String(localized: "Scan Image")
        w.contentMinSize = NSSize(width: 640, height: 420)
        w.isReleasedWhenClosed = false
        super.init(window: w)
        w.delegate = self

        browser.displaysLocalScanners = true
        browser.displaysNetworkScanners = true
        browser.displaysLocalCameras = false
        browser.displaysNetworkCameras = false
        browser.delegate = self
        scanner.delegate = self
        scanner.mode = .advanced
        scanner.transferMode = .fileBased
        scanner.downloadsDirectory = folder
        scanner.documentName = String(localized: "Scan")
        scanner.displaysDownloadsDirectoryControl = false
        scanner.displaysPostProcessApplicationControl = false
        scanner.isHidden = true
        empty.alignment = .center
        empty.textColor = .secondaryLabelColor

        let split = NSSplitView()
        split.isVertical = true
        split.dividerStyle = .thin
        let right = NSView()
        for v in [scanner, empty] {
            v.translatesAutoresizingMaskIntoConstraints = false
            right.addSubview(v)
        }
        NSLayoutConstraint.activate([
            scanner.leadingAnchor.constraint(equalTo: right.leadingAnchor),
            scanner.trailingAnchor.constraint(equalTo: right.trailingAnchor),
            scanner.topAnchor.constraint(equalTo: right.topAnchor),
            scanner.bottomAnchor.constraint(equalTo: right.bottomAnchor),
            empty.centerXAnchor.constraint(equalTo: right.centerXAnchor),
            empty.centerYAnchor.constraint(equalTo: right.centerYAnchor),
            empty.widthAnchor.constraint(lessThanOrEqualTo: right.widthAnchor, constant: -40),
        ])
        split.addArrangedSubview(browser)
        split.addArrangedSubview(right)
        browser.widthAnchor.constraint(greaterThanOrEqualToConstant: 180).isActive = true
        right.widthAnchor.constraint(greaterThanOrEqualToConstant: 440).isActive = true
        w.contentView = split
        split.setPosition(220, ofDividerAt: 0)
        w.center()
    }

    required init?(coder: NSCoder) { nil }

    func deviceBrowserView(_ deviceBrowserView: IKDeviceBrowserView, selectionDidChange device: ICDevice?) {
        let s = device as? ICScannerDevice
        scanner.scannerDevice = s
        scanner.isHidden = s == nil
        empty.isHidden = s != nil
    }

    func deviceBrowserView(_ deviceBrowserView: IKDeviceBrowserView, didEncounterError error: Error) {
        NSLog("scan: %@", error.localizedDescription)
    }

    func scannerDeviceView(_ scannerDeviceView: IKScannerDeviceView, didScanTo url: URL?, error: Error?) {
        if let error {
            presentError(error)
            return
        }
        guard let url else { return }
        guard let target, target.window != nil else { NSSound.beep(); return }
        target.takeScannedPicture(url, actionName: String(localized: "Scan Image"))
        target.window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        scanner.scannerDevice = nil
        Self.shared = nil
    }
}

extension PagesView {
    /// File › Scan Image…: the scanner window, for this document.
    @IBAction func scanImage(_ sender: Any?) {
        guard document?.canEditText == true else { NSSound.beep(); return }
        if let w = ScanImageWindowController.shared {
            w.target = self
            w.showWindow(nil)
            return
        }
        let w = ScanImageWindowController(target: self)
        ScanImageWindowController.shared = w
        w.showWindow(nil)
    }

    /// A scanned picture (or one from an iPhone): into the picked picture box, otherwise placed with the next
    /// click, as Place… does.
    func takeScannedPicture(_ url: URL, actionName: String) {
        guard let doc = document, doc.canEditText else { NSSound.beep(); return }
        if let box = pickedPictureBox {
            guard doc.importPicture(url, into: box, linked: false, actionName: actionName) else {
                Alerts.run(Self.unreadablePicture(url), for: window) { _ in }
                return
            }
            selectedObjects = [box]
            needsDisplay = true
        } else {
            tool = .arrow
            placing = url
            placingLinked = false
            placingActionName = actionName
            window?.invalidateCursorRects(for: self)
        }
    }

    // Continuity Camera (File › Import from iPhone or iPad): the page view takes pictures back from the Services
    // machinery.
    override func validRequestor(forSendType sendType: NSPasteboard.PasteboardType?,
                                 returnType: NSPasteboard.PasteboardType?) -> Any? {
        if sendType == nil, let r = returnType, NSImage.imageTypes.contains(r.rawValue), document?.canEditText == true {
            return self
        }
        return super.validRequestor(forSendType: sendType, returnType: returnType)
    }
}

extension PagesView: NSServicesMenuRequestor {
    func readSelection(from pboard: NSPasteboard) -> Bool {
        guard let image = NSImage(pasteboard: pboard) else { return false }
        // Keep the photo's own bytes when they are JPEG or PNG; otherwise take TIFF.
        var data: Data?, ext = "tiff"
        for (type, e) in [(NSPasteboard.PasteboardType("public.jpeg"), "jpg"), (.png, "png"), (.tiff, "tiff")] {
            if let d = pboard.data(forType: type) { data = d; ext = e; break }
        }
        guard let bytes = data ?? image.tiffRepresentation else { return false }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Scans", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(UUID().uuidString).appendingPathExtension(ext)
        guard (try? bytes.write(to: url)) != nil else { return false }
        takeScannedPicture(url, actionName: String(localized: "Import from iPhone"))
        return true
    }
}
