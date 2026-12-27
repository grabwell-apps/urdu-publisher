import CoreGraphics
import CoreText
import Foundation
import InpFormat

/// Where a document's text boxes and columns sit on their pages, and what pushes text away inside
/// them.
public struct FrameGeometry {
    public let main: MainPart
    public let setup: PageSetup
    let objects: [Int: [PlacedObject]]
    let rightToLeft: Bool

    public init(_ main: MainPart, rightToLeft: Bool) {
        self.main = main
        setup = main.pageSetup
        objects = Dictionary(uniqueKeysWithValues: (0..<main.groups.count).map { ($0, main.placedObjects(group: $0)) })
        self.rightToLeft = rightToLeft
    }

    /// A title text box: record 0x0300 = 1 (hypothesis: seen on lite-sample-1's one-line label boxes).
    public func isTitleBox(group: Int, index: Int) -> Bool {
        object(group: group, index: index)?.isTitleBox ?? false
    }

    public func object(group: Int, index: Int) -> PlacedObject? {
        objects[group].flatMap { index < $0.count ? $0[index] : nil }
    }

    /// A text box's rectangle: its own geometry, or its page's margin box (mirrored on left-hand pages of a
    /// double-sided document).
    public func boxRect(_ o: PlacedObject?, group: Int) -> CGRect {
        if let f = o?.frame, f.width > 0, f.height > 0 { return CGRect(x: f.x, y: f.y, width: f.width, height: f.height) }
        let m = setup.marginBox(group: o?.group ?? group)
        return CGRect(x: m.x, y: m.y, width: m.width, height: m.height)
    }

    /// The box less its Inset (PlacedObject.textInset).
    func insetRect(_ o: PlacedObject?, _ box: CGRect) -> CGRect {
        guard let i = o?.textInset else { return box }
        return CGRect(x: box.minX + i.left, y: box.minY + i.top, width: max(1, box.width - i.left - i.right),
                      height: max(1, box.height - i.top - i.bottom))
    }

    /// The page rectangle of one column of a text box. Column width = (box − gutters) ÷ columns; Urdu documents
    /// number columns from the right (hypothesis: column 0 is the rightmost).
    public func columnRect(group: Int, object: Int, column: Int, storedWidth: Double, storedHeight: Double) -> CGRect {
        let obj = self.object(group: group, index: object)
        let box = insetRect(obj, boxRect(obj, group: group))
        let cols = max(1, obj?.records[0x0305]?.u16.map(Int.init) ?? setup.columns)
        let gutter = obj?.points(0x0306) ?? setup.gutter
        let width = storedWidth > 0 ? storedWidth : (box.width - gutter * Double(cols - 1)) / Double(cols)
        let c = min(column, cols - 1)
        let index = rightToLeft ? cols - 1 - c : c
        return CGRect(x: box.minX + Double(index) * (width + gutter), y: box.minY,
                      width: width, height: storedHeight > 0 ? storedHeight : box.height)
    }

    /// Objects that push text away on a page: pictures and drawn boxes whose wrap switch (0x7E0F) isn't 0 (default:
    /// wrap, seen); text and title boxes the same, but only the text of boxes behind them (lite-sample-1's stored
    /// lines go round a title box on top of a text box; the automatic text box never pushes); lines only with the
    /// switch on (off by default, help). Rectangles include the stand-off gaps (0x7E11–0x7E14; hypothesis: left,
    /// top, right, bottom). A polygon (shape 6 or 7 with corners in 0x7E1B) gives thin bands, each as wide as the
    /// shape is there, so text follows its edges (polygons are cut edge by edge); so does a turned box or a
    /// slanted line.
    public func wrapRects(group: Int, excluding own: Int) -> [CGRect] {
        (objects[group] ?? []).flatMap { o -> [CGRect] in
            guard o.index != own, !o.isHidden else { return [] }
            let wrap = o.records[0x7E0F]?.u16
            switch o.kind {
            case 5: guard (wrap ?? 1) != 0 else { return [] }
            case 3: guard (wrap ?? 1) != 0, o.index > own, o.records[0x0301] == nil else { return [] }
            case 4: guard (wrap ?? 0) != 0 else { return [] }
            default: return []
            }
            return Self.wrapOutline(o)
        }
    }

    /// An elliptical text box (shape 0x0505 = 1) holds its text inside the ellipse: bands 2 pt high cover the
    /// parts of the box outside it, so each line gets the narrower of the spans at its top and bottom (shapes
    /// holding text use the narrower span).
    public func shapeBands(group: Int, object: Int) -> [CGRect] {
        guard let o = self.object(group: group, index: object), o.kind == 3, o.records[0x0505]?.u16 == 1 else { return [] }
        let box = insetRect(o, boxRect(o, group: group))
        guard box.width > 1, box.height > 1 else { return [] }
        let a = box.width / 2, b = box.height / 2, cx = box.midX, cy = box.midY
        func half(_ y: Double) -> Double {
            let t = (y - cy) / b
            return t * t >= 1 ? 0 : a * (1 - t * t).squareRoot()
        }
        var out: [CGRect] = []
        var top = Double(box.minY)
        while top < box.maxY {
            let bottom = min(Double(box.maxY), top + 2)
            let w = min(half(top), half(bottom))
            if w <= 0 {
                out.append(CGRect(x: box.minX, y: top, width: box.width, height: bottom - top))
            } else {
                out.append(CGRect(x: box.minX, y: top, width: cx - w - box.minX, height: bottom - top))
                out.append(CGRect(x: cx + w, y: top, width: box.maxX - cx - w, height: bottom - top))
            }
            top = bottom
        }
        return out.filter { $0.width > 0.01 }
    }

