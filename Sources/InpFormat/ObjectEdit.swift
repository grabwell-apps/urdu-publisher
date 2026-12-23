import Foundation

/// One object of the document: its group (page, master page or pasteboard) and its place in that group.
public struct ObjectRef: Hashable, Comparable, Codable {
    public var group: Int
    public var index: Int
    public init(group: Int, index: Int) { self.group = group; self.index = index }
    public static func < (a: ObjectRef, b: ObjectRef) -> Bool { (a.group, a.index) < (b.group, b.index) }
}

/// A position and size in points, from the page's top-left corner.
public struct ObjectBounds: Equatable, Codable {
    public var x: Double, y: Double, width: Double, height: Double
    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x; self.y = y; self.width = width; self.height = height
    }
}

extension PlacedObject {
    public var ref: ObjectRef { ObjectRef(group: group, index: index) }
    /// A copy of a master-page object (record 0x0080 names the master object).
    public var isMasterCopy: Bool { (records[0x0080]?.u32).map { $0 != 0xFFFF_FFFF } ?? false }
}

extension MainPart {
    /// Sets one of an object's own records (a copy of a master object takes it on top of the master's), keeping an
    /// existing record's length; a new one goes in code order.
    public mutating func setObjectValue(_ ref: ObjectRef, _ code: UInt16, _ v: Int, bytes: Int) {
        guard ref.group < groups.count, ref.index < groups[ref.group].objects.count,
              case .parsed(var recs) = groups[ref.group].objects[ref.index].records else { return }
        let length = recs.first { $0.code == code }?.value.count ?? bytes
        let r = length == 2 ? Record(code: code, u16: UInt16(truncatingIfNeeded: v))
                            : Record(code: code, u32: UInt32(bitPattern: Int32(truncatingIfNeeded: v)))
        if let i = recs.firstIndex(where: { $0.code == code }) { recs[i] = r }
        else { recs.insert(r, at: recs.firstIndex { $0.code > code } ?? recs.count) }
        groups[ref.group].objects[ref.index].records = .parsed(recs)
    }

    /// Moves or resizes objects (records 0x7E00–0x7E03, in 1/2000 pt; for a line, its start and the signed offset
    /// to its end). Text boxes' columns take the new size;
    /// every story with a column on those pages is composed again by the caller (`storiesOn`).
    public mutating func setObjectBounds(_ changes: [ObjectRef: ObjectBounds]) {
        func units(_ pt: Double) -> Int { Int((pt * 2000).rounded()) }
        for (ref, b) in changes {
            // A line (kind 4) keeps its signed offset from start to end; a box can't shrink to nothing.
            let line = ref.group < groups.count && ref.index < groups[ref.group].objects.count
                && groups[ref.group].objects[ref.index].kind == 4
            // A polygon's corners are page positions: they move and stretch with its frame.
            if ref.group < groups.count, ref.index < groups[ref.group].objects.count,
               groups[ref.group].objects[ref.index].records.first(0x7E1B) != nil {
                let o = placedObjects(group: ref.group)[ref.index]
                if let f = o.frame, let pts = o.polygonPoints {
                    let sx = f.width > 0 ? max(0.5, b.width) / f.width : 1, sy = f.height > 0 ? max(0.5, b.height) / f.height : 1
                    setPolygonPoints(ref, pts.map { (x: b.x + ($0.x - f.x) * sx, y: b.y + ($0.y - f.y) * sy) })
                }
            }
            setObjectValue(ref, 0x7E00, units(b.x), bytes: 4)
            setObjectValue(ref, 0x7E01, units(b.y), bytes: 4)
            setObjectValue(ref, 0x7E02, units(line ? b.width : max(0.5, b.width)), bytes: 4)
            setObjectValue(ref, 0x7E03, units(line ? b.height : max(0.5, b.height)), bytes: 4)
        }
        let moved = Set(changes.keys)
        refreshFrameSizes { _, o in moved.contains(o.ref) }
    }

    /// The first text position of every story with a column in one of these groups.
    public func storiesOn(groups gs: Set<Int>) -> Set<Int> {
        Set(storedStories.filter { $0.frames.contains { gs.contains($0.group) } }.map(\.textRange.lowerBound))
    }

