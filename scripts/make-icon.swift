// Draws the app's icon into an .iconset folder: a page of right-to-left text on a green rounded tile. Each word is a
// stroke that slopes down from right to left, the way Nastaliq words step down towards the baseline. It holds no
// letters and no name, so it outlives a change of product name.
// Usage: swift scripts/make-icon.swift <out.iconset>
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments[1])
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

func colour(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> NSColor { NSColor(srgbRed: r, green: g, blue: b, alpha: 1) }

func draw(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(px)
    let small = px <= 32

    // The tile, with a soft shadow under it.
    let tile = NSRect(x: s * 0.1, y: s * 0.1, width: s * 0.8, height: s * 0.8)
    let tilePath = NSBezierPath(roundedRect: tile, xRadius: s * 0.18, yRadius: s * 0.18)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor(white: 0, alpha: 0.3)
    shadow.shadowOffset = NSSize(width: 0, height: -s * 0.01)
    shadow.shadowBlurRadius = s * 0.02
    shadow.set()
    colour(0.05, 0.36, 0.30).setFill()
    tilePath.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(starting: colour(0.10, 0.55, 0.45), ending: colour(0.04, 0.30, 0.27))!.draw(in: tilePath, angle: -90)

    // The page, its top left corner folded over.
    let page = NSRect(x: s * 0.25, y: s * 0.19, width: s * 0.5, height: s * 0.62)
    let fold = s * 0.1
    let sheet = NSBezierPath()
    sheet.move(to: NSPoint(x: page.minX, y: page.minY))
    sheet.line(to: NSPoint(x: page.maxX, y: page.minY))
    sheet.line(to: NSPoint(x: page.maxX, y: page.maxY))
    sheet.line(to: NSPoint(x: page.minX + fold, y: page.maxY))
    sheet.line(to: NSPoint(x: page.minX, y: page.maxY - fold))
    sheet.close()
    NSGraphicsContext.saveGraphicsState()
    let pageShadow = NSShadow()
    pageShadow.shadowColor = NSColor(white: 0, alpha: 0.25)
    pageShadow.shadowOffset = NSSize(width: 0, height: -s * 0.008)
    pageShadow.shadowBlurRadius = s * 0.015
    pageShadow.set()
    colour(0.99, 0.98, 0.95).setFill()
    sheet.fill()
    NSGraphicsContext.restoreGraphicsState()
    let flap = NSBezierPath()
    flap.move(to: NSPoint(x: page.minX + fold, y: page.maxY))
    flap.line(to: NSPoint(x: page.minX + fold, y: page.maxY - fold))
    flap.line(to: NSPoint(x: page.minX, y: page.maxY - fold))
    flap.close()
    colour(0.84, 0.82, 0.76).setFill()
    flap.fill()

    // Lines of words, set from the right margin; the heading in the tile's green, the last line short.
    let right = page.maxX - s * 0.055, left = page.minX + s * 0.055
    let ink = colour(0.13, 0.15, 0.17), heading = colour(0.06, 0.42, 0.35)
    // Each line: its words' widths as fractions of the measure, right to left.
    let lines: [[CGFloat]] = small
        ? [[0.55], [0.4, 0.5], [0.5, 0.42], [0.6]]
        : [[0.38, 0.3], [0.28, 0.22, 0.34], [0.2, 0.36, 0.26], [0.26, 0.3]]
    let measure = right - left
    let top = page.maxY - s * (small ? 0.12 : 0.16)
    let step = s * (small ? 0.13 : 0.12)
    // A flat reed nib held at 50°: a stroke is the path swept by the nib, thick across and thin along it.
    let nibAngle = CGFloat.pi * 50 / 180
    func penStroke(_ path: NSBezierPath, nib: CGFloat, in colour: NSColor) {
        colour.setStroke()
        let steps = max(6, Int(nib / 0.6))
        for k in 0...steps {
            let t = CGFloat(k) / CGFloat(steps) - 0.5
            let copy = path.copy() as! NSBezierPath
            copy.transform(using: AffineTransform(translationByX: t * nib * cos(nibAngle), byY: t * nib * sin(nibAngle)))
            copy.lineWidth = max(1, nib * 0.14)
            copy.lineCapStyle = .round
            copy.stroke()
        }
    }
    for (n, words) in lines.enumerated() {
        let baseline = top - CGFloat(n) * step
        let isHeading = n == 0
        let nib = s * (isHeading ? 0.05 : 0.034) * (small ? 1.5 : 1)
        let drop = s * (isHeading ? 0.04 : 0.032) * (small ? 0.8 : 1)
        let gap = measure * 0.07
        let total = words.reduce(0, +) * measure + gap * CGFloat(words.count - 1)
        let scale = total > measure ? measure / total : 1
        var x = right
        for (k, w) in words.enumerated() {
            let width = w * measure * scale
            // A word steps down from its right end and sweeps out along the baseline, its tail lifting a little.
            let word = NSBezierPath()
            word.move(to: NSPoint(x: x, y: baseline + drop))
            word.curve(to: NSPoint(x: x - width * 0.8, y: baseline),
                       controlPoint1: NSPoint(x: x - width * 0.25, y: baseline + drop * 0.1),
                       controlPoint2: NSPoint(x: x - width * 0.5, y: baseline - drop * 0.15))
            word.curve(to: NSPoint(x: x - width, y: baseline + drop * 0.35),
                       controlPoint1: NSPoint(x: x - width * 0.9, y: baseline + drop * 0.05),
                       controlPoint2: NSPoint(x: x - width * 0.97, y: baseline + drop * 0.2))
            penStroke(word, nib: nib, in: isHeading ? heading : ink)
            if !small && !isHeading && (n + k) % 2 == 0 {
                // A dot over the word, as Urdu letters carry: one touch of the nib.
                let dot = NSBezierPath()
                let c = NSPoint(x: x - width * 0.45, y: baseline + drop + nib * 0.6)
                dot.move(to: NSPoint(x: c.x - nib * 0.12, y: c.y))
                dot.line(to: NSPoint(x: c.x + nib * 0.12, y: c.y))
                penStroke(dot, nib: nib * 0.75, in: ink)
            }
            x -= width + gap * scale
        }
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for base in [16, 32, 128, 256, 512] {
    try! draw(base).write(to: out.appendingPathComponent("icon_\(base)x\(base).png"))
    try! draw(base * 2).write(to: out.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