    /// The bands or rectangle one wrapping object pushes text out of, with its stand-off gaps.
    static func wrapOutline(_ o: PlacedObject) -> [CGRect] {
        if let e = o.lineEnds { return lineOutline(o, e.start, e.end) }
        guard let f = o.frame else { return [] }
        let l: Double = o.points(0x7E11) ?? 0, t: Double = o.points(0x7E12) ?? 0
        let r: Double = o.points(0x7E13) ?? 0, b: Double = o.points(0x7E14) ?? 0
        let shape = o.records[0x0505]?.u16 ?? 0
        if shape == 6 || shape == 7, let pts = o.polygonPoints, pts.count >= 3 {
            return polygonBands(pts, step: 2).map { (q: CGRect) -> CGRect in
                CGRect(x: q.minX - l, y: q.minY - t, width: q.width + l + r, height: q.height + t + b)
            }
        }
        let rect = CGRect(x: f.x - l, y: f.y - t, width: f.width + l + r, height: f.height + t + b)
        // A turned box pushes text away along its turned sides.
        guard o.rotation != 0 else { return [rect] }
        let c = (x: f.x + f.width / 2, y: f.y + f.height / 2)
        let corners: [(x: Double, y: Double)] = [(rect.minX, rect.minY), (rect.maxX, rect.minY), (rect.maxX, rect.maxY), (rect.minX, rect.maxY)]
        return polygonBands(corners.map { MainPart.turned($0, about: c, by: o.rotation) }, step: 2)
    }

    /// A line's outline: as thick as the line, with the stand-off gaps; a slanted line in 2 pt bands.
    static func lineOutline(_ o: PlacedObject, _ a: CGPoint, _ b: CGPoint) -> [CGRect] {
        let l: Double = o.points(0x7E11) ?? 0, t: Double = o.points(0x7E12) ?? 0
        let r: Double = o.points(0x7E13) ?? 0, bt: Double = o.points(0x7E14) ?? 0
        let half = max(0.5, o.points(0x7E05) ?? 1) / 2
        func padded(_ q: CGRect) -> CGRect { CGRect(x: q.minX - l, y: q.minY - t, width: q.width + l + r, height: q.height + t + bt) }
        if a.x == b.x || a.y == b.y {
            return [padded(CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
                .insetBy(dx: -half, dy: -half))]
        }
        let len = hypot(b.x - a.x, b.y - a.y)
        let nx = -(b.y - a.y) / len * half, ny = (b.x - a.x) / len * half
        let quad: [(x: Double, y: Double)] = [(a.x + nx, a.y + ny), (b.x + nx, b.y + ny), (b.x - nx, b.y - ny), (a.x - nx, a.y - ny)]
        return polygonBands(quad, step: 2).map(padded)
    }

    /// Horizontal bands `step` points high covering a closed polygon, each from the leftmost to the rightmost point
    /// of the shape within it.
    static func polygonBands(_ pts: [(x: Double, y: Double)], step: Double) -> [CGRect] {
        let y0 = pts.map(\.y).min()!, y1 = pts.map(\.y).max()!
        guard y1 > y0 else { return [] }
        var out: [CGRect] = []
        var top = y0
        while top < y1 {
            let bottom = min(y1, top + step)
            var xs: [Double] = pts.filter { $0.y >= top && $0.y <= bottom }.map(\.x)
            for y in [top, (top + bottom) / 2, bottom] {
                for k in pts.indices {
                    let a = pts[k], c = pts[(k + 1) % pts.count]
                    guard (a.y - y) * (c.y - y) <= 0, a.y != c.y else { continue }
                    xs.append(a.x + (y - a.y) * (c.x - a.x) / (c.y - a.y))
                }
            }
            if let lo = xs.min(), let hi = xs.max(), hi > lo {
                out.append(CGRect(x: lo, y: top, width: hi - lo, height: bottom - top))
            }
            top = bottom
        }
        return out
    }

    /// Free stretches of a band of a column (column coordinates), after cutting out wrap rectangles.
    public static func stretches(column: CGRect, wraps: [CGRect], top: Double, height: Double) -> [Stretch] {
        var free = [Stretch(left: 0, right: column.width)]
        let bandTop = column.minY + top, bandBottom = bandTop + height
        for r in wraps where r.maxY > bandTop && r.minY < bandBottom {
            let cl = r.minX - column.minX, cr = r.maxX - column.minX
            guard cr > 0, cl < column.width else { continue }
            free = free.flatMap { s -> [Stretch] in
                if cr <= s.left || cl >= s.right { return [s] }
                var out: [Stretch] = []
                if cl > s.left { out.append(Stretch(left: s.left, right: cl)) }
                if cr < s.right { out.append(Stretch(left: cr, right: s.right)) }
                return out
            }
        }
        // Beside an object, stretches narrower than this stay empty (hypothesis: InPage left a 22.6pt strip beside
        // the master logo in two-page-native empty although short words fit;, Open).
        if free != [Stretch(left: 0, right: column.width)] {
            return free.filter { $0.width >= minimumWrapStretch }
        }
        return free.filter { $0.width > 0.5 }
    }

    public static var minimumWrapStretch: Double = 36
}

/// Font metrics learned from the lines InPage stored in the same document. InPage's own fonts can't be read, so
/// the Mac font standing in for one is scaled to the widths and heights InPage used for it.
public struct Calibration {
    struct FontKey: Hashable { var font: Int, urdu: Bool }
    struct SizeKey: Hashable { var font: Int, urdu: Bool, size: Int }
    /// Widths: InPage's width ≈ glyphs × our glyph width + spaces × space × font size (fitted per font).
    var widthFit: [FontKey: (glyphs: Double, spacePerPoint: Double)] = [:]
    /// Fonts whose stored lines our stand-in reproduces better without Auto Kerning: measured unkerned (its
    /// outlines differ from InPage's own font's, so the kerning amounts can't match there).
    var kernOff: Set<FontKey> = []
    /// Fits for text measured without Auto Kerning (the setting off, or a font in `kernOff`).
    var plainFit: [FontKey: (glyphs: Double, spacePerPoint: Double)] = [:]

