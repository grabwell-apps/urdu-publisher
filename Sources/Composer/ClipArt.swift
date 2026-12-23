import CoreGraphics
import CoreText
import Foundation

/// Our own Islamic clip art. InPage 4.1 ships a library of Islamic clip art; its pictures are InPage's, so this
/// library is drawn from geometry by our own code (stars, rosettes, medallions, frames, borders, arches) and from
/// the Mac's Arabic fonts (calligraphy). Each design becomes a Windows metafile of filled polygons, the vector kind
/// of picture InPage stores, in one colour.
public enum ClipArt {
    public enum Category: String, CaseIterable, Sendable {
        case stars = "Stars and Rosettes"
        case frames = "Frames and Medallions"
        case borders = "Borders and Dividers"
        case symbols = "Symbols"
        case calligraphy = "Calligraphy"
    }

    /// Filled polygons in points (y down), with the fill rule they are drawn with.
    public struct Shape {
        public var polygons: [[CGPoint]]
        public var evenOdd: Bool
    }

    public struct Item: Identifiable, Sendable {
        public let id: String
        public let name: String
        public let category: Category
        /// Size at 100%, in points.
        public let size: CGSize
        let make: @Sendable (CGSize) -> [Shape]
        public var shapes: [Shape] { make(size) }
    }

    public static let colours: [(name: String, rgb: (UInt8, UInt8, UInt8))] = [
        ("Black", (0, 0, 0)), ("Green", (0, 104, 71)), ("Gold", (176, 134, 39)),
        ("Blue", (22, 59, 122)), ("Maroon", (122, 24, 36)),
    ]

    // MARK: geometry

