import AppKit
import Composer
import ImageIO
import InpFormat
import SwiftUI
import UniformTypeIdentifiers

/// File › Save as ePub…: the EPub Meta Data Sheet, then an ePub of the document's pages for phone and tablet
/// readers. The sheet's fields are kept beside the document's file (an extended attribute, as Document Info's
/// statistics are), so they come back next time.
struct EPubSheet: View {
    @State var meta: EPubMetadata
    var done: (EPubMetadata?) -> Void

    private func row(_ label: String, _ text: Binding<String>, prompt: String = "") -> some View {
        GridRow {
            Text(label).gridColumnAlignment(.trailing)
            TextField(prompt, text: text).textFieldStyle(.roundedBorder)
        }
    }

    private func group(_ name: String, _ e: Binding<String>, _ u: Binding<String>, _ h: Binding<String>,
                       required: Bool) -> some View {
        GroupBox(name + (required ? " *" : "")) {
            Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 6) {
                row(String(localized: "English:"), e)
                row(String(localized: "Urdu:"), u)
                row(String(localized: "Hindi:"), h)
            }.padding(4)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Fields marked * need at least one language filled in.").font(.callout).foregroundStyle(.secondary)
                    group(String(localized: "Title"), $meta.titleEnglish, $meta.titleUrdu, $meta.titleHindi, required: true)
                    group(String(localized: "Author"), $meta.authorEnglish, $meta.authorUrdu, $meta.authorHindi, required: true)
                    group(String(localized: "Publisher"), $meta.publisherEnglish, $meta.publisherUrdu, $meta.publisherHindi, required: true)
                    group(String(localized: "Description"), $meta.descriptionEnglish, $meta.descriptionUrdu, $meta.descriptionHindi, required: false)
                    GroupBox(String(localized: "Details")) {
                        Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 6) {
                            row(String(localized: "Published Date:"), $meta.publishedDate, prompt: "2026-12-18")
                            row(String(localized: "Category:"), $meta.category)
                            row(String(localized: "Volume:"), $meta.volume)
                            row(String(localized: "Volume Urdu:"), $meta.volumeUrdu)
                            row(String(localized: "Tag:"), $meta.tag)
                            row(String(localized: "Price:"), $meta.price)
                            row(String(localized: "Introduction:"), $meta.introduction)
                        }.padding(4)
                    }
                    GroupBox(String(localized: "Pages")) {
                        Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 6) {
                            GridRow {
                                Text("Cover Image:").gridColumnAlignment(.trailing)
                                HStack {
                                    TextField(String(localized: "First page"), text: $meta.coverImagePath).textFieldStyle(.roundedBorder)
                                    Button("Choose…") { choose(image: true) { meta.coverImagePath = $0 } }
                                }
                            }
                            GridRow {
                                Text("Additional Files:")
                                HStack {
                                    TextField("one.inp, two.inp", text: Binding(
                                        get: { meta.additionalFiles.joined(separator: ", ") },
                                        set: { meta.additionalFiles = $0.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }))
                                        .textFieldStyle(.roundedBorder)
                                    Button("Add…") { choose(image: false) { meta.additionalFiles.append($0) } }
                                }
                            }
                            row(String(localized: "Skip Pages:"), $meta.skipPages, prompt: "2, 5-7")
                            row(String(localized: "Title Page:"), $meta.titleIndex, prompt: String(localized: "shown as a picture"))
                            row(String(localized: "Publisher Page:"), $meta.publisherIndex, prompt: String(localized: "shown as a picture"))
                            row(String(localized: "Contents Pages:"), $meta.tocIndexes, prompt: String(localized: "every page"))
                        }.padding(4)
                    }
                    GroupBox(String(localized: "From Hard Copies")) {
                        Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 6) {
                            GridRow {
                                Toggle("Make the book from scanned pages", isOn: $meta.fromHardCopies).gridCellColumns(2)
                            }
                            GridRow {
                                Text("Folder:").gridColumnAlignment(.trailing)
                                HStack {
                                    TextField("", text: $meta.folderPath).textFieldStyle(.roundedBorder)
                                    Button("Choose…") { chooseFolder { meta.folderPath = $0 } }
                                }
                            }
                            row(String(localized: "Last Index:"), $meta.lastIndex, prompt: String(localized: "all pictures"))
                        }.padding(4).disabled(!meta.fromHardCopies)
                    }
                }.padding(16)
            }
            Divider()
            HStack {
                if !meta.missing.isEmpty {
                    Text(String(localized: "Still needed: \(meta.missing.map { String(localized: String.LocalizationValue($0)) }.joined(separator: ", ")).")).foregroundStyle(.red).font(.callout)
                } else if meta.fromHardCopies && meta.folderPath.isBlankText {
                    Text("Choose the folder of scanned pages.").foregroundStyle(.red).font(.callout)
                }
                Spacer()
                Button("Cancel") { done(nil) }.keyboardShortcut(.cancelAction)
                Button("Save ePub…") { done(meta) }.keyboardShortcut(.defaultAction)
                    .disabled(!meta.missing.isEmpty || (meta.fromHardCopies && meta.folderPath.isBlankText))
            }.padding(12)
        }
        .frame(minWidth: 520, idealWidth: 600, minHeight: 360, idealHeight: 640)
    }

    private func choose(image: Bool, then: @escaping (String) -> Void) {
        let p = NSOpenPanel()
        p.allowedContentTypes = image ? [.jpeg, .png] : [UTType(filenameExtension: "inp") ?? .data]
        if p.runModal() == .OK, let u = p.url { then(u.path) }
    }

    private func chooseFolder(then: @escaping (String) -> Void) {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        if p.runModal() == .OK, let u = p.url { then(u.path) }
    }
}

