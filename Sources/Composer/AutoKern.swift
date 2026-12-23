import CoreGraphics
import CoreText
import Foundation

/// Auto Kerning (Typographic Preferences, record 0x0217). InPage pulls each letter group of Nastaliq text towards
/// the one before it until their ink, measured along a 65° slant, is 85 font units apart; it only ever tightens. A
/// "carry" passes from glyph to glyph, and from segment to segment: the previous glyph's ink overhang to the left
/// of its origin along the slant, plus the margin. Our engine applies the rule to the font it draws with (InPage's
/// own Nastaliq fonts are closed), so the amounts follow our stand-in's outlines; the result is a kerning amount
/// per character, used alike for measuring and drawing.
public enum AutoKern {
    /// The gap kept between two glyphs' slanted ink edges, in the font's own units.
    public static let margin = 85.0
    /// cot 65°: a slant line through ink point (x, y) meets the baseline at x − y × cot 65°.
    static let cotSlant = 1 / tan(65 * Double.pi / 180)

    /// Where the 65° lines touching a glyph's ink on its right and left meet the baseline, in font units from the
    /// glyph's origin, fractions dropped; nil for a glyph with no ink.
    public struct Extents: Equatable { public var right: Double, left: Double }

    private static var cache: [String: Extents?] = [:]
    private static let lock = NSLock()

    /// The stored value at segment offset 30 when no carry is known, and when the segment is underlined (seen).
    public static let none: UInt32 = 0xC000_0001, underlined: UInt32 = 0xC000_0002

    /// Fonts whose Urdu text InPage kerns: its own Nastaliq engine's and the listed Unicode Nastaliq fonts. For us:
    /// any Nastaliq name, or none (the default Nastaliq).
    public static func applies(toFontNamed name: String) -> Bool { name.isEmpty || FontMapper.isNastaliqName(name) }

    static func extents(_ font: CTFont, _ glyph: CGGlyph) -> Extents? {
        let name = CTFontCopyPostScriptName(font) as String
        let key = "\(name)|\(glyph)"
        lock.lock()
        let hit = cache[key]
        lock.unlock()
        if let hit { return hit }
        // The lock is held only for the cache: font calls may wait on the system's font service, and other
        // threads mustn't queue behind them. The font at its em size is copied from the one in hand, which needs
        // no lookup by name.
        let upem = Double(CTFontGetUnitsPerEm(font))
        var plain = CGAffineTransform.identity  // without any width scaling the font in hand carries
        let base = CTFontCreateCopyWithAttributes(font, upem, &plain, nil)
        var lo = Double.infinity, hi = -Double.infinity
        func see(_ p: CGPoint) {
            let v = Double(p.x) - Double(p.y) * cotSlant
            lo = min(lo, v); hi = max(hi, v)
        }
        if let path = CTFontCreatePathForGlyph(base, glyph, nil) {
            var last = CGPoint.zero
            path.applyWithBlock { el in
                let e = el.pointee, pts = e.points
                switch e.type {
                case .moveToPoint, .addLineToPoint: see(pts[0]); last = pts[0]
                case .addQuadCurveToPoint:
                    for k in 1...8 {
                        let t = CGFloat(k) / 8, u = 1 - t
                        see(CGPoint(x: u * u * last.x + 2 * u * t * pts[0].x + t * t * pts[1].x,
                                    y: u * u * last.y + 2 * u * t * pts[0].y + t * t * pts[1].y))
                    }
                    last = pts[1]
                case .addCurveToPoint:
                    for k in 1...8 {
                        let t = CGFloat(k) / 8, u = 1 - t
                        let a = u * u * u, b = 3 * u * u * t, c = 3 * u * t * t, d = t * t * t
                        see(CGPoint(x: a * last.x + b * pts[0].x + c * pts[1].x + d * pts[2].x,
                                    y: a * last.y + b * pts[0].y + c * pts[1].y + d * pts[2].y))
                    }
                    last = pts[2]
                default: break
                }
            }
        }
        let r: Extents? = lo.isFinite ? Extents(right: hi.rounded(.towardZero), left: lo.rounded(.towardZero)) : nil
        lock.lock()
        cache[key] = r
        lock.unlock()
        return r
    }