    /// Whether Auto Kerning is used in measuring text in this font (when the document has it on).
    public func kerns(font: Int, urdu: Bool) -> Bool { !kernOff.contains(FontKey(font: font, urdu: urdu)) }

    func fit(_ k: FontKey, kerned: Bool) -> (glyphs: Double, spacePerPoint: Double)? {
        kerned ? widthFit[k] : (plainFit[k] ?? widthFit[k])
    }
    var heights: [SizeKey: (a: Double, d: Double)] = [:]

    public init() {}

    /// One stored line as evidence: our glyph width, the spaces calibration learns (× size) and the width InPage's
    /// rules fix, for its text, the same for its text plus the next word (wrapped lines only), and the width it had.
    struct BreakSample {
        var g1: Double, n1: Double, f1 = 0.0, next: (Double, Double, Double)?, width: Double
        init(g1: Double, n1: Double, f1: Double = 0, next: (Double, Double, Double)?, width: Double) {
            self.g1 = g1; self.n1 = n1; self.f1 = f1; self.next = next; self.width = width
        }
    }

    static func wordEnd(_ u: [UInt16], _ a: Int, _ b: Int) -> Int {
        var e = b
        while e > a && (u[e - 1] == 0x20 || u[e - 1] < 0x20) { e -= 1 }
        return e
    }

    /// Finds the glyph scale and the space width (per point of size) under which the most stored lines break where
    /// InPage broke them: the line's text fits its width, and with the next word it doesn't. Ties go to the middle of
    /// the best region.
    static func fitWidths(_ v: [BreakSample]) -> (glyphs: Double, spacePerPoint: Double) {
        let f = fitWidthsCounted(v); return (f.glyphs, f.spacePerPoint)
    }

    /// `fitWidths`, with the number of stored lines the fit reproduces.
    static func fitWidthsCounted(_ v: [BreakSample]) -> (glyphs: Double, spacePerPoint: Double, hits: Int) {
        var best = -1, hits: [(Double, Double)] = []
        var k = 0.6
        while k <= 1.6 {
            var s = 0.0
            while s <= 1.2 {
                var n = 0
                for x in v {
                    let w1 = k * x.g1 + s * x.n1 + x.f1
                    guard w1 <= x.width + 0.001 else { continue }
                    if let nx = x.next { if k * nx.0 + s * nx.1 + nx.2 > x.width + 0.001 { n += 1 } } else { n += 1 }
                }
                if n > best { best = n; hits = [(k, s)] } else if n == best { hits.append((k, s)) }
                s += 0.01
            }
            k += 0.0025
        }
        let mk = hits.map(\.0).reduce(0, +) / Double(hits.count), ms = hits.map(\.1).reduce(0, +) / Double(hits.count)
        // The centre of the best set, if it is itself one of the best; else the best point nearest to it.
        let pick = hits.min { abs($0.0 - mk) / 0.01 + abs($0.1 - ms) / 0.02 < abs($1.0 - mk) / 0.01 + abs($1.1 - ms) / 0.02 }!
        return (pick.0, pick.1, best)
    }

    public var isEmpty: Bool { widthFit.isEmpty && heights.isEmpty }

    /// For a document with no InPage lines to learn from (a new document): InPage's automatic line height, which
    /// every sample shows for every font (0.75 × size above the baseline, 0.3515 × size below, before the extra
    /// spacing), and the width fits learned from InPage 3 documents for the fonts a new document uses.
    public static func defaults(fontNames: [String]) -> Calibration {
        // Learned with Auto Kerning (two-page-native) and without it (`plain`).
        let known: [String: (urdu: Bool, glyphs: Double, space: Double)] = [
            "Noori Nastaliq": (true, 0.6375, 0.73), "Arial Unicode MS": (false, 0.74, 0.60),
        ]
        let plain: [String: (glyphs: Double, space: Double)] = ["Noori Nastaliq": (0.805, 0.43)]
        var c = Calibration()
        for (i, name) in fontNames.enumerated() {
            for urdu in [true, false] {
                c.heights[SizeKey(font: i, urdu: urdu, size: 1200)] = (0.75 * 12, 0.35154 * 12)
            }
            if let k = known[name] { c.widthFit[FontKey(font: i, urdu: k.urdu)] = (k.glyphs, k.space) }
            if let p = plain[name], let k = known[name] { c.plainFit[FontKey(font: i, urdu: k.urdu)] = (p.glyphs, p.space) }
        }
        return c
    }

    /// Heights for a font and size: learned for it; else learned for the same font at another size, scaled; else
    /// learned for another font at the same size; else nil (our font's own metrics are used).
    func heights(font: Int, urdu: Bool, size: Double) -> (a: Double, d: Double)? {
        let key = SizeKey(font: font, urdu: urdu, size: Int((size * 100).rounded()))
        if let h = heights[key] { return h }
        func nearest(_ keys: [SizeKey]) -> SizeKey? { keys.min { abs($0.size - key.size) < abs($1.size - key.size) } }
        if let k = nearest(heights.keys.filter { $0.font == font && $0.urdu == urdu }), let h = heights[k] {
            let f = Double(key.size) / Double(k.size); return (h.a * f, h.d * f)
        }
        if let k = heights.keys.first(where: { $0.size == key.size && $0.urdu == urdu }) { return heights[k] }
        if let k = nearest(heights.keys.filter { $0.urdu == urdu }), let h = heights[k] {
            let f = Double(key.size) / Double(k.size); return (h.a * f, h.d * f)
        }
        return nil
    }

