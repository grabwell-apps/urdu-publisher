import CoreGraphics
import Foundation
import Testing
@testable import Composer
@testable import InpFormat

/// Our Islamic clip art: every design becomes a valid metafile that our player reads back, sized as the
/// design, and stored without the placeable header as InPage keeps metafiles.
@Suite struct ClipArtTests {
    @Test func everyDesignMakesAMetafile() throws {
        #expect(ClipArt.items.count >= 20)
        for item in ClipArt.items {
            let shapes = item.shapes
            #expect(!shapes.isEmpty, "\(item.id) has no shapes")
            let all = shapes.flatMap(\.polygons).flatMap { $0 }
            // Inside its box (a little slack for rounding) and within 16-bit metafile units.
            #expect(all.allSatisfy { $0.x >= -1 && $0.y >= -1 && $0.x <= item.size.width + 1 && $0.y <= item.size.height + 1 },
                    "\(item.id) leaves its box")
            #expect(item.size.width * ClipArt.unitsPerPoint < 32767 && item.size.height * ClipArt.unitsPerPoint < 32767)
            let wmf = ClipArt.metafile(item, rgb: (0, 104, 71))
            #expect(Array(wmf.prefix(6)) == [1, 0, 9, 0, 0, 3])
            let m = try #require(Metafile(wmf), "\(item.id) doesn't read back")
            #expect(m.records.contains { $0.function == 0x0538 })
            #expect(m.records.last?.function == 0x01F0)   // read through to the end record
            // Header size in words matches the bytes.
            #expect(Int(wmf.u32(at: 6)) * 2 == wmf.count)
        }
    }

    @Test func placeableFileComesInAtItsSize() throws {
        let item = try #require(ClipArt.items.first { $0.id == "cartouche" })
        let file = ClipArt.placeableMetafile(item, rgb: (0, 0, 0))
        let p = try #require(PictureFiles.prepare(Data(file)))
        #expect(p.metafile)
        #expect(abs(p.natural.width - 360) < 0.1 && abs(p.natural.height - 96) < 0.1)
        // Stored as InPage stores metafiles: from the standard header on.
        #expect(Array(p.bytes.prefix(4)) == [1, 0, 9, 0] && p.bytes.count == file.count - 22)
        // Drawn: the frame's left edge is filled, its middle empty.
        let ctx = try #require(CGContext(data: nil, width: 360, height: 96, bitsPerComponent: 8, bytesPerRow: 360 * 4,
                                         space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(CGColor(gray: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: 360, height: 96))
        ctx.translateBy(x: 0, y: 96); ctx.scaleBy(x: 1, y: -1)
        try #require(PictureData.read(p.bytes)).draw(in: ctx, rect: CGRect(x: 0, y: 0, width: 360, height: 96))
        let px = try #require(ctx.data).assumingMemoryBound(to: UInt8.self)
        func dark(_ x: Int, _ y: Int) -> Bool { px[(y * 360 + x) * 4] < 128 }
        #expect(dark(180, 4) && !dark(180, 48))
    }
}
