import CoreGraphics
import Foundation
import PDFKit
import Testing
@testable import Composer
@testable import InpFormat

/// Print and export options: text as curves, a searchable text layer, picked objects alone.
@Suite struct OutputOptionsTests {
    func pdf(_ r: PageRenderer, _ o: OutputOptions) -> PDFDocument? {
        let data = NSMutableData()
        var box = CGRect(origin: .zero, size: r.pageSize)
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let ctx = CGContext(consumer: consumer, mediaBox: &box, nil) else { return nil }
        ctx.beginPDFPage(nil)
        ctx.translateBy(x: 0, y: r.pageSize.height)
        ctx.scaleBy(x: 1, y: -1)
        r.draw(pageIndex: 0, in: ctx, showGuides: false, output: true, options: o)
        ctx.endPDFPage()
        ctx.closePDF()
        return PDFDocument(data: data as Data)
    }

    @Test func curvesAndSearchableText() throws {
        guard let url = Samples.named("two-page-native.inp") else { return }
        let r = PageRenderer(file: try ComposerTests.load(url))
        let plain = try #require(pdf(r, OutputOptions()))
        let curves = try #require(pdf(r, OutputOptions(textAsCurves: true)))
        let searchable = try #require(pdf(r, OutputOptions(textAsCurves: true, searchableText: true)))
        #expect((plain.string ?? "").count > 100)
        #expect((curves.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        // The invisible layer holds the page's words as typed.
        let text = searchable.string ?? ""
        let words = String(decoding: r.units.prefix(400), as: UTF16.self)
            .split { !$0.isLetter }.map(String.init).filter { $0.count > 3 }
        #expect(!words.isEmpty)
        #expect(words.prefix(10).filter { text.contains($0) }.count >= 5)
    }

    @Test func onlyPickedObjects() throws {
        guard let url = Samples.named("two-page-native.inp") else { return }
        let r = PageRenderer(file: try ComposerTests.load(url))
        var o = OutputOptions()
        o.onlyObjects = []
        let none = try #require(pdf(r, o))
        #expect((none.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }
}
