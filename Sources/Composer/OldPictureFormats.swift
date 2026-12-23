import CoreGraphics
import Foundation
import ImageIO

/// Picture formats InPage imports that macOS doesn't read, read by our own code from their public descriptions:
/// ZSoft PCX and its multi-page DCX wrapper, the preview inside an EPS file (TIFF or Windows metafile, in the
/// DOS EPS header), Illustrator files saved with PDF content, and Kodak Photo CD's base image.
public enum OldPictureFormats {
    public enum Result {
        case image(CGImage, dpi: Double)
        case metafile([UInt8])
        /// An EPS or Illustrator file with nothing to show (InPage: "EPSF Picture file %s does not have a
        /// associated preview.").
        case noPreview
    }

    /// The picture in `b`, or nil when it isn't one of these formats.
    public static func read(_ b: [UInt8]) -> Result? {
        if b.count > 128, b[0] == 0x0A, b[2] == 1 { return pcx(b, from: 0).map { .image($0.0, dpi: $0.1) } }
        if b.count > 8, u32(b, 0) == 0x3ADE_68B1 {
            let first = Int(u32(b, 4))
            guard first > 0, first < b.count else { return nil }
            return pcx(b, from: first).map { .image($0.0, dpi: $0.1) }
        }
        if b.count > 30, b.starts(with: [0xC5, 0xD0, 0xD3, 0xC6]) { return dosEPS(b) }
        if b.starts(with: Array("%!PS".utf8)) { return .noPreview }
        if b.starts(with: Array("%PDF".utf8)) { return pdf(b) }
        if b.count > 0x30000 + 2304 * 256, Array(b[0x800..<0x807]) == Array("PCD_IPI".utf8) { return photoCD(b) }
        return nil
    }

    static func u16(_ b: [UInt8], _ i: Int) -> Int { Int(b[i]) | Int(b[i + 1]) << 8 }
    static func u32(_ b: [UInt8], _ i: Int) -> UInt32 { UInt32(b[i]) | UInt32(b[i + 1]) << 8 | UInt32(b[i + 2]) << 16 | UInt32(b[i + 3]) << 24 }

    /// RGBA pixels (top row first) as an image.
    static func image(_ px: [UInt8], width w: Int, height h: Int) -> CGImage? {
        guard w > 0, h > 0, px.count == w * h * 4, let provider = CGDataProvider(data: Data(px) as CFData) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                       space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    // MARK: PCX

    /// A PCX picture starting at `at`: 1-bit black and white, 16 colours in 4 planes, 256 colours with the palette
    /// at the end, or 24-bit in 3 planes; run-length packed.
    static func pcx(_ b: [UInt8], from at: Int) -> (CGImage, Double)? {
        guard at + 128 < b.count, b[at] == 0x0A else { return nil }
        let bits = Int(b[at + 3])
        let w = u16(b, at + 8) - u16(b, at + 4) + 1, h = u16(b, at + 10) - u16(b, at + 6) + 1
        let planes = Int(b[at + 65]), perLine = u16(b, at + 66)
        let dpi = Double(u16(b, at + 12))
        guard w > 0, h > 0, w * h < 100_000_000, planes >= 1, planes <= 4, perLine > 0 else { return nil }
        let scan = perLine * planes
        var data = [UInt8](repeating: 0, count: scan * h)
        var i = at + 128, o = 0
        while o < data.count && i < b.count {
            let c = b[i]; i += 1
            if c >= 0xC0 {
                guard i < b.count else { break }
                let n = Int(c & 0x3F), v = b[i]; i += 1
                for _ in 0..<n where o < data.count { data[o] = v; o += 1 }
            } else { data[o] = c; o += 1 }
        }
        var palette: [(UInt8, UInt8, UInt8)] = (0..<16).map { k in (b[at + 16 + 3 * k], b[at + 17 + 3 * k], b[at + 18 + 3 * k]) }
        if bits == 8 && planes == 1 {
            let p = b.count - 769
            guard p > at, b[p] == 0x0C else { return nil }
            palette = (0..<256).map { k in (b[p + 1 + 3 * k], b[p + 2 + 3 * k], b[p + 3 + 3 * k]) }
        }
        var px = [UInt8](repeating: 255, count: w * h * 4)
        for y in 0..<h {
            let row = y * scan
            for x in 0..<w {
                var rgb: (UInt8, UInt8, UInt8)
                switch (bits, planes) {
                case (8, 3): rgb = (data[row + x], data[row + perLine + x], data[row + 2 * perLine + x])
                case (8, 1): rgb = palette[Int(data[row + x])]
                case (1, 1): rgb = (data[row + x / 8] >> (7 - x % 8)) & 1 == 1 ? (255, 255, 255) : (0, 0, 0)
                case (1, _):
                    var k = 0
                    for p in 0..<planes { k |= Int((data[row + p * perLine + x / 8] >> (7 - x % 8)) & 1) << p }
                    rgb = palette[k]
                case (4, 1): rgb = palette[Int(data[row + x / 2] >> (x % 2 == 0 ? 4 : 0)) & 0xF]
                default: return nil
                }
                let d = (y * w + x) * 4
                px[d] = rgb.0; px[d + 1] = rgb.1; px[d + 2] = rgb.2
            }
        }
        return image(px, width: w, height: h).map { ($0, dpi > 0 ? dpi : 96) }
    }

    // MARK: EPS and Illustrator

    /// A DOS EPS file: a 30-byte header giving where the PostScript, a Windows metafile preview and a TIFF preview
    /// are. The preview is what's shown, as InPage does for EPS.
    static func dosEPS(_ b: [UInt8]) -> Result {
        let wmf = (Int(u32(b, 12)), Int(u32(b, 16))), tiff = (Int(u32(b, 20)), Int(u32(b, 24)))
        if tiff.1 > 0, tiff.0 + tiff.1 <= b.count,
           let src = CGImageSourceCreateWithData(Data(b[tiff.0..<(tiff.0 + tiff.1)]) as CFData, nil),
           let img = CGImageSourceCreateImageAtIndex(src, 0, nil) {
            let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] ?? [:]
            return .image(img, dpi: (props[kCGImagePropertyDPIWidth] as? Double).flatMap { $0 > 0 ? $0 : nil } ?? 72)
        }
        if wmf.1 > 0, wmf.0 + wmf.1 <= b.count { return .metafile(Array(b[wmf.0..<(wmf.0 + wmf.1)])) }
        return .noPreview
    }

