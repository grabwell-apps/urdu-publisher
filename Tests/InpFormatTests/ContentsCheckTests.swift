import Foundation
import Testing
@testable import Composer
@testable import InpFormat

/// Check for Table of Contents.
@Suite struct ContentsCheckTests {
    @Test(arguments: Samples.all)
    func samplesScan(_ url: URL) throws {
        guard let f = try? ComposerTests.load(url), f.main.isUnicodeText else { return }
        let r = ContentsCheck.scan(f.main)
        print("contents: \(url.lastPathComponent) entries \(r.entries.count) generated \(r.generated)")
        #expect(r.entries.allSatisfy { !$0.contains("\r") })
    }

    @Test func markedParagraphsAreFound() throws {
        guard let url = Samples.named("two-page-native.inp") else { return }
        var main = try ComposerTests.load(url).main
        #expect(ContentsCheck.scan(main).entries.isEmpty)
        // Mark the first paragraph as a contents entry, as Paragraph › Add to Table of Contents would.
        let units = main.textUnits
        // The first paragraph with letters in it.
        var start = 0
        while start < units.count, units[start] < 0x0600 { start += 1 }
        while start > 0, units[start - 1] != 0x0D { start -= 1 }
        let end = units[start...].firstIndex(of: 0x0D) ?? units.count
        let first = String(decoding: units[start..<end].filter { $0 >= 0x20 }, as: UTF16.self)
            .trimmingCharacters(in: .whitespaces)
        var change = ParaChange()
        change.contentsEntry = true
        try Formatter.apply(change, to: start..<end, in: &main, calibration: FormattingTests.calibration(main))
        let r = ContentsCheck.scan(main)
        #expect(!first.isEmpty && r.entries == [first])
    }
}
