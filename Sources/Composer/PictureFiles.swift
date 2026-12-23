import CoreGraphics
import Foundation
import ImageIO

/// Picture files for Import Picture and Place: what goes into the document's picture part and the picture's
/// natural size. JPEGs and Windows metafiles are kept as they are (both seen in InPage files); other formats
/// become a bare 24-bit DIB, the bitmap form seen in lite-sample-1 (our choice: InPage's own handling of PNG,
/// GIF and TIFF parts isn't known).
public enum PictureFiles {
    public struct Prepared {
        public var bytes: [UInt8]
        public var metafile: Bool
        /// Size at 100%, points: pixels × 72 ÷ dpi (96 dpi when the file gives none, as InPage takes for JPEGs).
        public var natural: CGSize
    }

    /// Why a file couldn't be prepared: an EPS or Illustrator file without a preview, or anything else.
    public static func hasNoPreview(_ data: Data) -> Bool {
        if case .noPreview? = OldPictureFormats.read([UInt8](data.prefix(64))) { return true }
        if case .noPreview? = OldPictureFormats.read([UInt8](data)) { return true }
        return false
    }

    public static func prepare(_ data: Data) -> Prepared? {
        let bytes = [UInt8](data)
        if Metafile.isMetafile(bytes), let m = Metafile(bytes) {
            var size = CGSize(width: 144, height: 144)
            if let p = m.placeable, p.unitsPerInch > 0 {
                size = CGSize(width: abs(p.bounds.width) * 72 / p.unitsPerInch, height: abs(p.bounds.height) * 72 / p.unitsPerInch)
                // InPage keeps metafiles without the 22-byte placeable header (all samples); a file that sets its
                // own window extent draws the same without it.
                if bytes.count > 22, bytes.starts(with: [0xD7, 0xCD, 0xC6, 0x9A]), m.records.contains(where: { $0.function == 0x020C }) {
                    return Prepared(bytes: Array(bytes[22...]), metafile: true, natural: size)
                }
            }
            return Prepared(bytes: bytes, metafile: true, natural: size)
        }
        // PCX, DCX, EPS and Illustrator previews, Photo CD: our own readers.
        if let old = OldPictureFormats.read(bytes) {
            switch old {
            case .metafile(let m): return Metafile.isMetafile(m) ? prepare(Data(m)) : nil
            case .noPreview: return nil
            case .image(let img, let dpi):
                let natural = CGSize(width: Double(img.width) * 72 / dpi, height: Double(img.height) * 72 / dpi)
                return DIB.make(img, dpi: dpi).map { Prepared(bytes: $0, metafile: false, natural: natural) }
            }
        }
        guard let src = CGImageSourceCreateWithData(data as CFData, nil),
              let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] ?? [:]
        let dpiX = (props[kCGImagePropertyDPIWidth] as? Double).flatMap { $0 > 0 ? $0 : nil } ?? 96
        let dpiY = (props[kCGImagePropertyDPIHeight] as? Double).flatMap { $0 > 0 ? $0 : nil } ?? dpiX
        let natural = CGSize(width: Double(img.width) * 72 / dpiX, height: Double(img.height) * 72 / dpiY)
        if bytes.starts(with: [0xFF, 0xD8]) { return Prepared(bytes: bytes, metafile: false, natural: natural) }
        guard let dib = DIB.make(img, dpi: dpiX) else { return nil }
        return Prepared(bytes: dib, metafile: false, natural: natural)
    }
}

extension DIB {
    /// A bare 24-bit DIB (40-byte header, bottom-up rows padded to 4 bytes), the picture drawn over white.
    static func make(_ img: CGImage, dpi: Double) -> [UInt8]? {
        let w = img.width, h = img.height
        guard w > 0, h > 0, w * h < 100_000_000,
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
              let px = ctx.data else { return nil }
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        let src = px.bindMemory(to: UInt8.self, capacity: w * h * 4)
        let row = (w * 3 + 3) & ~3
        var out = [UInt8](repeating: 0, count: 40 + row * h)
        func put32(_ v: Int, _ at: Int) { for k in 0..<4 { out[at + k] = UInt8((v >> (8 * k)) & 0xFF) } }
        put32(40, 0); put32(w, 4); put32(h, 8)
        out[12] = 1; out[14] = 24
        put32(row * h, 20)
        let ppm = Int((dpi / 0.0254).rounded())
        put32(ppm, 24); put32(ppm, 28)
        // The context's memory holds the top row first; DIB rows go bottom-up.
        for y in 0..<h {
            let s = (h - 1 - y) * w * 4, d = 40 + y * row
            for x in 0..<w {
                out[d + x * 3] = src[s + x * 4 + 2]
                out[d + x * 3 + 1] = src[s + x * 4 + 1]
                out[d + x * 3 + 2] = src[s + x * 4]
            }
        }
        return out
    }
}