    /// Learns from stored lines whose text has one format: segment widths that weren't justified, and line heights
    /// of lines in the middle of a paragraph with automatic spacing.
    public static func learn(main: MainPart, measurer m: TextMeasurer) -> Calibration {
        var c = Calibration()
        // Both ways, so that switching Auto Kerning later measures with a matching fit.
        let setting = m.type.autoKerning
        m.type.autoKerning = true
        let kerned = collect(main: main, measurer: m)
        m.type.autoKerning = false
        let plain = collect(main: main, measurer: m).breaks
        m.type.autoKerning = setting
        for (k, v) in kerned.breaks where v.count >= 5 {
            let withKern = fitWidthsCounted(v)
            c.widthFit[k] = (withKern.glyphs, withKern.spacePerPoint)
            if let p = plain[k], p.count >= 5 {
                let without = fitWidthsCounted(p)
                c.plainFit[k] = (without.glyphs, without.spacePerPoint)
                // Auto Kerning stays for a font only where it reproduces InPage's breaks at least as well.
                if without.hits > withKern.hits { c.widthFit[k] = (without.glyphs, without.spacePerPoint); c.kernOff.insert(k) }
            }
        }
        func median(_ v: [Double]) -> Double { let s = v.sorted(); return s[s.count / 2] }
        for (k, v) in kerned.heights where v.count >= 2 {
            c.heights[k] = (median(v.map(\.0)), median(v.map(\.1)))
        }
        return c
    }

    /// The evidence in the stored lines: break samples per font, and heights per font and size.
    static func collect(main: MainPart, measurer m: TextMeasurer) -> (breaks: [FontKey: [BreakSample]], heights: [SizeKey: [(Double, Double)]]) {
        var breaks: [FontKey: [BreakSample]] = [:]
        var hs: [SizeKey: [(Double, Double)]] = [:]
        let units = m.units
        for story in main.storedStories {
            for f in story.frames {
                for l in f.lines where !l.isSpacer && l.textLength > 0 {
                    let a = l.textStart, b = min(units.count, l.textStart + l.textLength)
                    guard a < b else { continue }
                    let r = m.run(at: a)
                    // One format over the line's text (a paragraph mark in a run of its own doesn't count).
                    let bt = units[b - 1] == 0x0D ? b - 1 : b
                    guard bt > a, r.range.lowerBound <= a, r.range.upperBound >= bt else { continue }
                    let urdu = units[a..<b].contains(where: isArabicScript)
                    // Widths: the break InPage made bounds the width (see `fitWidths`).
                    let hasLatin = units[a..<b].contains { ($0 >= 0x41 && $0 <= 0x5A) || ($0 >= 0x61 && $0 <= 0x7A) }
                    let stretchCount = l.segments.filter { $0.position & 1 != 0 }.count
                    if !(urdu && hasLatin) && stretchCount <= 1 {
                        var ps = a
                        while ps > 0 && units[ps - 1] != 0x0D { ps -= 1 }
                        let p = r.para
                        let indent = max(0, p.startIndent + (a == ps ? p.firstIndent : 0)) + max(0, p.endIndent)
                        let width = (l.available > 0 ? l.available : f.width) - indent
                        let e1 = wordEnd(units, a, b)
                        func sums(_ e: Int) -> (Double, Double, Double) {
                            m.widthParts(a, e).reduce((0, 0, 0)) { ($0.0 + $1.glyphs, $0.1 + $1.spaceUnits, $0.2 + $1.fixed) }
                        }
                        let (g1, n1, f1) = sums(e1)
                        var next: (Double, Double, Double)?
                        if units[b - 1] != 0x0D && b < units.count && r.range.upperBound > b {
                            var e2 = b
                            while e2 < min(units.count, r.range.upperBound) && units[e2] != 0x20 && units[e2] != 0x0D { e2 += 1 }
                            if e2 > b { next = sums(e2) }
                        }
                        if g1 > 1 && width > 3 {
                            breaks[FontKey(font: urdu ? r.char.urduFont : r.char.latinFont, urdu: urdu), default: []]
                                .append(BreakSample(g1: g1, n1: n1, f1: f1, next: next, width: width))
                        }
                    }
                    // Heights: lines with automatic spacing and no space above or below them.
                    let p = r.para
                    let first = a == 0 || units[a - 1] == 0x0D, last = units[b - 1] == 0x0D
                    guard p.lineSpacing == 0, !first || p.spaceBefore == 0, !last || p.spaceAfter == 0 else { continue }
                    let h = l.height - p.interLineSpacing
                    let key = SizeKey(font: urdu ? r.char.urduFont : r.char.latinFont, urdu: urdu,
                                      size: Int((r.char.size * 100).rounded()))
                    if p.leadingStyle {
                        let s = h / (1 + Double(p.autoBaselineExtra) / 1000)
                        let A = l.baseline - (h - s)
                        if A > 0 && A < s { hs[key, default: []].append((A, s - A)) }
                    } else {
                        let s = h / (1 + Double(p.autoLineExtra) / 1000)
                        let mine = m.heights(a, bt, calibrated: false)
                        let share = mine.a / max(0.001, mine.a + mine.d)
                        hs[key, default: []].append((s * share, s * (1 - share)))
                    }
                }
            }
        }
        return (breaks, hs)
    }
}

/// Re-composes stories after an edit and writes the new lines into the document's lists.
public struct StoryComposer {
    public init() {}