extension String {
    var isBlankText: Bool { trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}

extension InpDocument {
    static var epubAttribute: String { (Bundle.main.bundleIdentifier ?? "UrduPublisher") + ".epub" }

    /// The sheet's fields: kept beside the file, else started from Document Info.
    var epubMetadata: EPubMetadata {
        get {
            if let kept = epubKept { return kept }
            if let url = fileURL {
                let size = getxattr(url.path, Self.epubAttribute, nil, 0, 0, 0)
                if size > 0 {
                    var data = Data(count: size)
                    let got = data.withUnsafeMutableBytes { getxattr(url.path, Self.epubAttribute, $0.baseAddress, size, 0, 0) }
                    if got == size, let m = try? JSONDecoder().decode(EPubMetadata.self, from: data) { return m }
                }
            }
            var m = EPubMetadata()
            let info = file?.documentInfo
            let title = info?[field: 0] ?? "", author = info?[field: 1] ?? ""
            let urdu = { (s: String) in s.unicodeScalars.contains { (0x0600...0x06FF).contains($0.value) } }
            if !title.isEmpty { if urdu(title) { m.titleUrdu = title } else { m.titleEnglish = title } }
            else { m.titleEnglish = baseName }
            if !author.isEmpty { if urdu(author) { m.authorUrdu = author } else { m.authorEnglish = author } }
            if let company = info?[field: 2], !company.isEmpty { m.publisherEnglish = company }
            return m
        }
        set {
            epubKept = newValue
            guard let url = fileURL, let data = try? JSONEncoder().encode(newValue) else { return }
            _ = data.withUnsafeBytes { setxattr(url.path, Self.epubAttribute, $0.baseAddress, data.count, 0, 0) }
        }
    }

    @IBAction func saveAsEPub(_ sender: Any?) {
        guard renderer != nil, let window = windowForSheet else { NSSound.beep(); return }
        var sheet: NSWindow?
        let view = EPubSheet(meta: epubMetadata) { [weak self] result in
            if let sheet { window.endSheet(sheet) }
            guard let self, let result else { return }
            self.epubMetadata = result
            self.chooseEPubFile(result)
        }
        sheet = NSWindow(contentViewController: NSHostingController(rootView: view))
        sheet?.title = String(localized: "ePub Details")
        window.beginSheet(sheet!)
    }

    private func chooseEPubFile(_ meta: EPubMetadata) {
        guard let window = windowForSheet else { return }
        let panel = NSSavePanel()
        panel.title = String(localized: "Save as ePub")
        panel.allowedContentTypes = [UTType(filenameExtension: "epub") ?? .data]
        panel.nameFieldStringValue = baseName + ".epub"
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            self.writeEPub(meta, to: url)
        }
    }