    /// Removes objects: pictures, drawn shapes, lines and text boxes (see `removeTextBoxStory`). A copy of a master
    /// object is hidden instead (0x7E10 = 0), as InPage's Show brings such copies back (help). Returns how many
    /// objects were removed or hidden.
    @discardableResult
    public mutating func deleteObjects(_ refs: Set<ObjectRef>) -> Int {
        var done = 0
        // Highest index first, so earlier indexes in a group stay valid.
        for ref in refs.sorted(by: >) {
            guard ref.group < groups.count, ref.index > 0, ref.index < groups[ref.group].objects.count else { continue }
            let o = placedObjects(group: ref.group)[ref.index]
            guard o.kind != 1, o.kind != 6 else { continue }
            if o.isMasterCopy { setObjectValue(ref, 0x7E10, 0, bytes: 2); done += 1; continue }
            if o.kind == 3 {
                guard removeTextBoxStory(ref) else { continue }
            }
            // Copies of this object on other pages lose their master: they're removed with it.
            let id = UInt32(ref.group) << 16 | UInt32(ref.index)
            for g in groups.indices.reversed() {
                for i in groups[g].objects.indices.reversed() where groups[g].objects[i].records.first(0x0080)?.u32 == id {
                    replaceObjects(group: g, range: i..<(i + 1), with: [])
                }
            }
            replaceObjects(group: ref.group, range: ref.index..<(ref.index + 1), with: [])
            done += 1
        }
        return done
    }

    /// The drawn objects the tools make, with the records InPage's own objects of that kind carry (seen in
    /// lite-sample-1).
    public enum NewObject {
        /// A box for a picture: shape 0 rectangular, 1 elliptical, 2 rounded. Empty until a picture is put in it.
        case pictureBox(shape: Int)
        /// A graphic box: shape 0 rectangle, 1 ellipse, 2 rounded rectangle; 1 pt black border, no fill, no runaround.
        case graphicBox(shape: Int)
        /// A text box with an empty story of its own (see `addTextBox`).
        case textBox
        /// A title text box: one column, its bottom following its text.
        case titleBox
        /// A drawn polygon: a graphic box of shape 6 starting with the frame's four corners.
        case polygon

        public var isTextBox: Bool {
            switch self { case .textBox, .titleBox: return true; default: return false }
        }
        /// A straight line from a point by a signed offset; 1 pt black, solid, no runaround.
        case line
    }

    /// Adds an object in front of the others of group `g` and returns it. On a master page, every page made from
    /// that master gets a locked copy, as InPage's own master objects have.
    @discardableResult
    public mutating func addObject(_ kind: NewObject, group g: Int, bounds b: ObjectBounds) -> ObjectRef? {
        guard g < groups.count else { return nil }
        if case .textBox = kind { return addTextBox(group: g, bounds: b)?.ref }
        if case .titleBox = kind { return addTextBox(group: g, bounds: b, title: true)?.ref }
        func u(_ pt: Double) -> UInt32 { UInt32(bitPattern: Int32((pt * 2000).rounded())) }
        var serial = text.header.count >= 26 ? text.header.u32(at: 22) : 0
        serial = max(serial, 1)
        var recs = [Record(code: 0x0080, u32: 0xFFFF_FFFF), Record(code: 0x0082, u32: serial)]
        let objectKind: UInt16
        switch kind {
        case .pictureBox(let shape):
            objectKind = 5
            recs += [Record(code: 0x0505, u16: UInt16(shape)), Record(code: 0x050A, u16: 0)]
        case .graphicBox(let shape):
            objectKind = 5
            recs += [Record(code: 0x0505, u16: UInt16(shape)), Record(code: 0x050C, u16: 1)]
        case .polygon:
            objectKind = 5
            recs += [Record(code: 0x0505, u16: 6), Record(code: 0x050C, u16: 1)]
        case .line, .textBox, .titleBox:
            objectKind = 4
        }
        let w = objectKind == 4 ? b.width : max(1, b.width), h = objectKind == 4 ? b.height : max(1, b.height)
        recs += [Record(code: 0x7E00, u32: u(b.x)), Record(code: 0x7E01, u32: u(b.y)),
                 Record(code: 0x7E02, u32: u(w)), Record(code: 0x7E03, u32: u(h))]
        switch kind {
        case .pictureBox: recs += [Record(code: 0x7E10, u16: 1)]
        case .graphicBox, .polygon: recs += [Record(code: 0x7E05, u32: 2000), Record(code: 0x7E0F, u16: 0),
                                   Record(code: 0x7E10, u16: 1), Record(code: 0x7E15, u16: 1)]
        case .line, .textBox, .titleBox: recs += [Record(code: 0x7E05, u32: 2000), Record(code: 0x7E07, u16: 1), Record(code: 0x7E0F, u16: 0),
                                       Record(code: 0x7E10, u16: 1), Record(code: 0x7E15, u16: 1)]
        }
        let index = groups[g].objects.count
        groups[g].objects.append(DocObject(kind: objectKind, id: UInt32(g) << 16 | UInt32(index), records: .parsed(recs)))
        if text.header.count >= 26 { text.header.put32(serial + 1, at: 22) }
        if case .polygon = kind {
            setPolygonPoints(ObjectRef(group: g, index: index),
                             [(b.x, b.y), (b.x + w, b.y), (b.x + w, b.y + h), (b.x, b.y + h)])
        }
        addMasterCopies(of: ObjectRef(group: g, index: index), kind: objectKind)
        return ObjectRef(group: g, index: index)
    }