    /// Replaces text [range) with `new`, then re-composes the story from the start of the edited paragraph to the
    /// story's end (an edit re-composes its paragraph and what follows). Returns the story's index, or nil when
    /// the edit is outside every story.
    @discardableResult
    public func edit(_ main: inout MainPart, replacing range: Range<Int>, with new: [UInt16],
                     calibration: Calibration? = nil) throws -> Int? {
        let before = main.storyIndexes
        let calib = calibration ?? {
            let r = FormatResolver(main)
            return Calibration.learn(main: main, measurer: TextMeasurer(main, r))
        }()
        // The story holding the position; at a boundary between two stories, the one that starts there. Typing at
        // the very end of the text belongs to the last story.
        guard let si = before.firstIndex(where: { $0.textRange.contains(range.lowerBound) })
                ?? before.lastIndex(where: { $0.textRange.upperBound == range.lowerBound && !$0.textRange.isEmpty }) else {
            try main.replaceText(range, with: new)
            return nil
        }
        try main.replaceText(range, with: new, atStoryStart: si > 0 && range.lowerBound == before[si].textRange.lowerBound)
        let delta = new.count - range.count
        let story = before[si]
        let units = main.textUnits
        // Start of the paragraph holding the edit.
        var p0 = range.lowerBound
        while p0 > story.textRange.lowerBound && units[p0 - 1] != 0x0D { p0 -= 1 }
        recompose(&main, story: story, from: p0, to: story.textRange.upperBound + delta, calibration: calib,
                  unchangedAfter: (range.upperBound, delta))
        return si
    }

    /// Re-composes the stories touched by text range [range) after its formatting changed (the text is the same).
    /// Each story is composed again from the start of the paragraph holding the range, stopping where the lines
    /// fall back into their old places after it.
    public func reflow(_ main: inout MainPart, range: Range<Int>, calibration: Calibration) {
        let units = main.textUnits
        for story in main.storyIndexes where !story.textRange.isEmpty {
            let r = story.textRange
            guard range.lowerBound < r.upperBound, range.upperBound >= r.lowerBound else { continue }
            var p0 = max(range.lowerBound, r.lowerBound)
            while p0 > r.lowerBound && units[p0 - 1] != 0x0D { p0 -= 1 }
            // The paragraph end: a change to paragraph format can move lines up to there.
            var p1 = min(max(range.upperBound, p0), r.upperBound)
            while p1 < r.upperBound && (p1 == 0 || units[p1 - 1] != 0x0D) { p1 += 1 }
            recompose(&main, story: story, from: p0, to: r.upperBound, calibration: calibration,
                      unchangedAfter: (p1, 0))
        }
    }

