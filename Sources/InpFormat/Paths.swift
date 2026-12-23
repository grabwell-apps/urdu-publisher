import Foundation

// The Bezier polygon and freehand tools. Both make a polygon object (shape 6, a graphic box) whose corners (0x7E1B)
// include curve points: 0x7E1C gives each point's kind as Windows path points do, 6 the start, 2 a straight line, 4
// a curve point (two control points and the end), with 1 added to the last point of a closed figure (curves aren't
// seen in a sample). How InPage's own tools behave isn't known (the tools are only named in Lite); these are ours.

public struct PathPoint: Equatable {
    public var x: Double, y: Double
    public init(_ x: Double, _ y: Double) { self.x = x; self.y = y }
}

extension MainPart {
    /// Adds a drawn path as a polygon object in front of group `g`'s others. `kinds` has one entry per point.
    @discardableResult
    public mutating func addPath(group g: Int, points: [PathPoint], kinds: [UInt8]) -> ObjectRef? {
        guard points.count >= 2, kinds.count == points.count else { return nil }
        let x0 = points.map(\.x).min()!, x1 = points.map(\.x).max()!, y0 = points.map(\.y).min()!, y1 = points.map(\.y).max()!
        guard let ref = addObject(.polygon, group: g, bounds: ObjectBounds(x: x0, y: y0, width: max(1, x1 - x0), height: max(1, y1 - y0)))
        else { return nil }
        var v = [UInt8](repeating: 0, count: 4 + 8 * points.count)
        v.put32(UInt32(8 * points.count), at: 0)
        for (k, p) in points.enumerated() {
            v.putI32(Int32((p.x * 2000).rounded()), at: 4 + 8 * k)
            v.putI32(Int32((p.y * 2000).rounded()), at: 8 + 8 * k)
        }
        setObjectRecord(ref, Record(code: 0x7E1B, value: v))
        var kv = [UInt8](repeating: 0, count: 4)
        kv.put32(UInt32(kinds.count), at: 0)
        setObjectRecord(ref, Record(code: 0x7E1C, value: kv + kinds))
        // Master copies were made before the points: they take them from the master object.
        return ref
    }

    /// A smooth path through drawn points (the freehand tool): the points thinned to within `tolerance` points of
    /// the stroke, then joined by curves that pass through every point kept. Closed paths end back at the start.
    public static func smoothPath(_ raw: [PathPoint], closed: Bool, tolerance: Double = 1.5) -> (points: [PathPoint], kinds: [UInt8])? {
        var pts = thin(raw, tolerance: tolerance)
        if closed, pts.count > 2, pts.first == pts.last { pts.removeLast() }
        guard pts.count >= 2 else { return nil }
        let n = pts.count
        func at(_ i: Int) -> PathPoint {
            if closed { return pts[(i % n + n) % n] }
            return pts[max(0, min(n - 1, i))]
        }
        var out = [pts[0]], kinds: [UInt8] = [6]
        let segments = closed ? n : n - 1
        for i in 0..<segments {
            let p0 = at(i - 1), p1 = at(i), p2 = at(i + 1), p3 = at(i + 2)
            out.append(PathPoint(p1.x + (p2.x - p0.x) / 6, p1.y + (p2.y - p0.y) / 6))
            out.append(PathPoint(p2.x - (p3.x - p1.x) / 6, p2.y - (p3.y - p1.y) / 6))
            out.append(p2)
            kinds += [4, 4, 4]
        }
        if closed { kinds[kinds.count - 1] |= 1 }
        return (out, kinds)
    }

    /// A path of anchors with optional curve handles (the Bezier polygon tool): each anchor's handle is where its
    /// outgoing control point lies, the incoming one mirrored; with no handle, the segment is straight there.
    public static func bezierPath(_ anchors: [(point: PathPoint, handle: PathPoint?)], closed: Bool) -> (points: [PathPoint], kinds: [UInt8])? {
        guard anchors.count >= 2, !closed || anchors.count >= 3 else { return nil }
        var out = [anchors[0].point], kinds: [UInt8] = [6]
        let n = anchors.count
        for i in 0..<(closed ? n : n - 1) {
            let a = anchors[i], b = anchors[(i + 1) % n]
            if a.handle == nil && b.handle == nil {
                out.append(b.point); kinds.append(2)
                continue
            }
            let c1 = a.handle ?? a.point
            let c2 = b.handle.map { PathPoint(2 * b.point.x - $0.x, 2 * b.point.y - $0.y) } ?? b.point
            out += [c1, c2, b.point]
            kinds += [4, 4, 4]
        }
        if closed {
            // The last segment ends on the first point: drop the repeat when it was a straight line.
            if kinds.last == 2 { out.removeLast(); kinds.removeLast() }
            kinds[kinds.count - 1] |= 1
        }
        return (out, kinds)
    }

    /// Fewer points along a stroke: keeps those more than `tolerance` away from the line between kept neighbours.
    static func thin(_ pts: [PathPoint], tolerance: Double) -> [PathPoint] {
        guard pts.count > 2 else { return pts }
        var keep = [Bool](repeating: false, count: pts.count)
        keep[0] = true; keep[pts.count - 1] = true
        var stack = [(0, pts.count - 1)]
        while let (a, b) = stack.popLast() {
            guard b > a + 1 else { continue }
            let p = pts[a], q = pts[b]
            let dx = q.x - p.x, dy = q.y - p.y, len = max(hypot(dx, dy), 1e-9)
            var far = a, worst = 0.0
            for i in (a + 1)..<b {
                // Ends at the same place (a closed stroke): distance from that place instead.
                let d = hypot(dx, dy) < 1e-6 ? hypot(pts[i].x - p.x, pts[i].y - p.y)
                                              : abs((pts[i].x - p.x) * dy - (pts[i].y - p.y) * dx) / len
                if d > worst { worst = d; far = i }
            }
            if worst > tolerance { keep[far] = true; stack += [(a, far), (far, b)] }
        }
        return pts.indices.filter { keep[$0] }.map { pts[$0] }
    }
}
