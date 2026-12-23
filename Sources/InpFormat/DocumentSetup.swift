import Foundation

/// Format › Document…: page size, orientation, margins, columns and gutter of an open document. The caller
/// composes the stories again afterwards.
extension MainPart {
    /// Applies `s`'s page size, margins, columns, gutter and facing pages. Pages, direction, double sided and the
    /// automatic text box stay as they are. Returns whether anything changed.
    @discardableResult
    public mutating func changePageSetup(_ s: NewDocumentSettings) -> Bool {
        let before = self
        let old = pageSetup
        let rtl = old.rightToLeft
        func units(_ pt: Double) -> Int { Int((pt * 2000).rounded()) }

        // 1. The document object.
        setDocumentValue(0x0105, s.preset ?? 13, bytes: 2)
        setDocumentValue(0x0106, units(s.width), bytes: 4)
        setDocumentValue(0x0107, units(s.height), bytes: 4)
        setDocumentValue(0x0108, units(s.marginLeft), bytes: 4)
        setDocumentValue(0x0109, units(s.marginTop), bytes: 4)
        setDocumentValue(0x010A, units(s.marginRight), bytes: 4)
        setDocumentValue(0x010B, units(s.marginBottom), bytes: 4)
        setDocumentValue(0x0110, s.landscape ? 1 : 0, bytes: 2)
        setDocumentValue(0x0305, max(1, s.columns), bytes: 2)
        setDocumentValue(0x0306, units(s.gutter), bytes: 4)
        if old.doubleSided { setDocumentValue(0x010F, s.facingPages ? 1 : 0, bytes: 2) }

        // 2. Page objects' margins and the margin guides, in every group (left and right swapped on groups that
        // would be left-hand pages, as a new document stores them).
        for g in groups.indices {
            let left = PageSetup.isLeftHand(group: g, rightToLeft: rtl)
            let e = left ? (l: s.marginRight, r: s.marginLeft) : (l: s.marginLeft, r: s.marginRight)
            for i in groups[g].objects.indices {
                var o = groups[g].objects[i]
                guard case .parsed(var recs) = o.records else { continue }
                func put(_ code: UInt16, _ v: Double) {
                    if let k = recs.firstIndex(where: { $0.code == code }) { recs[k] = Record(code: code, u32: UInt32(bitPattern: Int32(units(v)))) }
                }
                let own = recs.first { $0.code == 0x0080 }?.u32 ?? 0xFFFF_FFFF
                if o.kind == 1 {
                    put(0x7C03, e.l); put(0x7C04, s.marginTop); put(0x7C05, e.r); put(0x7C06, s.marginBottom)
                } else if o.kind == 6, own == 0xFFFF_FFFF, let n = recs.first(where: { $0.code == 0x0601 })?.u16 {
                    switch n {
                    case 1: put(0x7E00, e.l)
                    case 2: put(0x7E01, s.marginTop)
                    case 3: put(0x7E00, s.width - e.r)
                    case 4: put(0x7E01, s.height - s.marginBottom)
                    default: break
                    }
                }
                o.records = .parsed(recs)
                groups[g].objects[i] = o
            }
        }

        // 3. Column guides: two per gutter on each master, a copy of each on its pages.
        setColumnGuides(max(1, s.columns))

        // 4. Columns of text boxes that fill the margin box take the new size.
        refreshFrameSizes { _, o in o.frame == nil }
        return self != before
    }

