import Foundation

/// Inserting and deleting pages.
extension MainPart {
    /// Master pages: one, or two in a double-sided document.
    public var masterCount: Int { max(1, firstPageGroup - 1) }
    public var pageCount: Int { max(0, groups.count - firstPageGroup) }

    /// Moves every group from `start` on by `delta`: their objects' ids, 0x0080 links into them, and the frame
    /// entries that name them. Call before the groups themselves are inserted or removed.
    mutating func shiftGroups(from start: Int, by delta: Int) {
        func shifted(_ v: UInt32) -> UInt32 {
            guard v != 0xFFFF_FFFF, Int(v >> 16) >= start else { return v }
            return UInt32(Int(v >> 16) + delta) << 16 | (v & 0xFFFF)
        }
        for gi in groups.indices {
            for oi in groups[gi].objects.indices {
                var o = groups[gi].objects[oi]
                if gi >= start { o.id = UInt32(gi + delta) << 16 | (o.id & 0xFFFF) }
                if case .parsed(var recs) = o.records, let k = recs.firstIndex(where: { $0.code == 0x0080 }),
                   let v = recs[k].u32, shifted(v) != v {
                    recs[k] = Record(code: 0x0080, u32: shifted(v))
                    o.records = .parsed(recs)
                }
                groups[gi].objects[oi] = o
            }
        }
        func fix(_ l: inout LineLists) {
            for i in l.frames.indices where l.frames[i].body.count >= 20 {
                let b = l.frames[i].body
                guard b.i32(at: 0) != 0 || b.i32(at: 4) != 0 else { continue }   // a story-end entry
                let g = Int(b.u16(at: 18))
                if g >= start { l.frames[i].body.put16(UInt16(g + delta), at: 18) }
            }
        }
        fix(&text.documentLists)
        for i in text.stories.indices { fix(&text.stories[i].lists) }
    }

    /// The master object a page object copies (record 0x0080), as (group, index).
    func masterLink(_ o: DocObject) -> (group: Int, index: Int)? {
        guard let v = o.records.first(0x0080)?.u32, v != 0xFFFF_FFFF else { return nil }
        return (Int(v >> 16), Int(v & 0xFFFF))
    }

    /// The text box behind a frame entry, followed to its master: (group, index) of the master box, or of the box
    /// itself when it isn't a copy.
    func masterBox(ofFrame body: [UInt8]) -> (group: Int, index: Int)? {
        guard body.count >= 20 else { return nil }
        let g = Int(body.u16(at: 18)), i = Int(body.u16(at: 16))
        guard groups.indices.contains(g), groups[g].objects.indices.contains(i) else { return nil }
        return masterLink(groups[g].objects[i]) ?? (g, i)
    }

    /// Whether two master text boxes feed the same page story: the same box, or boxes with the same flow-end
    /// marker (0x0302), as the two masters of a double-sided document have (hypothesis).
    func sameFlow(_ a: (group: Int, index: Int), _ b: (group: Int, index: Int)) -> Bool {
        if a == b { return true }
        func flow(_ x: (group: Int, index: Int)) -> UInt32? {
            guard groups.indices.contains(x.group), groups[x.group].objects.indices.contains(x.index) else { return nil }
            return groups[x.group].objects[x.index].records.first(0x0302)?.u32
        }
        guard let fa = flow(a), let fb = flow(b) else { return false }
        return fa == fb
    }

    /// The story of the automatic text box chain on the pages, if there is one.
    public var automaticChainStory: StoryIndex? {
        let lists = text.documentLists
        return storyIndexes.first { s in
            s.frames.contains { f in
                let b = lists.frames[f.entry].body
                guard b.count >= 20, Int(b.u16(at: 18)) >= firstPageGroup, let m = masterBox(ofFrame: b) else { return false }
                return m.group >= 1 && m.group < firstPageGroup
            }
        }
    }

    /// Text runs past the last frame of the automatic chain (InPage then adds a page).
    public var automaticChainOverflows: Bool {
        guard let s = automaticChainStory else { return false }
        return text.documentLists.lines[s.endLines].contains { $0.textLength > 0 }
    }

