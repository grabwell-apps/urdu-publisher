import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import Composer
@testable import InpFormat

/// Pictures macOS can't read by itself: Windows metafiles and bare DIBs.
@Suite struct PictureTests {
    static func le16(_ v: Int) -> [UInt8] { [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF)] }
    static func le32(_ v: Int) -> [UInt8] { le16(v & 0xFFFF) + le16((v >> 16) & 0xFFFF) }
    static func record(_ fn: Int, _ words: [Int]) -> [UInt8] {
        le32(3 + words.count) + le16(fn) + words.flatMap { le16($0) }
    }

    /// A metafile with a 100 × 50 window, a red brush and a rectangle over its right half.
    static var redRight: [UInt8] {
        var body: [UInt8] = []
        body += record(0x020B, [0, 0])                      // window origin (y, x)
        body += record(0x020C, [50, 100])                   // window extent (y, x)
        body += record(0x02FC, [0, 0x00FF, 0x0000, 0])     // solid brush, COLORREF 0x000000FF (red)
        body += record(0x012D, [0])                         // select it
        body += record(0x02FA, [5, 0, 0, 0, 0])            // null pen
        body += record(0x012D, [1])
        body += record(0x041B, [50, 100, 0, 50])           // rectangle: bottom, right, top, left
        body += record(0x0000, [])
        let size = (18 + body.count) / 2
        let header = le16(1) + le16(9) + le16(0x0300) + le32(size) + le16(2) + le32(8) + le16(0)
        return header + body
    }

    static func render(_ pic: PictureData, width: Int = 100, height: Int = 50) -> (Int, Int) -> (Int, Int, Int) {
        let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(gray: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.translateBy(x: 0, y: CGFloat(height)); ctx.scaleBy(x: 1, y: -1)
        pic.draw(in: ctx, rect: CGRect(x: 0, y: 0, width: width, height: height))
        let data = Array(UnsafeBufferPointer(start: ctx.data!.assumingMemoryBound(to: UInt8.self), count: width * height * 4))
        // (x, y) with y counted from the top: the bitmap's first row is the top one.
        return { x, y in
            let o = (y * width + x) * 4
            return (Int(data[o]), Int(data[o + 1]), Int(data[o + 2]))
        }
    }

    @Test func metafileRecordsAndBounds() throws {
        let m = try #require(Metafile(Self.redRight))
        #expect(m.records.count == 7)
        #expect(m.logicalBounds == CGRect(x: 0, y: 0, width: 100, height: 50))
    }

    @Test func metafileFillsItsShape() throws {
        guard case .metafile(let m)? = PictureData.read(Self.redRight) else { Issue.record("not read as a metafile"); return }
        let px = Self.render(.metafile(m))
        #expect(px(75, 25) == (255, 0, 0))
        #expect(px(25, 25) == (255, 255, 255))
    }

    @Test func metafileWithoutExtentUsesItsDrawing() throws {
        // No window extent: the drawing's own extent (from the origin) fills the rectangle.
        var body: [UInt8] = []
        body += Self.record(0x02FC, [0, 0x0000, 0x0000, 0])   // black brush
        body += Self.record(0x012D, [0])
        body += Self.record(0x0324, [4, 10, 0, 20, 0, 20, 10, 10, 10])
        body += Self.record(0x0000, [])
        let bytes = Self.le16(1) + Self.le16(9) + Self.le16(0x0300) + Self.le32((18 + body.count) / 2) + Self.le16(1)
            + Self.le32(10) + Self.le16(0) + body
        let m = try #require(Metafile(bytes))
        #expect(m.logicalBounds == CGRect(x: 0, y: 0, width: 20, height: 10))
        let px = Self.render(.metafile(m))
        #expect(px(75, 25) == (0, 0, 0))
        #expect(px(25, 25) == (255, 255, 255))
    }

    @Test func bareDIB() throws {
        // 8 × 2, 1 bit per pixel, two colours (black, white); bottom row black, top row white.
        var b = Self.le32(40) + Self.le32(8) + Self.le32(2) + Self.le16(1) + Self.le16(1) + Self.le32(0)
            + Self.le32(8) + Self.le32(2835) + Self.le32(2835) + Self.le32(2) + Self.le32(0)
        b += [0, 0, 0, 0, 255, 255, 255, 0]
        b += [0x00, 0, 0, 0, 0xFF, 0, 0, 0]
        guard case .image(let img)? = PictureData.read(b) else { Issue.record("not read as an image"); return }
        #expect(img.width == 8 && img.height == 2)
        let px = Self.render(.image(img), width: 8, height: 2)
        #expect(px(3, 0) == (255, 255, 255))
        #expect(px(3, 1) == (0, 0, 0))
    }

    @Test func samplePictures() throws {
        if let url = Samples.named("lite-sample-1.inp") {
            let f = try InpFile(bytes: [UInt8](Data(contentsOf: url)))
            guard case .image(let img)? = PictureData.read(try #require(f.container["PPicts13b44aae1"])) else {
                Issue.record("lite-sample-1's bitmap not read"); return
            }
            #expect(img.width == 1591 && img.height == 546)
        }
        if let url = Samples.named("UMA-Vision-native.inp") {
            let f = try InpFile(bytes: [UInt8](Data(contentsOf: url)))
            // The two that draw something (the nine 190-byte ones only paint a white box).
            for part in f.container.parts where ["PPicts113a17ba7", "PPicts394bfbfed"].contains(part.name) {
                guard case .metafile(let m)? = PictureData.read(part.data) else { Issue.record("\(part.name) not read"); continue }
                let px = Self.render(.metafile(m), width: 60, height: 60)
                var ink = 0
                for y in 0..<60 { for x in 0..<60 where px(x, y) != (255, 255, 255) { ink += 1 } }
                #expect(ink > 20, "\(part.name) drew nothing")
            }
        }
    }
}