    static func isMark(_ u: UInt16) -> Bool {
        guard let s = Unicode.Scalar(u) else { return false }
        let c = s.properties.generalCategory
        return c == .nonspacingMark || c == .enclosingMark || c == .spacingMark
    }

    static func isArabicIndicDigit(_ u: UInt16) -> Bool { (0x0660...0x0669).contains(u) || (0x06F0...0x06F9).contains(u) }

    /// Kerning for one piece of Urdu text set in `font` (no other attributes): the amount added to each
    /// character's advance (piece index → points, always negative), with `carry` (points) passed in from the text
    /// before and out to the text after. `widthPermille`: the run's font width, which scales the extents.
    public static func kerns(_ piece: [UInt16], font: CTFont, widthPermille: Double = 1000,
                             carry: inout Double?) -> [Int: Double] {
        guard !piece.isEmpty else { return [:] }
        let s = NSAttributedString(string: String(decoding: piece, as: UTF16.self),
                                   attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
        let line = CTLineCreateWithAttributedString(s)
        struct G { var glyph: CGGlyph, index: Int, advance: Double, x: Double, y: Double, visual: Int }
        var glyphs: [G] = []
        var visual = 0
        for run in CTLineGetGlyphRuns(line) as? [CTRun] ?? [] {
            let n = CTRunGetGlyphCount(run)
            guard n > 0 else { continue }
            var gs = [CGGlyph](repeating: 0, count: n), idx = [CFIndex](repeating: 0, count: n)
            var adv = [CGSize](repeating: .zero, count: n), pos = [CGPoint](repeating: .zero, count: n)
            CTRunGetGlyphs(run, CFRange(), &gs); CTRunGetStringIndices(run, CFRange(), &idx)
            CTRunGetAdvances(run, CFRange(), &adv); CTRunGetPositions(run, CFRange(), &pos)
            for k in 0..<n {
                glyphs.append(G(glyph: gs[k], index: idx[k], advance: Double(adv[k].width), x: Double(pos[k].x),
                                y: Double(pos[k].y), visual: visual))
                visual += 1
            }
        }
        // Logical order; a character's glyphs from the right (right-to-left text).
        glyphs.sort { $0.index != $1.index ? $0.index < $1.index : $0.visual > $1.visual }
        let scale = Double(CTFontGetSize(font)) / Double(CTFontGetUnitsPerEm(font)) * widthPermille / 1000
        let gap = margin * scale
        var out: [Int: Double] = [:]
        var seen = Set<Int>()
        // The previous processed glyph in this piece: its left slant edge on the page, and the advances of glyphs
        // skipped since (they keep their room, as in InPage).
        var prevEdge: Double?, skipped = 0.0
        for g in glyphs {
            let start = seen.insert(g.index).inserted        // the first glyph of its character
            let u = piece[g.index]
            if u == 0x20 || u == 0xA0 {
                // InPage resets the carry at a space after a space and passes it across a word's first space, so
                // the next word tucks in too. Ours resets at every space: our stand-in's word ends lack the room
                // InPage's fonts keep, and words ran together (line breaks agree as well either way).
                carry = nil; prevEdge = nil
                continue
            }
            if isArabicIndicDigit(u) { carry = nil; prevEdge = nil; skipped = 0; continue }
            guard start, !isMark(u), g.advance > 0, g.glyph > 127, let e = extents(font, g.glyph),
                  e.right != 0 || e.left != 0 else { skipped += start && !isMark(u) ? g.advance : 0; continue }
            // Where the glyph's slant edges meet the baseline, where it is drawn (our Nastaliq stand-in raises
            // letters along a word's slope; InPage's rule takes glyphs at the baseline).
            let lift = g.y * cotSlant
            let right = g.x - lift + e.right * scale, left = g.x - lift + e.left * scale
            if let pe = prevEdge {
                // Within the piece: the real distance between the two slant edges, less the skipped room.
                let distance = pe - right - skipped
                if distance > gap { out[g.index, default: 0] -= distance - gap }
            } else if let c = carry, g.advance - (right - g.x) > c {
                // From the text before: InPage's rule, the previous glyph taken as just after this one.
                out[g.index, default: 0] += (right - g.x) + c - g.advance
            }
            prevEdge = left
            skipped = 0
            carry = gap - (left - g.x)
        }
        return out
    }

    /// The value InPage stores at segment offset 30 for a carry (file units), or `none`.
    public static func stored(_ carry: Double?) -> UInt32 {
        guard let c = carry else { return none }
        return UInt32(bitPattern: Int32((c * 2000).rounded(.towardZero)))
    }

    /// A carry read back from offset 30, or nil for none and underlined.
    public static func carry(stored v: UInt32) -> Double? {
        v == none || v == underlined ? nil : Double(Int32(bitPattern: v)) / 2000
    }

    /// The attribute that carries a character's kerning amount (points) in our attributed strings. CoreText ignores
    /// it (it also ignores its own kerning in Arabic script), so the measurer adds the amounts and the renderer
    /// places the glyphs itself (`KernedLine`).
    public static let key = NSAttributedString.Key("UrduPublisher.autoKern")

    /// Marks the kerning on one run's piece of text `s` (in `font`), passing the carry on; returns the amounts' sum.
    @discardableResult
    static func apply(to s: NSMutableAttributedString, _ piece: [UInt16], font: CTFont, char c: CharFormat, urdu: Bool,
                      fontName: String, on: Bool, carry: inout Double?) -> Double {
        guard on else { return 0 }
        if c.underline != 0 { carry = nil; return 0 }         // stored as "underlined": the next one starts afresh
        var sum = 0.0
        if urdu && applies(toFontNamed: fontName) {
            for (i, d) in kerns(piece, font: font, widthPermille: c.widthPermille, carry: &carry) where i < s.length {
                s.addAttribute(key, value: d, range: NSRange(location: i, length: 1))
                sum += d
            }
        } else if piece.indices.contains(where: { $0 >= 2 && piece[$0] == 0x20 && (piece[$0 - 1] == 0x20 || piece[$0 - 1] == 0xA0) }) {
            carry = nil                                       // a row of spaces
        } else if piece.contains(where: isArabicIndicDigit) {
            carry = nil
        }
        return sum
    }
}

/// A shaped line with Auto Kerning's amounts applied: each amount shortens the advance of the first glyph of its
/// character (logical order), so in right-to-left text everything to that glyph's right moves left by it.
public struct KernedLine {
    public let line: CTLine
    /// Glyph positions after kerning, per glyph run (visual order).
    let runs: [(run: CTRun, glyphs: [CGGlyph], positions: [CGPoint], indices: [CFIndex])]
    /// Sum of the amounts (≤ 0).
    public let total: Double
    /// Each cut: the origin of the glyph that takes it (unkerned, from the line's origin) and its amount. A cut
    /// moves everything to the right of that origin.
    let cuts: [(x: Double, amount: Double)]