    /// The largest handle number stored in text box records (0x0301, 0x0302, 0x0308).
    var largestHandle: UInt32 {
        var m: UInt32 = 0x100
        for g in groups { for o in g.objects { for r in o.records.records where [0x0301, 0x0302, 0x0308].contains(r.code) {
            m = max(m, r.u32 ?? 0)
        } } }
        return m
    }

    /// Inserts `count` pages so that the first of them becomes page `index` (0 = before the first page).
    /// Each new page gets a page object and four margin guides, as New Document makes them, and a copy of every
    /// other object of its master; copies of text boxes join their page story in page order, with no lines yet.
    /// Returns the text starts of the stories that gained frames (re-compose them).
    @discardableResult
    public mutating func insertPages(_ count: Int, at index: Int) -> Set<Int> {
        guard count > 0, (0...pageCount).contains(index) else { return [] }
        let setup = pageSetup, masters = masterCount, first = firstPageGroup
        let g0 = first + index
        shiftGroups(from: g0, by: count)
        var serial = text.header.count >= 26 ? text.header.u32(at: 22) : 0
        var handle = largestHandle
        func u(_ pt: Double) -> UInt32 { UInt32(bitPattern: Int32((pt * unitsPerPoint).rounded())) }

        var newGroups: [ObjectGroup] = []
        for k in 0..<count {
            let g = g0 + k, master = (g - first) % masters + 1
            let left = PageSetup.isLeftHand(group: g, rightToLeft: setup.rightToLeft)
            let el = left ? setup.marginRight : setup.marginLeft, er = left ? setup.marginLeft : setup.marginRight
            func next() -> UInt32 { defer { serial += 1 }; return serial }
            var objects = [DocObject(kind: 1, id: UInt32(g) << 16, records: .parsed([
                Record(code: 0x0080, u32: 0xFFFF_FFFF), Record(code: 0x0082, u32: next()),
                Record(code: 0x7C03, u32: u(el)), Record(code: 0x7C04, u32: u(setup.marginTop)),
                Record(code: 0x7C05, u32: u(er)), Record(code: 0x7C06, u32: u(setup.marginBottom)),
                Record(code: 0x7C07, u32: UInt32(master)),
                Record(code: 0x7E00, u32: 0), Record(code: 0x7E01, u32: 0), Record(code: 0x7E02, u32: 0),
                Record(code: 0x7E03, u32: 0)]))]
            let guides: [(vertical: Bool, at: Double)] = [(true, el), (false, setup.marginTop),
                                                           (true, setup.width - er), (false, setup.height - setup.marginBottom)]
            for (n, gd) in guides.enumerated() {
                objects.append(DocObject(kind: 6, id: UInt32(g) << 16 | UInt32(n + 1), records: .parsed([
                    Record(code: 0x0080, u32: 0xFFFF_FFFF), Record(code: 0x0082, u32: next()),
                    Record(code: 0x0600, u16: gd.vertical ? 2 : 1), Record(code: 0x0601, u16: UInt16(n + 1)),
                    Record(code: 0x7E00, u32: gd.vertical ? u(gd.at) : 0), Record(code: 0x7E01, u32: gd.vertical ? 0 : u(gd.at)),
                    Record(code: 0x7E02, u32: 0), Record(code: 0x7E03, u32: 0)])))
            }
            // A copy of each master object after its page object and margin guides: guides keep only the link;
            // other objects are marked as copies (0x7E04, 0x7E10); text boxes get their own frame handle.
            let masterObjects = master < groups.count ? groups[master].objects : []
            for (bi, mo) in masterObjects.enumerated() where bi >= 5 {
                var r = [Record(code: 0x0080, u32: UInt32(master) << 16 | UInt32(bi))]
                if mo.kind != 6 {
                    if mo.records.contains(0x0308) { handle += 1; r.append(Record(code: 0x0308, u32: handle)) }
                    r.append(Record(code: 0x7E04, u16: 1))
                }
                r.append(Record(code: 0x7E10, u16: 1))
                objects.append(DocObject(kind: mo.kind, id: UInt32(g) << 16 | UInt32(objects.count), records: .parsed(r)))
            }
            let id = [UInt8((0x600 - g) & 0xFF), UInt8(((0x600 - g) >> 8) & 0xFF), 0, 0]
            newGroups.append(ObjectGroup(id: id, objects: objects))
        }
        groups.insert(contentsOf: newGroups, at: g0)

        // Frames: each new text box copy joins the story its master box feeds, between the previous and the next
        // page's frames.
        var affected = Set<Int>()
        for g in g0..<(g0 + count) {
            for (oi, o) in groups[g].objects.enumerated() where o.kind == 3 {
                guard let mb = masterLink(o) else { continue }
                let lists = text.documentLists
                guard let story = storyIndexes.first(where: { s in
                    s.frames.contains { f in
                        let b = lists.frames[f.entry].body
                        guard b.count >= 20, Int(b.u16(at: 18)) >= first, let m = masterBox(ofFrame: b) else { return false }
                        return sameFlow(m, mb)
                    }
                }) else { continue }
                func group(_ f: StoryIndex.Frame) -> Int { Int(lists.frames[f.entry].body.u16(at: 18)) }
                let pageFrames = story.frames.filter { group($0) >= first }
                let template = pageFrames.first { masterBox(ofFrame: lists.frames[$0.entry].body).map { $0 == mb } ?? false }
                    ?? pageFrames.first!
                let at = story.frames.last(where: { group($0) < g }).map { $0.entry + 1 } ?? story.frames[0].entry
                let columns = max(1, Int(groups[mb.group].objects[mb.index].records.first(0x0305)?.u16 ?? UInt16(pageSetup.columns)))
                var entries: [FrameEntry] = []
                for c in 0..<columns {
                    var b = lists.frames[template.entry].body
                    b.put16(UInt16(oi), at: 16); b.put16(UInt16(g), at: 18)
                    b.put16(1, at: 24); b.put16(0, at: 26); b.put16(UInt16(c), at: 32)
                    for j in 36..<40 where j < b.count { b[j] = 0 }
                    entries.append(FrameEntry(height: 0, ids: 0, body: b))
                }
                text.documentLists.frames.insert(contentsOf: entries, at: at)
                affected.insert(story.textRange.lowerBound)
            }
        }

        if text.header.count >= 26 { text.header.put32(serial, at: 22) }
        if settings.count >= 56 { settings.put16(UInt16(g0 + 1), at: 54) }   // the page shown, plus 1 (hypothesis)
        references = []                                                    // the selection is cleared
        return affected
    }

