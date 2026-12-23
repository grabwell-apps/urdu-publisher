import Foundation
import Testing
@testable import Composer
@testable import InpFormat

/// Hyperlinks and bookmarks: character records 0x7F4B and 0x7F47, kept through saving, with the link look
/// InPage's loader gives (single underline, colour 8).
@Suite struct HyperlinkTests {
    @Test func linksAndBookmarksSurviveSaving() throws {
        guard let url = Samples.named("two-page-native.inp") else { return }
        var f = try ComposerTests.load(url)
        let calib = FormattingTests.calibration(f.main)
        try Formatter.setBookmark("top", on: 0..<14, in: &f.main, calibration: calib)
        try Formatter.setHyperlink("www.example.org", on: 40..<60, in: &f.main, calibration: calib)
        try Formatter.setHyperlink("#top", on: 100..<110, in: &f.main, calibration: calib)
        let reread = try InpFile(bytes: try f.bytes())
        let r = PageRenderer(file: reread)
        #expect(r.hyperlinks.map(\.address) == ["www.example.org", "#top"])
        #expect(r.hyperlinks.map(\.range) == [40..<60, 100..<110])
        #expect(r.bookmarks.map(\.name) == ["top"] && r.bookmarks.first?.range == 0..<14)
        let linked = try #require(r.runs.first { $0.range.contains(45) })
        #expect(linked.char.underline == 1 && linked.char.colourIndex == 8)
        #expect(!r.linkAreas(page: 0).isEmpty)
        // The record: 260 bytes, the address and zeros.
        let rec = LinkText.record(0x7F4B, "www.example.org")
        #expect(rec.value.count == 260 && Array(rec.value.prefix(15)) == Array("www.example.org".utf8) && rec.value[15] == 0)
    }

    @Test func removingAndReplacing() throws {
        guard let url = Samples.named("two-page-native.inp") else { return }
        var f = try ComposerTests.load(url)
        let calib = FormattingTests.calibration(f.main)
        try Formatter.setBookmark("mark", on: 10..<20, in: &f.main, calibration: calib)
        // A hyperlink over a bookmark replaces it (InPage keeps one or the other).
        try Formatter.setHyperlink("https://x.org", on: 10..<20, in: &f.main, calibration: calib)
        var r = PageRenderer(file: f)
        #expect(r.bookmarks.isEmpty && r.hyperlinks.count == 1)
        try Formatter.setHyperlink(nil, on: 10..<20, in: &f.main, calibration: calib)
        r = PageRenderer(file: f)
        #expect(r.hyperlinks.isEmpty)
        #expect(r.runs.first { $0.range.contains(15) }?.char.link == nil)
        // Urdu bookmark names fit the Arabic code page.
        #expect(LinkText.fits("پہلا باب") && LinkText.decode(LinkText.record(0x7F47, "پہلا باب")) == "پہلا باب")
    }
}