    /// Builds and writes the book; a notice gives its words and pages and offers to show it in the Finder.
    @discardableResult
    func writeEPub(_ meta: EPubMetadata, to url: URL) -> (words: Int, pages: Int)? {
        guard let renderer else { return nil }
        let busy = BusyPanel.show(String(localized: "Saving as ePub…"), over: windowForSheet)
        var result: (Int, Int)?
        do {
            let (pages, images, notes) = try epubPages(meta, renderer)
            guard !pages.isEmpty else { throw EPubError.noPages }
            var cover: Data?, png = false
            if !meta.coverImagePath.isBlankText {
                guard let d = FileManager.default.contents(atPath: (meta.coverImagePath as NSString).expandingTildeInPath)
                else { throw EPubError.cover(meta.coverImagePath) }
                cover = d; png = d.starts(with: [0x89, 0x50, 0x4E, 0x47])
            } else if case .picture(let d, let ext) = pages[0].content {
                cover = d; png = ext == "png"
            } else if let img = EPub.pageImage(renderer, page: 0, scale: 1.5) {
                cover = EPub.jpeg(img)
            }
            let shown = Set(pages.indices.map { $0 + 1 })
            let toc = EPubMetadata.numbers(meta.tocIndexes).isEmpty ? nil
                : pagesMap.compactMap { EPubMetadata.numbers(meta.tocIndexes).contains($0.key) ? $0.value : nil }.sorted().filter(shown.contains)
            let data = EPub.book(meta, pages: pages, images: images, cover: cover, coverIsPNG: png,
                                 tocPages: toc, rightToLeft: renderer.setup.rightToLeft)
            try data.write(to: url, options: .atomic)
            let words = pages.reduce(0) { $0 + $1.words }
            result = (words, pages.count)
            NSLog("epub: %@, %d pages, %d words, %d bytes%@", url.lastPathComponent, pages.count, words, data.count,
                  notes.isEmpty ? "" : "; " + notes.joined(separator: "; "))
            busy.parent?.removeChildWindow(busy); busy.close()
            let alert = NSAlert()
            alert.messageText = String(localized: "The ePub has been saved.")
            alert.informativeText = String(localized: "Words: \(words). Pages: \(pages.count).") + (notes.isEmpty ? "" : "\n" + notes.joined(separator: "\n"))
                + "\n" + String(localized: "Open it with Books or another ePub reader.")
            alert.addButton(withTitle: String(localized: "OK"))
            alert.addButton(withTitle: String(localized: "Show in Finder"))
            Alerts.run(alert, for: windowForSheet) { r in
                if r == .alertSecondButtonReturn { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            }
        } catch {
            busy.parent?.removeChildWindow(busy); busy.close()
            Alerts.present(error, for: windowForSheet)
        }
        return result
    }

    /// Book page numbers (1-based, skipped pages included) → positions in the book (1-based), from the last build.
    private var pagesMap: [Int: Int] { epubPageMap }

    /// The book's pages: this document's, then each additional file's, or the scanned pages of a folder; skipped
    /// pages left out; title and publisher pages as pictures.
    func epubPages(_ meta: EPubMetadata, _ renderer: PageRenderer) throws -> ([EPubPage], [(String, Data)], [String]) {
        var pages: [EPubPage] = [], images: [(String, Data)] = [], notes: [String] = []
        let skip = Set(EPubMetadata.numbers(meta.skipPages))
        let pictured = Set(EPubMetadata.numbers(meta.titleIndex) + EPubMetadata.numbers(meta.publisherIndex))
        var n = 0
        var map: [Int: Int] = [:]
        if meta.fromHardCopies {
            let folder = URL(fileURLWithPath: (meta.folderPath as NSString).expandingTildeInPath)
            let files = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
                .filter { ["jpg", "jpeg", "png", "tif", "tiff", "bmp", "gif", "heic"].contains($0.pathExtension.lowercased()) }
                .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            guard !files.isEmpty else { throw EPubError.noScans(folder.path) }
            let last = Int(meta.lastIndex.trimmingCharacters(in: .whitespaces)) ?? files.count
            for f in files.prefix(max(0, last)) {
                n += 1
                guard !skip.contains(n), let d = try? Data(contentsOf: f) else { continue }
                let ext = f.pathExtension.lowercased()
                let (data, e): (Data, String)
                if ext == "png" { (data, e) = (d, "png") }
                else if ext == "jpg" || ext == "jpeg" { (data, e) = (d, "jpg") }
                else if let src = CGImageSourceCreateWithData(d as CFData, nil), let img = CGImageSourceCreateImageAtIndex(src, 0, nil),
                        let j = EPub.jpeg(img) { (data, e) = (j, "jpg") }
                else { notes.append(String(localized: "\(f.lastPathComponent) couldn't be read.")); continue }
                pages.append(EPubPage(content: .picture(data, e), label: String(localized: "Page \(n)"), words: 0, rightToLeft: renderer.setup.rightToLeft))
                map[n] = pages.count
            }
            epubPageMap = map
            return (pages, images, notes)
        }
        var renderers = [renderer]
        let base = fileURL?.deletingLastPathComponent()
        for name in meta.additionalFiles {
            let path = (name as NSString).expandingTildeInPath
            let url = path.hasPrefix("/") ? URL(fileURLWithPath: path) : (base ?? URL(fileURLWithPath: NSHomeDirectory())).appendingPathComponent(path)
            guard let bytes = try? Data(contentsOf: url), var f = try? InpFile(bytes: [UInt8](bytes)) else {
                notes.append(String(localized: "“\(url.lastPathComponent)” couldn't be opened and was left out."))
                continue
            }
            if f.main.needsUpgrade { _ = InpDocument.upgrade(&f) }
            renderers.append(PageRenderer(file: f))
        }
        for r in renderers {
            let body = EPub.bodySize(r)
            for p in r.pages.indices {
                n += 1
                if skip.contains(n) { continue }
                if pictured.contains(n), let img = EPub.pageImage(r, page: p, scale: 2), let d = EPub.jpeg(img) {
                    pages.append(EPubPage(content: .picture(d, "jpg"), label: String(localized: "Page \(n)"), words: 0, rightToLeft: r.setup.rightToLeft))
                } else {
                    pages.append(EPub.textPage(r, page: p, images: &images, bodySize: body))
                }
                map[n] = pages.count
            }
        }
        epubPageMap = map
        return (pages, images, notes)
    }
}

enum EPubError: LocalizedError {
    case noPages, cover(String), noScans(String)
    var errorDescription: String? {
        switch self {
        case .noPages: String(localized: "The ePub couldn't be made: every page is skipped.")
        case .cover(let p): String(localized: "The cover picture “\((p as NSString).lastPathComponent)” couldn't be read.")
        case .noScans(let p): String(localized: "The folder “\((p as NSString).lastPathComponent)” has no pictures of pages.")
        }
    }
}
