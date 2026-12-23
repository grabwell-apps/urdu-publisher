import CoreGraphics
import CoreText
import Foundation
import ImageIO

/// Pictures stored in InPage files that macOS can't read by itself: Windows metafiles (WMF) and bare
/// device-independent bitmaps (DIB). Our own reader and player, written from Microsoft's public [MS-WMF]
/// specification and the documented BITMAPINFOHEADER layout. Records it doesn't know are skipped.
public enum PictureData {
    case image(CGImage)
    case metafile(Metafile)

    /// Reads a picture part: JPEG, PNG and the other formats ImageIO knows, a bare DIB, or a WMF.
    public static func read(_ bytes: [UInt8]) -> PictureData? {
        if Metafile.isMetafile(bytes), let m = Metafile(bytes) { return .metafile(m) }
        if let img = DIB.image(bytes) { return .image(img) }
        guard let src = CGImageSourceCreateWithData(Data(bytes) as CFData, nil),
              let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        return .image(img)
    }

    /// Draws the picture into `rect` of a context whose y axis points down.
    public func draw(in ctx: CGContext, rect: CGRect) {
        switch self {
        case .image(let img):
            ctx.saveGState()
            ctx.translateBy(x: rect.minX, y: rect.maxY)
            ctx.scaleBy(x: 1, y: -1)
            ctx.draw(img, in: CGRect(origin: .zero, size: rect.size))
            ctx.restoreGState()
        case .metafile(let m):
            m.draw(in: ctx, rect: rect)
        }
    }

    /// The picture with its white (and near-white) pixels left out, for Modify Object › White Transparent.
    /// Metafiles are kept as they are (hypothesis: the switch acts on bitmaps).
    public var whiteTransparent: PictureData {
        guard case .image(let img) = self, img.width > 0, img.height > 0,
              let ctx = CGContext(data: nil, width: img.width, height: img.height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return self }
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: img.width, height: img.height))
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
        guard let flat = ctx.makeImage(), let masked = flat.copy(maskingColorComponents: [248, 255, 248, 255, 248, 255])
        else { return self }
        return .image(masked)
    }
}

extension PictureData {
    /// The picture with the Picture Edit ribbon's brightness and contrast, each −1…1: brightness −1 makes it black
    /// and 1 white (InPage's help); contrast above 0 spreads the tones away from the middle grey, below 0 draws
    /// them towards it (−1: all grey). Our own curve; metafiles are kept as they are (InPage applies both to
    /// bitmaps only).
    public func adjusted(brightness b: Double, contrast k: Double) -> PictureData {
        guard b != 0 || k != 0, case .image(let img) = self, img.width > 0, img.height > 0,
              let ctx = CGContext(data: nil, width: img.width, height: img.height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = ctx.data else { return self }
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
        let factor = k >= 0 ? 1 / max(0.001, 1 - k) : 1 + k
        let table: [UInt8] = (0..<256).map { i in
            var c = Double(i) / 255
            c = b >= 0 ? c + (1 - c) * b : c * (1 + b)
            c = (c - 0.5) * factor + 0.5
            return UInt8(max(0, min(255, (c * 255).rounded())))
        }
        let row = ctx.bytesPerRow, px = data.assumingMemoryBound(to: UInt8.self)
        for y in 0..<img.height {
            for x in 0..<img.width {
                let o = y * row + x * 4
                let a = Double(px[o + 3])
                guard a > 0 else { continue }
                // Premultiplied: adjust the colour itself, then multiply back.
                for c in 0..<3 {
                    let straight = Int((Double(px[o + c]) * 255 / a).rounded())
                    px[o + c] = UInt8((Double(table[min(255, straight)]) * a / 255).rounded())
                }
            }
        }
        return ctx.makeImage().map { .image($0) } ?? self
    }
}

/// A bare DIB: a BITMAPINFOHEADER (or a later, longer header), its colour table and the pixels.
public enum DIB {
    static func le32(_ b: [UInt8], _ o: Int) -> Int {
        Int(Int32(bitPattern: UInt32(b[o]) | UInt32(b[o + 1]) << 8 | UInt32(b[o + 2]) << 16 | UInt32(b[o + 3]) << 24))
    }
    static func le16(_ b: [UInt8], _ o: Int) -> Int { Int(b[o]) | Int(b[o + 1]) << 8 }

