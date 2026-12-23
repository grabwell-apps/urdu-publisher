import Foundation

// Stacking order. Objects of a page are drawn in list order, so the last is in front. Send To Back and Bring To
// Front move the picked objects behind or in front of the unpicked ones; Top Most is a flag on the object
// (record 0x7E1D, no value:) that draws it above everything, the facing page included.

extension PlacedObject {
    /// Edit › Top Most: drawn above every other object and text, and over the facing page.
    public var isTopMost: Bool { records[0x7E1D] != nil }
}

extension MainPart {
    /// Moves the picked objects of each group to the front (end of the list) or the back (just after the page
    /// itself and the master items copied onto it), keeping their order among themselves. Master copies, guides
    /// and the page don't move. Returns where the picked objects are now.
    @discardableResult
    public mutating func restackObjects(_ refs: [ObjectRef], toFront: Bool) -> [ObjectRef] {
        var out: [ObjectRef] = []
        for g in Set(refs.map(\.group)).sorted() where g < groups.count {
            let placed = placedObjects(group: g)
            let movable = Set(refs.filter { $0.group == g }.map(\.index).filter {
                $0 > 0 && $0 < placed.count && placed[$0].kind != 1 && placed[$0].kind != 6 && !placed[$0].isMasterCopy
            })
            guard !movable.isEmpty else { continue }
            let all = Array(placed.indices)
            let picked = all.filter { movable.contains($0) }
            let rest = all.filter { !movable.contains($0) }
            var order: [Int]
            if toFront {
                order = rest + picked
            } else {
                // The page, then the leading run of master copies and guides, stay behind.
                let lead = rest.prefix { $0 == 0 || placed[$0].isMasterCopy || placed[$0].kind == 6 }
                order = Array(lead) + picked + rest.dropFirst(lead.count)
            }
            guard order != all else { out += picked.map { ObjectRef(group: g, index: $0) }; continue }
            let new = permuteObjects(group: g, order: order)
            out += picked.map { ObjectRef(group: g, index: new[$0]) }
            // Copies of master objects on the pages keep the masters' order among themselves.
            if g < firstPageGroup { restackMasterCopies(of: g) }
        }
        return out
    }

    /// Edit › Top Most: sets the flag on every picked object, or takes it off when all of them have it already.
    public mutating func toggleTopMost(_ refs: [ObjectRef]) {
        let objects = refs.filter { $0.group < groups.count && $0.index > 0 && $0.index < groups[$0.group].objects.count }
        guard !objects.isEmpty else { return }
        let allOn = objects.allSatisfy { groups[$0.group].objects[$0.index].records.contains(0x7E1D) }
        for ref in objects {
            if allOn { removeObjectRecords(ref, [0x7E1D]) } else { setObjectRecord(ref, Record(code: 0x7E1D, value: [])) }
        }
    }

    /// Puts each page's copies of master group `m`'s objects in the masters' order, in the places they hold.
    mutating func restackMasterCopies(of m: Int) {
        for g in firstPageGroup..<groups.count {
            let objects = groups[g].objects
            let slots = objects.indices.filter { i in
                (objects[i].records.first(0x0080)?.u32).map { $0 != 0xFFFF_FFFF && Int($0 >> 16) == m } ?? false
            }
            let master = { (i: Int) in Int(objects[i].records.first(0x0080)!.u32! & 0xFFFF) }
            let sorted = slots.sorted { master($0) < master($1) }
            guard sorted != slots else { continue }
            var order = Array(objects.indices)
            for (slot, from) in zip(slots, sorted) { order[slot] = from }
            permuteObjects(group: g, order: order)
        }
    }

    /// Puts group `g`'s objects in a new order (`order[new] = old`), renumbering their ids and every reference to
    /// them: links to a master object (0x0080) and the frame entries of the text lists. Returns old → new.
    @discardableResult
    mutating func permuteObjects(group g: Int, order: [Int]) -> [Int] {
        var newIndex = [Int](repeating: 0, count: order.count)
        for (n, o) in order.enumerated() { newIndex[o] = n }
        func moved(_ v: UInt32) -> UInt32 {
            guard v != 0xFFFF_FFFF, Int(v >> 16) == g, Int(v & 0xFFFF) < newIndex.count else { return v }
            return UInt32(g) << 16 | UInt32(newIndex[Int(v & 0xFFFF)])
        }
        for gi in groups.indices {
            for oi in groups[gi].objects.indices {
                if case .parsed(var recs) = groups[gi].objects[oi].records, let k = recs.firstIndex(where: { $0.code == 0x0080 }),
                   let v = recs[k].u32, moved(v) != v {
                    recs[k] = Record(code: 0x0080, u32: moved(v))
                    groups[gi].objects[oi].records = .parsed(recs)
                }
            }
        }
        func fix(_ l: inout LineLists) {
            for i in l.frames.indices where l.frames[i].body.count >= 20 {
                let b = l.frames[i].body
                guard b.i32(at: 0) != 0 || b.i32(at: 4) != 0 else { continue }
                let old = Int(b.u16(at: 16))
                if Int(b.u16(at: 18)) == g, old < newIndex.count, newIndex[old] != old {
                    l.frames[i].body.put16(UInt16(newIndex[old]), at: 16)
                }
            }
        }
        fix(&text.documentLists)
        for i in text.stories.indices { fix(&text.stories[i].lists) }
        groups[g].objects = order.map { groups[g].objects[$0] }
        for i in groups[g].objects.indices { groups[g].objects[i].id = UInt32(g) << 16 | UInt32(i) }
        return newIndex
    }
}