    public init?(_ line: CTLine, _ text: NSAttributedString) {
        var amounts: [Int: Double] = [:]
        text.enumerateAttribute(AutoKern.key, in: NSRange(location: 0, length: text.length)) { v, r, _ in
            if let d = v as? Double { for i in r.location..<r.location + r.length { amounts[i] = d } }
        }
        guard !amounts.isEmpty else { return nil }
        self.line = line
        var out: [(CTRun, [CGGlyph], [CGPoint], [CFIndex])] = []
        var shift = 0.0, cuts: [(x: Double, amount: Double)] = []
        let runs = CTLineGetGlyphRuns(line) as? [CTRun] ?? []
        // The glyph whose advance takes each amount: its character's first glyph in logical order, which in a
        // right-to-left run is the rightmost one.
        var taker: [Int: (run: Int, glyph: Int)] = [:]
        for (ri, run) in runs.enumerated() {
            let n = CTRunGetGlyphCount(run)
            var idx = [CFIndex](repeating: 0, count: n)
            CTRunGetStringIndices(run, CFRange(), &idx)
            let rtl = CTRunGetStatus(run).contains(.rightToLeft)
            for k in 0..<n where amounts[idx[k]] != nil {
                if let t = taker[idx[k]], !(rtl && (ri, k) > (t.run, t.glyph)) && !(!rtl && (ri, k) < (t.run, t.glyph)) { continue }
                taker[idx[k]] = (ri, k)
            }
        }
        let takes = Dictionary(taker.map { ($0.value.run * 1_000_000 + $0.value.glyph, amounts[$0.key]!) }, uniquingKeysWith: +)
        for (ri, run) in runs.enumerated() {
            let n = CTRunGetGlyphCount(run)
            var gs = [CGGlyph](repeating: 0, count: n), pos = [CGPoint](repeating: .zero, count: n)
            var idx = [CFIndex](repeating: 0, count: n)
            CTRunGetGlyphs(run, CFRange(), &gs); CTRunGetPositions(run, CFRange(), &pos); CTRunGetStringIndices(run, CFRange(), &idx)
            for k in 0..<n {
                if let d = takes[ri * 1_000_000 + k] { cuts.append((Double(pos[k].x), d)) }
                pos[k].x += shift
                if let d = takes[ri * 1_000_000 + k] { shift += d }
            }
            out.append((run, gs, pos, idx))
        }
        self.runs = out
        self.total = amounts.values.reduce(0, +)
        self.cuts = cuts
    }

