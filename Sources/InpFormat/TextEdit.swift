import Foundation

/// Where one story's items sit in the document's lists (list A and list B).
public struct StoryIndex: Equatable {
    public struct Frame: Equatable {
        /// Index of the frame's entry in list A.
        public var entry: Int
        /// Its lines in list B.
        public var lines: Range<Int>
    }
    public var frames: [Frame]
    /// The story-end entry in list A (a zero-size entry), and the lines it still holds.
    public var endEntry: Int?
    public var endLines: Range<Int>
    /// The text (UTF-16 units) the story's lines cover.
    public var textRange: Range<Int>
}

extension MainPart {
    /// The stories of the document's lists, as indexes into list A and list B. Same walk as `storedStories`.
    public var storyIndexes: [StoryIndex] {
        let lists = text.documentLists
        var out: [StoryIndex] = [], frames: [StoryIndex.Frame] = []
        var li = 0, textPos = 0, storyStart = 0
        let bytesPerUnit = isUnicodeText ? 2 : 1
        func take(_ height: UInt32) -> Range<Int> {
            let s = li
            var sum: UInt32 = 0
            while li < lists.lines.count, sum < height {
                sum += lists.lines[li].height; textPos += Int(lists.lines[li].textLength) / bytesPerUnit; li += 1
            }
            return s..<li
        }
        for (i, f) in lists.frames.enumerated() {
            let b = f.body
            let w = b.count >= 8 ? b.i32(at: 4) : 0, h = b.count >= 8 ? b.i32(at: 0) : 0
            if w == 0 && h == 0 {
                let rest = take(f.height)
                out.append(StoryIndex(frames: frames, endEntry: i, endLines: rest, textRange: storyStart..<textPos))
                frames = []; storyStart = textPos
                continue
            }
            frames.append(.init(entry: i, lines: take(f.height)))
        }
        if !frames.isEmpty {
            out.append(StoryIndex(frames: frames, endEntry: nil, endLines: li..<li, textRange: storyStart..<textPos))
        }
        return out
    }

    /// Replaces text units [range) with `new` (UTF-16, InPage 3 and Lite text only). Keeps the text chunks and the
    /// formatting runs in step: inserted text takes the formatting of the character before it (or of the run it
    /// lands in at the very start). At the start of a paragraph it takes the paragraph's own formatting instead, so
    /// typing there keeps the paragraph's settings (a table cell stays a cell). Stored lines are not touched here;
    /// re-compose afterwards.
    /// `atStoryStart`: the text goes in at the start of a story, so it joins the run that starts there rather than
    /// the previous story's last run.
    /// Text unit i, read straight from the chunks (a unit may straddle two chunks).
    func textUnit(at i: Int) -> UInt16? {
        var pos = 0
        var lo: UInt8? = nil
        for c in text.chunks {
            for k in [2 * i, 2 * i + 1] where k >= pos && k < pos + c.count {
                if k == 2 * i { lo = c[k - pos] } else if let lo { return UInt16(lo) | UInt16(c[k - pos]) << 8 }
            }
            pos += c.count
            if pos > 2 * i + 1 { break }
        }
        return nil
    }

