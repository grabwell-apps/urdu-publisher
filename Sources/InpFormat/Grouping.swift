import Foundation

// Group / Ungroup. Grouped objects carry record 0x0081, a 4-byte group number shared by the members; Group
// gives the picked objects a new number and Ungroup takes the record off (not yet confirmed: no
// sample carries it). Clicking any member picks the whole group.

extension PlacedObject {
    /// The group number the object belongs to (Utilities › Group), if any.
    public var groupNumber: UInt32? { records[0x0081]?.u32 }
}

extension MainPart {
    /// The next group number: one more than any in the document (InPage keeps a counter; where it is saved isn't
    /// known, so ours is worked out again from the objects).
    var nextGroupNumber: UInt32 {
        var top: UInt32 = 0
        for g in groups { for o in g.objects { if let v = o.records.first(0x0081)?.u32 { top = max(top, v) } } }
        return top &+ 1
    }

    /// The objects that can join a group: text boxes, lines, pictures and drawn boxes; not the page, guides or
    /// master copies.
    func groupable(_ refs: [ObjectRef]) -> [ObjectRef] {
        refs.filter { r in
            guard r.group < groups.count, r.index > 0, r.index < groups[r.group].objects.count else { return false }
            let o = groups[r.group].objects[r.index]
            return [3, 4, 5].contains(o.kind) && !((o.records.first(0x0080)?.u32).map { $0 != 0xFFFF_FFFF } ?? false)
        }
    }

    /// Utilities › Group: the picked objects on each page become one group (two or more objects). Returns false
    /// when nothing could be grouped.
    @discardableResult
    public mutating func groupObjects(_ refs: [ObjectRef]) -> Bool {
        var done = false
        for (_, members) in Dictionary(grouping: groupable(refs), by: \.group) where members.count >= 2 {
            let n = nextGroupNumber
            for r in members { setObjectRecord(r, Record(code: 0x0081, u32: n)) }
            done = true
        }
        return done
    }

    /// Utilities › Ungroup: the picked objects leave their groups.
    public mutating func ungroupObjects(_ refs: [ObjectRef]) {
        for r in groupable(refs) { removeObjectRecords(r, [0x0081]) }
    }

    /// Every member of the group `ref` belongs to on its page (just `ref` when it isn't grouped).
    public func groupMembers(of ref: ObjectRef) -> [ObjectRef] {
        guard ref.group < groups.count, ref.index < groups[ref.group].objects.count,
              let n = groups[ref.group].objects[ref.index].records.first(0x0081)?.u32 else { return [ref] }
        return groups[ref.group].objects.indices.filter { groups[ref.group].objects[$0].records.first(0x0081)?.u32 == n }
            .map { ObjectRef(group: ref.group, index: $0) }
    }

    /// New copies (Paste, Duplicate) form groups of their own: copies of one group share a new number; a copy
    /// whose group-mates weren't copied with it leaves the group.
    mutating func regroupCopies(_ refs: [ObjectRef]) {
        let grouped = refs.compactMap { r -> (ObjectRef, UInt32)? in
            guard r.group < groups.count, r.index < groups[r.group].objects.count,
                  let n = groups[r.group].objects[r.index].records.first(0x0081)?.u32 else { return nil }
            return (r, n)
        }
        for (_, members) in Dictionary(grouping: grouped, by: { $0.1 }) {
            if members.count < 2 { removeObjectRecords(members[0].0, [0x0081]); continue }
            let n = nextGroupNumber
            for (r, _) in members { setObjectRecord(r, Record(code: 0x0081, u32: n)) }
        }
    }
}
