import Foundation
import InpFormat
import CoreText

/// Index entries and generated lists. An index entry is a field in the text, `{ XE "main" }` or `{ XE "main:sub"
/// }` (InPage Lite writes it with Insert › Index Entry and reads it back when generating an index; the sub entry
/// follows the first colon). Our composer gives the field no width, so marking text never moves a line; View ›
/// Show Index Entries draws a small flag where each one is.
public enum IndexEntries {
    public struct Marker: Equatable {
        /// The field's text, from `{` to `}`.
        public var range: Range<Int>
        public var main: String
        public var sub: String
    }

    static let opening = Array("{ XE \"".utf16)
    static let closing = Array("\" }".utf16)

    /// The fields' text for an entry.
    public static func text(main: String, sub: String) -> [UInt16] {
        let m = main.replacingOccurrences(of: "\"", with: "").replacingOccurrences(of: ":", with: "")
        let s = sub.replacingOccurrences(of: "\"", with: "")
        return Array((s.isEmpty ? "{ XE \"\(m)\" }" : "{ XE \"\(m):\(s)\" }").utf16)
    }

    /// Every index field in the text, in text order.
    public static func markers(in u: [UInt16]) -> [Marker] {
        var out: [Marker] = []
        var i = 0
        while i + opening.count <= u.count {
            guard u[i] == 0x7B, Array(u[i..<(i + opening.count)]) == opening else { i += 1; continue }
            var j = i + opening.count
            var found: Int?
            while j + closing.count <= u.count, u[j] != 0x0D {
                if Array(u[j..<(j + closing.count)]) == closing { found = j; break }
                j += 1
            }
            guard let end = found else { i += 1; continue }
            let body = String(decoding: u[(i + opening.count)..<end], as: UTF16.self)
            let parts = body.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            out.append(Marker(range: i..<(end + closing.count), main: parts[0], sub: parts.count > 1 ? parts[1] : ""))
            i = end + closing.count
        }
        return out
    }

    /// The text as the composer and the page see it: an index field's characters become zero-width spaces, so they
    /// take no room, draw nothing and give no place to break a line.
    public static func masked(_ u: [UInt16]) -> [UInt16] {
        guard u.contains(0x7B) else { return u }
        var out = u
        for m in markers(in: u) { for k in m.range { out[k] = 0x200B } }
        return out
    }

    /// The field holding text position i strictly inside it (not at its start).
    public static func marker(around i: Int, in u: [UInt16]) -> Marker? {
        markers(in: u).first { $0.range.lowerBound < i && i < $0.range.upperBound }
    }

    // MARK: marking

    /// Insert › Index Entry › Mark: the field goes just after the selection (our choice; InPage's place isn't
    /// known). Where the identical field already follows, none is added (InPage 4.1 never doubles a marker).
    /// Returns the field's range (the one already there, if so).
    @discardableResult
    public static func mark(main entry: String, sub: String, after pos: Int, in main: inout MainPart,
                            calibration: Calibration) throws -> Range<Int> {
        let t = text(main: entry, sub: sub)
        let units = main.textUnits
        // Never inside another field.
        let pos = marker(around: pos, in: units)?.range.upperBound ?? pos
        if pos + t.count <= units.count, Array(units[pos..<(pos + t.count)]) == t { return pos..<(pos + t.count) }
        try StoryComposer().edit(&main, replacing: pos..<pos, with: t, calibration: calibration)
        return pos..<(pos + t.count)
    }

    /// Mark All: a field after every place the main entry's text occurs (whole text, as typed), except where the
    /// same field already follows. `find` is the text looked for when it differs from the entry (Auto Index's
    /// "text<Tab>entry" lines). Returns how many were added.
    @discardableResult
    public static func markAll(main entry: String, sub: String, find: String? = nil, in main: inout MainPart,
                               calibration: Calibration) throws -> Int {
        let needle = Array((find ?? entry).utf16)
        guard !needle.isEmpty else { return 0 }
        let t = text(main: entry, sub: sub)
        let units = main.textUnits
        let fields = markers(in: units)
        var places: [Int] = []
        var i = 0
        while i + needle.count <= units.count {
            if Array(units[i..<(i + needle.count)]) == needle,
               !fields.contains(where: { $0.range.contains(i) }) {
                let end = i + needle.count
                if !(end + t.count <= units.count && Array(units[end..<(end + t.count)]) == t) { places.append(end) }
                i = end
            } else { i += 1 }
        }
        for p in places.reversed() {
            try StoryComposer().edit(&main, replacing: p..<p, with: t, calibration: calibration)
        }
        return places.count
    }

    /// One line of an Auto Index file: the text to find, and the entry marked after it.
    public struct AutoIndexLine: Equatable {
        public var find: String
        public var main: String
        public var sub: String
    }

