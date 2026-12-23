import Foundation
import Testing
@testable import InpFormat

@Suite struct LayoutTests {
    static var unicodeSamples: [URL] {
        Samples.all.filter { (try? InpFile(contentsOf: $0))?.main.isUnicodeText == true }
    }

    @Test(arguments: unicodeSamples)
    func storedLinesCoverTheWholeText(_ url: URL) throws {
        let f = try InpFile(contentsOf: url)
        let stories = f.main.storedStories
        let units = f.main.textUnits.count
        #expect(!stories.isEmpty)
        #expect(stories.last?.textRange.upperBound == units, "\(url.lastPathComponent)")
        // Stories follow one another without gaps.
        for (a, b) in zip(stories, stories.dropFirst()) { #expect(a.textRange.upperBound == b.textRange.lowerBound) }
        for s in stories {
            for fr in s.frames {
                let sum = fr.lines.reduce(0.0) { $0 + $1.height }
                #expect(sum >= fr.used - 0.01, "\(url.lastPathComponent) frame g\(fr.group) o\(fr.object) c\(fr.column)")
            }
        }
    }

    @Test(.enabled(if: Samples.present)) func twoPageSampleLayout() throws {
        let url = try #require(Samples.named("two-page-native.inp"))
        let m = try InpFile(contentsOf: url).main
        let setup = m.pageSetup
        #expect(abs(setup.width - 595.28) < 0.01)
        #expect(setup.columns == 2)
        #expect(abs(setup.gutter - 12) < 0.01)
        #expect(m.pages.count == 2)
        let stories = m.storedStories
        #expect(stories.count == 2)                 // the master page's text box, then the body story
        let body = stories[1]
        #expect(body.frames.map(\.group) == [2, 2, 3, 3])
        #expect(body.frames.map(\.column) == [0, 1, 0, 1])
        #expect(abs(body.frames[0].width - 255.64) < 0.01)
        let text = String(decoding: m.textUnits, as: UTF16.self)
        #expect(text.contains("اردو اشاعت کی آزمائش"))
        let picture = m.pages[0].objects.first { $0.kind == 5 }
        #expect(picture?.pictureName?.hasPrefix("*PPicts") == true)
    }

    @Test(.enabled(if: Samples.present)) func legacyTextDecodes() throws {
        let url = try #require(Samples.named("old-inpage.inp"))
        let m = try InpFile(contentsOf: url).main
        #expect(!m.isUnicodeText)
        let text = String(decoding: m.textUnits, as: UTF16.self)
        #expect(text.unicodeScalars.contains { (0x0600...0x06FF).contains($0.value) })
        #expect(!text.contains("\u{FFFD}"))
    }
}