    /// Whether `b` starts with a bitmap info header we can read (40, 52, 56, 108 or 124 bytes).
    static func isDIB(_ b: [UInt8]) -> Bool {
        guard b.count > 40 else { return false }
        let h = le32(b, 0)
        guard [40, 52, 56, 108, 124].contains(h), le32(b, 4) > 0, le32(b, 8) != 0, le16(b, 12) == 1 else { return false }
        return [1, 4, 8, 16, 24, 32].contains(le16(b, 14))
    }

    /// The bitmap, given a BMP file header and decoded by ImageIO.
    static func image(_ b: [UInt8]) -> CGImage? {
        guard let file = bmpFile(b) else { return nil }
        guard let src = CGImageSourceCreateWithData(Data(file) as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }

    /// A bare device-independent bitmap with the 14-byte BMP file header put in front: a .bmp file.
    public static func bmpFile(_ b: [UInt8]) -> [UInt8]? {
        guard isDIB(b) else { return nil }
        let header = le32(b, 0), bpp = le16(b, 14), compression = le32(b, 16), used = le32(b, 32)
        let colours = bpp <= 8 ? (used > 0 ? used : 1 << bpp) : used
        let masks = header == 40 && compression == 3 ? 12 : 0
        let offset = 14 + header + masks + colours * 4
        var file: [UInt8] = [0x42, 0x4D]
        let size = 14 + b.count
        file += [UInt8(size & 0xFF), UInt8((size >> 8) & 0xFF), UInt8((size >> 16) & 0xFF), UInt8((size >> 24) & 0xFF)]
        file += [0, 0, 0, 0]
        file += [UInt8(offset & 0xFF), UInt8((offset >> 8) & 0xFF), UInt8((offset >> 16) & 0xFF), UInt8((offset >> 24) & 0xFF)]
        file += b
        return file
    }
}

/// A Windows metafile, as a list of records, played into a rectangle.
public struct Metafile {
    public struct Rec { public var function: Int; public var params: [UInt8] }
    public let records: [Rec]
    /// The placeable header's bounds and units per inch, when the file has one.
    public let placeable: (bounds: CGRect, unitsPerInch: Double)?

    public static func isMetafile(_ b: [UInt8]) -> Bool {
        guard b.count >= 18 else { return false }
        if b[0] == 0xD7 && b[1] == 0xCD && b[2] == 0xC6 && b[3] == 0x9A { return true }   // placeable
        return (b[0] == 1 || b[0] == 2) && b[1] == 0 && b[2] == 9 && b[3] == 0
    }

    public init?(_ bytes: [UInt8]) {
        var b = bytes[...]
        var place: (CGRect, Double)?
        if b.count >= 22 && b[b.startIndex] == 0xD7 && b[b.startIndex + 1] == 0xCD {
            let a = Array(b.prefix(22))
            func s16(_ o: Int) -> Double { Double(Int16(bitPattern: UInt16(a[o]) | UInt16(a[o + 1]) << 8)) }
            let l = s16(6), t = s16(8), r = s16(10), bt = s16(12)
            place = (CGRect(x: min(l, r), y: min(t, bt), width: abs(r - l), height: abs(bt - t)), max(1, s16(14)))
            b = b.dropFirst(22)
        }
        let a = Array(b)
        guard a.count >= 18 else { return nil }
        let headerWords = DIB.le16(a, 2)
        var o = max(18, headerWords * 2)
        var recs: [Rec] = []
        while o + 6 <= a.count {
            let size = DIB.le32(a, o), fn = DIB.le16(a, o + 4)
            if fn == 0 { break }
            guard size >= 3, o + size * 2 <= a.count else { break }
            recs.append(Rec(function: fn, params: Array(a[(o + 6)..<(o + size * 2)])))
            o += size * 2
        }
        guard !recs.isEmpty else { return nil }
        records = recs
        placeable = place
    }

    // MARK: playing

    enum Obj {
        case pen(style: Int, width: Double, colour: CGColor)
        case brush(style: Int, colour: CGColor, hatch: Int)
        case font(height: Double, weight: Int, italic: Bool, face: String, charset: Int, escapement: Double)
        case other
    }

    struct State {
        var windowOrg = CGPoint.zero, windowExt = CGSize(width: 1, height: 1), extSet = false
        var pen: Obj = .pen(style: 0, width: 0, colour: CGColor(gray: 0, alpha: 1))
        var brush: Obj = .brush(style: 0, colour: CGColor(gray: 1, alpha: 1), hatch: 0)
        var font: Obj = .font(height: 12, weight: 400, italic: false, face: "Arial", charset: 0, escapement: 0)
        var textColour = CGColor(gray: 0, alpha: 1), bkColour = CGColor(gray: 1, alpha: 1)
        var opaqueBk = true, winding = false, textAlign = 0
        var position = CGPoint.zero
        var clip: [CGRect] = []
    }

