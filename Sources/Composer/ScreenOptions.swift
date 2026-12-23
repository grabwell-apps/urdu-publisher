import CoreGraphics
import CoreText
import Foundation
import InpFormat

/// How pages look on screen only (never in print or export): the guides' colours, greeked text and pictures,
/// invisible characters and user guides.
public struct ScreenOptions {
    /// Text whose size on screen (points × zoom) is below this shows as grey bars; 0 never greeks.
    public var greekTextBelow: Double = 0
    /// Pictures show as grey boxes.
    public var greekPictures = false
    /// Spaces (·), tabs (→) and paragraph ends (¶).
    public var showInvisibles = false
    /// The view's zoom, for greeking.
    public var zoom: Double = 1
    public var marginGuideColour = CGColor(red: 0.85, green: 0.55, blue: 0.85, alpha: 1)
    public var columnGuideColour = CGColor(red: 0.6, green: 0.75, blue: 0.95, alpha: 1)
    public var userGuideColour = CGColor(red: 0.2, green: 0.75, blue: 0.75, alpha: 1)

    public init() {}
}

extension PageRenderer {
    /// Grey bars in place of a segment's text: one per word, from the baseline up to about the x-height.
    func drawGreeked(_ s: SegmentLayout, in ctx: CGContext) {
        guard let r = run(at: s.range.lowerBound) else { return }
        let h = max(0.3, r.char.size * 0.45)
        ctx.saveGState()
        ctx.setFillColor(CGColor(gray: 0.72, alpha: 1))
        var i = s.range.lowerBound
        while i < s.range.upperBound {
            while i < s.range.upperBound && units[i] == 0x20 { i += 1 }
            var e = i
            while e < s.range.upperBound && units[e] != 0x20 { e += 1 }
            if e > i {
                let a = s.offset(i), b = s.offset(e)
                ctx.fill(CGRect(x: min(a, b), y: s.baselineY - h, width: abs(b - a), height: h))
            }
            i = e
        }
        ctx.restoreGState()
    }

    /// Whether a segment is greeked at the screen's zoom.
    func isGreeked(_ s: SegmentLayout) -> Bool {
        guard let o = drawingScreen, o.greekTextBelow > 0, let r = run(at: s.range.lowerBound) else { return false }
        return r.char.size * o.zoom < o.greekTextBelow
    }

    /// View › Show Invisibles: a dot for each space, an arrow for each tab and ¶ at each paragraph's end, in the
    /// user guides' colour; on screen only.
    func drawInvisibles(_ pl: PlacedLine, in ctx: CGContext) {
        guard let o = drawingScreen, o.showInvisibles else { return }
        let l = pl.line
        ctx.saveGState()
        ctx.setFillColor(CGColor(red: 0.25, green: 0.45, blue: 0.85, alpha: 1))
        func mark(_ text: String, size: Double, x: Double, rightAligned: Bool) {
            let font = CTFontCreateWithName("Helvetica" as CFString, size, nil)
            let s = NSAttributedString(string: text, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true])
            let line = CTLineCreateWithAttributedString(s)
            let w = CTLineGetTypographicBounds(line, nil, nil, nil)
            ctx.saveGState()
            ctx.translateBy(x: rightAligned ? x - w : x, y: pl.origin.y + l.baseline)
            ctx.scaleBy(x: 1, y: -1)
            ctx.textPosition = .zero
            CTLineDraw(line, ctx)
            ctx.restoreGState()
        }
        for s in layouts(pl) {
            let size = run(at: s.range.lowerBound)?.char.size ?? 12
            for i in s.range where units[i] == 0x20 {
                let x = (s.offset(i) + s.offset(i + 1)) / 2
                let d = max(0.6, size * 0.09)
                ctx.fillEllipse(in: CGRect(x: x - d / 2, y: pl.origin.y + l.baseline - size * 0.3 - d / 2, width: d, height: d))
            }
        }
        for seg in l.segments {
            let size = run(at: l.textStart + seg.start / 2)?.char.size ?? 12
            if seg.kind == 0x7F00 {
                let rtl = isRightToLeft(at: l.textStart + seg.start / 2)
                mark(rtl ? "←" : "→", size: size * 0.6, x: pl.origin.x + (seg.left + seg.right) / 2 - size * 0.25, rightAligned: false)
            }
        }
        let end = l.textStart + l.textLength
        if l.textLength > 0, end <= units.count, units[end - 1] == 0x0D {
            let rtl = isRightToLeft(at: end - 1)
            let size = run(at: end - 1)?.char.size ?? 12
            let text = l.segments.filter { $0.right > $0.left || $0.kind == 0x7F03 }
            let mk = min(12, size * 0.7)
            if rtl { mark("¶", size: mk, x: pl.origin.x + (text.map(\.left).min() ?? 0), rightAligned: true) }
            else { mark("¶", size: mk, x: pl.origin.x + (text.map(\.right).max() ?? 0), rightAligned: false) }
        }
        ctx.restoreGState()
    }
}

extension PageRenderer {
    /// The user guides drawn on page i.
    public func userGuides(onPage i: Int) -> [UserGuide] {
        guard pages.indices.contains(i) else { return [] }
        return main.shownUserGuides(group: pages[i].group)
    }
}