    /// Gives the frame entries of the text boxes `which` picks the column height and width their box has now
    /// (offsets 0 and 4): the box's own geometry, or the margin box.
    mutating func refreshFrameSizes(_ which: (Int, PlacedObject) -> Bool) {
        let setup = pageSetup, current = self
        func units(_ pt: Double) -> Int32 { Int32((pt * 2000).rounded()) }
        func fix(_ l: inout LineLists) {
            for k in l.frames.indices where l.frames[k].body.count >= 34 {
                let b = l.frames[k].body
                guard b.i32(at: 0) != 0 || b.i32(at: 4) != 0 else { continue }   // a story-end entry
                let g = Int(b.u16(at: 18)), oi = Int(b.u16(at: 16))
                let placed = current.placedObjects(group: g)
                guard oi < placed.count, which(g, placed[oi]) else { continue }
                let o = placed[oi]
                let cols = max(1, o.records[0x0305]?.u16.map(Int.init) ?? setup.columns)
                let gutter = o.points(0x0306) ?? setup.gutter
                let m = setup.marginBox(group: g)
                var box: (width: Double, height: Double) = o.frame.map { ($0.width, $0.height) } ?? (m.width, m.height)
                if let i = o.textInset { box = (max(1, box.width - i.left - i.right), max(1, box.height - i.top - i.bottom)) }
                let w = (box.width - gutter * Double(cols - 1)) / Double(cols)
                l.frames[k].body.putI32(units(box.height), at: 0)
                l.frames[k].body.putI32(units(max(1, w)), at: 4)
            }
        }
        fix(&text.documentLists)
        for i in text.stories.indices { fix(&text.stories[i].lists) }
    }

    /// Sets a document record, keeping an existing record's length, inserted in code order when missing.
    mutating func setDocumentValue(_ code: UInt16, _ v: Int, bytes: Int) {
        guard case .parsed(var recs) = document.records else { return }
        let length = recs.first { $0.code == code }?.value.count ?? bytes
        let r = length == 2 ? Record(code: code, u16: UInt16(truncatingIfNeeded: v))
                            : Record(code: code, u32: UInt32(bitPattern: Int32(truncatingIfNeeded: v)))
        if let i = recs.firstIndex(where: { $0.code == code }) { recs[i] = r }
        else { recs.insert(r, at: recs.firstIndex { $0.code > code } ?? recs.count) }
        document.records = .parsed(recs)
    }

    /// Makes each master carry 2 × (columns − 1) column guides (numbered from 5, placed by InPage from the
    /// columns and gutter, so stored at 0) and each page a copy of its master's.
    mutating func setColumnGuides(_ columns: Int) {
        let want = columns > 1 ? 2 * (columns - 1) : 0
        let masters = 1..<firstPageGroup
        func ownBase(_ o: DocObject) -> UInt32 { o.records.first(0x0080)?.u32 ?? 0xFFFF_FFFF }
        func isColumnGuide(_ o: DocObject) -> Bool {
            o.kind == 6 && ownBase(o) == 0xFFFF_FFFF && (o.records.first(0x0601)?.u16 ?? 0) >= 5 && !Self.isUserGuide(o)
        }
        var oldRanges: [Int: Range<Int>] = [:]
        for m in masters where m < groups.count {
            let idx = groups[m].objects.indices.filter { isColumnGuide(groups[m].objects[$0]) }
            // Only a single run of guides is rebuilt (the layout every new document has).
            guard Self.isRun(idx) else { continue }
            let lastGuide = groups[m].objects.lastIndex(where: { $0.kind == 6 })
            let at: Int = idx.first ?? (lastGuide.map { $0 + 1 } ?? 1)
            let range = at..<(at + idx.count)
            oldRanges[m] = range
            guard range.count != want else { continue }
            var serial = (groups.flatMap(\.objects).compactMap { $0.records.first(0x0082)?.u32 }.max() ?? 0) + 1
            let guides = (0..<want).map { k -> DocObject in
                let r = [Record(code: 0x0080, u32: 0xFFFF_FFFF), Record(code: 0x0082, u32: serial + UInt32(k)),
                         Record(code: 0x0600, u16: 2), Record(code: 0x0601, u16: UInt16(5 + k)),
                         Record(code: 0x7E00, u32: 0), Record(code: 0x7E01, u32: 0),
                         Record(code: 0x7E02, u32: 0), Record(code: 0x7E03, u32: 0)]
                return DocObject(kind: 6, id: 0, records: .parsed(r))
            }
            serial += UInt32(want)
            replaceObjects(group: m, range: range, with: guides)
            // User guides keep numbering on after the column guides.
            var next = UInt16(5 + want)
            for i in groups[m].objects.indices where Self.isUserGuide(groups[m].objects[i]) {
                setObjectValue(ObjectRef(group: m, index: i), 0x0601, Int(next), bytes: 2)
                next += 1
            }
        }
        // Pages: their copies referred to the master's old guides; rebuild them to match.
        for g in firstPageGroup..<groups.count {
            guard let page = groups[g].objects.first, page.kind == 1 else { continue }
            let m = Int(page.records.first(0x7C07)?.u32 ?? 1)
            guard let old = oldRanges[m] else { continue }
            let idx = groups[g].objects.indices.filter { i in
                let b = ownBase(groups[g].objects[i])
                return groups[g].objects[i].kind == 6 && Int(b >> 16) == m && old.contains(Int(b & 0xFFFF))
            }
            guard Self.isRun(idx) else { continue }
            guard idx.count != want else { continue }
            let lastGuide = groups[g].objects.lastIndex(where: { $0.kind == 6 })
            let at: Int = idx.first ?? (lastGuide.map { $0 + 1 } ?? 1)
            let copies = (0..<want).map { k in
                DocObject(kind: 6, id: 0, records: .parsed([Record(code: 0x0080, u32: UInt32(m) << 16 | UInt32(old.lowerBound + k)),
                                                            Record(code: 0x7E10, u16: 1)]))
            }
            replaceObjects(group: g, range: at..<(at + idx.count), with: copies)
        }
    }

