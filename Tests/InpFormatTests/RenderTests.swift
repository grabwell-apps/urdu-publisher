import Composer
import CoreGraphics
import Foundation
import ImageIO
import InpFormat
import Testing
import UniformTypeIdentifiers

@Suite struct RenderTests {
    /// Renders every page of every Unicode sample; with RENDER_DIR set, also writes PNGs there for a look.
    @Test(arguments: LayoutTests.unicodeSamples)
    func rendersPages(_ url: URL) throws {
        try render(try InpFile(contentsOf: url), name: url.deletingPathExtension().lastPathComponent)
    }

    /// The same pages with every story re-composed by our composer instead of InPage's stored lines.
    @Test(arguments: LayoutTests.unicodeSamples)
    func rendersRecomposedPages(_ url: URL) throws {
        var f = try InpFile(contentsOf: url)
        let resolver = FormatResolver(f.main)
        let m = TextMeasurer(f.main, resolver)
        let calib = Calibration.learn(main: f.main, measurer: m)
        for story in f.main.storyIndexes.reversed() where !story.textRange.isEmpty {
            StoryComposer().recompose(&f.main, story: story, from: story.textRange.lowerBound,
                                      to: story.textRange.upperBound, calibration: calib)
        }
        try render(f, name: "recomposed-" + url.deletingPathExtension().lastPathComponent)
    }

    func render(_ f: InpFile, name: String) throws {
        let r = PageRenderer(file: f)
        #expect(!r.pages.isEmpty)
        let outDir = ProcessInfo.processInfo.environment["RENDER_DIR"].map { URL(fileURLWithPath: $0) }
        for i in r.pages.indices {
            let scale = 1.5
            let w = Int(r.pageSize.width * scale), h = Int(r.pageSize.height * scale)
            let ctx = try #require(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            ctx.translateBy(x: 0, y: CGFloat(h))
            ctx.scaleBy(x: scale, y: -scale)
            r.draw(pageIndex: i, in: ctx)
            let img = try #require(ctx.makeImage())
            if let outDir {
                try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
                let dest = outDir.appendingPathComponent("\(name)-p\(i + 1).png")
                let d = try #require(CGImageDestinationCreateWithURL(dest as CFURL, UTType.png.identifier as CFString, 1, nil))
                CGImageDestinationAddImage(d, img, nil)
                #expect(CGImageDestinationFinalize(d))
            }
        }
    }
}