    /// Before a text box goes: a story it holds alone goes with it (its text, frame entries, lines and story end);
    /// in a chain, its frame entries go and their lines pass to the box before (or after) it, so the text flows on
    /// into the rest of the chain once composed. The automatic text box (0x0301) and boxes whose story is kept in the
    /// further story lists are refused. The caller composes the chain again.
    mutating func removeTextBoxStory(_ ref: ObjectRef) -> Bool {
        let o = placedObjects(group: ref.group)[ref.index]
        guard o.records[0x0301] == nil else { return false }
        func mine(_ b: [UInt8]) -> Bool {
            b.count >= 20 && (b.i32(at: 0) != 0 || b.i32(at: 4) != 0) && Int(b.u16(at: 18)) == ref.group && Int(b.u16(at: 16)) == ref.index
        }
        let lists = text.documentLists
        guard let s = storyIndexes.first(where: { $0.frames.contains { mine(lists.frames[$0.entry].body) } }) else {
            // No frames in the document's lists: an empty box, or one kept in the further lists.
            return !text.stories.contains { $0.lists.frames.contains { mine($0.body) } }
        }
        let gone = s.frames.filter { mine(lists.frames[$0.entry].body) }
        if gone.count == s.frames.count {
            // The whole story: its lines, frame entries and end, then its text.
            let first = s.frames.first!.lines.lowerBound
            let last = max(s.endLines.upperBound, s.frames.last!.lines.upperBound)
            text.documentLists.lines.removeSubrange(first..<max(first, last))
            let entries = s.frames.map(\.entry) + (s.endEntry.map { [$0] } ?? [])
            for k in entries.sorted(by: >) { text.documentLists.frames.remove(at: k) }
            do { try replaceText(s.textRange, with: []) } catch { return false }
            return true
        }
        // Part of a chain: hand each removed entry's lines to the nearest kept entry before it, else after it.
        let keptEntries = s.frames.map(\.entry).filter { k in !gone.contains { $0.entry == k } }
        for g in gone.reversed() {
            let to = keptEntries.last { $0 < g.entry } ?? keptEntries.first { $0 > g.entry }!
            text.documentLists.frames[to].height &+= text.documentLists.frames[g.entry].height
        }
        for g in gone.reversed() { text.documentLists.frames.remove(at: g.entry) }
        return true
    }

