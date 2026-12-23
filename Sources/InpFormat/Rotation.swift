import Foundation

/// The Rotation tool: objects turned about a pivot on their page.
extension MainPart {
    /// Turns a point about a pivot by `degrees`, positive anticlockwise as seen on the page (page y runs down).
    public static func turned(_ p: (x: Double, y: Double), about c: (x: Double, y: Double), by degrees: Double) -> (x: Double, y: Double) {
        let a = degrees * .pi / 180, dx = p.x - c.x, dy = p.y - c.y
        return (x: c.x + dx * cos(a) + dy * sin(a), y: c.y - dx * sin(a) + dy * cos(a))
    }

    /// An angle brought into −180…180 degrees.
    public static func normalisedAngle(_ d: Double) -> Double {
        var a = d.truncatingRemainder(dividingBy: 360)
        if a > 180 { a -= 360 } else if a <= -180 { a += 360 }
        return a
    }

    /// Turns objects about `pivot` (page points) by `degrees`. A line's two ends and a polygon's corners turn
    /// (its frame is fitted around them again); a box keeps its size, its centre turns about the pivot and its
    /// angle (0x7E1A, thousandths of a degree) grows. Copies of master objects are left alone. The caller composes
    /// the stories again.
    public mutating func rotateObjects(_ refs: [ObjectRef], about pivot: (x: Double, y: Double), by degrees: Double) {
        func units(_ pt: Double) -> Int { Int((pt * 2000).rounded()) }
        for ref in refs {
            guard ref.group < groups.count, ref.index < groups[ref.group].objects.count else { continue }
            let o = placedObjects(group: ref.group)[ref.index]
            guard !o.isMasterCopy, let f = o.frame ?? lineFrame(o) else { continue }
            if o.kind == 4 {
                let a = Self.turned((f.x, f.y), about: pivot, by: degrees)
                let b = Self.turned((f.x + f.width, f.y + f.height), about: pivot, by: degrees)
                setObjectValue(ref, 0x7E00, units(a.x), bytes: 4)
                setObjectValue(ref, 0x7E01, units(a.y), bytes: 4)
                setObjectValue(ref, 0x7E02, units(b.x - a.x), bytes: 4)
                setObjectValue(ref, 0x7E03, units(b.y - a.y), bytes: 4)
            } else if let pts = o.polygonPoints {
                reshapePolygon(ref, pts.map { Self.turned($0, about: pivot, by: degrees) })
            } else {
                let c = Self.turned((f.x + f.width / 2, f.y + f.height / 2), about: pivot, by: degrees)
                setObjectValue(ref, 0x7E00, units(c.x - f.width / 2), bytes: 4)
                setObjectValue(ref, 0x7E01, units(c.y - f.height / 2), bytes: 4)
                let angle = Self.normalisedAngle(o.rotation + degrees)
                setObjectValue(ref, 0x7E1A, Int((angle * 1000).rounded()), bytes: 4)
            }
        }
    }

    /// A line's start and signed offset (a line may be flat, which `frame` doesn't take).
    private func lineFrame(_ o: PlacedObject) -> (x: Double, y: Double, width: Double, height: Double)? {
        guard o.kind == 4, let x = o.points(0x7E00), let y = o.points(0x7E01) else { return nil }
        return (x, y, o.points(0x7E02) ?? 0, o.points(0x7E03) ?? 0)
    }
}
