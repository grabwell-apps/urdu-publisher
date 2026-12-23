import CoreGraphics
import Foundation

/// Draws a paragraph rule's line style. Styles 1 and 6–10 are parallel solid strokes across the rule's band; the others repeat a
/// pattern along it. Proportions are in thousandths of the rule's width, from its top edge.
public enum RulePainter {
    /// Number of the styles a user can pick, in the order of InPage's list (0 none, then 1–23 and 1000).
    public static let styles: [Int] = [0] + Array(1...23) + [1000]

    /// Parallel strokes: (offset from the top, thickness), thousandths of the width.
    static let strokes: [Int: [(Int, Int)]] = [
        1: [(0, 1000)],                                   // solid
        6: [(0, 333), (667, 333)],                        // double
        7: [(0, 600), (800, 200)],                        // thick over thin
        8: [(0, 200), (400, 600)],                        // thin over thick
        9: [(0, 100), (300, 400), (900, 100)],            // thin, thick, thin
        10: [(0, 200), (400, 200), (800, 200)],           // three equal
    ]

    /// Draws style `style` as a band from x0 to x1 (x0 < x1), `top` to `top + width`, in page points.
    public static func draw(style: Int, from x0: Double, to x1: Double, top: Double, width w: Double,
                            colour: CGColor, background: CGColor?, in ctx: CGContext) {
        guard style != 0, w > 0, x1 > x0 else { return }
        ctx.saveGState()
        defer { ctx.restoreGState() }
        let band = CGRect(x: x0, y: top, width: x1 - x0, height: w)
        ctx.setFillColor(colour)
        if let s = strokes[style] {
            for (off, t) in s {
                ctx.fill(CGRect(x: x0, y: top + w * Double(off) / 1000, width: x1 - x0, height: w * Double(t) / 1000))
            }
            return
        }
        if let background { ctx.setFillColor(background); ctx.fill(band); ctx.setFillColor(colour) }
        drawPattern(style, band: band, colour: colour, in: ctx)
    }

    /// Pattern elements per style: (length in thousandths of the width, shape), and how many extra repeats to
    /// draw beyond those that fit (style 19's overlapping rings take one more).
    static let patterns: [Int: (extra: Int, elements: [(Int, Shape)])] = [
        2: (0, [(1000, .circle), (600, .gap)]),
        3: (0, [(2500, .bar), (450, .gap)]),
        4: (0, [(2500, .bar), (2500, .rails)]),
        5: (0, [(2500, .bar), (450, .gap), (1000, .bar), (450, .gap)]),
        11: (0, [(1000, .circle), (1000, .dumbbell)]),
        12: (0, [(1000, .circle), (2000, .diamond)]),
        13: (0, [(1000, .arch), (100, .gap)]),
        14: (0, [(1000, .archDown), (100, .gap)]),
        15: (0, [(1000, .squareDiamond), (300, .gap)]),
        16: (0, [(1000, .star), (100, .gap)]),
        17: (0, [(2000, .slant), (300, .gap)]),
        18: (0, [(1000, .arrow), (10, .gap)]),
        19: (1, [(1000, .ring), (-125, .gap)]),
        20: (0, [(2000, .hatchDown)]),
        21: (0, [(2000, .hatchUp)]),
        22: (0, [(2000, .hatchCross)]),
        23: (0, [(1000, .crescent), (-100, .gap)]),
    ]

    /// Element shapes. Those before `.bar` stretch to make the pattern end exactly at the rule's end.
    enum Shape: Int, Comparable {
        case gap, hatchDown, hatchUp, hatchCross, rails, diamond, dumbbell, bar, arch, archDown, crescent,
             squareDiamond, circle, star, slant, arrow, ring
        static func < (a: Shape, b: Shape) -> Bool { a.rawValue < b.rawValue }
        var stretches: Bool { self < .bar }
        /// Shapes that keep their own size, centred, when not even one repeat fits.
        var keepsSize: Bool { [.circle, .ring, .arch, .archDown].contains(self) }
    }

    /// Element lengths for a rule `length` long and `w` wide, and how many times the pattern repeats; the rule draws `repeats
    /// × elements + 1` elements, ending on a copy of the first.
    static func fit(_ pattern: (extra: Int, elements: [(Int, Shape)]), length: Double, width w: Double)
        -> (lengths: [Double], repeats: Int) {
        let els = pattern.elements
        var lengths = els.map { Double($0.0) * w / 1000 }
        let total = lengths.reduce(0, +)
        let stretchable = zip(lengths, els).filter { $0.1.1.stretches }.map(\.0).reduce(0, +)
        if els.count == 1, els[0].1.stretches { lengths[0] = length }
        let first = lengths[0]
        guard first + total <= length, total > 0 else {
            if !els[0].1.keepsSize { lengths[0] = length }
            return (lengths, 0)
        }
        let n = Int((length - first) / total) + pattern.extra
        let spare = (length - first - Double(n) * total) / Double(n)   // per repeat; negative with extra repeats
        for (i, e) in els.enumerated() where e.1.stretches {
            lengths[i] = stretchable == 0 ? lengths[i] + spare : lengths[i] * (stretchable + spare) / stretchable
        }
        return (lengths, n)
    }