    /// Adds a text box in front of the others of group `g`, with an empty story of its own: one paragraph mark,
    /// one frame entry per column, a placeholder line, and a story-end entry, laid out like the stand-alone boxes
    /// of lite-sample-1 (seen: records 0x0080, 0x0082, 0x0305, 0x0308, the bounds and 0x7E10; frame entries with
    /// offsets 22 and 24 set to 1). The story goes after the last story of the document's lists, so text kept in
    /// the further story lists stays behind it. Returns the box and the start of its story, or nil for files from
    /// before InPage 3.
    public mutating func addTextBox(group g: Int, bounds b: ObjectBounds, columns: Int = 1, gutter: Double? = nil,
                                    title: Bool = false) -> (ref: ObjectRef, storyStart: Int)? {
        guard g < groups.count, isUnicodeText else { return nil }
        func u(_ pt: Double) -> UInt32 { UInt32(bitPattern: Int32((pt * 2000).rounded())) }
        let w = max(1, b.width), h = max(1, b.height), cols = title ? 1 : max(1, columns)
        let gut = gutter ?? pageSetup.gutter
        var serial = text.header.count >= 26 ? text.header.u32(at: 22) : 0
        serial = max(serial, 1)
        // A frame handle (0x0308) no other object uses; InPage hands these out while running (hypothesis: any
        // unused number does, as for a new document).
        var handle: UInt32 = 0x100
        for grp in groups {
            for o in grp.objects {
                if let v = o.records.first(0x0308)?.u32 { handle = max(handle, v) }
            }
        }
        handle += 2
        var recs = [Record(code: 0x0080, u32: 0xFFFF_FFFF), Record(code: 0x0082, u32: serial)]
        if title { recs.append(Record(code: 0x0300, u16: 1)) }
        recs.append(Record(code: 0x0305, u16: UInt16(cols)))
        if cols > 1 { recs.append(Record(code: 0x0306, u32: u(gut))) }
        recs += [Record(code: 0x0308, u32: handle),
                 Record(code: 0x7E00, u32: u(b.x)), Record(code: 0x7E01, u32: u(b.y)),
                 Record(code: 0x7E02, u32: u(w)), Record(code: 0x7E03, u32: u(h)), Record(code: 0x7E10, u16: 1)]
        let index = groups[g].objects.count
        groups[g].objects.append(DocObject(kind: 3, id: UInt32(g) << 16 | UInt32(index), records: .parsed(recs)))
        if text.header.count >= 26 { text.header.put32(serial + 1, at: 22) }
        let ref = ObjectRef(group: g, index: index)
        // On a master, the pages get locked copies that show the master's story (each with a frame handle).
        if g >= 1, g < firstPageGroup {
            for pg in firstPageGroup..<groups.count {
                guard Int(groups[pg].objects.first?.records.first(0x7C07)?.u32 ?? 1) == g else { continue }
                handle += 2
                let i = groups[pg].objects.count
                groups[pg].objects.append(DocObject(kind: 3, id: UInt32(pg) << 16 | UInt32(i), records: .parsed([
                    Record(code: 0x0080, u32: UInt32(g) << 16 | UInt32(index)), Record(code: 0x0308, u32: handle),
                    Record(code: 0x7E04, u16: 1), Record(code: 0x7E10, u16: 1)])))
            }
        }
        let master = g < firstPageGroup
        let colW = (w - gut * Double(cols - 1)) / Double(cols)
        var bodies: [[UInt8]] = []
        for c in 0..<cols {
            var body = NewDocument.frameBody(height: u(h), width: u(max(1, colW)), object: index, group: g, master: master, column: c)
            if title { body.put16(0, at: 22) }      // as lite-sample-1's label boxes
            bodies.append(body)
        }
        guard let start = appendStory(frames: bodies, master: master) else { return nil }
        return (ref, start)
    }