    /// An Illustrator file saved with PDF content (or a PDF): its first page, at twice its size for sharpness.
    static func pdf(_ b: [UInt8]) -> Result? {
        guard let provider = CGDataProvider(data: Data(b) as CFData), let doc = CGPDFDocument(provider),
              let page = doc.page(at: 1) else { return nil }
        let box = page.getBoxRect(.cropBox)
        let w = Int((box.width * 2).rounded()), h = Int((box.height * 2).rounded())
        guard w > 0, h > 0, w * h < 100_000_000,
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.scaleBy(x: 2, y: 2)
        ctx.translateBy(x: -box.minX, y: -box.minY)
        ctx.drawPDFPage(page)
        return ctx.makeImage().map { .image($0, dpi: 144) }
    }

    // MARK: Photo CD

    /// A Photo CD image's base resolution, 768 × 512: two rows of brightness, then one row each of the two colour
    /// values at half width, for every pair of rows; turned as the file's orientation says.
    static func photoCD(_ b: [UInt8]) -> Result? {
        let w = 768, h = 512, start = 0x30000
        var px = [UInt8](repeating: 255, count: w * h * 4)
        func clamp(_ v: Double) -> UInt8 { UInt8(max(0, min(255, v.rounded()))) }
        for pair in 0..<(h / 2) {
            let base = start + pair * (w * 2 + w)
            for r in 0..<2 {
                for x in 0..<w {
                    let y = Double(b[base + r * w + x]) * 1.3584
                    let c1 = (Double(b[base + 2 * w + x / 2]) - 156) * 2.2179
                    let c2 = (Double(b[base + 2 * w + w / 2 + x / 2]) - 137) * 1.8215
                    let d = ((pair * 2 + r) * w + x) * 4
                    px[d] = clamp(y + c2); px[d + 1] = clamp(y - 0.194 * c1 - 0.509 * c2); px[d + 2] = clamp(y + c1)
                }
            }
        }
        guard var img = image(px, width: w, height: h) else { return nil }
        // Orientation: the low two bits of byte 0xE02 give quarter turns anticlockwise.
        let turns = Int(b[0xE02] & 3)
        if turns != 0, let t = turned(img, quarters: turns) { img = t }
        return .image(img, dpi: 72)
    }

    static func turned(_ img: CGImage, quarters: Int) -> CGImage? {
        let w = quarters % 2 == 1 ? img.height : img.width, h = quarters % 2 == 1 ? img.width : img.height
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.translateBy(x: CGFloat(w) / 2, y: CGFloat(h) / 2)
        ctx.rotate(by: CGFloat(quarters) * .pi / 2)
        ctx.draw(img, in: CGRect(x: -CGFloat(img.width) / 2, y: -CGFloat(img.height) / 2, width: CGFloat(img.width), height: CGFloat(img.height)))
        return ctx.makeImage()
    }
}