    /// The lines of an Auto Index file. InPage 4.1's forms: "text to find", or "text to find<Tab>index entry" (the
    /// text marked can differ from the entry; an entry "main:sub" has a sub entry). Ours also takes "main:sub"
    /// without a Tab, which finds "main" and marks it with that sub entry. Blank lines are skipped.
    public static func autoIndexLines(_ terms: String) -> [AutoIndexLine] {
        terms.components(separatedBy: .newlines).compactMap { line in
            let tab = line.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespaces) }
            if tab.count == 2, !tab[0].isEmpty {
                let entry = tab[1].isEmpty ? tab[0] : tab[1]
                let parts = entry.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                guard let m = parts.first, !m.isEmpty else { return nil }
                return AutoIndexLine(find: tab[0], main: m, sub: parts.count > 1 ? parts[1] : "")
            }
            let t = line.trimmingCharacters(in: .whitespaces)
            guard !t.isEmpty else { return nil }
            let parts = t.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard let m = parts.first, !m.isEmpty else { return nil }
            return AutoIndexLine(find: m, main: m, sub: parts.count > 1 ? parts[1] : "")
        }
    }

    /// Auto Index: each line of a text file of terms marked everywhere its text occurs (never twice the same field
    /// in one place). Returns how many fields were added.
    public static func autoIndex(terms: String, in main: inout MainPart, calibration: Calibration) throws -> Int {
        var n = 0
        for l in autoIndexLines(terms) {
            n += try markAll(main: l.main, sub: l.sub, find: l.find, in: &main, calibration: calibration)
        }
        return n
    }
}

// MARK: generated index and table of contents

/// Utilities › Generate Index and Table of Contents: the list is made as text with its formatting, for the
/// clipboard, or to replace the list made before.
public enum GeneratedList {
    public enum Kind: Int {
        /// Paragraph record 0x7F97 marks the paragraphs InPage generates: 1 an index, 2 a table of contents.
        case index = 1, contents = 2
    }

    /// One line of the list before it becomes text.
    public struct Entry: Equatable {
        public var text: String
        public var sub: String?
        public var pages: [String]
        /// The style of the paragraph it came from (contents only).
        public var style: Int?
    }

    /// The page number shown on the page holding text position i.
    static func pageText(_ i: Int, _ r: PageRenderer) -> (order: Int, text: String)? {
        guard let c = r.caret(at: i), r.pages.indices.contains(c.page) else { return nil }
        let g = r.pages[c.page].group
        return (g, r.pageNumberText(group: g))
    }

    /// The index: entries in Urdu alphabetical order (Latin entries by the same rules), each with its pages in page
    /// order and its sub entries below it ("main", a tab, the pages joined by an Arabic comma and a space; a sub
    /// entry starts with a tab).
    public static func indexEntries(_ r: PageRenderer) -> [Entry] {
        var pages: [String: [String: [(Int, String)]]] = [:]
        for m in IndexEntries.markers(in: r.units) {
            guard let p = pageText(m.range.lowerBound, r) else { continue }
            pages[m.main, default: [:]][m.sub, default: []].append(p)
        }
        let ur = Locale(identifier: "ur")
        func order(_ a: String, _ b: String) -> Bool { a.compare(b, options: [.caseInsensitive], range: nil, locale: ur) == .orderedAscending }
        func list(_ ps: [(Int, String)]) -> [String] {
            var seen = Set<String>()
            return ps.sorted { $0.0 < $1.0 }.compactMap { seen.insert($0.1).inserted ? $0.1 : nil }
        }
        var out: [Entry] = []
        for main in pages.keys.sorted(by: order) {
            let subs = pages[main]!
            out.append(Entry(text: main, sub: nil, pages: list(subs[""] ?? [])))
            for s in subs.keys.filter({ !$0.isEmpty }).sorted(by: order) {
                out.append(Entry(text: main, sub: s, pages: list(subs[s]!)))
            }
        }
        return out
    }

    /// The table of contents: every paragraph marked Add to Table of Contents (0x7F9E, a hypothesis), in text order,
    /// with the page it starts on (the text, a tab, the page number).
    public static func contentsEntries(_ r: PageRenderer, main: MainPart) -> [Entry] {
        let u = r.units, masked = IndexEntries.masked(u)
        var out: [Entry] = []
        var start = true
        for run in r.runs {
            for i in run.range where i < u.count {
                defer { start = u[i] == 0x0D }
                guard start, run.para.contentsEntry, run.para.generated == 0 else { continue }
                var j = i
                while j < u.count, u[j] != 0x0D { j += 1 }
                let text = String(decoding: masked[i..<j].filter { $0 >= 0x20 && $0 != 0x200B }, as: UTF16.self)
                    .trimmingCharacters(in: .whitespaces)
                guard !text.isEmpty else { continue }
                out.append(Entry(text: text, sub: nil, pages: pageText(i, r).map { [$0.text] } ?? [], style: run.style))
            }
        }
        return out
    }