    /// Patterned styles (2–5, 11–23). Style 1000 isn't mapped and draws solid.
    static func drawPattern(_ style: Int, band: CGRect, colour: CGColor, in ctx: CGContext) {
        let w = band.height
        guard let pattern = patterns[style], w > 0.75 else { ctx.fill(band); return }   // hairlines draw solid
        let (lengths, n) = fit(pattern, length: band.width, width: w)
        let els = pattern.elements
        let count = n * els.count + 1, middle = count / 2
        ctx.clip(to: band.insetBy(dx: 0, dy: -w))
        var x = band.minX
        for i in 0..<count {
            let k = i % els.count, shape = els[k].1, len = lengths[k]
            var r = CGRect(x: x, y: band.minY, width: len, height: w)
            if n == 0, shape.keepsSize, len < band.width { r.origin.x = band.midX - len / 2 }
            draw(shape, in: r, index: i, middle: middle, band: band, colour: colour, ctx: ctx)
            x += len
        }
    }

    static func draw(_ shape: Shape, in r: CGRect, index i: Int, middle: Int, band: CGRect, colour: CGColor,
                     ctx: CGContext) {
        let t = r.height, L = r.width, cy = r.midY, top = r.minY, bottom = r.maxY
        func poly(_ pts: [(Double, Double)]) {
            ctx.beginPath(); ctx.addLines(between: pts.map { CGPoint(x: $0.0, y: $0.1) }); ctx.closePath(); ctx.fillPath()
        }
        switch shape {
        case .gap: break
        case .bar: ctx.fill(r)
        case .hatchDown, .hatchUp, .hatchCross:
            ctx.saveGState(); ctx.clip(to: r)
            ctx.setStrokeColor(colour); ctx.setLineWidth(0.5)
            let step = 6.0                                    // a Windows hatch is 8 pixels: 6pt at 96 dpi
            var x = (r.minX / step).rounded(.down) * step - t
            while x < r.maxX + t {
                if shape != .hatchUp { ctx.move(to: CGPoint(x: x, y: top)); ctx.addLine(to: CGPoint(x: x + t, y: bottom)) }
                if shape != .hatchDown { ctx.move(to: CGPoint(x: x + t, y: top)); ctx.addLine(to: CGPoint(x: x, y: bottom)) }
                x += step
            }
            ctx.strokePath(); ctx.restoreGState()
        case .rails:
            ctx.fill(CGRect(x: r.minX, y: top, width: L, height: t / 6))
            ctx.fill(CGRect(x: r.minX, y: bottom - t / 6, width: L, height: t / 6))
        case .diamond:
            poly([(r.minX, cy), (r.midX, top), (r.maxX, cy), (r.midX, bottom)])
        case .dumbbell:
            ctx.fillEllipse(in: CGRect(x: r.minX, y: cy - t / 4, width: L / 3, height: t / 2))
            ctx.fillEllipse(in: CGRect(x: r.maxX - L / 3, y: cy - t / 4, width: L / 3, height: t / 2))
            ctx.fill(CGRect(x: r.minX + L / 6, y: cy - t / 24, width: L * 2 / 3, height: t / 12))
        case .arch, .archDown:
            // An inverted V: legs t/6 wide, a flat top t/3 wide, and a dot inside near the open side.
            let up = shape == .arch
            let edge = up ? top : bottom, open = up ? bottom : top, sign = up ? 1.0 : -1.0
            ctx.beginPath()
            ctx.addLines(between: [CGPoint(x: r.minX, y: open), CGPoint(x: r.midX - t / 6, y: edge),
                                   CGPoint(x: r.midX + t / 6, y: edge), CGPoint(x: r.maxX, y: open)])
            ctx.closePath()
            ctx.addLines(between: [CGPoint(x: r.minX + t / 6, y: open), CGPoint(x: r.midX, y: edge + sign * t / 3),
                                   CGPoint(x: r.maxX - t / 6, y: open)])
            ctx.closePath()
            ctx.fillPath(using: .evenOdd)
            ctx.fillEllipse(in: CGRect(x: r.midX - t / 8, y: open - sign * t / 4 - t / 8, width: t / 4, height: t / 4))
        case .crescent:
            let d = L * 5 / 6
            ctx.fillEllipse(in: CGRect(x: r.minX, y: cy - d / 2, width: d, height: d))
            ctx.saveGState(); ctx.setFillColor(CGColor(gray: 1, alpha: 1))
            ctx.fillEllipse(in: CGRect(x: r.minX - L / 12, y: cy - d / 2 - L / 12, width: d, height: d))
            ctx.restoreGState()
        case .squareDiamond:
            poly([(r.minX, cy), (r.midX, cy - L / 2), (r.maxX, cy), (r.midX, cy + L / 2)])
        case .circle:
            ctx.fillEllipse(in: CGRect(x: r.minX, y: cy - L / 2, width: L, height: L))
        case .star:
            poly([(r.minX, cy + t / 4), (r.maxX, cy + t / 4), (r.midX, top)])
            poly([(r.minX, cy - t / 4), (r.maxX, cy - t / 4), (r.midX, bottom)])
        case .slant:
            poly([(r.minX + t / 2, top), (r.maxX + t / 2, top), (r.maxX - t / 2, bottom), (r.minX - t / 2, bottom)])
        case .arrow:
            if i < middle { poly([(r.midX, cy), (r.maxX, top), (r.maxX, bottom)]) }
            else if i > middle { poly([(r.minX, top), (r.minX, bottom), (r.midX, cy)]) }
            else {
                poly([(r.minX, cy), (r.midX, top), (r.midX, bottom)])
                poly([(r.midX, top), (r.maxX, cy), (r.midX, bottom)])
            }
        case .ring:
            ctx.setStrokeColor(colour); ctx.setLineWidth(t / 10)
            ctx.strokeEllipse(in: CGRect(x: r.minX, y: cy - L / 2, width: L, height: L).insetBy(dx: t / 20, dy: t / 20))
        }
    }
}
