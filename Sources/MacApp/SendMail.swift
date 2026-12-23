import AppKit
import Composer
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

/// File › Send by Mail… (InPage: Send Mail): pages as pictures in a new message of the Mac's mail program.
/// InPage's dialog: current page, all pages or a range, and a scaling; it makes GIF pictures. Ours makes PNG
/// pictures at screen resolution times the scaling.
struct SendMailSheet: View {
    enum Which: Int { case current, all, range }
    @State var which: Which = .current
    @State var from = 1
    @State var to: Int
    @State var scaling = 100
    let pageCount: Int
    var done: ((Which, Int, Int, Int)?) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Send pages as pictures in a new mail message.").font(.headline)
            Picker("Pages:", selection: $which) {
                Text("Current page").tag(Which.current)
                Text("All pages").tag(Which.all)
                Text("Pages").tag(Which.range)
            }
            .pickerStyle(.radioGroup)
            HStack(spacing: 6) {
                Text("From")
                TextField("", value: $from, format: .number).frame(width: 50)
                Text("to")
                TextField("", value: $to, format: .number).frame(width: 50)
            }
            .padding(.leading, 20)
            .disabled(which != .range)
            HStack(spacing: 6) {
                Text("Scaling:")
                TextField("", value: $scaling, format: .number).frame(width: 50)
                Stepper("", value: $scaling, in: 25...400, step: 25).labelsHidden()
                Text("%")
            }
            HStack {
                Spacer()
                Button("Cancel") { done(nil) }.keyboardShortcut(.cancelAction)
                Button("Send") { done((which, from, to, scaling)) }.keyboardShortcut(.defaultAction)
                    .disabled(which == .range && (from < 1 || to < from || from > pageCount))
            }
        }
        .padding(20)
        .frame(width: 380)
    }
}

extension InpDocument {
    @IBAction func sendByMail(_ sender: Any?) {
        guard let renderer, let window = windowForSheet else { NSSound.beep(); return }
        var sheet: NSWindow?
        let view = SendMailSheet(to: renderer.pages.count, pageCount: renderer.pages.count) { [weak self] r in
            if let sheet { window.endSheet(sheet) }
            guard let self, let (which, a, b, scaling) = r else { return }
            let current = (renderer.caret(at: self.selection.lowerBound)?.page ?? 0) + 1
            let pages: ClosedRange<Int> = switch which {
            case .current: current...current
            case .all: 1...renderer.pages.count
            case .range: max(1, a)...min(renderer.pages.count, max(a, b))
            }
            self.sendPages(pages, scaling: scaling)
        }
        sheet = NSWindow(contentViewController: NSHostingController(rootView: view))
        window.beginSheet(sheet!)
    }

    /// Writes the pages as PNG files in a temporary folder and hands them to Mail. Headless runs only write and log.
    @discardableResult
    func sendPages(_ pages: ClosedRange<Int>, scaling: Int) -> [URL] {
        guard let renderer else { return [] }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Send by Mail \(UUID().uuidString.prefix(8))")
        var files: [URL] = []
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let scale = 96.0 / 72.0 * Double(max(10, min(400, scaling))) / 100
            for n in pages where n >= 1 && n <= renderer.pages.count {
                guard let image = EPub.pageImage(renderer, page: n - 1, scale: scale) else { continue }
                let url = folder.appendingPathComponent("\(baseName) page \(n).png")
                guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { continue }
                CGImageDestinationAddImage(dest, image, nil)
                if CGImageDestinationFinalize(dest) { files.append(url) }
            }
        } catch {
            Alerts.present(error, for: windowForSheet)
            return []
        }
        NSLog("mail: %d pictures in %@", files.count, folder.path)
        guard !Alerts.headless else { return files }
        guard let service = NSSharingService(named: .composeEmail), service.canPerform(withItems: files) else {
            let alert = NSAlert()
            alert.messageText = String(localized: "No mail program is set up on this Mac.")
            alert.informativeText = String(localized: "The page pictures are in a folder you can attach yourself.")
            alert.addButton(withTitle: String(localized: "Show Pictures"))
            alert.addButton(withTitle: String(localized: "Cancel"))
            Alerts.run(alert, for: windowForSheet) { r in
                if r == .alertFirstButtonReturn { NSWorkspace.shared.activateFileViewerSelecting(files) }
            }
            return files
        }
        service.subject = displayName
        service.perform(withItems: files)
        return files
    }
}
