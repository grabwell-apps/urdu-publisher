import Foundation

/// Text chains: the boxes a story flows through are the frame entries of that story in the document's lists, in
/// order. Linking moves an empty story's boxes into another story; delinking moves a story's boxes from one box on
/// into a new, empty story. The caller composes the stories again.
extension MainPart {
    /// The box a frame entry belongs to.
    func frameBox(_ entry: Int) -> ObjectRef? {
        let b = text.documentLists.frames[entry].body
        guard b.count >= 20, b.i32(at: 0) != 0 || b.i32(at: 4) != 0 else { return nil }
        return ObjectRef(group: Int(b.u16(at: 18)), index: Int(b.u16(at: 16)))
    }

    /// The story (in the document's lists) a text box shows, by its index in `storyIndexes`.
    public func storyIndex(of box: ObjectRef) -> Int? {
        storyIndexes.firstIndex { $0.frames.contains { frameBox($0.entry) == box } }
    }

    /// The boxes of a story, in chain order (each once).
    public func chainBoxes(story s: Int) -> [ObjectRef] {
        let st = storyIndexes
        guard st.indices.contains(s) else { return [] }
        var out: [ObjectRef] = []
        for f in st[s].frames { if let b = frameBox(f.entry), out.last != b { out.append(b) } }
        return out
    }

    /// Whether a box can take part in linking: a text box of its own (not a copy of a master's box), not a title
    /// box (the help: title boxes don't form chains), and not the automatic text box.
    func linkable(_ r: ObjectRef) -> Bool {
        guard r.group < groups.count, r.index < groups[r.group].objects.count else { return false }
        let o = placedObjects(group: r.group)[r.index]
        return o.kind == 3 && !o.isMasterCopy && !o.isTitleBox && o.records[0x0301] == nil
    }

    /// What the Linking tool's second click did.
    public enum LinkResult: Equatable {
        /// Linked: the stories to compose again (the joined one, and the one a box was detached from).
        case linked(storyStarts: Set<Int>)
        /// The box's chain holds text: InPage says "You can link only to an empty Text Chain".
        case chainHasText
        /// Can't be linked: the same chain, a title box, a copy of a master's box or the automatic text box.
        case refused
    }

    /// Linking tool (InPage 4.1): `to`, a box of a chain holding no text, joins the chain of `from`, right after
    /// it; the boxes after `to` in its own chain come along. When `to` is in the middle of its chain, it and the
    /// boxes after it are first detached from that chain (the boxes before it stay an empty chain of their own),
    /// then linked. InPage's exact condition for detaching isn't resolved; ours is the conservative reading: only
    /// a chain with no text, and never the chain of `from`.
    public mutating func linkTextBoxes(from a: ObjectRef, to b: ObjectRef) -> LinkResult {
        guard linkable(a), linkable(b), let si = storyIndex(of: a), let ti = storyIndex(of: b), si != ti else { return .refused }
        let t = storyIndexes[ti]
        guard t.textRange.count <= 1 else { return .chainHasText }
        guard let head = t.frames.first.flatMap({ frameBox($0.entry) }) else { return .refused }
        if head != b {
            guard delinkTextBox(b) != nil else { return .refused }
        }
        guard let start = joinEmptyChain(from: a, to: b) else { return .refused }
        var starts: Set<Int> = [start]
        if head != b, let k = storyIndex(of: head) { starts.insert(storyIndexes[k].textRange.lowerBound) }
        return .linked(storyStarts: starts)
    }