    /// Adds an empty story after the last story of the document's lists (so text kept in the further story lists
    /// stays behind it): one paragraph mark in the Normal style, the given frame entries (the first holding a
    /// placeholder line), and a story-end entry. Returns the story's start, or nil for files before InPage 3.
    mutating func appendStory(frames bodies: [[UInt8]], master: Bool) -> Int? {
        guard isUnicodeText, !bodies.isEmpty else { return nil }
        let start = storyIndexes.last?.textRange.upperBound ?? 0
        let lineAt = storyIndexes.last.map { max($0.endLines.upperBound, $0.frames.last?.lines.upperBound ?? 0) } ?? 0
        do {
            try replaceText(start..<start, with: [0x0D], atStoryStart: true)
            // Plain Normal text, not the formatting of the text next to it (as a new document's story).
            try updateRuns(start..<(start + 1)) { $0 = [Record(code: 0x0080, u32: 0)] }
        } catch { return nil }
        let placeholder = LineRecord(textLength: 2, height: 24_000, mark: 0, body: [UInt8](repeating: 0, count: 8))
        for (c, b) in bodies.enumerated() {
            text.documentLists.frames.append(FrameEntry(height: c == 0 ? placeholder.height : 0, ids: 0, body: b))
        }
        var end = [UInt8](repeating: 0, count: 50)
        end.put16(1, at: 22)
        if !master { end.put16(1, at: 24) }
        text.documentLists.frames.append(FrameEntry(height: 0, ids: 0x0001_0001, body: end))
        text.documentLists.lines.insert(placeholder, at: min(lineAt, text.documentLists.lines.count))
        return start
    }

    /// The copies of a master object on the pages (their record 0x0080 names it); none for an object on a page.
    public func masterCopies(of ref: ObjectRef) -> [ObjectRef] {
        guard ref.group >= 1, ref.group < firstPageGroup, firstPageGroup <= groups.count else { return [] }
        let id = UInt32(ref.group) << 16 | UInt32(ref.index)
        var out: [ObjectRef] = []
        for g in firstPageGroup..<groups.count {
            for (i, o) in groups[g].objects.enumerated() where o.records.first(0x0080)?.u32 == id {
                out.append(ObjectRef(group: g, index: i))
            }
        }
        return out
    }

    /// Moving a master object takes back the place and size its copies were given on their pages (InPage
    /// warns that "changes made to copies of this object will be lost"; only the geometry is reset here).
    public mutating func resetCopyGeometry(of refs: some Sequence<ObjectRef>) {
        for ref in refs {
            for c in masterCopies(of: ref) { removeObjectRecords(c, [0x7E00, 0x7E01, 0x7E02, 0x7E03, 0x7E1A]) }
        }
    }

    /// On a master page, every page made from that master gets a locked copy of a new object.
    mutating func addMasterCopies(of ref: ObjectRef, kind: UInt16) {
        let g = ref.group
        guard g >= 1, g < firstPageGroup else { return }
        for pg in firstPageGroup..<groups.count {
            let page = groups[pg].objects.first
            guard Int(page?.records.first(0x7C07)?.u32 ?? 1) == g else { continue }
            let i = groups[pg].objects.count
            groups[pg].objects.append(DocObject(kind: kind, id: UInt32(pg) << 16 | UInt32(i), records: .parsed([
                Record(code: 0x0080, u32: UInt32(g) << 16 | UInt32(ref.index)), Record(code: 0x7E04, u16: 1),
                Record(code: 0x7E10, u16: 1)])))
        }
    }

    /// Copies pictures, drawn shapes and lines (not text boxes, which need a story of their own, nor copies of master
    /// objects) in front of the others on the same page, moved by (dx, dy) points, each with a new object number.
    /// The copies keep Template only if `keepTemplate` (a template's peeled-off copy doesn't: hypothesis). Returns
    /// the copies in the order given; refs that can't be copied are left out.
    public mutating func duplicateObjects(_ refs: [ObjectRef], dx: Double, dy: Double, keepTemplate: Bool = true) -> [ObjectRef] {
        func units(_ pt: Double) -> Int32 { Int32((pt * 2000).rounded()) }
        var serial = max(text.header.count >= 26 ? text.header.u32(at: 22) : 0, 1)
        var out: [ObjectRef] = []
        for ref in refs {
            guard ref.group < groups.count, ref.index > 0, ref.index < groups[ref.group].objects.count else { continue }
            let o = placedObjects(group: ref.group)[ref.index]
            guard o.kind == 4 || o.kind == 5, !o.isMasterCopy,
                  case .parsed(var recs) = groups[ref.group].objects[ref.index].records else { continue }
            for k in recs.indices {
                switch recs[k].code {
                case 0x0082: recs[k] = Record(code: 0x0082, u32: serial)
                case 0x7E00, 0x7E01:
                    let d = units(recs[k].code == 0x7E00 ? dx : dy)
                    recs[k] = Record(code: recs[k].code, u32: UInt32(bitPattern: (recs[k].i32 ?? 0) &+ d))
                case 0x7E1B:        // polygon corners are page positions
                    var v = recs[k].value
                    for p in stride(from: 4, to: v.count - 7, by: 8) {     // after the 4-byte length
                        v.putI32(v.i32(at: p) &+ units(dx), at: p)
                        v.putI32(v.i32(at: p + 4) &+ units(dy), at: p + 4)
                    }
                    recs[k] = Record(code: 0x7E1B, value: v)
                default: break
                }
            }
            if !keepTemplate { recs.removeAll { $0.code == 0x7E18 } }
            if !recs.contains(where: { $0.code == 0x0082 }) {
                let at = recs.firstIndex { $0.code > 0x0082 } ?? recs.endIndex
                recs.insert(Record(code: 0x0082, u32: serial), at: at)
            }
            serial += 1
            let index = groups[ref.group].objects.count
            groups[ref.group].objects.append(DocObject(kind: o.kind, id: UInt32(ref.group) << 16 | UInt32(index), records: .parsed(recs)))
            let copy = ObjectRef(group: ref.group, index: index)
            addMasterCopies(of: copy, kind: o.kind)
            out.append(copy)
        }
        if text.header.count >= 26 { text.header.put32(serial, at: 22) }
        regroupCopies(out)
        return out
    }

