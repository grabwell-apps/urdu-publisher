import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// File › Save as Box File: OCR training data. For each page, a picture of the page and a box file listing every
/// word (or, at character level, every character) with its box, one per line as "symbol left bottom right top
/// page" in the picture's pixels counted from its bottom-left corner — the layout InPage writes, which is
/// Tesseract's box format. Boxes start from where the text was laid out and are then shrunk to the ink drawn.
public enum BoxFile {
    public static let dpi = 300.0

    /// A page drawn in 8-bit grey at `dpi`, with its pixels kept for measuring ink.
    public struct PagePicture {
        public let width: Int, height: Int
        public let pixels: [UInt8]
        public let image: CGImage
    }

    public static func picture(_ r: PageRenderer, page: Int) -> PagePicture? {
        let scale = dpi / 72
        let w = Int((r.pageSize.width * scale).rounded()), h = Int((r.pageSize.height * scale).rounded())
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
        else { return nil }
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: scale, y: -scale)
        r.draw(pageIndex: page, in: ctx, showGuides: false, output: true)
        guard let data = ctx.data, let image = ctx.makeImage() else { return nil }
        let pixels = [UInt8](UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self), count: w * h))
        return PagePicture(width: w, height: h, pixels: pixels, image: image)
    }

    /// TIFF (LZW) bytes of the page picture.
    public static func tiff(_ p: PagePicture) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.tiff.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, p.image, [
            kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi,
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFCompression: 5],
        ] as CFDictionary)
        return CGImageDestinationFinalize(dest) ? data as Data : nil
    }

    /// The pieces of a line to box: words (runs without spaces), or every character of them.
    static func pieces(_ units: [UInt16], _ range: Range<Int>, characters: Bool) -> [Range<Int>] {
        var out: [Range<Int>] = []
        var i = range.lowerBound
        func isGap(_ u: UInt16) -> Bool { u <= 0x20 || u == 0x00A0 || u == 0x200C || u == 0x200D || u == 0x0640 }
        while i < range.upperBound {
            while i < range.upperBound && isGap(units[i]) { i += 1 }
            var j = i
            while j < range.upperBound && !isGap(units[j]) { j += 1 }
            if j > i {
                if characters {
                    // One box per character as the reader sees it (marks stay with their letter).
                    let s = String(decoding: units[i..<j], as: UTF16.self)
                    var k = i
                    for ch in s { let n = ch.utf16.count; out.append(k..<k + n); k += n }
                } else {
                    out.append(i..<j)
                }
            }
            i = j
        }
        return out
    }

    /// The box lines for one page.
    public static func lines(_ r: PageRenderer, page: Int, picture p: PagePicture, characters: Bool,
                             pageField: Int = 0) -> [String] {
        let scale = dpi / 72
        var out: [String] = []
        for line in r.textLines where line.page == page {
            let height = line.rect.height
            for piece in pieces(r.units, line.range, characters: characters) {
                let rects = r.selectionRects(piece).filter { $0.page == page }.map(\.rect)
                guard var box = rects.first else { continue }
                for rc in rects.dropFirst() { box = box.union(rc) }
                // Nastaliq rises and falls beyond the line's box: look a little above and below it for ink.
                box = box.insetBy(dx: 0, dy: -height * 0.35)
                guard let ink = inkBounds(p, CGRect(x: box.minX * scale, y: box.minY * scale,
                                                    width: box.width * scale, height: box.height * scale)) else { continue }
                let symbol = String(decoding: r.units[piece], as: UTF16.self)
                // Left, bottom, right, top with y counted up from the bottom edge.
                out.append("\(symbol) \(ink.minX) \(p.height - ink.maxY) \(ink.maxX) \(p.height - ink.minY) \(pageField)")
            }
        }
        return out
    }

    /// The smallest box (pixels, y down, max exclusive) holding the ink inside `rect`; nil when it holds none.
    static func inkBounds(_ p: PagePicture, _ rect: CGRect) -> (minX: Int, minY: Int, maxX: Int, maxY: Int)? {
        let x0 = max(0, Int(rect.minX.rounded(.down))), x1 = min(p.width, Int(rect.maxX.rounded(.up)))
        let y0 = max(0, Int(rect.minY.rounded(.down))), y1 = min(p.height, Int(rect.maxY.rounded(.up)))
        guard x0 < x1, y0 < y1 else { return nil }
        var minX = Int.max, minY = Int.max, maxX = -1, maxY = -1
        for y in y0..<y1 {
            let row = y * p.width
            for x in x0..<x1 where p.pixels[row + x] < 160 {
                if x < minX { minX = x }
                if x > maxX { maxX = x }
                if y < minY { minY = y }
                if y > maxY { maxY = y }
            }
        }
        return maxX < 0 ? nil : (minX, minY, maxX + 1, maxY + 1)
    }
}
