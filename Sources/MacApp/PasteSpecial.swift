import AppKit
import Composer
import ImageIO
import InpFormat
import SwiftUI

/// Edit › Paste Special… (InPage: choose the clipboard format to paste: InPage format, plain text, bitmaps,
/// metafile). The list holds the forms the clipboard has now. A picture goes into the picked picture box, or into a
/// new box of its own size in the middle of what's visible of the current page (our choice). Edit › Paste and Match
/// Style pastes plain text straight away, as other Mac apps do.
enum PasteKind: String, CaseIterable, Identifiable {
    case formatted, rtf, html, plain, picture
    var id: String { rawValue }

    var title: String {
        switch self {
        case .formatted: return String(localized: "Formatted text (\(AppInfo.name))")
        case .rtf: return String(localized: "Rich text (RTF), as plain text")
        case .html: return String(localized: "Web page (HTML), as plain text")
        case .plain: return String(localized: "Plain text")
        case .picture: return String(localized: "Picture (in a picture box)")
        }
    }

    var types: [NSPasteboard.PasteboardType] {
        switch self {
        case .formatted: return [PagesView.clipType]
        case .rtf: return [.rtf]
        case .html: return [.html]
        case .plain: return [.string]
        case .picture: return [PagesView.metafileType, .png, .tiff, .pdf]
        }
    }

    var canPaste: Bool { true }

    /// The clipboard's picture, ready for the document: a metafile or bitmap as it is; a PDF drawn at 300 dpi.
    static func picture(on pb: NSPasteboard) -> PictureFiles.Prepared? {
        if let d = pb.data(forType: PagesView.metafileType) ?? pb.data(forType: .png) ?? pb.data(forType: .tiff),
           let p = PictureFiles.prepare(d) { return p }
        guard let d = pb.data(forType: .pdf), let provider = CGDataProvider(data: d as CFData),
              let page = CGPDFDocument(provider)?.page(at: 1) else { return nil }
        let box = page.getBoxRect(.cropBox), scale = 300.0 / 72
        let w = Int((box.width * scale).rounded()), h = Int((box.height * scale).rounded())
        guard w > 0, h > 0, w * h < 60_000_000,
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.setFillColor(.white); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.scaleBy(x: scale, y: scale); ctx.translateBy(x: -box.minX, y: -box.minY)
        ctx.drawPDFPage(page)
        let png = NSMutableData()
        guard let img = ctx.makeImage(),
              let dest = CGImageDestinationCreateWithData(png, "public.png" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, img, [kCGImagePropertyDPIWidth: 300, kCGImagePropertyDPIHeight: 300] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return PictureFiles.prepare(png as Data)
    }

    static func available(on pb: NSPasteboard) -> [PasteKind] {
        allCases.filter { pb.availableType(from: $0.types) != nil }
    }
}

struct PasteSpecialSheet: View {
    let kinds: [PasteKind]
    @State var choice: PasteKind
    var done: (PasteKind?) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Paste Special").font(.headline)
            Text("The clipboard holds:").foregroundStyle(.secondary)
            Picker("", selection: $choice) {
                ForEach(kinds) { k in Text(k.title).tag(k).disabled(!k.canPaste) }
            }
            .pickerStyle(.radioGroup).labelsHidden()
            HStack {
                Spacer()
                Button("Cancel") { done(nil) }.keyboardShortcut(.cancelAction)
                Button("Paste") { done(choice) }.keyboardShortcut(.defaultAction).disabled(!choice.canPaste)
            }
        }
        .padding(20)
        .frame(minWidth: 360)
    }
}

extension PagesView {
    @objc func pasteSpecial(_ sender: Any?) {
        let kinds = PasteKind.available(on: Self.clipboard)
        guard let window, let first = kinds.first(where: \.canPaste) ?? kinds.first else { NSSound.beep(); return }
        var sheet: NSWindow?
        let view = PasteSpecialSheet(kinds: kinds, choice: first) { [weak self] k in
            if let sheet { window.endSheet(sheet) }
            if let k { self?.paste(as: k) }
        }
        sheet = NSWindow(contentViewController: NSHostingController(rootView: view))
        window.beginSheet(sheet!)
    }

