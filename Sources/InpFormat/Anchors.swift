import Foundation

// Insert › Object Lock: an object anchored to a place in the text. The place is a field marker typed into the
// text, "{ OL n }", n being the object's number (0x0082, shown in its Object dialog; not yet seen
// in a sample).

extension MainPart {
    /// The Object Lock markers in the text: where each starts, and the object number it names.
    public var objectLockMarkers: [(position: Int, number: UInt32)] {
        let u = textUnits
        var out: [(Int, UInt32)] = []
        var i = 0
        while i < u.count {
            guard u[i] == 0x7B else { i += 1; continue }        // {
            var j = i + 1
            func skipSpaces() { while j < u.count, u[j] == 0x20 { j += 1 } }
            skipSpaces()
            guard j + 1 < u.count, u[j] == 0x4F || u[j] == 0x6F, u[j + 1] == 0x4C || u[j + 1] == 0x6C else { i += 1; continue }
            j += 2
            skipSpaces()
            // Any number an object can have (Object Lock takes any whole number since M112).
            var n: UInt64 = 0, digits = 0
            while j < u.count, (0x30...0x39).contains(u[j]), digits < 10 { n = n * 10 + UInt64(u[j] - 0x30); j += 1; digits += 1 }
            skipSpaces()
            if digits > 0, n <= UInt64(UInt32.max), j < u.count, u[j] == 0x7D { out.append((i, UInt32(n))); i = j + 1 } else { i += 1 }
        }
        return out
    }

    /// The marker text Insert › Object Lock types for object number `n`.
    public static func objectLockText(_ n: Int) -> [UInt16] { Array("{ OL \(n) }".utf16) }

    /// The object with number `n` (0x0082) that can be anchored: a picture, drawn box or line of its own (not a
    /// copy of a master object).
    public func anchorableObject(numbered n: UInt32) -> ObjectRef? {
        for g in groups.indices {
            for (i, o) in groups[g].objects.enumerated() where (o.kind == 4 || o.kind == 5) && o.records.first(0x0082)?.u32 == n {
                if let v = o.records.first(0x0080)?.u32, v != 0xFFFF_FFFF { continue }
                return ObjectRef(group: g, index: i)
            }
        }
        return nil
    }

    /// Moves an object by (dx, dy) points: its position, a polygon's corners.
    public mutating func shiftObject(_ ref: ObjectRef, dx: Double, dy: Double) {
        let o = placedObjects(group: ref.group)[ref.index]
        if let pts = o.polygonPoints { setPolygonPoints(ref, pts.map { (x: $0.x + dx, y: $0.y + dy) }) }
        setObjectValue(ref, 0x7E00, Int(((o.points(0x7E00) ?? 0) + dx) * 2000), bytes: 4)
        setObjectValue(ref, 0x7E01, Int(((o.points(0x7E01) ?? 0) + dy) * 2000), bytes: 4)
    }

    /// Moves a picture, drawn box or line from its page to another one, in front of that page's objects. Returns
    /// where it is now.
    public mutating func moveObject(_ ref: ObjectRef, toGroup g: Int) -> ObjectRef? {
        guard ref.group != g, g < groups.count, ref.group < groups.count, ref.index > 0, ref.index < groups[ref.group].objects.count,
              [4, 5].contains(groups[ref.group].objects[ref.index].kind) else { return nil }
        var o = groups[ref.group].objects[ref.index]
        let index = groups[g].objects.count
        o.id = UInt32(g) << 16 | UInt32(index)
        groups[g].objects.append(o)
        replaceObjects(group: ref.group, range: ref.index..<(ref.index + 1), with: [])
        return ObjectRef(group: g, index: groups[g].objects.count - 1)
    }
}