    /// `to`, the first box of an empty chain, joins the chain of `from` right after it. Returns the start of the
    /// joined story.
    private mutating func joinEmptyChain(from a: ObjectRef, to b: ObjectRef) -> Int? {
        guard let ti = storyIndex(of: b) else { return nil }
        let t = storyIndexes[ti]
        guard t.textRange.count <= 1, let first = t.frames.first, frameBox(first.entry) == b else { return nil }
        // Take the empty story out: its lines, frame entries and end, then its paragraph mark.
        let moved = t.frames.map { e -> FrameEntry in
            var f = text.documentLists.frames[e.entry]
            f.height = 0
            return f
        }
        let lines = first.lines.lowerBound..<max(first.lines.lowerBound, t.endLines.upperBound, t.frames.last!.lines.upperBound)
        text.documentLists.lines.removeSubrange(lines)
        for k in (t.frames.map(\.entry) + (t.endEntry.map { [$0] } ?? [])).sorted(by: >) {
            text.documentLists.frames.remove(at: k)
        }
        do { try replaceText(t.textRange, with: []) } catch { return nil }
        // Put its entries after the last entry of `from` in the other story.
        guard let s2 = storyIndex(of: a) else { return nil }
        let s = storyIndexes[s2]
        guard let last = s.frames.last(where: { frameBox($0.entry) == a }) else { return nil }
        // The joined boxes take the frame flags of the chain they join (offsets 22–26).
        let lastBody = text.documentLists.frames[last.entry].body
        let flags = lastBody.count >= 28 ? Array(lastBody[22..<28]) : nil
        let entries = moved.map { f -> FrameEntry in
            var f = f
            if let flags, f.body.count >= 28 { f.body.replaceSubrange(22..<28, with: flags) }
            return f
        }
        text.documentLists.frames.insert(contentsOf: entries, at: last.entry + 1)
        return s.textRange.lowerBound
    }

    /// Delinking tool: the chain breaks before `box`; it and the boxes after it become a chain of their own with no
    /// text, and the text stays with the boxes before (overflowing if it no longer fits; our choice). Returns the
    /// starts of the two stories, or nil when `box` is the first box of its chain or can't be delinked.
    @discardableResult
    public mutating func delinkTextBox(_ box: ObjectRef) -> (kept: Int, new: Int)? {
        guard linkable(box), let si = storyIndex(of: box) else { return nil }
        let s = storyIndexes[si]
        guard let k = s.frames.firstIndex(where: { frameBox($0.entry) == box }), k > 0 else { return nil }
        let gone = Array(s.frames[k...])
        let keep = s.frames[k - 1].entry
        let bodies = gone.map { text.documentLists.frames[$0.entry].body }
        // Their lines pass to the last box that stays.
        for g in gone { text.documentLists.frames[keep].height &+= text.documentLists.frames[g.entry].height }
        for g in gone.reversed() { text.documentLists.frames.remove(at: g.entry) }
        let master = bodies.first.map { $0.count >= 20 && Int($0.u16(at: 18)) < firstPageGroup } ?? false
        guard let start = appendStory(frames: bodies, master: master) else { return nil }
        return (s.textRange.lowerBound, start)
    }
}

// Format › Text Wrap: a switch per text chain. Each frame entry of the chain holds it at offset 22, 1 on and 0
// off (hypothesis: in lite-sample-1 every title box's entries have 0 and every other box's 1; the help calls Text
// Wrap an attribute of the whole chain).
extension MainPart {
    /// The chain's story holding text position `pos` (its end counts).
    func storyAt(_ pos: Int) -> StoryIndex? {
        let all = storyIndexes
        return all.first { $0.textRange.contains(pos) } ?? all.last { $0.textRange.upperBound == pos }
    }

    /// Whether the chain holding `pos` wraps around objects (nil when no chain holds it).
    public func textWrap(at pos: Int) -> Bool? {
        guard let s = storyAt(pos), let e = s.frames.first?.entry, e < text.documentLists.frames.count else { return nil }
        let b = text.documentLists.frames[e].body
        return b.count < 24 || b.u16(at: 22) != 0
    }

    /// Turns Text Wrap on or off for the chain holding `pos`; returns the chain's start, or nil.
    @discardableResult
    public mutating func setTextWrap(at pos: Int, on: Bool) -> Int? {
        guard let s = storyAt(pos), !s.frames.isEmpty else { return nil }
        for f in s.frames where f.entry < text.documentLists.frames.count && text.documentLists.frames[f.entry].body.count >= 24 {
            text.documentLists.frames[f.entry].body.put16(on ? 1 : 0, at: 22)
        }
        return s.textRange.lowerBound
    }
}