    /// Re-composes text [p0, end) of a story into its frames, keeping the lines before p0. With `unchangedAfter` (the
    /// edit's old end and the change in length), composing stops as soon as a line after the edit starts at the same
    /// text, in the same frame and at the same height as an old line: the old lines from there on are kept (InPage
    /// stops the same way).
    public func recompose(_ main: inout MainPart, story: StoryIndex, from p0: Int, to end: Int,
                          calibration: Calibration, unchangedAfter: (oldEnd: Int, delta: Int)? = nil) {
        let resolver = FormatResolver(main)
        let runs = resolver.runs
        let measurer = TextMeasurer(main, resolver)
        measurer.calibration = calibration
        measurer.storyStarts = Set(main.storyIndexes.map(\.textRange.lowerBound))
        let composer = ParagraphComposer(measurer)
        let rtlDoc = runs.first?.para.rightToLeft ?? true
        let geo = FrameGeometry(main, rightToLeft: rtlDoc)
        let units = measurer.units
        let bytesPerUnit = 2
        var lists = main.text.documentLists
        // Tables are composed a whole row at a time: an edit inside a cell starts at its row.
        let tableLayout = TableLayout(main: main, measurer: measurer)
        var composedCells: [Int: TableLayout.ComposedCell] = [:]
        let p0 = tableLayout.rowStart(containing: p0) ?? p0

        // Lines kept: everything before p0, frame by frame. Filling resumes in the frame of the last kept line, so
        // a shorter text can pull lines back into it.
        var kept: [[LineRecord]] = Array(repeating: [], count: story.frames.count)
        // Where each kept line's text starts (nil for a line without text), for the column-end rules.
        var keptStarts: [[Int?]] = Array(repeating: [], count: story.frames.count)
        var textPos = story.textRange.lowerBound
        var startFrame = 0
        outer: for (k, f) in story.frames.enumerated() {
            for li in f.lines {
                if textPos >= p0 { break outer }
                let l = lists.lines[li]
                kept[k].append(l)
                keptStarts[k].append(l.textLength > 0 ? textPos : nil)
                textPos += Int(l.textLength) / bytesPerUnit
                startFrame = k
            }
        }
        let resumeAt = textPos

        // Where each old text line started (old text positions), for the early stop.
        struct OldLine { var frame: Int, y: Double, index: Int }
        var oldAt: [Int: OldLine] = [:]
        if unchangedAfter != nil {
            var tp = story.textRange.lowerBound
            for (k, f) in story.frames.enumerated() {
                var yy = 0.0
                for (j, li) in f.lines.enumerated() {
                    let l = lists.lines[li]
                    if l.textLength > 0 && oldAt[tp] == nil { oldAt[tp] = OldLine(frame: k, y: yy, index: j) }
                    tp += Int(l.textLength) / bytesPerUnit
                    yy += points(l.height)
                }
            }
        }

        // Fill frames from startFrame on.
        var overflow: [LineRecord] = []
        var fi = startFrame
        var y = fi < kept.count ? kept[fi].reduce(0.0) { $0 + points($1.height) } : 0
        var pos = resumeAt
        var paraStart = pos
        while paraStart > story.textRange.lowerBound && units[paraStart - 1] != 0x0D { paraStart -= 1 }
        var lineInPara = 0
        var stopped = false
        var startRuleDone = -1
        let pageNumberBase = main.pageSetup.firstPageNumber - main.firstPageGroup
        func groupOf(_ k: Int) -> Int {
            let b = lists.frames[story.frames[k].entry].body
            return b.count >= 20 ? Int(b.u16(at: 18)) : 0
        }
        func hasText(_ k: Int) -> Bool { keptStarts[k].contains { $0 != nil } }
        /// The frame a paragraph with a start rule (0x7F89: 1 new column, 2 new page, 3 odd page, 4 even page) goes
        /// to, from frame `k`.
        /// Where a paragraph with break `rule` starts. 5 Section and 6 Chapter (4.1) start numbering sections and
        /// chapters; whether they also move the paragraph wasn't traced, so they place it anywhere.
        func ruleFrame(_ rule: Int, from k: Int) -> Int {
            let count = story.frames.count
            switch rule {
            case 1: return hasText(k) ? k + 1 : k
            case 2, 3, 4:
                var n = k
                let g = groupOf(k)
                if (0...k).contains(where: { groupOf($0) == g && hasText($0) }) {
                    while n < count && groupOf(n) == g { n += 1 }
                }
                if rule != 2 {
                    let wantOdd = rule == 3
                    while n < count && ((pageNumberBase + groupOf(n)) % 2 != 0) != wantOdd { n += 1 }
                }
                return n
            default: return k
            }
        }
        /// A master copy hidden on its page takes no text: the story goes on in the next frame.
        func hiddenFrame(_ k: Int) -> Bool {
            let b = lists.frames[story.frames[k].entry].body
            guard b.count >= 20 else { return false }
            return geo.object(group: Int(b.u16(at: 18)), index: Int(b.u16(at: 16)))?.isHidden ?? false
        }
        while pos < end {
            if fi < story.frames.count, kept[fi].isEmpty, hiddenFrame(fi) { fi += 1; y = 0; continue }
            if pos == paraStart, lineInPara == 0, startRuleDone != pos, fi < story.frames.count {
                startRuleDone = pos
                let next = ruleFrame(measurer.run(at: pos).para.startAt, from: fi)
                if next != fi { fi = next; y = 0; continue }
            }
            if let u = unchangedAfter, pos >= u.oldEnd + u.delta, fi < story.frames.count,
               let o = oldAt[pos - u.delta], o.frame == fi, abs(o.y - y) < 0.001 {
                let f = story.frames[fi]
                kept[fi] += f.lines.dropFirst(o.index).map { lists.lines[$0] }
                for k in (fi + 1)..<story.frames.count { kept[k] = story.frames[k].lines.map { lists.lines[$0] } }
                overflow = story.endLines.map { lists.lines[$0] }
                stopped = true
                break
            }
            var paraEnd = pos
            while paraEnd < end && units[paraEnd] != 0x0D { paraEnd += 1 }
            if paraEnd < end { paraEnd += 1 }
            let frame: FrameEntry? = fi < story.frames.count ? lists.frames[story.frames[fi].entry] : nil
            let fb = frame?.body ?? []
            let group = fb.count >= 20 ? Int(fb.u16(at: 18)) : 0, object = fb.count >= 18 ? Int(fb.u16(at: 16)) : 0
            // A title text box grows with its text: its column has no foot.
            let colH = fb.count >= 8 && !geo.isTitleBox(group: group, index: object) ? points(fb.i32(at: 0)) : .greatestFiniteMagnitude
            let colW = fb.count >= 8 ? points(fb.i32(at: 4)) : 0
            let column = fb.count >= 34 ? Int(fb.u16(at: 32)) : 0
            let rect = geo.columnRect(group: group, object: object, column: column, storedWidth: colW, storedHeight: colH)
            // Format › Text Wrap: the chain's frame entries hold the switch at offset 22 (hypothesis: 0 on every
            // title box of lite-sample-1, 1 on the other boxes); with it off, objects don't push the text.
            let wrapOn = fb.count < 24 || fb.u16(at: 22) != 0
            let wraps = frame == nil ? [] : (wrapOn ? geo.wrapRects(group: group, excluding: object) : []) + geo.shapeBands(group: group, object: object)
            let atTop = fi < kept.count ? kept[fi].isEmpty : false
            if let row = tableLayout.rowAt[pos] {
                let (rec, cells) = tableLayout.composeRow(table: row.table, row: row.row, columnWidth: rect.width,
                                                          measurer: measurer, composer: composer)
                // A row isn't split between columns: it goes on in the next frame when it doesn't fit.
                if frame != nil && y + points(rec.height) > colH + 0.001 && !kept[fi].isEmpty {
                    fi += 1; y = 0
                    continue
                }
                for c in cells { composedCells[c.start] = c }
                if frame != nil { kept[fi].append(rec); keptStarts[fi].append(pos) } else { overflow.append(rec) }
                y += points(rec.height)
                pos += Int(rec.textLength) / bytesPerUnit
                paraStart = pos
                lineInPara = 0
                continue
            }
            // No free space at this height (an object covers the column's width): move down to where the space
            // changes, and store the skipped height as a line without text (seen in files with wrapped pictures).
            var cut = false
            if frame != nil, !wraps.isEmpty {
                let band = composer.bandHeight(at: pos, paragraph: paraStart, paraEnd)
                let free = FrameGeometry.stretches(column: rect, wraps: wraps, top: y, height: band)
                cut = free != [Stretch(left: 0, right: rect.width)]
                if free.isEmpty {
                    let bottoms = wraps.filter { $0.maxY > rect.minY + y && $0.minY < rect.minY + y + band }
                        .map { Double($0.maxY - rect.minY) }
                    let next = min(colH, max(y + 0.5, bottoms.min() ?? colH))
                    let rec = LineRecord(textLength: 0, height: UInt32(((next - y) * unitsPerPoint).rounded()),
                                         mark: 0, body: [UInt8](repeating: 0, count: 8))
                    kept[fi].append(rec); keptStarts[fi].append(nil)
                    y += points(rec.height)
                    if y >= colH - 0.001 { fi += 1; y = 0 }
                    continue
                }
            }
            guard story.frames.isEmpty || fi <= story.frames.count else { break }
            let line = composer.line(at: pos, paragraph: paraStart, paraEnd, lineIndexInParagraph: lineInPara, y: y,
                                     atColumnTop: atTop, forceFirstWord: !cut, stretches: { top, h in
                                         FrameGeometry.stretches(column: rect, wraps: wraps, top: top, height: h)
                                     })
            if line.length == 0, frame != nil {
                // Nothing fits beside the object: skip down to the next object edge below this band.
                let band = composer.bandHeight(at: pos, paragraph: paraStart, paraEnd)
                let edges = wraps.flatMap { [Double($0.minY - rect.minY), Double($0.maxY - rect.minY)] }
                    .filter { $0 > y + 0.001 }
                let next = min(colH, edges.filter { $0 > y }.min() ?? colH, y + max(band, 0.5) * 50)
                let rec = LineRecord(textLength: 0, height: UInt32(((next - y) * unitsPerPoint).rounded()),
                                     mark: 0, body: [UInt8](repeating: 0, count: 8))
                kept[fi].append(rec); keptStarts[fi].append(nil)
                y += points(rec.height)
                if y >= colH - 0.001 { fi += 1; y = 0 }
                continue
            }
            if frame != nil && y + line.height > colH + 0.001 && !kept[fi].isEmpty {
                // The line doesn't fit: the column ends here and the next frame takes it (with no frame left, the
                // text overflows). Widows, orphans and the keep rules may send more lines with it.
                let back = columnEnd(at: pos, lines: keptStarts[fi], measurer: measurer, composer: composer,
                                     width: rect.width, storyStart: story.textRange.lowerBound,
                                     linesBefore: { a, b in keptStarts.joined().filter { $0.map { $0 >= a && $0 < b } ?? false }.count })
                if back.keep < kept[fi].count {
                    kept[fi].removeSubrange(back.keep...); keptStarts[fi].removeSubrange(back.keep...)
                    pos = back.position
                    paraStart = pos
                    while paraStart > story.textRange.lowerBound && units[paraStart - 1] != 0x0D { paraStart -= 1 }
                    lineInPara = keptStarts.joined().filter { $0.map { $0 >= paraStart && $0 < pos } ?? false }.count
                }
                fi += 1; y = 0
                continue
            }
            let rec = line.record
            if frame != nil { kept[fi].append(rec); keptStarts[fi].append(pos) } else { overflow.append(rec) }
            y += points(rec.height)
            pos += max(1, line.length)
            lineInPara += 1
            if pos >= paraEnd { paraStart = pos; lineInPara = 0 }
        }

        _ = stopped
        // Write back: the story's frames take their new lines and heights; the story-end entry takes the overflow
        // (hypothesis: text that no frame holds stays owed to the story).
        var newLines: [LineRecord] = []
        var lineRanges: [(Int, [LineRecord])] = []
        for (k, f) in story.frames.enumerated() {
            lineRanges.append((f.entry, kept[k]))
        }
        let firstLine = story.frames.first?.lines.lowerBound ?? story.endLines.lowerBound
        let lastLine = story.endLines.upperBound
        var titleBoxes: [(ObjectRef, Int32)] = []
        for (entry, ls) in lineRanges {
            let used = UInt32(ls.reduce(0) { $0 + Int($1.height) })
            lists.frames[entry].height = used
            newLines += ls
            // A title box's bottom follows its text (at least one line high).
            let b = lists.frames[entry].body
            if b.count >= 20, geo.isTitleBox(group: Int(b.u16(at: 18)), index: Int(b.u16(at: 16))), used > 0 {
                lists.frames[entry].body.putI32(Int32(used), at: 0)
                titleBoxes.append((ObjectRef(group: Int(b.u16(at: 18)), index: Int(b.u16(at: 16))), Int32(used)))
            }
        }
        if let e = story.endEntry {
            lists.frames[e].height = UInt32(overflow.reduce(0) { $0 + Int($1.height) })
        }
        newLines += overflow
        lists.lines.replaceSubrange(firstLine..<lastLine, with: newLines)
        main.text.documentLists = lists
        tableLayout.store(&main, composed: composedCells, range: story.textRange.lowerBound..<max(end, story.textRange.upperBound))
        for (ref, h) in titleBoxes where main.placedObjects(group: ref.group)[ref.index].records[0x7E03]?.i32 != h {
            main.setObjectValue(ref, 0x7E03, Int(h), bytes: 4)
        }
    }
}