    /// Deletes pages [range) (indexes into `pages`). Text in their text boxes flows on into the story's other
    /// frames; a story with no frame left goes, with its text. Returns the text starts (after the change) of the
    /// stories to re-compose, and the picture names (`*PPicts…`) of the pictures removed with the pages.
    public mutating func deletePages(_ range: Range<Int>) throws -> (stories: Set<Int>, pictures: [String]) {
        guard !range.isEmpty, range.lowerBound >= 0, range.upperBound <= pageCount else { throw InpError.malformed("page range") }
        guard range.count < pageCount else { throw InpError.unsupported("deleting every page") }
        let gA = firstPageGroup + range.lowerBound, gB = firstPageGroup + range.upperBound
        let deleted = gA..<gB
        var lists = text.documentLists
        var dropEntries = Set<Int>(), dropLines = Set<Int>()
        var heights: [Int: UInt32] = [:]
        var deadText: [Range<Int>] = [], keptStarts: [Int] = []
        for s in storyIndexes {
            func gone(_ f: StoryIndex.Frame) -> Bool {
                let b = lists.frames[f.entry].body
                return b.count >= 20 && deleted.contains(Int(b.u16(at: 18)))
            }
            guard s.frames.contains(where: gone) else { continue }
            let kept = s.frames.filter { !gone($0) }
            if kept.isEmpty {
                for f in s.frames { dropEntries.insert(f.entry); dropLines.formUnion(f.lines) }
                if let e = s.endEntry { dropEntries.insert(e) }
                dropLines.formUnion(s.endLines)
                deadText.append(s.textRange)
                continue
            }
            // A deleted frame's lines go to the frame before it in the story (or the first one kept), so list B
            // keeps its order; the story is composed again afterwards.
            var owned: [Int: [Range<Int>]] = [:]
            for (i, f) in s.frames.enumerated() {
                let owner = gone(f) ? (s.frames[..<i].last { !gone($0) } ?? kept[0]) : f
                owned[owner.entry, default: []].append(f.lines)
                if gone(f) { dropEntries.insert(f.entry) }
            }
            for (e, ranges) in owned {
                heights[e] = ranges.flatMap { Array($0) }.reduce(UInt32(0)) { $0 + lists.lines[$1].height }
            }
            keptStarts.append(s.textRange.lowerBound)
        }
        for (e, h) in heights { lists.frames[e].height = h }
        lists.frames = lists.frames.enumerated().filter { !dropEntries.contains($0.offset) }.map(\.element)
        lists.lines = lists.lines.enumerated().filter { !dropLines.contains($0.offset) }.map(\.element)
        text.documentLists = lists
        for r in deadText.sorted(by: { $0.lowerBound > $1.lowerBound }) where !r.isEmpty {
            try replaceText(r, with: [])
        }
        let starts = Set(keptStarts.map { p in p - deadText.filter { $0.upperBound <= p }.reduce(0) { $0 + $1.count } })

        var pictures: [String] = []
        for g in deleted { for o in groups[g].objects where o.kind == 5 && masterLink(o) == nil {
            if let p = o.records.first(0x0500)?.payload {
                let units = stride(from: 0, to: p.count - 1, by: 2).map { p.u16(at: $0) }
                pictures.append(String(decoding: units.prefix { $0 != 0 }, as: UTF16.self))
            }
        } }
        shiftGroups(from: gB, by: -range.count)
        groups.removeSubrange(deleted)
        if settings.count >= 56 { settings.put16(UInt16(min(gA, groups.count - 1) + 1), at: 54) }
        references = []
        return (starts, pictures)
    }
}