/// Where a picture sits in its frame.
@Suite struct PictureGeometryTests {
    @Test func scaledFromTheRightEdgeInRightToLeftDocuments() throws {
        guard let url = Samples.named("two-page-native.inp") else { return }
        let f = try InpFile(bytes: [UInt8](Data(contentsOf: url)))
        // The master logo: a frame of the picture's full size, the picture at 25% in its top right corner.
        let logo = try #require(f.main.placedObjects(group: 1).first { $0.kind == 5 })
        let frame = try #require(logo.frame)
        let b = try #require(logo.pictureBox(rightToLeft: true))
        #expect(abs(b.width - 57.5625) < 0.01 && abs(b.height - 70.875) < 0.01)
        #expect(abs(b.x + b.width - (frame.x + frame.width)) < 0.001 && abs(b.y - frame.y) < 0.001)
        // Left to right, the same offsets run from the left edge.
        let l = try #require(logo.pictureBox(rightToLeft: false))
        #expect(abs(l.x - frame.x) < 0.001)
        // Page 2's picture has no scale or offsets: 100%, right edges together, cropped on the left.
        let other = try #require(f.main.placedObjects(group: 3).first { $0.kind == 5 && $0.records[0x0508] == nil })
        let o = try #require(other.pictureBox(rightToLeft: true)), of = try #require(other.frame)
        #expect(abs(o.width - 196.6955) < 0.01 && o.x < of.x)
        #expect(abs(o.x + o.width - (of.x + of.width)) < 0.001)
    }

    @Test func frameRecords() throws {
        guard let url = Samples.named("lite-sample-1.inp") else { return }
        let f = try InpFile(bytes: [UInt8](Data(contentsOf: url)))
        let pics = f.main.placedObjects(group: 2).filter { $0.kind == 5 }
        let bism = try #require(pics.first { $0.pictureName != nil })
        #expect(bism.frameShape == 1 && bism.pictureSource == 4 && !bism.frameOnly)
        #expect(pics.filter { $0.frameOnly }.count == 2)
    }