    static func colour(_ p: [UInt8], _ o: Int) -> CGColor {
        guard o + 3 <= p.count else { return CGColor(gray: 0, alpha: 1) }
        return CGColor(srgbRed: CGFloat(p[o]) / 255, green: CGFloat(p[o + 1]) / 255, blue: CGFloat(p[o + 2]) / 255, alpha: 1)
    }

    /// The logical area the drawing covers: the window extent when set, else the placeable bounds, else the extent
    /// of everything drawn (from the origin).
    public var logicalBounds: CGRect {
        var org = CGPoint.zero
        for r in records {
            let p = r.params
            if r.function == 0x020B, p.count >= 4 { org = CGPoint(x: Self.s16(p, 1), y: Self.s16(p, 0)) }
            if r.function == 0x020C, p.count >= 4 {
                return CGRect(origin: org, size: CGSize(width: Self.s16(p, 1), height: Self.s16(p, 0)))
            }
        }
        if let placeable { return placeable.bounds }
        var lo = CGPoint.zero, hi = CGPoint(x: 1, y: 1)
        func see(_ x: Double, _ y: Double) { lo.x = min(lo.x, x); lo.y = min(lo.y, y); hi.x = max(hi.x, x); hi.y = max(hi.y, y) }
        for r in records { for pt in Self.points(of: r) { see(pt.x, pt.y) } }
        return CGRect(x: lo.x, y: lo.y, width: hi.x - lo.x, height: hi.y - lo.y)
    }

    static func s16(_ p: [UInt8], _ i: Int) -> Double {
        guard 2 * i + 1 < p.count else { return 0 }
        return Double(Int16(bitPattern: UInt16(p[2 * i]) | UInt16(p[2 * i + 1]) << 8))
    }

    /// The coordinates a drawing record touches (for the extent of a file without a window extent).
    static func points(of r: Rec) -> [CGPoint] {
        let p = r.params
        func pt(_ i: Int) -> CGPoint { CGPoint(x: s16(p, i), y: s16(p, i + 1)) }
        switch r.function {
        case 0x0213, 0x0214: return [CGPoint(x: s16(p, 1), y: s16(p, 0))]
        case 0x0324, 0x0325:
            let n = Int(s16(p, 0)); return (0..<max(0, n)).map { pt(1 + 2 * $0) }
        case 0x0538:
            let polys = Int(s16(p, 0)); let counts = (0..<max(0, polys)).map { Int(s16(p, 1 + $0)) }
            let total = counts.reduce(0, +); return (0..<max(0, total)).map { pt(1 + polys + 2 * $0) }
        case 0x041B, 0x0418, 0x061C:
            let k = r.function == 0x061C ? 2 : 0
            return [CGPoint(x: s16(p, k + 3), y: s16(p, k + 2)), CGPoint(x: s16(p, k + 1), y: s16(p, k))]
        case 0x0817, 0x081A, 0x0830:
            return [CGPoint(x: s16(p, 7), y: s16(p, 6)), CGPoint(x: s16(p, 5), y: s16(p, 4))]
        default: return []
        }
    }