extension InpFile {
    /// Deletes pages and the picture parts no remaining object uses (InPage drops them too).
    public mutating func deletePages(_ range: Range<Int>) throws -> Set<Int> {
        let (stories, pictures) = try main.deletePages(range)
        let used = Set(main.groups.flatMap { $0.objects }.compactMap { o -> String? in
            guard let p = o.records.first(0x0500)?.payload else { return nil }
            let units = stride(from: 0, to: p.count - 1, by: 2).map { p.u16(at: $0) }
            return String(decoding: units.prefix { $0 != 0 }, as: UTF16.self)
        })
        for name in Set(pictures).subtracting(used) {
            container[name.hasPrefix("*") ? String(name.dropFirst()) : name] = nil
        }
        return stories
    }
}

/// The checks of Insert › Page and Edit › Delete Page. Page numbers are as shown (counting from the
/// document's first page number).
public enum PageRules {
    public static let maxPages = 999

    public enum Problem: Equatable {
        /// A number outside lo...hi.
        case range(lo: Int, hi: Int)
        /// The range covers every page.
        case allPages
        /// Double sided: pages go in and out in pairs (for deleting: unless the range reaches the last page).
        case pairs
        case tooMany(max: Int)
    }

    public static func insertProblem(count: Int, pages: Int, doubleSided: Bool) -> Problem? {
        if count < 1 || pages + count > maxPages { return count < 1 ? .range(lo: 1, hi: maxPages - pages) : .tooMany(max: maxPages) }
        if doubleSided && count % 2 != 0 { return .pairs }
        return nil
    }

    public static func deleteProblem(from: Int, to: Int, firstNumber: Int, pages: Int, doubleSided: Bool) -> Problem? {
        let lo = firstNumber, hi = firstNumber + pages - 1
        if from < lo || from > hi { return .range(lo: lo, hi: hi) }
        if to < from || to > hi { return .range(lo: from, hi: hi) }
        if from == lo && to == hi { return .allPages }
        if doubleSided && (to - from + 1) % 2 != 0 && to != hi { return .pairs }
        return nil
    }
}