    /// White Transparent: white pixels let the background through, others stay.
    @Test func whiteTransparent() throws {
        let rgb = CGColorSpaceCreateDeviceRGB()
        let src = try #require(CGContext(data: nil, width: 2, height: 1, bitsPerComponent: 8, bytesPerRow: 0, space: rgb,
                                         bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        src.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1)); src.fill(CGRect(x: 0, y: 0, width: 1, height: 1))
        src.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1)); src.fill(CGRect(x: 1, y: 0, width: 1, height: 1))
        let pic = PictureData.image(try #require(src.makeImage())).whiteTransparent
        var px = [UInt8](repeating: 0, count: 8)
        let out = try #require(CGContext(data: &px, width: 2, height: 1, bitsPerComponent: 8, bytesPerRow: 8, space: rgb,
                                         bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        out.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1)); out.fill(CGRect(x: 0, y: 0, width: 2, height: 1))
        guard case .image(let img) = pic else { Issue.record("not an image"); return }
        out.draw(img, in: CGRect(x: 0, y: 0, width: 2, height: 1))
        #expect(px[0] > 200 && px[1] < 80 && px[2] < 80)     // white: the red background shows
        #expect(px[4] == 0 && px[5] == 0 && px[6] == 0)       // black stays
    }

    /// Import Picture: a PNG goes in as a bare DIB with its colours and natural size (72 dpi → its pixels in
    /// points); the box names the new part, and both survive a save.
    @Test func importIntoPictureBox() throws {
        guard let url = Samples.named("two-page-native.inp") else { return }
        var f = try InpFile(bytes: [UInt8](try Data(contentsOf: url)))
        let rgb = CGColorSpaceCreateDeviceRGB()
        let ctx = try #require(CGContext(data: nil, width: 4, height: 2, bitsPerComponent: 8, bytesPerRow: 0, space: rgb,
                                         bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: 4, height: 1))  // bottom row red
        ctx.setFillColor(CGColor(red: 0, green: 0, blue: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 1, width: 4, height: 1))  // top row blue
        let png = NSMutableData()
        let dest = try #require(CGImageDestinationCreateWithData(png, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(dest, try #require(ctx.makeImage()),
                                   [kCGImagePropertyDPIWidth: 72, kCGImagePropertyDPIHeight: 72] as CFDictionary)
        #expect(CGImageDestinationFinalize(dest))
        let prepared = try #require(PictureFiles.prepare(png as Data))
        #expect(!prepared.metafile && prepared.natural == CGSize(width: 4, height: 2))
        #expect(prepared.bytes.count == 40 + 12 * 2)
        // Bottom-up rows of B, G, R: the first row stored is the bottom (red) one.
        #expect(prepared.bytes[40] < 30 && prepared.bytes[42] > 200 && prepared.bytes[52] > 200 && prepared.bytes[54] < 30)
        let added = f.main.addObject(.pictureBox(shape: 0), group: f.main.firstPageGroup, bounds: ObjectBounds(x: 50, y: 50, width: 100, height: 80))
        let box = try #require(added)
        let put = f.putPicture(prepared.bytes, metafile: false, natural: prepared.natural, path: "/tmp/x.png", into: box)
        let name = try #require(put)
        let again = try InpFile(bytes: try f.bytes())
        let o = again.main.placedObjects(group: box.group)[box.index]
        #expect(o.pictureName == "*" + name && !o.frameOnly)
        #expect(o.records[0x0503]?.u32 == 8000 && o.records[0x0504]?.u32 == 4000 && o.records[0x050A]?.u16 == 4)
        #expect(again.container[name] == prepared.bytes)
        let r = PageRenderer(file: again)
        guard case .image(let img) = try #require(r.picture(named: o.pictureName ?? "")) else { Issue.record("no image"); return }
        #expect(img.width == 4 && img.height == 2)
    }

    /// Picture edit: a resized picture box takes its picture with it, within InPage's limits; the file's path
    /// reads back; brightness −100% makes the picture black and 100% white, and contrast −100% grey.
    @Test func pictureEdits() throws {
        guard let url = Samples.named("two-page-native.inp") else { return }
        var f = try InpFile(bytes: [UInt8](try Data(contentsOf: url)))
        let added = f.main.addObject(.pictureBox(shape: 0), group: f.main.firstPageGroup, bounds: ObjectBounds(x: 50, y: 50, width: 100, height: 80))
        let box = try #require(added)
        let img = try #require(Self.grey(0.5))
        let dib = try #require(DIB.make(img, dpi: 72))
        let put = f.putPicture(dib, metafile: false, natural: CGSize(width: 2, height: 2), path: "C:\\pics\\grey.bmp", into: box)
        #expect(put != nil)
        f.main.modifyObjects([box], [0x0501: 20000, 0x0502: -4000])
        f.main.scalePicture(box, by: 2, 0.5)
        var o = f.main.placedObjects(group: box.group)[box.index]
        #expect(o.records[0x0508]?.u16 == 2000 && o.records[0x0509]?.u16 == 500)
        #expect(o.points(0x0501) == 20 && o.points(0x0502) == -1)
        f.main.scalePicture(box, by: 10, 0.01)          // one step is at most 3 times, at least 0.1
        o = f.main.placedObjects(group: box.group)[box.index]
        #expect(o.records[0x0508]?.u16 == 6000 && o.records[0x0509]?.u16 == 50)
        #expect(o.picturePath == "C:\\pics\\grey.bmp")

        let pic = PictureData.image(try #require(Self.grey(0.5)))
        func centre(_ p: PictureData) -> Int {
            guard case .image(let img) = p, let ctx = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return -1 }
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            return Int(ctx.data!.assumingMemoryBound(to: UInt8.self)[0])
        }
        #expect(centre(pic.adjusted(brightness: -1, contrast: 0)) < 3)
        #expect(centre(pic.adjusted(brightness: 1, contrast: 0)) > 252)
        #expect(abs(centre(pic.adjusted(brightness: 0, contrast: -1)) - 128) < 3)
        #expect(centre(pic.adjusted(brightness: 0.5, contrast: 0)) > centre(pic))
    }

    static func grey(_ g: Double) -> CGImage? {
        let ctx = CGContext(data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        ctx?.setFillColor(CGColor(red: g, green: g, blue: g, alpha: 1))
        ctx?.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
        return ctx?.makeImage()
    }
}