    /// The list's text: one paragraph per entry.
    public static func text(_ entries: [Entry], kind: Kind) -> [UInt16] {
        var s = ""
        for e in entries {
            let pages = e.pages.joined(separator: "\u{060C} ")
            switch (kind, e.sub) {
            case (.index, nil): s += e.text + (pages.isEmpty ? "" : "\t" + pages)
            case (.index, let sub?): s += "\t" + sub + (pages.isEmpty ? "" : "\t" + pages)
            case (.contents, _): s += e.text + "\t" + pages
            }
            s += "\r"
        }
        return Array(s.utf16)
    }

    /// The paragraphs of a list made before (record 0x7F97 = kind), as one stretch from the first to the last.
    public static func existing(_ kind: Kind, in main: MainPart) -> Range<Int>? {
        let u = main.textUnits
        var lo: Int?, hi = 0
        var start = true
        for run in FormatResolver(main).runs {
            for i in run.range where i < u.count {
                if start, run.para.generated == kind.rawValue {
                    if lo == nil { lo = i }
                    var j = i
                    while j < u.count, u[j] != 0x0D { j += 1 }
                    hi = min(u.count, j + 1)
                }
                start = u[i] == 0x0D
            }
        }
        return lo.map { $0..<hi }
    }

    /// The list as copied text with its formatting: made in a copy of the document, at the end of its text, with
    /// record 0x7F97 on every paragraph. A table of contents line takes the style "TOC <style>" of the paragraph it
    /// came from, made when the document lacks it (based on that style; our choice).
    public static func clip(_ entries: [Entry], kind: Kind, from main: MainPart) throws -> TextClip? {
        guard !entries.isEmpty else { return nil }
        var copy = main
        let t = text(entries, kind: kind)
        let at = copy.textUnits.count
        // A new paragraph after the last one, so the list doesn't join it.
        let lead: [UInt16] = at > 0 && copy.textUnits[at - 1] != 0x0D ? [0x0D] : []
        try copy.replaceText(at..<at, with: lead + t)
        let start = at + lead.count
        try copy.setRunRecords(start..<(start + t.count), set: [Record(code: 0x7F97, u16: UInt16(kind.rawValue))],
                               remove: [0x7F9E, 0x7F9F, 0x7FE0])
        if kind == .contents {
            var p = start
            let names = Dictionary(copy.styleList.map { ($0.slot, $0.name) }, uniquingKeysWith: { a, _ in a })
            for e in entries {
                let line = Array((e.text + "\t" + e.pages.joined(separator: "\u{060C} ") + "\r").utf16)
                if let s = e.style, let name = names[s] {
                    let tocName = String(("TOC " + name).prefix(31))
                    let slot = try copy.styleList.first { $0.name == tocName }?.slot
                        ?? copy.setStyle(slot: nil, name: tocName, key: nil, base: s)
                    try copy.updateRuns(p..<(p + line.count)) { recs in
                        let ref = Record(code: 0x0080, u32: UInt32(slot))
                        if let j = recs.firstIndex(where: { $0.code == 0x0080 }) { recs[j] = ref } else { recs.insert(ref, at: 0) }
                    }
                }
                p += line.count
            }
        }
        return copy.textClip(start..<(start + t.count))
    }
}

extension PageRenderer {
    /// View › Show Index Entries: a small flag at each index field on a page, with its entry in small type. On
    /// screen only; the fields themselves take no room.
    public func drawIndexFlags(pageIndex: Int, in ctx: CGContext) {
        let colour = CGColor(red: 0.85, green: 0.45, blue: 0.1, alpha: 1)
        for m in indexMarkers {
            guard let c = caret(at: m.range.lowerBound), c.page == pageIndex else { continue }
            let x = c.rect.midX, top = c.rect.minY
            ctx.saveGState()
            ctx.setFillColor(colour)
            ctx.setStrokeColor(colour)
            ctx.setLineWidth(0.5)
            ctx.move(to: CGPoint(x: x, y: top)); ctx.addLine(to: CGPoint(x: x, y: c.rect.maxY)); ctx.strokePath()
            ctx.move(to: CGPoint(x: x, y: top)); ctx.addLine(to: CGPoint(x: x + 4, y: top + 2))
            ctx.addLine(to: CGPoint(x: x, y: top + 4)); ctx.closePath(); ctx.fillPath()
            let label = m.sub.isEmpty ? m.main : m.main + ": " + m.sub
            let font = CTFontCreateWithName("Helvetica" as CFString, 5, nil)
            let s = NSAttributedString(string: label, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): colour])
            let line = CTLineCreateWithAttributedString(s)
            ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
            ctx.textPosition = CGPoint(x: x + 5, y: top + 4)
            CTLineDraw(line, ctx)
            ctx.restoreGState()
        }
    }
}