    /// A record's value length in bytes (0 for unknown or variable-length codes).
    public static func valueLength(_ code: UInt16) -> Int { RecordTable.valueBytes[code] ?? 0 }

    /// Writes changed values on objects (the Modify dialogs, Runaround, Inset: ), each with its record's own
    /// length. Text boxes whose column count changes get one frame entry per column; boxes whose size, columns or
    /// gutter changed take the new column sizes. The caller composes the stories again.
    public mutating func modifyObjects(_ refs: [ObjectRef], _ values: [UInt16: Int]) {
        for ref in refs {
            for (code, v) in values where code != 0x0305 {
                let n = Self.valueLength(code)
                if n == 2 || n == 4 { setObjectValue(ref, code, v, bytes: n) }
            }
            if let cols = values[0x0305], ref.group < groups.count, ref.index < groups[ref.group].objects.count,
               groups[ref.group].objects[ref.index].kind == 3 {
                setTextBoxColumns(ref, max(1, min(32, cols)))
            }
        }
        let changed = Set(refs)
        refreshFrameSizes { _, o in changed.contains(o.ref) || (o.records[0x0080]?.u32).map { v in
            changed.contains(ObjectRef(group: Int(v >> 16), index: Int(v & 0xFFFF))) } == true }
    }

    /// Sets a text box's column count (0x0305): its frame entries, and those of its copies on pages, gain entries
    /// for new columns (no lines yet) or lose the last ones, whose lines pass to the last column kept.
    public mutating func setTextBoxColumns(_ ref: ObjectRef, _ n: Int) {
        let id = UInt32(ref.group) << 16 | UInt32(ref.index)
        var boxes = [ref]
        for g in groups.indices {
            for (i, o) in groups[g].objects.enumerated() where o.records.first(0x0080)?.u32 == id && !o.records.contains(0x0305) {
                boxes.append(ObjectRef(group: g, index: i))
            }
        }
        setObjectValue(ref, 0x0305, n, bytes: 2)
        for box in boxes {
            var lists = text.documentLists
            let mine = lists.frames.indices.filter { k in
                let b = lists.frames[k].body
                return b.count >= 34 && (b.i32(at: 0) != 0 || b.i32(at: 4) != 0)
                    && Int(b.u16(at: 18)) == box.group && Int(b.u16(at: 16)) == box.index
            }
            guard let last = mine.last, mine.count != n else { continue }
            if mine.count < n {
                var new: [FrameEntry] = []
                for c in mine.count..<n {
                    var b = lists.frames[last].body
                    b.put16(UInt16(c), at: 32)
                    for j in 36..<40 where j < b.count { b[j] = 0 }
                    new.append(FrameEntry(height: 0, ids: lists.frames[last].ids, body: b))
                }
                lists.frames.insert(contentsOf: new, at: last + 1)
            } else {
                let keep = mine[n - 1]
                for k in mine[n...].reversed() {
                    lists.frames[keep].height &+= lists.frames[k].height
                    lists.frames.remove(at: k)
                }
            }
            text.documentLists = lists
        }
    }
}