extension StoryComposer {
    /// InPage's column-end rules: with the line at `position` not fitting, walk back over the column's lines
    /// (`lines`: each one's text start, nil for a line without text) and move lines to the next column while the
    /// break would follow a paragraph that keeps with the next one, or would leave fewer of a paragraph's lines
    /// than its Widows value (Keep Together: all of them) in this column; then move more so that at least Orphans
    /// lines start the next column. Returns how many of the column's entries stay and where the next column
    /// starts. A column is never emptied of text (our choice).
    func columnEnd(at position: Int, lines: [Int?], measurer m: TextMeasurer, composer: ParagraphComposer,
                   width: Double, storyStart: Int, linesBefore: (Int, Int) -> Int) -> (keep: Int, position: Int) {
        let units = m.units
        let text = lines.enumerated().compactMap { i, s in s.map { (index: i, start: $0) } }
        guard !text.isEmpty else { return (lines.count, position) }
        func isParaStart(_ i: Int) -> Bool { i <= storyStart || units[i - 1] == 0x0D }
        func paraStart(_ i: Int) -> Int { var p = i; while p > storyStart && units[p - 1] != 0x0D { p -= 1 }; return p }
        var k = text.count, brk = position          // text lines staying; where the next column starts
        while k > 0 {
            if isParaStart(brk) {
                // Between paragraphs: the one before goes with this one when it keeps with the next (not when this
                // one has a rule for where it starts: any break other than None, as Lite's "≠ 0" reads; that 4.1's
                // Section and Chapter count too is a hypothesis).
                guard m.run(at: text[k - 1].start).para.keepWithNext, m.run(at: brk).para.startAt == 0 else { break }
            } else {
                let p = m.run(at: brk).para
                let need = p.keepTogether ? Int.max : p.widows
                guard need >= 2 else { break }
                let ps = paraStart(brk)
                // A paragraph already split by an earlier column can't be kept together any more.
                if p.keepTogether && ps < text[0].start && p.widows < 2 { break }
                let staying = text[0..<k].filter { $0.start >= ps }.count
                guard staying > 0, staying < (ps < text[0].start && p.keepTogether ? p.widows : need) else { break }
            }
            k -= 1; brk = text[k].start
        }
        // The rules would empty the column: they give way, and the text breaks where it doesn't fit.
        if k == 0 { return (lines.count, position) }
        // Orphans: at least that many of the paragraph's lines start the next column.
        if !isParaStart(brk) {
            let p = m.run(at: brk).para
            if p.orphans > 1 {
                let ps = paraStart(brk)
                var pe = brk
                while pe < units.count && units[pe] != 0x0D { pe += 1 }
                if pe < units.count { pe += 1 }
                var count = 0, at = brk, index = linesBefore(ps, brk)
                while at < pe && count < p.orphans {
                    let l = composer.line(at: at, paragraph: ps, pe, lineIndexInParagraph: index, y: 0, atColumnTop: false,
                                          stretches: { _, _ in [Stretch(left: 0, right: width)] })
                    at += max(1, l.length); count += 1; index += 1
                }
                var more = p.orphans - count
                while more > 0 && k > 1 && text[k - 1].start >= ps { k -= 1; brk = text[k].start; more -= 1 }
            }
        }
        if k == text.count { return (lines.count, position) }
        return (text[k].index, brk)
    }