    static func polar(_ c: CGPoint, _ r: Double, _ a: Double) -> CGPoint {
        CGPoint(x: c.x + r * cos(a), y: c.y + r * sin(a))
    }
    /// A star of n points: outer radius R, inner r, first point straight up.
    static func star(_ c: CGPoint, _ R: Double, _ r: Double, _ n: Int, turn: Double = 0) -> [CGPoint] {
        (0..<2 * n).map { k in polar(c, k % 2 == 0 ? R : r, -.pi / 2 + turn + Double(k) * .pi / Double(n)) }
    }
    static func regular(_ c: CGPoint, _ R: Double, _ n: Int, turn: Double = 0) -> [CGPoint] {
        (0..<n).map { polar(c, R, -.pi / 2 + turn + Double($0) * 2 * .pi / Double(n)) }
    }
    static func circle(_ c: CGPoint, _ r: Double, _ n: Int = 96) -> [CGPoint] { regular(c, r, n) }
    static func ellipse(_ c: CGPoint, _ a: Double, _ b: Double, turn: Double, _ n: Int = 40) -> [CGPoint] {
        (0..<n).map { k in
            let t = Double(k) * 2 * .pi / Double(n)
            let x = a * cos(t), y = b * sin(t)
            return CGPoint(x: c.x + x * cos(turn) - y * sin(turn), y: c.y + x * sin(turn) + y * cos(turn))
        }
    }
    static func rect(_ r: CGRect) -> [CGPoint] {
        [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY)]
    }
    /// A rectangle with its corners cut at 45°.
    static func octagonal(_ r: CGRect, cut: Double) -> [CGPoint] {
        [CGPoint(x: r.minX + cut, y: r.minY), CGPoint(x: r.maxX - cut, y: r.minY), CGPoint(x: r.maxX, y: r.minY + cut),
         CGPoint(x: r.maxX, y: r.maxY - cut), CGPoint(x: r.maxX - cut, y: r.maxY), CGPoint(x: r.minX + cut, y: r.maxY),
         CGPoint(x: r.minX, y: r.maxY - cut), CGPoint(x: r.minX, y: r.minY + cut)]
    }
    /// The inner radius that makes an n-pointed star out of overlapping polygons stepping `skip` corners
    /// ({n/skip}: 8/3 for the khatam's two squares is 8/2).
    static func innerRadius(_ R: Double, _ n: Int, skip: Int) -> Double {
        R * cos(Double(skip) * .pi / Double(n)) / cos(Double(skip - 1) * .pi / Double(n))
    }
    /// A pointed (equilateral) arch: straight sides from the bottom up to `spring`, then two arcs meeting at the top.
    static func pointedArch(_ r: CGRect, spring: Double) -> [CGPoint] {
        let w = r.width, left = r.minX, right = r.maxX
        var pts = [CGPoint(x: left, y: r.maxY), CGPoint(x: left, y: spring)]
        // Arc from the left springing point, centred on the right one, up to the apex (60° for an equilateral arch).
        let rise = spring - r.minY
        // The circle through the springing point and the apex, centred on the springing line.
        let radius = max(w / 2 * 1.02, (w * w / 4 + rise * rise) / w)
        let cR = CGPoint(x: left + radius, y: spring), cL = CGPoint(x: right - radius, y: spring)
        let apexX = left + w / 2
        let aEnd = acos((apexX - cR.x) / radius)
        for k in 1...24 {
            let a = .pi - (.pi - aEnd) * Double(k) / 24
            pts.append(CGPoint(x: cR.x + radius * cos(a), y: spring - radius * sin(a)))
        }
        let bStart = acos((apexX - cL.x) / radius)
        for k in 1...24 {
            let a = bStart - bStart * Double(k) / 24
            pts.append(CGPoint(x: cL.x + radius * cos(a), y: spring - radius * sin(a)))
        }
        pts.append(CGPoint(x: right, y: r.maxY))
        return pts
    }
    static func scaled(_ pts: [CGPoint], about c: CGPoint, _ k: Double) -> [CGPoint] {
        pts.map { CGPoint(x: c.x + ($0.x - c.x) * k, y: c.y + ($0.y - c.y) * k) }
    }

    // MARK: the designs

    static func centre(_ s: CGSize) -> CGPoint { CGPoint(x: s.width / 2, y: s.height / 2) }

    public static let items: [Item] = geometric + calligraphy

    static let geometric: [Item] = [
        Item(id: "khatam", name: "Eight-Point Star", category: .stars, size: CGSize(width: 144, height: 144)) { s in
            let c = centre(s), R = s.width / 2 * 0.98
            let outer = star(c, R, innerRadius(R, 8, skip: 2), 8)
            return [Shape(polygons: [outer, scaled(outer, about: c, 0.84), regular(c, R * 0.42, 8, turn: .pi / 8)], evenOdd: true)]
        },
        Item(id: "hexagram", name: "Six-Point Star", category: .stars, size: CGSize(width: 144, height: 144)) { s in
            let c = centre(s), R = s.width / 2 * 0.98
            let outer = star(c, R, R / sqrt(3), 6)
            return [Shape(polygons: [outer, scaled(outer, about: c, 0.84), regular(c, R * 0.32, 6, turn: .pi / 6)], evenOdd: true)]
        },
        Item(id: "star10", name: "Ten-Point Star", category: .stars, size: CGSize(width: 144, height: 144)) { s in
            let c = centre(s), R = s.width / 2 * 0.98
            let outer = star(c, R, innerRadius(R, 10, skip: 3), 10)
            return [Shape(polygons: [outer, scaled(outer, about: c, 0.86), star(c, R * 0.5, R * 0.38, 10, turn: .pi / 10)], evenOdd: true)]
        },
        Item(id: "star12", name: "Twelve-Point Star", category: .stars, size: CGSize(width: 144, height: 144)) { s in
            let c = centre(s), R = s.width / 2 * 0.98
            let outer = star(c, R, innerRadius(R, 12, skip: 4), 12)
            return [Shape(polygons: [outer, scaled(outer, about: c, 0.87), circle(c, R * 0.3), circle(c, R * 0.22)], evenOdd: true)]
        },
        Item(id: "rosette12", name: "Rosette", category: .stars, size: CGSize(width: 144, height: 144)) { s in
            let c = centre(s), R = s.width / 2
            let petals = (0..<12).map { k -> [CGPoint] in
                let a = -.pi / 2 + Double(k) * .pi / 6
                return ellipse(polar(c, R * 0.62, a), R * 0.36, R * 0.11, turn: a)
            }
            return [Shape(polygons: petals, evenOdd: false),
                    Shape(polygons: [circle(c, R * 0.22), circle(c, R * 0.15), star(c, R * 0.12, R * 0.06, 8)], evenOdd: true)]
        },
        Item(id: "starcross", name: "Star Panel", category: .stars, size: CGSize(width: 216, height: 216)) { s in
            let n = 4, cell = s.width / Double(n)
            var stars: [[CGPoint]] = []
            for i in 0..<n { for j in 0..<n {
                let c = CGPoint(x: cell * (Double(i) + 0.5), y: cell * (Double(j) + 0.5)), R = cell * 0.5
                stars.append(star(c, R, innerRadius(R, 8, skip: 2), 8, turn: .pi / 8))
            } }
            let frame = rect(CGRect(origin: .zero, size: s)), inner = rect(CGRect(origin: .zero, size: s).insetBy(dx: 3, dy: 3))
            return [Shape(polygons: stars, evenOdd: false), Shape(polygons: [frame, inner], evenOdd: true)]
        },
        Item(id: "shamsa", name: "Shamsa Medallion", category: .frames, size: CGSize(width: 180, height: 180)) { s in
            let c = centre(s), R = s.width / 2
            let scallop = (0..<192).map { k -> CGPoint in
                let a = Double(k) * 2 * .pi / 192
                return polar(c, R * (0.88 + 0.12 * abs(cos(8 * a))), a)
            }
            return [Shape(polygons: [scallop, circle(c, R * 0.8), circle(c, R * 0.74),
                                     star(c, R * 0.7, innerRadius(R * 0.7, 8, skip: 2), 8)], evenOdd: true)]
        },
        Item(id: "cartouche", name: "Octagonal Cartouche", category: .frames, size: CGSize(width: 360, height: 96)) { s in
            let r = CGRect(origin: .zero, size: s).insetBy(dx: 14, dy: 2)
            let ends = [CGPoint(x: 0, y: s.height / 2), CGPoint(x: 16, y: s.height / 2 - 10), CGPoint(x: 16, y: s.height / 2 + 10)]
            let right = ends.map { CGPoint(x: s.width - $0.x, y: $0.y) }
            return [Shape(polygons: [octagonal(r, cut: 22), octagonal(r.insetBy(dx: 4, dy: 4), cut: 20),
                                     octagonal(r.insetBy(dx: 8, dy: 8), cut: 18), octagonal(r.insetBy(dx: 10, dy: 10), cut: 17)], evenOdd: true),
                    Shape(polygons: [ends, right], evenOdd: false)]
        },
        Item(id: "lobed", name: "Pointed Cartouche", category: .frames, size: CGSize(width: 360, height: 110)) { s in
            let c = centre(s)
            func outline(_ a: Double, _ b: Double) -> [CGPoint] {
                (0..<160).map { k -> CGPoint in
                    let t = Double(k) * 2 * .pi / 160
                    // A lens with pointed ends: x follows cos, y follows sin bent towards the ends.
                    let x = a * cos(t), y = b * sin(t) * (1 - 0.35 * pow(abs(cos(t)), 6))
                    return CGPoint(x: c.x + x, y: c.y + y)
                }
            }
            let a = s.width / 2 * 0.98, b = s.height / 2 * 0.95
            return [Shape(polygons: [outline(a, b), outline(a - 8, b - 8), outline(a - 12, b - 12), outline(a - 15, b - 15)], evenOdd: true)]
        },
        Item(id: "mihrab", name: "Pointed Arch Frame", category: .frames, size: CGSize(width: 200, height: 280)) { s in
            let r = CGRect(origin: .zero, size: s)
            let outer = pointedArch(r, spring: s.height * 0.38)
            let inner = pointedArch(r.insetBy(dx: 10, dy: 10), spring: s.height * 0.38 + 6)
            let line = pointedArch(r.insetBy(dx: 16, dy: 16), spring: s.height * 0.38 + 10)
            let line2 = pointedArch(r.insetBy(dx: 18, dy: 18), spring: s.height * 0.38 + 11)
            return [Shape(polygons: [outer, inner, line, line2], evenOdd: true)]
        },
        Item(id: "starborder", name: "Star Border", category: .borders, size: CGSize(width: 432, height: 48)) { s in
            let n = 9, step = s.width / Double(n), cy = s.height / 2, R = s.height * 0.34
            var stars: [[CGPoint]] = []
            for k in 0..<n {
                let c = CGPoint(x: step * (Double(k) + 0.5), y: cy)
                stars.append(star(c, R, innerRadius(R, 8, skip: 2), 8, turn: .pi / 8))
                if k < n - 1 { stars.append(regular(CGPoint(x: step * Double(k + 1), y: cy), R * 0.35, 4)) }
            }
            let top = rect(CGRect(x: 0, y: 0, width: s.width, height: 2.5))
            let bottom = rect(CGRect(x: 0, y: s.height - 2.5, width: s.width, height: 2.5))
            return [Shape(polygons: stars + [top, bottom], evenOdd: false)]
        },
        Item(id: "divider", name: "Divider", category: .borders, size: CGSize(width: 432, height: 36)) { s in
            let c = centre(s), R = s.height / 2 * 0.95
            let leftBar = [CGPoint(x: 0, y: c.y), CGPoint(x: c.x - R * 1.4, y: c.y - 2.5), CGPoint(x: c.x - R * 1.4, y: c.y + 2.5)]
            let rightBar = leftBar.map { CGPoint(x: s.width - $0.x, y: $0.y) }
            let diamonds = [-1.0, 1.0].map { regular(CGPoint(x: c.x + $0 * R * 1.25, y: c.y), R * 0.28, 4) }
            return [Shape(polygons: [leftBar, rightBar] + diamonds, evenOdd: false),
                    Shape(polygons: [star(c, R, innerRadius(R, 8, skip: 2), 8), regular(c, R * 0.4, 8, turn: .pi / 8)], evenOdd: true)]
        },
        Item(id: "corner", name: "Corner Ornament", category: .borders, size: CGSize(width: 144, height: 144)) { s in
            let w = s.width
            let barA = rect(CGRect(x: 0, y: 0, width: w, height: 4)), barB = rect(CGRect(x: 0, y: 0, width: 4, height: w))
            let barC = rect(CGRect(x: 10, y: 10, width: w * 0.7, height: 2)), barD = rect(CGRect(x: 10, y: 10, width: 2, height: w * 0.7))
            func arcBand(_ r1: Double, _ r2: Double) -> [CGPoint] {
                let o = CGPoint(x: 0, y: 0)
                let outer = (0...24).map { polar(o, r2, Double($0) / 24 * .pi / 2) }
                let inner = (0...24).reversed().map { polar(o, r1, Double($0) / 24 * .pi / 2) }
                return outer + inner
            }
            let R = w * 0.12
            let st = star(CGPoint(x: w * 0.32, y: w * 0.32), R, innerRadius(R, 8, skip: 2), 8, turn: .pi / 8)
            let dots = [0.62, 0.78, 0.92].map { circle(CGPoint(x: w * $0, y: 18), 3, 24) } + [0.62, 0.78, 0.92].map { circle(CGPoint(x: 18, y: w * $0), 3, 24) }
            return [Shape(polygons: [barA, barB, barC, barD, arcBand(w * 0.46, w * 0.5), st] + dots, evenOdd: false)]
        },
        Item(id: "crescent", name: "Crescent and Star", category: .symbols, size: CGSize(width: 144, height: 144)) { s in
            let R = s.width * 0.46, c = CGPoint(x: s.width * 0.48, y: s.height / 2)
            let d = R * 0.42, R2 = R * 0.84
            let x = (d * d + R * R - R2 * R2) / (2 * d), y = sqrt(max(0, R * R - x * x))
            let t1 = atan2(y, x)
            var pts: [CGPoint] = []
            for k in 0...64 { pts.append(polar(c, R, t1 + (2 * .pi - 2 * t1) * Double(k) / 64)) }
            let c2 = CGPoint(x: c.x + d, y: c.y)
            let p1 = atan2(-y, x - d), p2 = atan2(y, x - d)
            // Back along the inner circle, round its left side.
            let from = p1 < 0 ? p1 + 2 * .pi : p1
            for k in 0...64 { pts.append(polar(c2, R2, from - (from - p2) * Double(k) / 64)) }
            let sc = CGPoint(x: c.x + R * 0.55, y: c.y), sr = R * 0.3
            return [Shape(polygons: [pts], evenOdd: false),
                    Shape(polygons: [star(sc, sr, sr * 0.4, 5, turn: .pi / 2)], evenOdd: false)]
        },
        Item(id: "mosque", name: "Mosque", category: .symbols, size: CGSize(width: 216, height: 180)) { s in
            let w = s.width, h = s.height
            let base = rect(CGRect(x: w * 0.2, y: h * 0.62, width: w * 0.6, height: h * 0.38))
            let drum = rect(CGRect(x: w * 0.3, y: h * 0.52, width: w * 0.4, height: h * 0.1))
            var dome: [CGPoint] = []
            let dc = CGPoint(x: w / 2, y: h * 0.52), dr = w * 0.2
            for k in 0...40 {
                let a = .pi - .pi * Double(k) / 40
                // An onion: the top half of a circle, pulled up to a point.
                let lift = pow(sin(a), 0.6) * 0 + (1 - abs(cos(a))) * dr * 0.45
                dome.append(CGPoint(x: dc.x + dr * cos(a), y: dc.y - dr * sin(a) - lift))
            }
            let tip = rect(CGRect(x: w / 2 - 1.5, y: h * 0.06, width: 3, height: h * 0.12))
            let finial = circle(CGPoint(x: w / 2, y: h * 0.06), 4, 24)
            let door = pointedArch(CGRect(x: w * 0.44, y: h * 0.74, width: w * 0.12, height: h * 0.26), spring: h * 0.82)
            func minaret(_ x: Double) -> [[CGPoint]] {
                let shaft = rect(CGRect(x: x - 6, y: h * 0.3, width: 12, height: h * 0.7))
                let balcony = rect(CGRect(x: x - 10, y: h * 0.42, width: 20, height: 5))
                let cap = [CGPoint(x: x - 7, y: h * 0.3), CGPoint(x: x, y: h * 0.14), CGPoint(x: x + 7, y: h * 0.3)]
                return [shaft, balcony, cap]
            }
            return [Shape(polygons: [base, door], evenOdd: true),
                    Shape(polygons: [drum, dome, tip, finial] + minaret(w * 0.08) + minaret(w * 0.92), evenOdd: false)]
        },
        Item(id: "lantern", name: "Lantern", category: .symbols, size: CGSize(width: 90, height: 180)) { s in
            let w = s.width, h = s.height, cx = w / 2
            let ring = [circle(CGPoint(x: cx, y: 8), 6, 32), circle(CGPoint(x: cx, y: 8), 3.5, 32)]
            let cap = [CGPoint(x: cx - 6, y: 14), CGPoint(x: cx + 6, y: 14), CGPoint(x: cx + w * 0.38, y: h * 0.26), CGPoint(x: cx - w * 0.38, y: h * 0.26)]
            let body = rect(CGRect(x: cx - w * 0.38, y: h * 0.27, width: w * 0.76, height: h * 0.5))
            let window = pointedArch(CGRect(x: cx - w * 0.22, y: h * 0.32, width: w * 0.44, height: h * 0.4), spring: h * 0.44)
            let foot = [CGPoint(x: cx - w * 0.38, y: h * 0.78), CGPoint(x: cx + w * 0.38, y: h * 0.78), CGPoint(x: cx + 6, y: h * 0.9), CGPoint(x: cx - 6, y: h * 0.9)]
            let drop = circle(CGPoint(x: cx, y: h * 0.94), 5, 24)
            let flame = ellipse(CGPoint(x: cx, y: h * 0.56), 5, 11, turn: 0, 24)
            return [Shape(polygons: ring, evenOdd: true), Shape(polygons: [cap, foot, drop], evenOdd: false),
                    Shape(polygons: [body, window, flame], evenOdd: true)]
        },
    ]

    // MARK: calligraphy

    static let phrases: [(id: String, name: String, text: String)] = [
        ("bismillah", "Bismillah", "بسم الله الرحمن الرحيم"),
        ("allah", "Allah", "الله"),
        ("muhammad", "Muhammad", "محمد"),
        ("allahuakbar", "Allahu Akbar", "الله أكبر"),
        ("mashallah", "Masha'Allah", "ما شاء الله"),
        ("subhanallah", "Subhan Allah", "سبحان الله"),
        ("alhamdulillah", "Alhamdulillah", "الحمد لله"),
        ("eid", "Eid Mubarak", "عيد مبارك"),
        ("ramadan", "Ramadan Kareem", "رمضان كريم"),
        ("jumuah", "Jumu'ah Mubaraka", "جمعة مباركة"),
    ]
    /// Mac fonts with calligraphic Arabic, first found wins.
    static let calligraphyFonts = ["Diwan Thuluth", "DecoType Naskh", "Al Bayan", "Geeza Pro"]

    static let calligraphy: [Item] = phrases.map { p in
        let shapes = textShapes(p.text)
        let width = p.text.count > 6 ? 320.0 : 160.0
        let size = shapes.map { CGSize(width: width, height: max(24, width * $0.bounds.height / max(1, $0.bounds.width))) }
            ?? CGSize(width: width, height: 80)
        return Item(id: p.id, name: p.name, category: .calligraphy, size: size) { s in
            guard let t = textShapes(p.text), t.bounds.width > 0 else { return [] }
            let k = s.width / t.bounds.width
            let polys = t.polygons.map { $0.map { CGPoint(x: ($0.x - t.bounds.minX) * k, y: ($0.y - t.bounds.minY) * k) } }
            return [Shape(polygons: polys, evenOdd: false)]
        }
    }

    /// The phrase's glyph outlines as polygons (y down), with their bounds.
    static func textShapes(_ text: String) -> (polygons: [[CGPoint]], bounds: CGRect)? {
        let available = Set(CTFontManagerCopyAvailableFontFamilyNames() as? [String] ?? [])
        guard let family = calligraphyFonts.first(where: available.contains) else { return nil }
        let font = CTFontCreateWithName(family as CFString, 100, nil)
        let s = NSAttributedString(string: text, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
        let line = CTLineCreateWithAttributedString(s)
        let path = CGMutablePath()
        for run in CTLineGetGlyphRuns(line) as? [CTRun] ?? [] {
            let attrs = CTRunGetAttributes(run) as NSDictionary
            let f = (attrs[kCTFontAttributeName as String]).map { $0 as! CTFont } ?? font
            let n = CTRunGetGlyphCount(run)
            var glyphs = [CGGlyph](repeating: 0, count: n), pos = [CGPoint](repeating: .zero, count: n)
            CTRunGetGlyphs(run, CFRange(), &glyphs); CTRunGetPositions(run, CFRange(), &pos)
            for i in 0..<n {
                guard let g = CTFontCreatePathForGlyph(f, glyphs[i], nil) else { continue }
                // Glyph outlines have y going up; flip into y down.
                var t = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: pos[i].x, ty: -pos[i].y)
                if let moved = g.copy(using: &t) { path.addPath(moved) }
            }
        }
        let polys = flatten(path)
        guard !polys.isEmpty else { return nil }
        return (polys, path.boundingBoxOfPath)
    }

    /// A path's subpaths as polygons, curves cut into short straight pieces.
    static func flatten(_ path: CGPath) -> [[CGPoint]] {
        var out: [[CGPoint]] = [], cur: [CGPoint] = []
        var last = CGPoint.zero
        func finish() { if cur.count > 2 { out.append(cur) }; cur = [] }
        path.applyWithBlock { e in
            let p = e.pointee.points
            switch e.pointee.type {
            case .moveToPoint: finish(); last = p[0]; cur = [last]
            case .addLineToPoint: last = p[0]; cur.append(last)
            case .addQuadCurveToPoint:
                let a = last, c = p[0], b = p[1]
                for k in 1...8 {
                    let t = Double(k) / 8, u = 1 - t
                    cur.append(CGPoint(x: u * u * a.x + 2 * u * t * c.x + t * t * b.x, y: u * u * a.y + 2 * u * t * c.y + t * t * b.y))
                }
                last = b
            case .addCurveToPoint:
                let a = last, c1 = p[0], c2 = p[1], b = p[2]
                for k in 1...10 {
                    let t = Double(k) / 10, u = 1 - t
                    let x = u * u * u * a.x + 3 * u * u * t * c1.x + 3 * u * t * t * c2.x + t * t * t * b.x
                    let y = u * u * u * a.y + 3 * u * u * t * c1.y + 3 * u * t * t * c2.y + t * t * t * b.y
                    cur.append(CGPoint(x: x, y: y))
                }
                last = b
            case .closeSubpath: finish()
            @unknown default: break
            }
        }
        finish()
        return out
    }

    // MARK: drawing and writing

    /// Draws the item into `rect` (y down), as the metafile would look.
    public static func draw(_ item: Item, in ctx: CGContext, rect: CGRect, colour: CGColor) {
        let k = min(rect.width / item.size.width, rect.height / item.size.height)
        let dx = rect.midX - item.size.width * k / 2, dy = rect.midY - item.size.height * k / 2
        ctx.saveGState()
        ctx.setFillColor(colour)
        for s in item.shapes {
            let p = CGMutablePath()
            for poly in s.polygons where poly.count > 2 {
                p.addLines(between: poly.map { CGPoint(x: dx + $0.x * k, y: dy + $0.y * k) })
                p.closeSubpath()
            }
            ctx.addPath(p)
            ctx.fillPath(using: s.evenOdd ? .evenOdd : .winding)
        }
        ctx.restoreGState()
    }

    /// The metafile as a .wmf file: the placeable header in front gives its size (1,440 units an inch).
    public static func placeableMetafile(_ item: Item, rgb: (UInt8, UInt8, UInt8)) -> [UInt8] {
        func le16(_ v: Int) -> [UInt8] { let u = UInt16(truncatingIfNeeded: v); return [UInt8(u & 0xFF), UInt8(u >> 8)] }
        let w = Int((item.size.width * unitsPerPoint).rounded()), h = Int((item.size.height * unitsPerPoint).rounded())
        var head: [UInt8] = [0xD7, 0xCD, 0xC6, 0x9A] + le16(0) + le16(0) + le16(0) + le16(w) + le16(h) + le16(1440) + [0, 0, 0, 0]
        var sum: UInt16 = 0
        for k in stride(from: 0, to: 20, by: 2) { sum ^= UInt16(head[k]) | UInt16(head[k + 1]) << 8 }
        head += le16(Int(sum))
        return head + metafile(item, rgb: rgb)
    }

    /// Units per point in the metafiles we write (so 1/20 pt steps).
    static let unitsPerPoint = 20.0

    /// The item as a standard Windows metafile ([MS-WMF]; no placeable header, as InPage stores them): the window
    /// is the item's size, a null pen, one solid brush of `rgb`, then each shape as a set of polygons with its
    /// fill mode.
    public static func metafile(_ item: Item, rgb: (UInt8, UInt8, UInt8)) -> [UInt8] {
        var recs: [[UInt8]] = []
        func le16(_ v: Int) -> [UInt8] { let u = UInt16(truncatingIfNeeded: v); return [UInt8(u & 0xFF), UInt8(u >> 8)] }
        func record(_ fn: Int, _ params: [UInt8]) {
            let words = 3 + params.count / 2
            recs.append([UInt8(words & 0xFF), UInt8((words >> 8) & 0xFF), UInt8((words >> 16) & 0xFF), UInt8(words >> 24)] + le16(fn) + params)
        }
        let w = Int((item.size.width * unitsPerPoint).rounded()), h = Int((item.size.height * unitsPerPoint).rounded())
        record(0x0103, le16(8))                                   // SETMAPMODE: anisotropic
        record(0x020B, le16(0) + le16(0))                         // SETWINDOWORG y, x
        record(0x020C, le16(h) + le16(w))                         // SETWINDOWEXT y, x
        record(0x02FA, le16(5) + le16(0) + le16(0) + [0, 0, 0, 0]) // CREATEPENINDIRECT: null pen → object 0
        record(0x02FC, le16(0) + [rgb.0, rgb.1, rgb.2, 0] + le16(0)) // CREATEBRUSHINDIRECT: solid → object 1
        record(0x012D, le16(0))                                   // SELECTOBJECT pen
        record(0x012D, le16(1))                                   // SELECTOBJECT brush
        for s in item.shapes {
            let polys = s.polygons.filter { $0.count > 2 }
            guard !polys.isEmpty else { continue }
            record(0x0106, le16(s.evenOdd ? 1 : 2))               // SETPOLYFILLMODE
            var p = le16(polys.count)
            for poly in polys { p += le16(poly.count) }
            for poly in polys {
                for pt in poly {
                    p += le16(Int((pt.x * unitsPerPoint).rounded())) + le16(Int((pt.y * unitsPerPoint).rounded()))
                }
            }
            record(0x0538, p)                                     // POLYPOLYGON
        }
        record(0x01F0, le16(1))                                   // DELETEOBJECT brush
        record(0x01F0, le16(0))                                   // DELETEOBJECT pen
        record(0x0000, [])                                        // end
        let body = recs.flatMap { $0 }
        let total = 9 + body.count / 2
        let maxRecord = recs.map { $0.count / 2 }.max() ?? 3
        var header = le16(1) + le16(9) + le16(0x0300)
        header += [UInt8(total & 0xFF), UInt8((total >> 8) & 0xFF), UInt8((total >> 16) & 0xFF), UInt8(total >> 24)]
        header += le16(2)
        header += [UInt8(maxRecord & 0xFF), UInt8((maxRecord >> 8) & 0xFF), UInt8((maxRecord >> 16) & 0xFF), UInt8(maxRecord >> 24)]
        header += le16(0)
        return header + body
    }
}
