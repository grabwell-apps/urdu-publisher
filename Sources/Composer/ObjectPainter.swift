import CoreGraphics
import Foundation
import InpFormat

/// The paint of drawn objects: background or hatch, picture, border and lines, from the records the Modify dialogs
/// write.
extension PlacedObject {
    /// A line's two ends (kind 4): the start (0x7E00, 0x7E01) and the start plus the signed offset (0x7E02, 0x7E03).
    public var lineEnds: (start: CGPoint, end: CGPoint)? {
        guard kind == 4, let x = points(0x7E00), let y = points(0x7E01) else { return nil }
        let dx = points(0x7E02) ?? 0, dy = points(0x7E03) ?? 0
        return (CGPoint(x: x, y: y), CGPoint(x: x + dx, y: y + dy))
    }

    /// The object's rectangle on its page (a line's: the box around its two ends), or nil.
    public var bounds: CGRect? {
        if let e = lineEnds {
            return CGRect(x: min(e.start.x, e.end.x), y: min(e.start.y, e.end.y),
                          width: abs(e.end.x - e.start.x), height: abs(e.end.y - e.start.y))
        }
        return frame.map { CGRect(x: $0.x, y: $0.y, width: $0.width, height: $0.height) }
    }

    /// Polygon corners (0x7E1B: x and y per point, page positions) with their kinds (0x7E1C: 6 starts a figure,
    /// 2 a straight line to the point, 3 the same and the figure closes, 4 a curve control point).
    public var polygon: [(point: CGPoint, kind: UInt8)]? {
        guard let p = records[0x7E1B]?.payload, p.count >= 16 else { return nil }
        let kinds = records[0x7E1C]?.payload ?? []
        return stride(from: 0, to: p.count - 7, by: 8).enumerated().map { k, o in
            (CGPoint(x: InpFormat.points(p.i32(at: o)), y: InpFormat.points(p.i32(at: o + 4))),
             k < kinds.count ? kinds[k] : (k == 0 ? 6 : 2))
        }
    }

    /// The angle the object is turned by (0x7E1A), degrees, positive anticlockwise (hypothesis: as 0x050F).
    public var angle: Double { Double(records[0x7E1A]?.i32 ?? 0) / 1000 }
    /// Border (or a line's) thickness, pattern, colour and side.
    public var borderWidth: Double { points(0x7E05) ?? 1 }
    public var borderStyle: Int { Int(records[0x7E15]?.u16 ?? (kind == 4 ? 1 : 0)) }
    public var borderColour: Int { Int(records[0x7E06]?.u16 ?? 2) }
    public var borderOutside: Bool { (records[0x7E07]?.u16 ?? 0) == 1 }
    public var fillColour: Int { Int(records[0x7E0E]?.u16 ?? 0) }
    /// 0 plain fill, 1 horizontal, 2 vertical, 3 diagonal down to the right, 4 up to the right, 5 square cross,
    /// 6 diagonal cross.
    public var hatch: Int { Int(records[0x7E19]?.u16 ?? 0) }
    public var isLocked: Bool { (records[0x7E04]?.u16 ?? 0) != 0 }
    public var doesNotPrint: Bool { (records[0x7E17]?.u16 ?? 0) != 0 }
    public var isTemplate: Bool { (records[0x7E18]?.u16 ?? 0) != 0 }
}

extension PageRenderer {
    func cgColour(index i: Int) -> CGColor? {
        resolver.colour(i).map { CGColor(red: $0.r, green: $0.g, blue: $0.b, alpha: 1) }
    }

    /// The outline of a box: its shape (0x0505: rectangle, ellipse, rounded, polygon), inset by `inset`.
    func shapePath(_ o: PlacedObject, rect: CGRect, inset: Double = 0) -> CGPath {
        let r = rect.insetBy(dx: inset, dy: inset)
        switch o.frameShape {
        case 1: return CGPath(ellipseIn: r, transform: nil)
        case 2:
            let c = max(0, min(o.cornerRadius - inset, r.width / 2, r.height / 2))
            return CGPath(roundedRect: r, cornerWidth: c, cornerHeight: c, transform: nil)
        case 6, 7:
            guard let pts = o.polygon, pts.count >= 2 else { return CGPath(rect: r, transform: nil) }
            let path = CGMutablePath()
            var curve: [CGPoint] = []
            for (p, kind) in pts {
                switch kind & 0x6 {
                case 6: path.move(to: p)
                case 4:
                    curve.append(p)
                    if curve.count == 3 { path.addCurve(to: curve[2], control1: curve[0], control2: curve[1]); curve = [] }
                default: path.addLine(to: p)
                }
                if kind & 1 != 0 { path.closeSubpath() }
            }
            return path
        default: return CGPath(rect: r, transform: nil)
        }
    }

