import CoreGraphics
import CoreText
import Foundation
import InpFormat

/// How pages are drawn for print and export only; the screen never uses these.
public struct OutputOptions {
    /// Text is drawn as filled outlines (Save as PDF › Export all Text as Curves): the file needs no fonts, and the
    /// text can't be selected or searched in it.
    public var textAsCurves = false
    /// Under text drawn as curves, an invisible layer of the same text in a system font, line by line, so a PDF can
    /// be searched and copied from (Save as Searchable PDF).
    public var searchableText = false
    /// Pictures aren't drawn (Print › Print Without Images); their boxes' fills and borders still are.
    public var withoutImages = false
    /// Only these objects (and their text) are drawn: a range of "Selected objects" in Save as PDF and Export Page,
    /// and objects copied for other apps.
    public var onlyObjects: Set<ObjectRef>?

    public init(textAsCurves: Bool = false, searchableText: Bool = false, withoutImages: Bool = false) {
        self.textAsCurves = textAsCurves; self.searchableText = searchableText; self.withoutImages = withoutImages
    }
}

extension PageRenderer {
    /// Draws one run's glyphs: as text, or as filled outlines when `curves` is on. Positions are in text space,
    /// from the context's text position, as CTRunDraw would place them.
    static func drawRun(_ run: CTRun, in ctx: CGContext, curves: Bool) {
        guard curves else { CTRunDraw(run, ctx, CFRange(location: 0, length: 0)); return }
        let attrs = CTRunGetAttributes(run) as NSDictionary
        guard let fontValue = attrs[kCTFontAttributeName as String] else { return }
        let n = CTRunGetGlyphCount(run)
        var glyphs = [CGGlyph](repeating: 0, count: n), pts = [CGPoint](repeating: .zero, count: n)
        CTRunGetGlyphs(run, CFRange(location: 0, length: 0), &glyphs)
        CTRunGetPositions(run, CFRange(location: 0, length: 0), &pts)
        ctx.saveGState()
        if let c = attrs[kCTForegroundColorAttributeName as String] { ctx.setFillColor(c as! CGColor); ctx.setStrokeColor(c as! CGColor) }
        else { ctx.setFillColor(CGColor(gray: 0, alpha: 1)); ctx.setStrokeColor(CGColor(gray: 0, alpha: 1)) }
        let font = fontValue as! CTFont
        let width = attrs[kCTStrokeWidthAttributeName as String] as? Double ?? 0
        if width != 0 { ctx.setLineWidth(CTFontGetSize(font) * abs(width) / 100) }
        let matrix = CTRunGetTextMatrix(run)
        outlineGlyphs(font, glyphs, pts, in: ctx, matrix: matrix, stroke: width > 0, fillAndStroke: width < 0)
        ctx.restoreGState()
    }

    /// Fills (or strokes) glyph outlines at positions in text space, from the context's text position.
    static func outlineGlyphs(_ font: CTFont, _ glyphs: [CGGlyph], _ positions: [CGPoint], in ctx: CGContext,
                              matrix: CGAffineTransform = .identity, stroke: Bool = false, fillAndStroke: Bool = false) {
        ctx.addPath(glyphPath(font, glyphs, positions, in: ctx, matrix: matrix))
        ctx.drawPath(using: stroke ? .stroke : fillAndStroke ? .fillStroke : .fill)
    }

    /// Glyph outlines at positions in text space, from the context's text position.
    static func glyphPath(_ font: CTFont, _ glyphs: [CGGlyph], _ positions: [CGPoint], in ctx: CGContext,
                          matrix: CGAffineTransform = .identity) -> CGPath {
        let path = CGMutablePath()
        let base = ctx.textMatrix.concatenating(CGAffineTransform(translationX: ctx.textPosition.x, y: ctx.textPosition.y))
        for (g, p) in zip(glyphs, positions) {
            var t = matrix.concatenating(CGAffineTransform(translationX: p.x, y: p.y)).concatenating(base)
            if let gp = CTFontCreatePathForGlyph(font, g, &t) { path.addPath(gp) }
        }
        return path
    }

    /// The invisible text under a segment drawn as curves (Save as Searchable PDF): the segment's characters in a
    /// system font, squeezed or stretched to the segment's width, so a PDF reader finds and copies them in place.
    func drawSearchableText(_ s: SegmentLayout, in ctx: CGContext) {
        let text = String(decoding: units[s.range].map { $0 < 0x20 ? 0x20 : $0 }, as: UTF16.self)
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty, let r = run(at: s.range.lowerBound) else { return }
        let size = max(1, r.char.size)
        let rtl = text.unicodeScalars.contains { (0x0600...0x06FF).contains($0.value) || (0xFB50...0xFEFF).contains($0.value) }
        let font = CTFontCreateWithName((rtl ? "GeezaPro" : "Helvetica") as CFString, size, nil)
        let attributed = NSAttributedString(string: text, attributes: [.init(kCTFontAttributeName as String): font])
        let line = CTLineCreateWithAttributedString(attributed)
        let natural = CTLineGetTypographicBounds(line, nil, nil, nil)
        let left = min(s.left, s.right), width = abs(s.right - s.left)
        guard natural > 0, width > 0 else { return }
        ctx.saveGState()
        ctx.translateBy(x: left, y: s.baselineY)
        ctx.scaleBy(x: width / natural, y: -1)
        ctx.textMatrix = .identity
        ctx.textPosition = .zero
        ctx.setTextDrawingMode(.invisible)
        CTLineDraw(line, ctx)
        ctx.restoreGState()
    }
}