extension MainPart {
    /// Writes a polygon's corners (0x7E1B: a 4-byte length, then across and down per corner in 1/2000 pt), keeping
    /// the corner kinds (0x7E1C) when their number is unchanged, else a closed figure of straight lines.
    public mutating func setPolygonPoints(_ ref: ObjectRef, _ pts: [(x: Double, y: Double)]) {
        guard pts.count >= 3 else { return }
        var v = [UInt8](repeating: 0, count: 4 + 8 * pts.count)
        v.put32(UInt32(8 * pts.count), at: 0)
        for (k, p) in pts.enumerated() {
            v.putI32(Int32((p.x * 2000).rounded()), at: 4 + 8 * k)
            v.putI32(Int32((p.y * 2000).rounded()), at: 8 + 8 * k)
        }
        setObjectRecord(ref, Record(code: 0x7E1B, value: v))
        let kinds = placedObjects(group: ref.group)[ref.index].records[0x7E1C]?.payload
        if kinds?.count != pts.count {
            let k: [UInt8] = [6] + Array(repeating: 2, count: pts.count - 2) + [3]
            var kv = [UInt8](repeating: 0, count: 4)
            kv.put32(UInt32(k.count), at: 0)
            setObjectRecord(ref, Record(code: 0x7E1C, value: kv + k))
        }
    }

    /// A polygon with new corners (dragged or added): the corners, and the frame around them.
    public mutating func reshapePolygon(_ ref: ObjectRef, _ pts: [(x: Double, y: Double)]) {
        guard pts.count >= 3 else { return }
        setPolygonPoints(ref, pts)
        let x0 = pts.map(\.x).min()!, x1 = pts.map(\.x).max()!, y0 = pts.map(\.y).min()!, y1 = pts.map(\.y).max()!
        func units(_ pt: Double) -> Int { Int((pt * 2000).rounded()) }
        setObjectValue(ref, 0x7E00, units(x0), bytes: 4)
        setObjectValue(ref, 0x7E01, units(y0), bytes: 4)
        setObjectValue(ref, 0x7E02, units(max(0.5, x1 - x0)), bytes: 4)
        setObjectValue(ref, 0x7E03, units(max(0.5, y1 - y0)), bytes: 4)
    }
}

extension PlacedObject {
    /// A polygon's corners in points (record 0x7E1B), or nil.
    public var polygonPoints: [(x: Double, y: Double)]? {
        guard let p = records[0x7E1B]?.payload, p.count >= 16 else { return nil }
        return stride(from: 0, to: p.count - 7, by: 8).map { (x: Double(p.i32(at: $0)) / 2000, y: Double(p.i32(at: $0 + 4)) / 2000) }
    }

    /// A title text box: record 0x0300 = 1 (hypothesis: seen on lite-sample-1's one-line label boxes).
    public var isTitleBox: Bool { kind == 3 && (records[0x0300]?.u16 ?? 0) != 0 }

    /// Whether text wraps around this object: pictures and drawn boxes with Run Around on (0x7E0F; default on).
    public var wraps: Bool { kind == 5 && (records[0x7E0F]?.u16 ?? 1) != 0 }

    /// Format › Inset… (0x7E08–0x7E0B: left, top, right, bottom), or nil when all are 0. With "only with graphic
    /// frame" (0x7E0C) on, the inset counts only while the box shows a border pattern (hypothesis; no sample sets
    /// these).
    public var textInset: (left: Double, top: Double, right: Double, bottom: Double)? {
        let l = points(0x7E08) ?? 0, t = points(0x7E09) ?? 0, r = points(0x7E0A) ?? 0, b = points(0x7E0B) ?? 0
        guard l != 0 || t != 0 || r != 0 || b != 0 else { return nil }
        if (records[0x7E0C]?.u16 ?? 0) != 0, (records[0x7E15]?.u16 ?? 0) == 0 { return nil }
        return (l, t, r, b)
    }
}