    /// Composes every story from its start, with the default calibration (a new document has no stored lines to
    /// learn from). Each story's placeholder lines tell where its text is.
    /// Re-composes whole stories, found by their text start (after inserting or deleting pages).
    public static func recompose(_ main: inout MainPart, storiesStartingAt starts: Set<Int>, calibration: Calibration) {
        for start in starts.sorted() {
            guard let s = main.storyIndexes.first(where: { $0.textRange.lowerBound == start && !$0.frames.isEmpty })
            else { continue }
            StoryComposer().recompose(&main, story: s, from: s.textRange.lowerBound, to: s.textRange.upperBound,
                                      calibration: calibration)
        }
    }

    /// Automatic page adding: while text runs past the last frame of the automatic text box chain, add pages at the
    /// end and let the text flow onto them. InPage adds one page at a time; laying out the rest of the text again
    /// for each page is slow for long text (an import), so ours adds as many pages as the text so far suggests in
    /// one go, then takes off any left empty. Stops at `limit` pages, or when new pages take no text. Returns the
    /// number of pages added.
    @discardableResult
    public static func addPagesForOverflow(_ main: inout MainPart, calibration: Calibration, limit: Int = 999) -> Int {
        var added = 0
        func overflow(_ s: StoryIndex) -> Int {
            main.text.documentLists.lines[s.endLines].reduce(0) { $0 + Int($1.textLength) } / 2
        }
        while main.isUnicodeText, main.pageCount < limit, let s = main.automaticChainStory, overflow(s) > 0 {
            let owed = overflow(s)
            let held = s.textRange.count - owed
            var k = 1
            if held > 0, main.pageCount > 0 {
                k = Int((Double(owed) * Double(main.pageCount) / Double(held)).rounded(.up))
            }
            k = max(1, min(k, limit - main.pageCount))
            main.insertPages(k, at: main.pageCount)
            guard let t = main.automaticChainStory else { break }
            let p0 = max(t.textRange.lowerBound, t.textRange.upperBound - overflow(t))
            StoryComposer().recompose(&main, story: t, from: p0, to: t.textRange.upperBound, calibration: calibration)
            added += k
            if let u = main.automaticChainStory, overflow(u) >= owed {
                // The new pages took nothing (a line taller than the box, or no box on the page): take them out.
                _ = try? main.deletePages((main.pageCount - k)..<main.pageCount)
                added -= k
                break
            }
        }
        // Pages added beyond what the text needed hold none of it: take them off again, from the end.
        while added > 0, main.pageCount > 1, let t = main.automaticChainStory, !holdsText(main, t, page: main.pageCount - 1) {
            guard (try? main.deletePages((main.pageCount - 1)..<main.pageCount)) != nil else { break }
            added -= 1
        }
        return added
    }

    /// Whether any of the story's frames on page `page` (from 0) holds text.
    static func holdsText(_ main: MainPart, _ s: StoryIndex, page: Int) -> Bool {
        let lists = main.text.documentLists, group = main.firstPageGroup + page
        return s.frames.contains { f in
            let b = lists.frames[f.entry].body
            guard b.count >= 20, Int(b.u16(at: 18)) == group else { return false }
            return lists.lines[f.lines].contains { $0.textLength > 0 }
        }
    }

    public static func composeAll(_ main: inout MainPart, calibration: Calibration? = nil) {
        let calibration = calibration ?? Calibration.defaults(fontNames: FormatResolver(main).fontNames)
        for i in main.storyIndexes.indices {
            let s = main.storyIndexes[i]
            StoryComposer().recompose(&main, story: s, from: s.textRange.lowerBound, to: s.textRange.upperBound,
                                      calibration: calibration)
        }
    }
}
