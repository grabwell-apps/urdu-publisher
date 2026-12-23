import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import Composer

/// The picture formats macOS doesn't read: files made here in each format come back as the picture drawn.
struct PictureFormatTests {
    /// A PCX header for a w × h picture.
    static func pcxHeader(w: Int, h: Int, bits: UInt8, planes: UInt8, perLine: Int, dpi: Int = 300) -> [UInt8] {
        var b = [UInt8](repeating: 0, count: 128)
        b[0] = 0x0A; b[1] = 5; b[2] = 1; b[3] = bits
        func put16(_ v: Int, _ at: Int) { b[at] = UInt8(v & 0xFF); b[at + 1] = UInt8(v >> 8) }
        put16(0, 4); put16(0, 6); put16(w - 1, 8); put16(h - 1, 10); put16(dpi, 12); put16(dpi, 14)
        b[65] = planes; put16(perLine, 66)
        return b
    }

    /// The colour of one pixel of a prepared DIB (bottom-up rows of 3 bytes, B G R).
    static func pixel(_ dib: [UInt8], x: Int, y: Int) -> (r: Int, g: Int, b: Int) {
        let w = Int(dib[4]) | Int(dib[5]) << 8, h = Int(dib[8]) | Int(dib[9]) << 8
        let row = (w * 3 + 3) & ~3, at = 40 + (h - 1 - y) * row + x * 3
        return (Int(dib[at + 2]), Int(dib[at + 1]), Int(dib[at]))
    }

    @Test func pcxAndDcx() throws {
        // 256 colours: 4 × 2, run-length packed (a run of 4 of colour 1, then 4 single bytes of colour 2).
        var b = Self.pcxHeader(w: 4, h: 2, bits: 8, planes: 1, perLine: 4)
        b += [0xC4, 1, 0xC1, 2, 0xC1, 2, 0xC1, 2, 0xC1, 2]
        var pal = [UInt8](repeating: 0, count: 768)
        pal[3] = 255; pal[4] = 0; pal[5] = 0          // colour 1 red
        pal[6] = 0; pal[7] = 0; pal[8] = 255          // colour 2 blue
        b += [0x0C] + pal
        let p = try #require(PictureFiles.prepare(Data(b)))
        #expect(!p.metafile && abs(p.natural.width - 4 * 72.0 / 300) < 0.01)
        #expect(Self.pixel(p.bytes, x: 0, y: 0) == (255, 0, 0) && Self.pixel(p.bytes, x: 3, y: 1) == (0, 0, 255))
        // 24-bit in three planes.
        var t = Self.pcxHeader(w: 2, h: 1, bits: 8, planes: 3, perLine: 2)
        t += [10, 20, 30, 40, 50, 60]
        let q = try #require(PictureFiles.prepare(Data(t)))
        #expect(Self.pixel(q.bytes, x: 0, y: 0) == (10, 30, 50) && Self.pixel(q.bytes, x: 1, y: 0) == (20, 40, 60))
        // 1-bit black and white.
        var m = Self.pcxHeader(w: 8, h: 1, bits: 1, planes: 1, perLine: 2)
        m += [0b1010_0000, 0]
        let r = try #require(PictureFiles.prepare(Data(m)))
        #expect(Self.pixel(r.bytes, x: 0, y: 0) == (255, 255, 255) && Self.pixel(r.bytes, x: 1, y: 0) == (0, 0, 0))
        // DCX: a page list pointing at the PCX.
        var d: [UInt8] = [0xB1, 0x68, 0xDE, 0x3A, 12, 0, 0, 0, 0, 0, 0, 0]
        d += t
        let s = try #require(PictureFiles.prepare(Data(d)))
        #expect(Self.pixel(s.bytes, x: 1, y: 0) == (20, 40, 60))
    }

    /// A 2 × 2 green TIFF.
    static func tiff() throws -> [UInt8] {
        let ctx = try #require(CGContext(data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 8,
                                         space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        ctx.setFillColor(CGColor(red: 0, green: 1, blue: 0, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
        let img = try #require(ctx.makeImage())
        let out = NSMutableData()
        let dest = try #require(CGImageDestinationCreateWithData(out, UTType.tiff.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, img, nil)
        #expect(CGImageDestinationFinalize(dest))
        return [UInt8](out as Data)
    }

    @Test func epsPreviews() throws {
        let ps = Array("%!PS-Adobe-3.0 EPSF-3.0\n%%BoundingBox: 0 0 2 2\n".utf8)
        let tiff = try Self.tiff()
        var h = [UInt8](repeating: 0, count: 30)
        h[0] = 0xC5; h[1] = 0xD0; h[2] = 0xD3; h[3] = 0xC6
        func put32(_ v: Int, _ at: Int) { for k in 0..<4 { h[at + k] = UInt8((v >> (8 * k)) & 0xFF) } }
        put32(30, 4); put32(ps.count, 8); put32(30 + ps.count, 20); put32(tiff.count, 24)
        h[28] = 0xFF; h[29] = 0xFF
        let p = try #require(PictureFiles.prepare(Data(h + ps + tiff)))
        let g = Self.pixel(p.bytes, x: 1, y: 1)          // colour-managed: clearly green
        #expect(g.g > 200 && g.r < 80 && g.b < 80)
        // Plain PostScript has nothing to show.
        #expect(PictureFiles.prepare(Data(ps)) == nil && PictureFiles.hasNoPreview(Data(ps)))
        #expect(!PictureFiles.hasNoPreview(Data(tiff)))
    }

    @Test func illustratorAsPDF() throws {
        let out = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 50, height: 20)
        let consumer = try #require(CGDataConsumer(data: out))
        let ctx = try #require(CGContext(consumer: consumer, mediaBox: &box, nil))
        ctx.beginPDFPage(nil)
        ctx.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1)); ctx.fill(box)
        ctx.endPDFPage(); ctx.closePDF()
        let p = try #require(PictureFiles.prepare(out as Data))
        #expect(abs(p.natural.width - 50) < 0.01 && abs(p.natural.height - 20) < 0.01)
        let r = Self.pixel(p.bytes, x: 10, y: 10)        // colour-managed: clearly red
        #expect(r.r > 200 && r.g < 80 && r.b < 80)
    }

    @Test func photoCDBase() throws {
        var b = [UInt8](repeating: 0, count: 0x30000 + 2304 * 256 + 16)
        for (k, c) in "PCD_IPI".utf8.enumerated() { b[0x800 + k] = c }
        // Mid grey: brightness 94 (× 1.3584 ≈ 128), colour values at their neutral 156 and 137.
        for pair in 0..<256 {
            let base = 0x30000 + pair * 2304
            for x in 0..<1536 { b[base + x] = 94 }
            for x in 0..<384 { b[base + 1536 + x] = 156; b[base + 1920 + x] = 137 }
        }
        let p = try #require(PictureFiles.prepare(Data(b)))
        #expect(abs(p.natural.width - 768) < 0.01 && abs(p.natural.height - 512) < 0.01)
        let px = Self.pixel(p.bytes, x: 100, y: 100)
        #expect(abs(px.r - 128) <= 1 && px.r == px.g && px.g == px.b)
    }
}
