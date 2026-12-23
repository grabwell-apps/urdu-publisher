import CoreGraphics
import Foundation
import ImageIO
import InpFormat
import UniformTypeIdentifiers

/// The EPub Meta Data Sheet's fields (InPage's dialog 195). Kept with the document by the app.
public struct EPubMetadata: Codable, Equatable, Sendable {
    public var titleEnglish = "", titleUrdu = "", titleHindi = ""
    public var descriptionEnglish = "", descriptionUrdu = "", descriptionHindi = ""
    public var publisherEnglish = "", publisherUrdu = "", publisherHindi = ""
    public var authorEnglish = "", authorUrdu = "", authorHindi = ""
    public var publishedDate = "", category = "", volume = "", volumeUrdu = "", tag = "", price = ""
    public var introduction = ""
    /// A JPEG or PNG; empty: the first page is drawn as the cover.
    public var coverImagePath = ""
    /// More InPage documents whose pages follow this one's, in order.
    public var additionalFiles: [String] = []
    /// Page numbers (1 = the first page put in the book, counting additional files) as "2, 5-7".
    public var skipPages = ""
    /// Pages put in the book as pictures rather than text (title page, publisher's page).
    public var titleIndex = "", publisherIndex = ""
    /// Pages that start a table of contents entry; empty: every page gets one.
    public var tocIndexes = ""
    /// Make the book from scanned pages: the pictures in `folderPath`, in name order, up to `lastIndex` of them.
    public var fromHardCopies = false
    public var folderPath = "", lastIndex = ""
    public var identifier = UUID().uuidString

    public init() {}

    /// What must be filled in: at least one language of the title, the publisher and the author (InPage's sheet
    /// marks three groups "Please fill at least one").
    public var missing: [String] {
        var m: [String] = []
        if [titleEnglish, titleUrdu, titleHindi].allSatisfy(\.isBlank) { m.append("title") }
        if [publisherEnglish, publisherUrdu, publisherHindi].allSatisfy(\.isBlank) { m.append("publisher") }
        if [authorEnglish, authorUrdu, authorHindi].allSatisfy(\.isBlank) { m.append("author") }
        return m
    }

    public var title: String { [titleEnglish, titleUrdu, titleHindi].first { !$0.isBlank } ?? "" }

    /// "2, 5-7" → [2, 5, 6, 7].
    public static func numbers(_ s: String) -> [Int] {
        var out: [Int] = []
        for part in s.split(whereSeparator: { $0 == "," || $0 == ";" || $0 == " " }) {
            let ends = part.split(separator: "-").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
            if ends.count == 2, ends[0] <= ends[1], ends[1] - ends[0] < 10_000 { out += Array(ends[0]...ends[1]) }
            else if ends.count == 1 { out.append(ends[0]) }
        }
        return out
    }
}

extension String {
    var isBlank: Bool { trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}

/// One page of the book: text (XHTML body content) or a picture of the whole page.
public struct EPubPage {
    public enum Content { case text(String), picture(Data, String) }
    public var content: Content
    /// The table of contents label: the page's first words, or "Page N".
    public var label: String
    public var words: Int
    public var rightToLeft: Bool

    public init(content: Content, label: String, words: Int, rightToLeft: Bool) {
        self.content = content; self.label = label; self.words = words; self.rightToLeft = rightToLeft
    }
}

public enum EPub {
    static func xml(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    // MARK: pages

    /// A page drawn into a bitmap at `scale` pixels per point.
    public static func pageImage(_ r: PageRenderer, page: Int, scale: Double) -> CGImage? {
        let w = Int((r.pageSize.width * scale).rounded()), h = Int((r.pageSize.height * scale).rounded())
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: scale, y: -scale)
        r.draw(pageIndex: page, in: ctx, showGuides: false, output: true)
        return ctx.makeImage()
    }