    /// Edit › Paste and Match Style (⌥⇧⌘V): the clipboard's plain text, taking the formatting at the cursor.
    @objc func pasteAsPlainText(_ sender: Any?) { paste(as: .plain) }

    func paste(as kind: PasteKind) {
        let pb = Self.clipboard
        if kind == .picture { pastePicture(from: pb); return }
        guard document?.canEditText == true, canReplace(selection) else { NSSound.beep(); return }
        var text: String?
        switch kind {
        case .formatted: paste(nil); NSLog("paste special: formatted"); return
        case .rtf: text = pb.data(forType: .rtf).flatMap { NSAttributedString(rtf: $0, documentAttributes: nil)?.string }
        case .html:
            text = pb.data(forType: .html).flatMap {
                try? NSAttributedString(data: $0, options: [.documentType: NSAttributedString.DocumentType.html,
                                                            .characterEncoding: String.Encoding.utf8.rawValue],
                                        documentAttributes: nil).string
            }
        case .plain: text = pb.string(forType: .string)
        case .picture: return
        }
        guard let text else { NSSound.beep(); return }
        let new = text.replacingOccurrences(of: "\r\n", with: "\n").utf16.compactMap { u -> UInt16? in
            if u == 0x0A || u == 0x0D || u == 0x2029 { return 0x0D }
            return u < 0x20 && u != 0x09 ? nil : u
        }
        edit(selection, with: new, action: String(localized: "Paste"))
        NSLog("paste special: %@, %d characters", kind.rawValue, new.count)
    }

    /// Paste Special › Picture: into the picked picture box, else a new box centred in the visible part of the
    /// current page, picked with the arrow tool. One undo step.
    func pastePicture(from pb: NSPasteboard) {
        guard let doc = document, doc.canEditText, let r = renderer, let p = PasteKind.picture(on: pb) else { NSSound.beep(); return }
        if let s = pictureTarget {
            let ok = doc.changeFile(actionName: String(localized: "Paste Picture")) { f, _ in
                guard f.putPicture(p.bytes, metafile: p.metafile, natural: p.natural, path: nil, into: s.ref) != nil else {
                    throw InpError.unsupported("not a picture box")
                }
            }
            NSLog("paste special: picture into box, %d", ok ? 1 : 0)
            return
        }
        let page = currentPage
        guard r.pages.indices.contains(page), pageRects.indices.contains(page) else { NSSound.beep(); return }
        let shown = pageRects[page].intersection(visibleRect)
        let mid = shown.isNull || shown.isEmpty ? CGPoint(x: r.pageSize.width / 2, y: r.pageSize.height / 2)
            : CGPoint(x: (shown.midX - pageRects[page].minX) / zoom, y: (shown.midY - pageRects[page].minY) / zoom)
        let rtl = r.setup.rightToLeft
        let corner = CGPoint(x: rtl ? mid.x + p.natural.width / 2 : mid.x - p.natural.width / 2,
                             y: max(0, mid.y - p.natural.height / 2))
        guard let ref = doc.placePicture(p, path: nil, group: r.pages[page].group, at: corner, rightToLeft: rtl,
                                         actionName: String(localized: "Paste Picture")) else { NSSound.beep(); return }
        tool = .arrow
        selectedObjects = [ref]
        needsDisplay = true
        NSLog("paste special: picture %.0fx%.0f pt on page %d", p.natural.width, p.natural.height, page + 1)
    }

    func validatePasteSpecial(_ item: NSMenuItem) -> Bool? {
        switch item.action {
        case #selector(pasteSpecial(_:)):
            return document?.canEditText == true && !PasteKind.available(on: Self.clipboard).isEmpty
        case #selector(pasteAsPlainText(_:)):
            return document?.canEditText == true && Self.clipboard.availableType(from: [.string]) != nil
        default: return nil
        }
    }
}
