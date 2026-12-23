import Foundation

/// A user guide: a line across the page at a distance from its left edge (vertical) or top (horizontal), made
/// by dragging from a ruler or with Format › Guides.
public struct UserGuide: Equatable {
    public var vertical: Bool
    /// Points from the page's left edge (vertical) or top edge (horizontal).
    public var position: Double
    /// Where it is kept: a page's group (that page only) or a master's (every page made from it).
    public var group: Int, index: Int

    public init(vertical: Bool, position: Double, group: Int, index: Int) {
        self.vertical = vertical; self.position = position; self.group = group; self.index = index
    }
}

/// How user guides are kept (a hypothesis, no sample has one): guide objects (kind 6) of the group's own (0x0080 =
/// -1), 0x0600 = 2 vertical or 1 horizontal, numbered after the margin and column guides, with the position in
/// 0x7E00 (vertical) or 0x7E01 (horizontal). Unlike column guides, which InPage places from the columns and stores
/// at 0, a user guide's stored position isn't 0.
extension MainPart {
    static func isUserGuide(_ o: DocObject) -> Bool {
        guard o.kind == 6, (o.records.first(0x0080)?.u32 ?? 0xFFFF_FFFF) == 0xFFFF_FFFF,
              (o.records.first(0x0601)?.u16 ?? 0) >= 5 else { return false }
        return (o.records.first(0x7E00)?.i32 ?? 0) != 0 || (o.records.first(0x7E01)?.i32 ?? 0) != 0
    }

    /// The user guides kept in group `g`, in their stored order.
    public func userGuides(group g: Int) -> [UserGuide] {
        guard groups.indices.contains(g) else { return [] }
        return groups[g].objects.enumerated().compactMap { i, o in
            guard Self.isUserGuide(o) else { return nil }
            let vertical = o.records.first(0x0600)?.u16 != 1
            let v = o.records.first(vertical ? 0x7E00 : 0x7E01)?.i32 ?? 0
            return UserGuide(vertical: vertical, position: points(v), group: g, index: i)
        }
    }

    /// Adds a user guide to group `g` after its other guides. Positions of 0 are kept as the smallest step past it
    /// (0 marks a column guide).
    @discardableResult
    public mutating func addUserGuide(group g: Int, vertical: Bool, at position: Double) -> UserGuide? {
        guard groups.indices.contains(g), g >= 1 else { return nil }
        let objs = groups[g].objects
        let number = (objs.filter { $0.kind == 6 }.compactMap { $0.records.first(0x0601)?.u16 }.max() ?? 4) + 1
        var serial = text.header.count >= 26 ? text.header.u32(at: 22) : 0
        serial = max(serial, (groups.flatMap(\.objects).compactMap { $0.records.first(0x0082)?.u32 }.filter { $0 != 0xFFFF_FFFF }.max() ?? 0) + 1)
        let at = (objs.lastIndex { $0.kind == 6 }).map { $0 + 1 } ?? min(1, objs.count)
        let u = Self.guideUnits(position)
        let r = [Record(code: 0x0080, u32: 0xFFFF_FFFF), Record(code: 0x0082, u32: serial),
                 Record(code: 0x0600, u16: vertical ? 2 : 1), Record(code: 0x0601, u16: max(5, number)),
                 Record(code: 0x7E00, u32: vertical ? u : 0), Record(code: 0x7E01, u32: vertical ? 0 : u),
                 Record(code: 0x7E02, u32: 0), Record(code: 0x7E03, u32: 0)]
        replaceObjects(group: g, range: at..<at, with: [DocObject(kind: 6, id: 0, records: .parsed(r))])
        if text.header.count >= 26 { text.header.put32(serial + 1, at: 22) }
        return UserGuide(vertical: vertical, position: position, group: g, index: at)
    }

    /// Moves a user guide to a new position (same direction).
    public mutating func moveUserGuide(_ guide: UserGuide, to position: Double) {
        guard groups.indices.contains(guide.group), groups[guide.group].objects.indices.contains(guide.index),
              Self.isUserGuide(groups[guide.group].objects[guide.index]) else { return }
        setObjectValue(ObjectRef(group: guide.group, index: guide.index), guide.vertical ? 0x7E00 : 0x7E01,
                       Int(Int32(bitPattern: Self.guideUnits(position))), bytes: 4)
    }

    /// Removes user guides; the others keep their numbers.
    public mutating func removeUserGuides(_ guides: [UserGuide]) {
        for g in guides.sorted(by: { ($0.group, $0.index) > ($1.group, $1.index) }) {
            guard groups.indices.contains(g.group), groups[g.group].objects.indices.contains(g.index),
                  Self.isUserGuide(groups[g.group].objects[g.index]) else { continue }
            replaceObjects(group: g.group, range: g.index..<(g.index + 1), with: [])
        }
    }

    static func guideUnits(_ pt: Double) -> UInt32 {
        let v = Int32((pt * unitsPerPoint).rounded())
        return UInt32(bitPattern: v == 0 ? 1 : v)
    }
}

extension MainPart {
    /// The master a page's group is made from (its page object's 0x7C07; 1 when it doesn't say); nil for a master.
    public func masterGroup(ofPage g: Int) -> Int? {
        guard g >= firstPageGroup, groups.indices.contains(g), let page = groups[g].objects.first, page.kind == 1 else { return nil }
        return Int(page.records.first(0x7C07)?.u32 ?? 1)
    }

    /// The user guides shown on group `g`: its own, and on a page also its master's.
    public func shownUserGuides(group g: Int) -> [UserGuide] {
        userGuides(group: g) + (masterGroup(ofPage: g).map { userGuides(group: $0) } ?? [])
    }
}
