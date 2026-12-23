import Foundation
import Testing
@testable import Composer
@testable import InpFormat

/// Save as ePub: the ZIP container, the sheet's checks and page numbers, and a book made from a sample.
@Suite struct EPubTests {
    @Test func crcAndZipLayout() {
        #expect(ZipWriter.crc32(Data("123456789".utf8)) == 0xCBF4_3926)
        var z = ZipWriter()
        z.add("mimetype", Data("application/epub+zip".utf8), compress: false)
        z.add("a.txt", Data(String(repeating: "abc ", count: 500).utf8))
        let d = [UInt8](z.finished())
        // The first entry is "mimetype", stored, its text right after the 30-byte header and the name.
        #expect(d[0..<4] == [0x50, 0x4B, 0x03, 0x04] && d[8] == 0 && d[26] == 8)
        #expect(String(decoding: d[30..<38], as: UTF8.self) == "mimetype")
        #expect(String(decoding: d[38..<58], as: UTF8.self) == "application/epub+zip")
        // The second entry is compressed (method 8) and smaller than its 2,000 bytes.
        let second = 58
        #expect(d[second + 8] == 8 && Int(d[second + 18]) | Int(d[second + 19]) << 8 < 2000)
        // The end record counts both entries.
        let end = d.count - 22
        #expect(d[end..<end + 4] == [0x50, 0x4B, 0x05, 0x06] && d[end + 10] == 2)
    }

    @Test func sheetChecksAndNumbers() {
        var m = EPubMetadata()
        #expect(m.missing == ["title", "publisher", "author"])
        m.titleUrdu = "کتاب"; m.publisherHindi = "x"; m.authorEnglish = "y"
        #expect(m.missing.isEmpty && m.title == "کتاب")
        #expect(EPubMetadata.numbers("2, 5-7;9") == [2, 5, 6, 7, 9])
        #expect(EPubMetadata.numbers("") == [])
    }

    @Test func bookFromSample() throws {
        guard let url = Samples.named("two-page-native.inp") else { return }
        let f = try ComposerTests.load(url)
        let r = PageRenderer(file: f)
        var images: [(String, Data)] = []
        let pages = r.pages.indices.map { EPub.textPage(r, page: $0, images: &images, bodySize: EPub.bodySize(r)) }
        #expect(pages.count == 2 && pages.allSatisfy { $0.words > 100 && $0.rightToLeft })
        // The logo on both pages is stored once.
        #expect(Set(images.map(\.1)).count == images.count)
        guard case .text(let body) = pages[0].content else { Issue.record("not text"); return }
        #expect(body.contains("<p dir=\"rtl\"") && body.contains("اردو"))
        var m = EPubMetadata(); m.titleEnglish = "T & <x>"; m.publisherEnglish = "P"; m.authorUrdu = "مصنف"
        let book = EPub.book(m, pages: pages, images: images, cover: nil, tocPages: nil, rightToLeft: true)
        let text = String(decoding: book, as: UTF8.self)
        for name in ["mimetype", "META-INF/container.xml", "OEBPS/content.opf", "OEBPS/nav.xhtml", "OEBPS/toc.ncx",
                     "OEBPS/Text/page1.xhtml", "OEBPS/Text/page2.xhtml"] {
            #expect(text.contains(name), "\(name)")
        }
    }
}
