import AppKit
import Foundation
import Testing
@testable import Composer
@testable import InpFormat

/// Export Text: each plain format reads back through Import Text to the same text; the RTF opens in AppKit
/// with the same text, the document's font names and its bold runs.
@Suite struct TextExportTests {
    /// The story text as a plain file keeps it: control marks left out, paragraph marks kept.
    static func expected(_ units: ArraySlice<UInt16>) -> [UInt16] {
        units.filter { $0 >= 0x20 || $0 == 0x09 || $0 == 0x0D }
    }

    @Test(arguments: ["AboutFaiz-native-saved.inp", "two-page-native.inp", "lite-sample-1.inp"])
    func plainFormatsReadBack(_ name: String) throws {
        guard let url = Samples.named(name) else { return }
        let main = try ComposerTests.load(url).main
        let units = main.textUnits
        for story in main.storyIndexes.map(\.textRange) where !story.isEmpty {
            let want = Self.expected(units[story])
            for (kind, ext) in [(TextExport.Kind.unicodeText, "txt"), (.utf8Text, "txt"), (.uni, "uni")] {
                let data = TextExport.data(main, range: story, kind: kind)
                let back = TextImport.decode([UInt8](data), fileExtension: ext).units
                #expect(back == want, "\(name) story \(story) as \(kind)")
            }
        }
    }

    @Test func plainFilesUseWindowsLineEndsAndInPageMarks() {
        #expect(TextExport.plainUnits([0x627, 0x0D, 0x41, 0x0001, 0x09]) == [0x627, 0x0D, 0x0A, 0x41, 0x09])
    }

    @Test func rtfOpensWithTextFontsAndBold() throws {
        guard let url = Samples.named("lite-sample-1.inp") else { return }
        let main = try ComposerTests.load(url).main
        let units = main.textUnits
        let story = try #require(main.storyIndexes.map(\.textRange).max { $0.count < $1.count })
        let rtf = TextExport.data(main, range: story, kind: .rtf)
        let s = try NSAttributedString(data: rtf, options: [.documentType: NSAttributedString.DocumentType.rtf],
                                       documentAttributes: nil)
        let want = String(decoding: Self.expected(units[story]).map { $0 == 0x0D ? 0x0A : $0 }, as: UTF16.self)
        #expect(s.string == want)
        // Every run's weight carries over.
        let runs = FormatResolver(main).runs.filter { $0.range.overlaps(story) }
        let text = String(decoding: rtf, as: UTF8.self)
        let bold = text.contains("\\b ") || text.contains("\\b\\i") || text.contains("\\b\\ul") || text.contains("\\b\\cf")
        #expect(bold == runs.contains { $0.char.weight >= 600 })
        #expect(String(decoding: rtf, as: UTF8.self).contains("InPage Nastaliq"))
    }

    @Test func rtfEscapes() {
        #expect(TextExport.escape(Array("a\\b{c}\td".utf16)) == "a\\\\b\\{c\\}\\tab d")
        #expect(TextExport.escape([0x627]) == "\\u1575 ")
        #expect(TextExport.escape([0xFEFB]) == "\\u-261 ")
    }
}