    /// The caret offset for string index k: CoreText's, moved by the cuts to its left.
    public func offset(_ k: Int) -> Double {
        let x = Double(CTLineGetOffsetForStringIndex(line, k, nil))
        return x + cuts.reduce(0) { $1.x < x - 0.001 ? $0 + $1.amount : $0 }
    }

    /// The string index whose caret offset is nearest x.
    public func index(at x: Double, count: Int) -> Int {
        (0...max(0, count)).min { abs(offset($0) - x) < abs(offset($1) - x) } ?? 0
    }

    /// Draws the glyphs at their kerned positions, at the context's text origin (as CTLineDraw would).
    public func draw(in ctx: CGContext, curves: Bool = false) {
        for r in runs {
            let attrs = CTRunGetAttributes(r.run) as NSDictionary
            guard let fontValue = attrs[kCTFontAttributeName as String] else { continue }
            let font = fontValue as! CTFont
            ctx.saveGState()
            if let shift = attrs[PageRenderer.baselineShiftKey.rawValue] as? Double { ctx.translateBy(x: 0, y: -shift) }
            if let c = attrs[kCTForegroundColorAttributeName as String] { ctx.setFillColor(c as! CGColor); ctx.setStrokeColor(c as! CGColor) }
            if let w = attrs[kCTStrokeWidthAttributeName as String] as? Double, w > 0 {
                ctx.setTextDrawingMode(.stroke); ctx.setLineWidth(CTFontGetSize(font) * w / 100)
            }
            if let style = attrs[PageRenderer.hatchKey.rawValue] as? Int {
                let colour = attrs[kCTForegroundColorAttributeName as String].map { $0 as! CGColor } ?? CGColor(gray: 0, alpha: 1)
                let path = curves ? PageRenderer.glyphPath(font, r.glyphs, r.positions, in: ctx) : nil
                PageRenderer.drawHatched(style, font: font, positions: r.positions, colour: colour, in: ctx, path: path) {
                    CTFontDrawGlyphs(font, r.glyphs, r.positions, r.glyphs.count, ctx)
                }
            } else if curves {
                let w = attrs[kCTStrokeWidthAttributeName as String] as? Double ?? 0
                PageRenderer.outlineGlyphs(font, r.glyphs, r.positions, in: ctx, stroke: w > 0, fillAndStroke: w < 0)
            } else {
                CTFontDrawGlyphs(font, r.glyphs, r.positions, r.glyphs.count, ctx)
            }
            ctx.restoreGState()
        }
    }
}