    public mutating func replaceText(_ range: Range<Int>, with new: [UInt16], atStoryStart: Bool = false) throws {
        guard isUnicodeText else { throw InpError.unsupported("editing text in files from before InPage 3") }
        let total = text.chunks.reduce(0) { $0 + $1.count } / 2
        guard range.lowerBound >= 0, range.upperBound <= total else { throw InpError.malformed("edit range") }
        let a = range.lowerBound * 2, b = range.upperBound * 2
        let atParagraphStart = range.lowerBound > 0 && textUnit(at: range.lowerBound - 1) == 0x0D
        let joinNext = atStoryStart || atParagraphStart
        var newBytes: [UInt8] = []
        newBytes.reserveCapacity(new.count * 2)
        for u in new { newBytes.append(UInt8(u & 0xFF)); newBytes.append(UInt8(u >> 8)) }

        // 1. Chunks: the chunks the range touches become one chunk holding the result (chunk lengths are free).
        var pos = 0, first = -1, last = -1, firstStart = 0
        for (i, c) in text.chunks.enumerated() {
            let end = pos + c.count
            if first < 0 && (a < end || (a == end && i == text.chunks.count - 1)) { first = i; firstStart = pos }
            if first >= 0 && b <= end { last = i; break }
            pos = end
        }
        if first < 0 { first = max(0, text.chunks.count - 1); firstStart = pos - (text.chunks.last?.count ?? 0) }
        if last < 0 { last = max(first, text.chunks.count - 1) }
        if text.chunks.isEmpty {
            text.chunks = [newBytes]
        } else {
            let merged = text.chunks[first...last].flatMap { $0 }
            let la = a - firstStart, lb = b - firstStart
            let replaced = Array(merged[..<la]) + newBytes + Array(merged[lb...])
            text.chunks.replaceSubrange(first...last, with: [replaced])
            if case .chain(let zeros) = text.layout, !zeros.isEmpty {
                text.layout = .chain(oneByteZero: Set(zeros.filter { $0 < first }))
            }
        }

        // 2. Runs: remove the deleted bytes from the runs they overlap, add the new ones to the right run.
        var start = 0
        var insertRun: Int?
        for i in text.runs.indices {
            let len = Int(text.runs[i].textLength), end = start + len
            if insertRun == nil && ((a > start && a <= end && !(joinNext && a == end && i + 1 < text.runs.count))
                                    || (a == start && (a == 0 || joinNext))) { insertRun = i }
            let cut = max(0, min(end, b) - max(start, a))
            text.runs[i].textLength = UInt32(len - cut)
            start = end
        }
        if let i = insertRun ?? (text.runs.isEmpty ? nil : text.runs.count - 1) {
            text.runs[i].textLength += UInt32(newBytes.count)
        }
        // Runs left empty are dropped (one run always stays).
        if text.runs.count > 1 {
            let kept = text.runs.filter { $0.textLength > 0 }
            text.runs = kept.isEmpty ? [text.runs[0]] : kept
        }
    }
}

extension MainPart {
    /// Where the caret starts: the first story with a frame on a page (not on a master page), so typing doesn't go
    /// into a master page's text. Groups below the first page group (178-byte block, offset 48) are the pasteboard
    /// and the master pages.
    public var firstPageTextStart: Int {
        let firstPage = firstPageGroup
        let lists = text.documentLists
        for s in storyIndexes {
            if s.frames.contains(where: { f in
                let b = lists.frames[f.entry].body
                return b.count >= 20 && Int(b.u16(at: 18)) >= firstPage
            }) { return s.textRange.lowerBound }
        }
        return 0
    }

    /// Where the caret starts on the master pages: the first story with a frame on a master page.
    public var masterTextStart: Int? {
        let lists = text.documentLists
        return storyIndexes.first { s in
            s.frames.contains { f in
                let b = lists.frames[f.entry].body
                return b.count >= 20 && (1..<firstPageGroup).contains(Int(b.u16(at: 18)))
            }
        }?.textRange.lowerBound
    }

    /// Whether position `i` is in the story of a master page's linked text box (one with a text flow, 0x0301): InPage
    /// lets text go only into its copies on the pages (help, "Master Page"). Title boxes on a master take text.
    public func isMasterTextBoxStory(at i: Int) -> Bool {
        let lists = text.documentLists
        guard let s = storyIndexes.first(where: { $0.textRange.contains(i) })
                ?? storyIndexes.first(where: { $0.textRange.upperBound == i }) else { return false }
        return s.frames.contains { f in
            let b = lists.frames[f.entry].body
            guard b.count >= 20 else { return false }
            let g = Int(b.u16(at: 18)), oi = Int(b.u16(at: 16))
            guard (1..<firstPageGroup).contains(g), oi < groups[g].objects.count else { return false }
            return groups[g].objects[oi].kind == 3 && groups[g].objects[oi].records.first(0x0301) != nil
        }
    }
}