    /// Whether indexes form one unbroken run (an empty list does).
    static func isRun(_ idx: [Int]) -> Bool {
        guard let a = idx.first, let b = idx.last else { return true }
        return b - a + 1 == idx.count
    }

    /// Replaces objects [range) of group `g`, renumbering the objects after them and every reference to them:
    /// object ids, links to a master object (0x0080) and the frame entries of the text lists.
    mutating func replaceObjects(group g: Int, range: Range<Int>, with new: [DocObject]) {
        let delta = new.count - range.count
        func shifted(_ v: UInt32) -> UInt32 {
            guard v != 0xFFFF_FFFF, Int(v >> 16) == g, Int(v & 0xFFFF) >= range.upperBound else { return v }
            return UInt32(g) << 16 | UInt32(Int(v & 0xFFFF) + delta)
        }
        if delta != 0 {
            for gi in groups.indices {
                for oi in groups[gi].objects.indices {
                    var o = groups[gi].objects[oi]
                    if case .parsed(var recs) = o.records, let k = recs.firstIndex(where: { $0.code == 0x0080 }),
                       let v = recs[k].u32, shifted(v) != v {
                        recs[k] = Record(code: 0x0080, u32: shifted(v))
                        o.records = .parsed(recs)
                        groups[gi].objects[oi] = o
                    }
                }
            }
            func fix(_ l: inout LineLists) {
                for i in l.frames.indices where l.frames[i].body.count >= 20 {
                    let b = l.frames[i].body
                    guard b.i32(at: 0) != 0 || b.i32(at: 4) != 0 else { continue }
                    if Int(b.u16(at: 18)) == g, Int(b.u16(at: 16)) >= range.upperBound {
                        l.frames[i].body.put16(UInt16(Int(b.u16(at: 16)) + delta), at: 16)
                    }
                }
            }
            fix(&text.documentLists)
            for i in text.stories.indices { fix(&text.stories[i].lists) }
        }
        groups[g].objects.replaceSubrange(range, with: new)
        for i in range.lowerBound..<groups[g].objects.count {
            groups[g].objects[i].id = UInt32(g) << 16 | UInt32(i)
        }
    }
}