    public static func jpeg(_ image: CGImage, quality: Double = 0.85) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        return CGImageDestinationFinalize(dest) ? data as Data : nil
    }

    /// A picture object as it shows on the page (clipped by its frame), on white, as a JPEG.
    static func pictureJPEG(_ r: PageRenderer, _ o: PlacedObject, scale: Double = 2) -> Data? {
        guard let f = o.frame, f.width > 1, f.height > 1 else { return nil }
        let w = Int((f.width * scale).rounded()), h = Int((f.height * scale).rounded())
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: scale, y: -scale)
        ctx.translateBy(x: -f.x, y: -f.y)
        r.drawPicture(o, in: ctx)
        return ctx.makeImage().flatMap { jpeg($0) }
    }

    /// The most used text size, by characters: sizes in the book are given relative to it.
    public static func bodySize(_ r: PageRenderer) -> Double {
        var count: [Double: Int] = [:]
        for run in r.runs { count[run.char.size, default: 0] += run.range.count }
        return count.max { $0.value < $1.value }?.key ?? 12
    }

    /// The text of page `page` as XHTML paragraphs, with its pictures as images (added to `images`). Text comes in
    /// story order; pictures in the top half of the page come before it, the others after.
    public static func textPage(_ r: PageRenderer, page: Int, images: inout [(String, Data)],
                                bodySize: Double) -> EPubPage {
        let lines = r.textLines.filter { $0.page == page }
        var ranges: [Range<Int>] = []
        for l in lines {
            if let last = ranges.last, last.upperBound == l.range.lowerBound { ranges[ranges.count - 1] = last.lowerBound..<l.range.upperBound }
            else if !l.range.isEmpty { ranges.append(l.range) }
        }
        var above = "", below = ""
        for o in r.pages[page].objects where o.kind == 5 && o.pictureName != nil && !o.frameOnly {
            guard let data = pictureJPEG(r, o), let f = o.frame else { continue }
            // The same picture twice (a logo on every page) is stored once.
            let name = images.first { $0.1 == data }?.0 ?? "Image\(images.count + 1).jpg"
            if !images.contains(where: { $0.0 == name }) { images.append((name, data)) }
            let tag = "<p class=\"picture\"><img src=\"../Images/\(name)\" alt=\"\" style=\"max-width:100%;\"/></p>\n"
            if f.y + f.height / 2 < r.pageSize.height / 2 { above += tag } else { below += tag }
        }
        var body = "", text: [UInt16] = []
        var firstRTL: Bool?
        for range in ranges {
            var i = range.lowerBound
            while i < range.upperBound {
                var j = i
                while j < range.upperBound, r.units[j] != 0x0D { j += 1 }
                let para = runsHTML(r, i..<j, bodySize: bodySize)
                let p = r.runs.first { $0.range.contains(i) }?.para ?? ParaFormat()
                if firstRTL == nil { firstRTL = p.rightToLeft }
                if !para.isEmpty {
                    body += "<p dir=\"\(p.rightToLeft ? "rtl" : "ltr")\" style=\"\(alignCSS(p.alignment, rtl: p.rightToLeft))\">\(para)</p>\n"
                }
                text += r.units[i..<j] + [0x20]
                i = j + 1
            }
        }
        let plain = String(decoding: text.filter { $0 >= 0x20 }, as: UTF16.self)
        let words = plain.split(whereSeparator: \.isWhitespace)
        let label = words.prefix(6).joined(separator: " ")
        return EPubPage(content: .text(above + body + below), label: label, words: words.count,
                        rightToLeft: firstRTL ?? r.setup.rightToLeft)
    }

    static func alignCSS(_ a: Int, rtl: Bool) -> String {
        switch a {
        case 1: return "text-align: right;"
        case 2: return "text-align: center;"
        case 3, 4: return "text-align: justify;"
        default: return "text-align: left;"
        }
    }

    /// Spans for text [range), one per stretch of one script and one run: font, weight, slant, size and colour.
    static func runsHTML(_ r: PageRenderer, _ range: Range<Int>, bodySize: Double) -> String {
        var s = ""
        for run in r.runs where run.range.overlaps(range) {
            let a = max(run.range.lowerBound, range.lowerBound), b = min(run.range.upperBound, range.upperBound)
            var i = a
            while i < b {
                let urdu = isArabicScript(r.units[i])
                var j = i, piece: [UInt16] = []
                while j < b {
                    let u = r.units[j]
                    let neutral = u == 0x20 || u == 0x09 || u < 0x20 || (0x30...0x39).contains(u)
                    if !neutral && isArabicScript(u) != urdu && !piece.isEmpty { break }
                    if u == 0x09 { piece.append(0x20) } else if u >= 0x20 { piece.append(u) }
                    j += 1
                }
                if !piece.isEmpty { s += span(piece, run.char, urdu: urdu, r, bodySize: bodySize) }
                i = j
            }
        }
        return s
    }

    static func span(_ text: [UInt16], _ c: CharFormat, urdu: Bool, _ r: PageRenderer, bodySize: Double) -> String {
        let idx = urdu ? c.urduFont : c.latinFont
        let name = idx >= 0 && idx < r.fontNames.count ? r.fontNames[idx] : ""
        var css = ""
        if !name.isEmpty { css += "font-family: '\(xml(name).replacingOccurrences(of: "'", with: ""))', \(urdu ? "'Noto Nastaliq Urdu', serif" : "serif");" }
        if c.weight >= 600 { css += " font-weight: bold;" }
        if c.italic { css += " font-style: italic;" }
        if c.underline != 0 { css += " text-decoration: underline;" }
        let rel = c.size / max(bodySize, 1)
        if abs(rel - 1) > 0.05 { css += String(format: " font-size: %.2fem;", rel) }
        if let rgb = r.resolver.colour(c.colourIndex), rgb != (0, 0, 0) {
            css += " color: rgb(\(Int(rgb.r * 255)),\(Int(rgb.g * 255)),\(Int(rgb.b * 255)));"
        }
        let t = xml(String(decoding: text, as: UTF16.self))
        return css.isEmpty ? t : "<span style=\"\(css.trimmingCharacters(in: .whitespaces))\">\(t)</span>"
    }

    // MARK: the book

    static func xhtml(title: String, body: String, rtl: Bool, css: Bool = true) -> String {
        """
        <?xml version="1.0" encoding="utf-8"?>
        <!DOCTYPE html>
        <html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops" xml:lang="\(rtl ? "ur" : "en")" lang="\(rtl ? "ur" : "en")" dir="\(rtl ? "rtl" : "ltr")">
        <head><meta charset="utf-8"/><title>\(xml(title))</title>\(css ? "<link rel=\"stylesheet\" type=\"text/css\" href=\"../Styles/book.css\"/>" : "")</head>
        <body>
        \(body)</body>
        </html>

        """
    }

    static let css = """
    body { margin: 0.5em; }
    p { margin: 0 0 0.4em 0; line-height: 1.9; }
    p.picture { text-align: center; margin: 0.5em 0; }
    img { max-width: 100%; }
    div.page { text-align: center; }

    """

    /// The finished .epub (EPUB 3 with an EPUB 2 table of contents for older readers).
    public static func book(_ m: EPubMetadata, pages: [EPubPage], images: [(String, Data)], cover: Data?,
                            coverIsPNG: Bool = false, tocPages: [Int]?, rightToLeft: Bool,
                            modified: Date = Date()) -> Data {
        var zip = ZipWriter(date: modified)
        zip.add("mimetype", Data("application/epub+zip".utf8), compress: false)
        zip.add("META-INF/container.xml", Data("""
            <?xml version="1.0" encoding="UTF-8"?>
            <container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
            <rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles>
            </container>

            """.utf8))
        let title = m.title.isBlank ? "Untitled" : m.title
        var manifest = "", spine = ""
        manifest += "<item id=\"nav\" href=\"nav.xhtml\" media-type=\"application/xhtml+xml\" properties=\"nav\"/>\n"
        manifest += "<item id=\"ncx\" href=\"toc.ncx\" media-type=\"application/x-dtbncx+xml\"/>\n"
        manifest += "<item id=\"css\" href=\"Styles/book.css\" media-type=\"text/css\"/>\n"
        zip.add("OEBPS/Styles/book.css", Data(css.utf8))
        if let cover {
            let ext = coverIsPNG ? "png" : "jpg"
            zip.add("OEBPS/Images/cover.\(ext)", cover, compress: false)
            manifest += "<item id=\"cover-image\" href=\"Images/cover.\(ext)\" media-type=\"image/\(coverIsPNG ? "png" : "jpeg")\" properties=\"cover-image\"/>\n"
            manifest += "<item id=\"cover\" href=\"Text/cover.xhtml\" media-type=\"application/xhtml+xml\"/>\n"
            spine += "<itemref idref=\"cover\"/>\n"
            zip.add("OEBPS/Text/cover.xhtml", Data(xhtml(title: title, body: "<div class=\"page\"><img src=\"../Images/cover.\(ext)\" alt=\"\(xml(title))\"/></div>\n", rtl: rightToLeft).utf8))
        }
        for (k, p) in pages.enumerated() {
            let n = k + 1
            var body: String
            switch p.content {
            case .text(let t): body = t
            case .picture(let data, let ext):
                let name = "Page\(n).\(ext)"
                zip.add("OEBPS/Images/\(name)", data, compress: false)
                manifest += "<item id=\"pg\(n)\" href=\"Images/\(name)\" media-type=\"image/\(ext == "png" ? "png" : "jpeg")\"/>\n"
                body = "<div class=\"page\"><img src=\"../Images/\(name)\" alt=\"\(xml(p.label))\"/></div>\n"
            }
            zip.add("OEBPS/Text/page\(n).xhtml", Data(xhtml(title: title, body: body, rtl: p.rightToLeft).utf8))
            manifest += "<item id=\"page\(n)\" href=\"Text/page\(n).xhtml\" media-type=\"application/xhtml+xml\"/>\n"
            spine += "<itemref idref=\"page\(n)\"/>\n"
        }
        for (name, data) in images {
            zip.add("OEBPS/Images/\(name)", data, compress: false)
            manifest += "<item id=\"\(name.replacingOccurrences(of: ".", with: "-"))\" href=\"Images/\(name)\" media-type=\"image/jpeg\"/>\n"
        }

        // Table of contents: the chosen pages, or every page.
        let toc = (tocPages ?? Array(1...max(1, pages.count))).filter { $0 >= 1 && $0 <= pages.count }
        func label(_ n: Int) -> String {
            let l = pages[n - 1].label
            return l.isBlank ? "Page \(n)" : l
        }
        var navItems = ""
        var points = ""
        for (k, n) in toc.enumerated() {
            navItems += "<li><a href=\"Text/page\(n).xhtml\">\(xml(label(n)))</a></li>\n"
            points += "<navPoint id=\"np\(k + 1)\" playOrder=\"\(k + 1)\"><navLabel><text>\(xml(label(n)))</text></navLabel><content src=\"Text/page\(n).xhtml\"/></navPoint>\n"
        }
        let nav = xhtml(title: title, body: "<nav epub:type=\"toc\" id=\"toc\"><h1>\(xml(title))</h1>\n<ol>\n\(navItems)</ol></nav>\n",
                        rtl: rightToLeft, css: false)
        zip.add("OEBPS/nav.xhtml", Data(nav.utf8))
        zip.add("OEBPS/toc.ncx", Data("""
            <?xml version="1.0" encoding="utf-8"?>
            <ncx xmlns="http://www.daisy.org/z3986/2005/ncx/" version="2005-1">
            <head><meta name="dtb:uid" content="urn:uuid:\(m.identifier)"/><meta name="dtb:depth" content="1"/>
            <meta name="dtb:totalPageCount" content="\(pages.count)"/><meta name="dtb:maxPageNumber" content="\(pages.count)"/></head>
            <docTitle><text>\(xml(title))</text></docTitle>
            <navMap>
            \(points)</navMap>
            </ncx>

            """.utf8))

        // Package: Dublin Core fields in every language given, InPage's extra fields as named metadata.
        var meta = "<dc:identifier id=\"uuid_id\">urn:uuid:\(m.identifier)</dc:identifier>\n"
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        meta += "<meta property=\"dcterms:modified\">\(f.string(from: modified))</meta>\n"
        var langs = Set<String>()
        func add(_ element: String, _ values: [(String, String)], id: String) {
            var first = true
            for (lang, v) in values where !v.isBlank {
                langs.insert(lang)
                meta += "<dc:\(element) id=\"\(id)-\(lang)\" xml:lang=\"\(lang)\">\(xml(v))</dc:\(element)>\n"
                if element == "creator" { meta += "<meta refines=\"#\(id)-\(lang)\" property=\"role\" scheme=\"marc:relators\">aut</meta>\n" }
                if element == "title" && first { meta += "<meta refines=\"#\(id)-\(lang)\" property=\"title-type\">main</meta>\n" }
                first = false
            }
        }
        add("title", [("en", m.titleEnglish), ("ur", m.titleUrdu), ("hi", m.titleHindi)], id: "title")
        if m.title.isBlank { meta += "<dc:title>\(xml(title))</dc:title>\n" }
        add("creator", [("en", m.authorEnglish), ("ur", m.authorUrdu), ("hi", m.authorHindi)], id: "author")
        add("publisher", [("en", m.publisherEnglish), ("ur", m.publisherUrdu), ("hi", m.publisherHindi)], id: "publisher")
        add("description", [("en", m.descriptionEnglish), ("ur", m.descriptionUrdu), ("hi", m.descriptionHindi)], id: "description")
        if !m.category.isBlank { meta += "<dc:subject>\(xml(m.category))</dc:subject>\n" }
        if !m.tag.isBlank { meta += "<dc:subject>\(xml(m.tag))</dc:subject>\n" }
        let date = m.publishedDate.trimmingCharacters(in: .whitespaces)
        if date.range(of: #"^\d{4}(-\d{2}(-\d{2})?)?$"#, options: .regularExpression) != nil { meta += "<dc:date>\(date)</dc:date>\n" }
        else if !date.isEmpty { meta += "<meta name=\"published\" content=\"\(xml(date))\"/>\n" }
        let language = rightToLeft || langs.contains("ur") ? "ur" : (langs.contains("hi") ? "hi" : "en")
        meta += "<dc:language>\(language)</dc:language>\n"
        for (name, v) in [("volume", m.volume), ("volume-urdu", m.volumeUrdu), ("price", m.price), ("introduction", m.introduction)] where !v.isBlank {
            meta += "<meta name=\"\(name)\" content=\"\(xml(v))\"/>\n"
        }
        if cover != nil { meta += "<meta name=\"cover\" content=\"cover-image\"/>\n" }
        let opf = """
            <?xml version="1.0" encoding="utf-8"?>
            <package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="uuid_id" xml:lang="\(language)">
            <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
            \(meta)</metadata>
            <manifest>
            \(manifest)</manifest>
            <spine toc="ncx" page-progression-direction="\(rightToLeft ? "rtl" : "ltr")">
            \(spine)</spine>
            </package>

            """
        zip.add("OEBPS/content.opf", Data(opf.utf8))
        return zip.finished()
    }
}