    /// Plays the metafile into `rect` (y down): its logical bounds are mapped onto the rectangle.
    public func draw(in ctx: CGContext, rect: CGRect) {
        let bounds = logicalBounds
        guard bounds.width != 0, bounds.height != 0, rect.width > 0, rect.height > 0 else { return }
        var st = State()
        st.windowOrg = bounds.origin; st.windowExt = bounds.size
        var objects: [Obj?] = []
        var saved: [State] = []
        ctx.saveGState()
        ctx.clip(to: rect)

        func map(_ x: Double, _ y: Double) -> CGPoint {
            CGPoint(x: rect.minX + (x - st.windowOrg.x) * rect.width / st.windowExt.width,
                    y: rect.minY + (y - st.windowOrg.y) * rect.height / st.windowExt.height)
        }
        func scaleX() -> Double { abs(rect.width / st.windowExt.width) }
        func scaleY() -> Double { abs(rect.height / st.windowExt.height) }
        func add(_ o: Obj) {
            if let i = objects.firstIndex(where: { $0 == nil }) { objects[i] = o } else { objects.append(o) }
        }
        func strokePath(_ path: CGPath) {
            guard case let .pen(style, width, colour) = st.pen, style != 5 else { return }
            ctx.saveGState()
            ctx.setStrokeColor(colour)
            ctx.setLineWidth(max(0.25, width * (scaleX() + scaleY()) / 2))
            switch style & 0xF {
            case 1: ctx.setLineDash(phase: 0, lengths: [6, 3])
            case 2: ctx.setLineDash(phase: 0, lengths: [1.5, 1.5])
            case 3: ctx.setLineDash(phase: 0, lengths: [6, 2, 1.5, 2])
            case 4: ctx.setLineDash(phase: 0, lengths: [6, 2, 1.5, 2, 1.5, 2])
            default: break
            }
            ctx.addPath(path); ctx.strokePath()
            ctx.restoreGState()
        }
        func fillPath(_ path: CGPath, evenOdd: Bool) {
            guard case let .brush(style, colour, hatch) = st.brush, style != 1 else { return }
            ctx.saveGState()
            if style == 2 {
                // Hatched: lines over the background colour (when the background is opaque).
                if st.opaqueBk { ctx.setFillColor(st.bkColour); ctx.addPath(path); ctx.fillPath(using: evenOdd ? .evenOdd : .winding) }
                ctx.addPath(path)
                ctx.clip(using: evenOdd ? .evenOdd : .winding)
                let box = path.boundingBoxOfPath
                ctx.setStrokeColor(colour); ctx.setLineWidth(0.5)
                let step = 6.0, span = box.width + box.height
                var d = -span
                while d <= span {
                    switch hatch {
                    case 0: ctx.move(to: CGPoint(x: box.minX, y: box.minY + d + span)); ctx.addLine(to: CGPoint(x: box.maxX, y: box.minY + d + span))
                    case 1: ctx.move(to: CGPoint(x: box.minX + d + span, y: box.minY)); ctx.addLine(to: CGPoint(x: box.minX + d + span, y: box.maxY))
                    case 4:
                        ctx.move(to: CGPoint(x: box.minX, y: box.minY + d + span)); ctx.addLine(to: CGPoint(x: box.maxX, y: box.minY + d + span))
                        ctx.move(to: CGPoint(x: box.minX + d + span, y: box.minY)); ctx.addLine(to: CGPoint(x: box.minX + d + span, y: box.maxY))
                    case 2: ctx.move(to: CGPoint(x: box.minX + d, y: box.minY)); ctx.addLine(to: CGPoint(x: box.minX + d + box.height, y: box.maxY))
                    case 3: ctx.move(to: CGPoint(x: box.minX + d, y: box.maxY)); ctx.addLine(to: CGPoint(x: box.minX + d + box.height, y: box.minY))
                    default:
                        ctx.move(to: CGPoint(x: box.minX + d, y: box.minY)); ctx.addLine(to: CGPoint(x: box.minX + d + box.height, y: box.maxY))
                        ctx.move(to: CGPoint(x: box.minX + d, y: box.maxY)); ctx.addLine(to: CGPoint(x: box.minX + d + box.height, y: box.minY))
                    }
                    d += step
                }
                ctx.strokePath()
            } else {
                ctx.addPath(path)
                ctx.setFillColor(colour)
                ctx.fillPath(using: evenOdd ? .evenOdd : .winding)
            }
            ctx.restoreGState()
        }
        func polyPath(_ pts: [CGPoint], close: Bool) -> CGPath {
            let path = CGMutablePath()
            guard let f = pts.first else { return path }
            path.move(to: f)
            for q in pts.dropFirst() { path.addLine(to: q) }
            if close { path.closeSubpath() }
            return path
        }
        func box(_ p: [UInt8], _ k: Int) -> CGRect {
            let a = map(Self.s16(p, k + 3), Self.s16(p, k + 2)), b = map(Self.s16(p, k + 1), Self.s16(p, k))
            return CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
        }
        func text(_ bytes: [UInt8], at x: Double, _ y: Double, dx: [Double]? = nil) {
            guard case let .font(height, weight, italic, face, charset, escapement) = st.font, !bytes.isEmpty else { return }
            let encoding: CFStringEncoding = charset == 178 ? CFStringEncoding(CFStringEncodings.windowsArabic.rawValue)
                : CFStringEncoding(CFStringBuiltInEncodings.windowsLatin1.rawValue)
            let str = CFStringCreateWithBytes(nil, bytes, bytes.count, encoding, false) as String? ?? String(decoding: bytes, as: UTF8.self)
            let size = max(1, abs(height) * scaleY() * (height > 0 ? 0.85 : 1))
            let font = FontMapper.shared.font(for: face, urdu: charset == 178, size: size, bold: weight >= 600, italic: italic,
                                              widthPermille: 1000)
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: str, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): st.textColour,
            ]))
            var asc: CGFloat = 0, desc: CGFloat = 0
            let w = CTLineGetTypographicBounds(line, &asc, &desc, nil)
            var o = map(x, y)
            switch st.textAlign & 6 { case 6: o.x -= w / 2; case 2: o.x -= w; default: break }
            switch st.textAlign & 24 { case 24: break; case 8: o.y -= desc; default: o.y += asc }
            ctx.saveGState()
            ctx.translateBy(x: o.x, y: o.y)
            if escapement != 0 { ctx.rotate(by: -escapement / 10 * .pi / 180) }
            if st.opaqueBk { ctx.setFillColor(st.bkColour); ctx.fill(CGRect(x: 0, y: -asc, width: w, height: asc + desc)) }
            ctx.scaleBy(x: 1, y: -1)
            ctx.textPosition = .zero
            CTLineDraw(line, ctx)
            ctx.restoreGState()
        }
        func bitmap(_ p: [UInt8], dibAt: Int, dest: CGRect, src: CGRect?) {
            guard dibAt < p.count, let img = DIB.image(Array(p[dibAt...])) else { return }
            var picture = img
            if let s = src, s.width > 0, s.height > 0,
               let c = img.cropping(to: CGRect(x: s.minX, y: CGFloat(img.height) - s.maxY, width: s.width, height: s.height)) {
                picture = c
            }
            PictureData.image(picture).draw(in: ctx, rect: dest.standardized)
        }

        for r in records {
            let p = r.params
            func v(_ i: Int) -> Double { Self.s16(p, i) }
            switch r.function {
            case 0x020B: st.windowOrg = CGPoint(x: v(1), y: v(0))
            case 0x020C: if v(0) != 0 && v(1) != 0 { st.windowExt = CGSize(width: v(1), height: v(0)); st.extSet = true }
            case 0x0106: st.winding = v(0) == 2
            case 0x0102: st.opaqueBk = v(0) == 2
            case 0x0201: st.bkColour = Self.colour(p, 0)
            case 0x0209: st.textColour = Self.colour(p, 0)
            case 0x012E: st.textAlign = Int(UInt16(bitPattern: Int16(v(0))))
            case 0x02FA:
                add(.pen(style: Int(v(0)), width: abs(v(1)), colour: Self.colour(p, 6)))
            case 0x02FC:
                add(.brush(style: Int(v(0)), colour: Self.colour(p, 2), hatch: Int(v(3))))
            case 0x02FB:
                var face = ""
                if p.count > 18 { face = String(decoding: p[18...].prefix { $0 != 0 }, as: UTF8.self) }
                add(.font(height: v(0), weight: Int(v(4)), italic: p.count > 10 && p[10] != 0, face: face,
                          charset: p.count > 13 ? Int(p[13]) : 0, escapement: v(2)))
            case 0x00F7, 0x01F9, 0x0142, 0x06FF: add(.other)
            case 0x012D:
                let i = Int(UInt16(bitPattern: Int16(v(0))))
                if i < objects.count, let o = objects[i] {
                    switch o {
                    case .pen: st.pen = o
                    case .brush: st.brush = o
                    case .font: st.font = o
                    case .other: break
                    }
                }
            case 0x01F0:
                let i = Int(v(0))
                if i >= 0 && i < objects.count { objects[i] = nil }
            case 0x001E: saved.append(st); ctx.saveGState()
            case 0x0127:
                var n = Int(v(0)); if n >= 0 { n = -1 }
                for _ in 0..<min(-n, saved.count) { st = saved.removeLast(); ctx.restoreGState() }
            case 0x0416:
                let c = box(p, 0); ctx.clip(to: c)
            case 0x0214: st.position = CGPoint(x: v(1), y: v(0))
            case 0x0213:
                let to = CGPoint(x: v(1), y: v(0))
                strokePath(polyPath([map(st.position.x, st.position.y), map(to.x, to.y)], close: false))
                st.position = to
            case 0x0324, 0x0325:
                let n = Int(v(0))
                guard n > 0 else { break }
                let pts = (0..<n).map { map(v(1 + 2 * $0), v(2 + 2 * $0)) }
                let path = polyPath(pts, close: r.function == 0x0324)
                if r.function == 0x0324 { fillPath(path, evenOdd: !st.winding) }
                strokePath(path)
            case 0x0538:
                let polys = Int(v(0))
                guard polys > 0 else { break }
                let counts = (0..<polys).map { Int(v(1 + $0)) }
                let path = CGMutablePath()
                var k = 1 + polys
                for c in counts where c > 0 {
                    let pts = (0..<c).map { map(v(k + 2 * $0), v(k + 1 + 2 * $0)) }
                    path.addPath(polyPath(pts, close: true))
                    k += 2 * c
                }
                fillPath(path, evenOdd: !st.winding)
                strokePath(path)
            case 0x041B:
                let path = CGPath(rect: box(p, 0), transform: nil)
                fillPath(path, evenOdd: false); strokePath(path)
            case 0x0418:
                let path = CGPath(ellipseIn: box(p, 0), transform: nil)
                fillPath(path, evenOdd: false); strokePath(path)
            case 0x061C:
                let b = box(p, 2)
                let rw = min(b.width / 2, abs(v(1)) * scaleX() / 2), rh = min(b.height / 2, abs(v(0)) * scaleY() / 2)
                let path = CGPath(roundedRect: b, cornerWidth: rw, cornerHeight: rh, transform: nil)
                fillPath(path, evenOdd: false); strokePath(path)
            case 0x0817, 0x081A, 0x0830:
                // Arc, pie and chord: counter-clockwise from the start radial to the end radial.
                let b = box(p, 4)
                guard b.width > 0, b.height > 0 else { break }
                let c = CGPoint(x: b.midX, y: b.midY)
                let s = map(v(3), v(2)), e = map(v(1), v(0))
                func angle(_ q: CGPoint) -> CGFloat { atan2((q.y - c.y) / b.height, (q.x - c.x) / b.width) }
                let t = CGAffineTransform(translationX: c.x, y: c.y).scaledBy(x: b.width / 2, y: b.height / 2)
                let path = CGMutablePath()
                if r.function == 0x081A { path.move(to: .zero, transform: t) }
                // Counter-clockwise on screen is clockwise in y-down coordinates.
                path.addArc(center: .zero, radius: 1, startAngle: angle(s), endAngle: angle(e), clockwise: true, transform: t)
                if r.function != 0x0817 { path.closeSubpath(); fillPath(path, evenOdd: false) }
                strokePath(path)
            case 0x0521:
                let n = Int(v(0))
                guard n > 0, 2 + n <= p.count else { break }
                let bytes = Array(p[2..<(2 + n)])
                let k = (2 + n + 1) / 2
                text(bytes, at: v(k + 1), v(k))
            case 0x0A32:
                let y = v(0), x = v(1), n = Int(v(2)), opts = Int(v(3))
                var o = 8 + ((opts & 0x6) != 0 ? 8 : 0)
                guard n > 0, o + n <= p.count else { break }
                let bytes = Array(p[o..<(o + n)])
                o += n
                text(bytes, at: x, y)
            case 0x0F43:
                // StretchDIB: rop(2 words), usage, srcH, srcW, ySrc, xSrc, destH, destW, yDst, xDst, DIB.
                let src = CGRect(x: v(6), y: v(5), width: v(4), height: v(3))
                let a = map(v(10), v(9)), b = map(v(10) + v(8), v(9) + v(7))
                bitmap(p, dibAt: 22, dest: CGRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y), src: src)
            case 0x0B41:
                // DIBStretchBlt with a bitmap: rop(2), srcH, srcW, ySrc, xSrc, destH, destW, yDst, xDst, DIB.
                guard p.count > 20 else { break }
                let src = CGRect(x: v(5), y: v(4), width: v(3), height: v(2))
                let a = map(v(9), v(8)), b = map(v(9) + v(7), v(8) + v(6))
                bitmap(p, dibAt: 20, dest: CGRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y), src: src)
            case 0x0940:
                // DIBBitBlt with a bitmap: rop(2), ySrc, xSrc, height, width, yDst, xDst, DIB.
                guard p.count > 16 else { break }
                let a = map(v(7), v(6)), b = map(v(7) + v(5), v(6) + v(4))
                bitmap(p, dibAt: 16, dest: CGRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y),
                       src: CGRect(x: v(3), y: v(2), width: v(5), height: v(4)))
            default: break
            }
        }
        for _ in saved { ctx.restoreGState() }
        ctx.restoreGState()
    }
}
