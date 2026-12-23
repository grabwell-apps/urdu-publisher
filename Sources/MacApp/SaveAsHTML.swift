import AppKit
import Composer
import ImageIO
import UniformTypeIdentifiers

/// File › Save as HTML…: a web page showing every page of the document as a picture, the way InPage Lite does
/// it (a page titled after the document, no body margins, one picture per page with an image map for the page's
/// hyperlinks). Our pictures are PNG files in a folder beside the page.
enum HTMLExport {
    /// Pixels per point in the pictures: twice the 96-per-inch of a web page, so text stays sharp on Retina screens.
    static let scale = 96.0 / 72.0 * 2

    static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    /// Writes `url` (the page) and a folder "<name>_files" beside it with page-1.png, page-2.png…
    /// Returns the picture files written.
    @discardableResult
    static func write(_ r: PageRenderer, title: String, to url: URL) throws -> [URL] {
        let base = url.deletingPathExtension().lastPathComponent
        let folderName = base + "_files"
        let folder = url.deletingLastPathComponent().appendingPathComponent(folderName)
        let fm = FileManager.default
        if fm.fileExists(atPath: folder.path) { try fm.removeItem(at: folder) }
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let w = Int((r.pageSize.width * scale).rounded()), h = Int((r.pageSize.height * scale).rounded())
        let cssW = Int((r.pageSize.width * 96 / 72).rounded()), cssH = Int((r.pageSize.height * 96 / 72).rounded())
        var html = """
        <!DOCTYPE html>
        <html>
        <head><meta charset="utf-8"><title>\(escape(title))</title></head>
        <body style="margin-left:0px; margin-top:0px">

        """
        var files: [URL] = []
        for i in r.pages.indices {
            guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
                throw CocoaError(.fileWriteUnknown)
            }
            ctx.translateBy(x: 0, y: CGFloat(h))
            ctx.scaleBy(x: scale, y: -scale)
            r.draw(pageIndex: i, in: ctx, showGuides: false, output: true)
            guard let image = ctx.makeImage() else { throw CocoaError(.fileWriteUnknown) }
            let name = "page-\(i + 1).png"
            let file = folder.appendingPathComponent(name)
            guard let dest = CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString, 1, nil)
            else { throw CocoaError(.fileWriteNoPermission) }
            CGImageDestinationAddImage(dest, image, [kCGImagePropertyDPIWidth: 72 * scale,
                                                     kCGImagePropertyDPIHeight: 72 * scale] as CFDictionary)
            guard CGImageDestinationFinalize(dest) else { throw CocoaError(.fileWriteUnknown) }
            files.append(file)
            let src = folderName.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? folderName
            // InPage's image map: one four-cornered area per hyperlinked piece of text, named CSMap and the
            // page's number in three digits.
            let areas = r.linkAreas(page: i)
            let mapName = String(format: "CSMap%03d", i + 1)
            if !areas.isEmpty {
                let k = 96.0 / 72
                html += "<map name=\"\(mapName)\">\n"
                for (rect, address) in areas {
                    let href = address.hasPrefix("#") ? address : (LinkOpener.url(for: address)?.absoluteString ?? address)
                    let c = [rect.minX, rect.minY, rect.maxX, rect.minY, rect.maxX, rect.maxY, rect.minX, rect.maxY]
                        .map { String(Int(($0 * k).rounded())) }.joined(separator: ", ")
                    html += "<area href=\"\(escape(href))\" shape=\"polygon\" coords=\"\(c)\">\n"
                }
                html += "</map>\n"
            }
            for b in r.bookmarks {
                if let s = r.selectionRects(b.range).first, s.page == i { html += "<a id=\"\(escape(b.name))\"></a>" }
            }
            let usemap = areas.isEmpty ? "" : " usemap=\"#\(mapName)\""
            html += "<img border=\"0\" src=\"\(src)/\(name)\" width=\"\(cssW)\" height=\"\(cssH)\"\(usemap) alt=\"\(escape(String(localized: "Page \(i + 1)")))\"><br>\n"
        }
        html += "</body></html>\n"
        try Data(html.utf8).write(to: url, options: .atomic)
        return files
    }
}

extension InpDocument {
    @IBAction func saveAsHTML(_ sender: Any?) {
        guard renderer != nil, let window = windowForSheet else { NSSound.beep(); return }
        let panel = NSSavePanel()
        panel.title = String(localized: "Save as HTML")
        panel.allowedContentTypes = [.html]
        panel.nameFieldStringValue = baseName + ".html"
        panel.message = String(localized: "The pages are saved as pictures in a folder beside the web page.")
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            self.writeHTML(to: url)
        }
    }

    func writeHTML(to url: URL) {
        guard let renderer else { return }
        let busy = renderer.pages.count > 4 ? BusyPanel.show(String(localized: "Saving as HTML…"), over: windowForSheet) : nil
        defer { if let busy { busy.parent?.removeChildWindow(busy); busy.close() } }
        do {
            let stored = file?.documentInfo[field: 0] ?? ""
            let title = stored.isEmpty ? baseName : stored
            let files = try HTMLExport.write(renderer, title: title, to: url)
            NSLog("html: %@ with %d pictures", url.lastPathComponent, files.count)
        } catch {
            Alerts.present(error, for: windowForSheet)
        }
    }
}