    /// A box turned by `degrees` (positive anticlockwise as seen; page y runs down) about its centre.
    public static func turn(_ rect: CGRect, degrees: Double) -> CGAffineTransform {
        CGAffineTransform(translationX: -rect.midX, y: -rect.midY)
            .concatenating(CGAffineTransform(rotationAngle: -degrees * .pi / 180))
            .concatenating(CGAffineTransform(translationX: rect.midX, y: rect.midY))
    }

    /// The turn of the text box holding an unturned page point, when that box is turned.
    public func textTurn(page i: Int, unturned p: CGPoint) -> CGAffineTransform? {
        guard pages.indices.contains(i), !textTurns.isEmpty else { return nil }
        let g = pages[i].group
        for o in pages[i].objects.reversed() where o.kind == 3 && o.angle != 0 {
            if textBoxRect(o, group: g).insetBy(dx: -1, dy: -1).contains(p) { return textTurns[g << 16 | o.index] }
        }
        return nil
    }

    /// Draws one object: fill or hatch, the picture, then the border; or a line.
    func drawObject(_ o: PlacedObject, group: Int, in ctx: CGContext, output: Bool = false) {
        guard !o.isHidden else { return }
        ctx.saveGState()
        defer { ctx.restoreGState() }
        if let e = o.lineEnds {
            drawLineObject(o, from: e.start, to: e.end, in: ctx)
            return
        }
        guard o.kind == 3 || o.kind == 5 else { return }
        let rect = o.kind == 3 ? textBoxRect(o, group: group) : (o.bounds ?? .zero)
        guard rect.width > 0, rect.height > 0 else { return }
        if o.angle != 0 { ctx.concatenate(Self.turn(rect, degrees: o.angle)) }
        let path = shapePath(o, rect: rect)
        if o.fillColour != 0, let fill = cgColour(index: o.fillColour) {
            ctx.saveGState()
            ctx.addPath(path)
            ctx.clip()
            if o.hatch == 0 { ctx.setFillColor(fill); ctx.fill(rect) } else { drawHatch(o.hatch, in: rect, colour: fill, ctx: ctx) }
            ctx.restoreGState()
        }
        if o.kind == 5 { drawPicture(o, in: ctx) }
        // An empty picture box shows a cross on screen, as InPage's do; it isn't printed.
        if o.kind == 5, !output, !o.frameOnly, o.pictureName == nil {
            ctx.saveGState()
            ctx.addPath(path)
            ctx.clip()
            ctx.setStrokeColor(CGColor(gray: 0.6, alpha: 1))
            ctx.setLineWidth(0.5)
            ctx.strokeLineSegments(between: [CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.maxY),
                                             CGPoint(x: rect.maxX, y: rect.minY), CGPoint(x: rect.minX, y: rect.maxY)])
            ctx.addPath(path)
            ctx.strokePath()
            ctx.restoreGState()
        }
        drawBorder(o, rect: rect, in: ctx)
    }

    /// A picture box's picture at other offsets, over a white box, for the picture being dragged. The
    /// context is the page's (points, y down).
    public func drawPicturePreview(_ o: PlacedObject, across: Double, down: Double, in ctx: CGContext) {
        guard let rect = o.bounds else { return }
        ctx.saveGState()
        defer { ctx.restoreGState() }
        if o.angle != 0 { ctx.concatenate(Self.turn(rect, degrees: o.angle)) }
        ctx.addPath(shapePath(o, rect: rect))
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fillPath()
        drawPicture(o, in: ctx, offsets: (across, down))
        drawBorder(o, rect: rect, in: ctx)
    }

    /// Hatch lines 6 pt apart, 0.5 pt thick, in the fill colour (Windows' hatch styles).
    func drawHatch(_ style: Int, in r: CGRect, colour: CGColor, ctx: CGContext) {
        Self.hatch(style, in: r, step: 6, lineWidth: 0.5, colour: colour, ctx: ctx)
    }

    /// Hatch lines of one of Windows' six styles across `r` (1 across, 2 down, 3 diagonal down to the right, 4 up
    /// to the right, 5 square cross, 6 diagonal cross), for coordinates with y going down.
    public static func hatch(_ style: Int, in r: CGRect, step: Double, lineWidth: Double, colour: CGColor, ctx: CGContext) {
        let d = r.width + r.height
        ctx.setStrokeColor(colour)
        ctx.setLineWidth(lineWidth)
        var segs: [CGPoint] = []
        if [1, 5].contains(style) { for y in stride(from: r.minY, through: r.maxY, by: step) { segs += [CGPoint(x: r.minX, y: y), CGPoint(x: r.maxX, y: y)] } }
        if [2, 5].contains(style) { for x in stride(from: r.minX, through: r.maxX, by: step) { segs += [CGPoint(x: x, y: r.minY), CGPoint(x: x, y: r.maxY)] } }
        if [3, 6].contains(style) {
            for k in stride(from: -d, through: d, by: step) { segs += [CGPoint(x: r.minX + k, y: r.minY), CGPoint(x: r.minX + k + d, y: r.minY + d)] }
        }
        if [4, 6].contains(style) {
            for k in stride(from: -d, through: d, by: step) { segs += [CGPoint(x: r.minX + k, y: r.maxY), CGPoint(x: r.minX + k + d, y: r.maxY - d)] }
        }
        ctx.strokeLineSegments(between: segs)
    }

    /// The border, inside the box or outside it (0x7E07). A rectangle's border takes the pattern on every side;
    /// other shapes get a plain stroke of the border's width.
    func drawBorder(_ o: PlacedObject, rect: CGRect, in ctx: CGContext) {
        let w = o.borderWidth, style = o.borderStyle
        guard style != 0, w > 0, let colour = cgColour(index: o.borderColour) else { return }
        let outer = o.borderOutside ? rect.insetBy(dx: -w, dy: -w) : rect
        if o.frameShape == 0, style != 1 {
            // Each side as a band of the pattern: top and bottom across, the sides turned a quarter.
            let bg = o.fillColour == 0 ? nil : cgColour(index: o.fillColour)
            RulePainter.draw(style: style, from: outer.minX, to: outer.maxX, top: outer.minY, width: w, colour: colour, background: bg, in: ctx)
            RulePainter.draw(style: style, from: outer.minX, to: outer.maxX, top: outer.maxY - w, width: w, colour: colour, background: bg, in: ctx)
            for (x, flip) in [(outer.minX, false), (outer.maxX, true)] {
                ctx.saveGState()
                ctx.translateBy(x: x, y: outer.minY)
                ctx.rotate(by: .pi / 2)
                RulePainter.draw(style: style, from: 0, to: outer.height, top: flip ? 0 : -w, width: w, colour: colour, background: bg, in: ctx)
                ctx.restoreGState()
            }
            return
        }
        ctx.setStrokeColor(colour)
        ctx.setLineWidth(w)
        ctx.addPath(shapePath(o, rect: o.borderOutside ? rect.insetBy(dx: -w / 2, dy: -w / 2) : rect, inset: o.borderOutside ? 0 : w / 2))
        ctx.strokePath()
    }

    /// A line: its pattern as a band of its thickness along it, centred on the line.
    func drawLineObject(_ o: PlacedObject, from a: CGPoint, to b: CGPoint, in ctx: CGContext) {
        let w = o.borderWidth, length = hypot(b.x - a.x, b.y - a.y)
        guard w > 0, length > 0, let colour = cgColour(index: o.borderColour) else { return }
        ctx.translateBy(x: a.x, y: a.y)
        ctx.rotate(by: atan2(b.y - a.y, b.x - a.x))
        RulePainter.draw(style: max(1, o.borderStyle), from: 0, to: length, top: -w / 2, width: w, colour: colour,
                         background: o.fillColour == 0 ? nil : cgColour(index: o.fillColour), in: ctx)
    }
}
