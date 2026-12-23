import Foundation

/// Changing formatting runs and the font list (InPage 3 and Lite text: 2 bytes per text unit).
extension MainPart {
    /// Start of each run in text units.
    var runStarts: [Int] {
        var out: [Int] = [], pos = 0
        for r in text.runs { out.append(pos); pos += Int(r.textLength) / 2 }
        return out
    }

    /// Makes a run boundary fall at text unit i (the run holding i is cut in two with the same records).
    public mutating func splitRun(at i: Int) {
        let starts = runStarts
        guard let k = starts.lastIndex(where: { $0 < i }) else { return }
        let len = Int(text.runs[k].textLength) / 2
        guard i < starts[k] + len else { return }
        let first = i - starts[k]
        var a = text.runs[k], b = text.runs[k]
        a.textLength = UInt32(2 * first)
        b.textLength = UInt32(2 * (len - first))
        text.runs.replaceSubrange(k...k, with: [a, b])
    }

    /// Sets records on every run inside text range [range) (cutting runs at its ends), and removes the codes in
    /// `remove`. A run whose records can't all be read (it holds a record of unknown length) is left as it is.
    /// Returns how many runs were changed.
    @discardableResult
    public mutating func setRunRecords(_ range: Range<Int>, set: [Record], remove: Set<UInt16> = []) throws -> Int {
        let setCodes = Set(set.map(\.code))
        return try updateRuns(range) { recs in
            // Records keep their order; changed ones are replaced in place, new ones go at the end.
            for r in set {
                if let j = recs.firstIndex(where: { $0.code == r.code }) { recs[j] = r } else { recs.append(r) }
            }
            recs.removeAll { remove.contains($0.code) && !setCodes.contains($0.code) }
        }
    }

    /// Changes the records (after the head) of every run inside [range), cutting runs at its ends; the head's
    /// length is written again. Runs kept as raw bytes are skipped.
    @discardableResult
    public mutating func updateRuns(_ range: Range<Int>, _ change: (inout [Record]) -> Void) throws -> Int {
        guard isUnicodeText else { throw InpError.unsupported("formatting text in files from before InPage 3") }
        guard !range.isEmpty else { return 0 }
        splitRun(at: range.lowerBound)
        splitRun(at: range.upperBound)
        var changed = 0
        let starts = runStarts
        for k in text.runs.indices where starts[k] >= range.lowerBound && starts[k] < range.upperBound {
            guard case .parsed(var recs) = text.runs[k].records.runBody else { continue }
            change(&recs)
            let new = RecordList.run(body: recs)
            if new != text.runs[k].records { text.runs[k].records = new; changed += 1 }
        }
        mergeEqualRuns(near: range)
        return changed
    }

    /// The records (after the head) of the run holding text unit i, when they can be read.
    public func runRecordsBody(at i: Int) -> [Record]? {
        let starts = runStarts
        guard let k = starts.lastIndex(where: { $0 <= i }), text.runs.indices.contains(k),
              case .parsed(let recs) = text.runs[k].records.runBody else { return nil }
        return recs
    }

    /// Joins neighbouring runs with identical records around a changed range (keeps the run list short).
    mutating func mergeEqualRuns(near range: Range<Int>) {
        var starts = runStarts
        var k = max(0, (starts.lastIndex { $0 <= range.lowerBound } ?? 0) - 1)
        while k + 1 < text.runs.count && starts[k] <= range.upperBound {
            if text.runs[k].records == text.runs[k + 1].records && !text.runs[k].records.isRaw {
                text.runs[k].textLength += text.runs[k + 1].textLength
                text.runs.remove(at: k + 1)
                starts = runStarts
            } else {
                k += 1
            }
        }
    }

    /// Font names of the font list (86-byte entries: UTF-16 name in the first 64 bytes).
    public var fontListNames: [String] {
        text.fonts.map { e in
            if text.fontEntrySize == 0x56 {
                let units = stride(from: 0, to: 64, by: 2).map { e.u16(at: $0) }
                return String(decoding: units.prefix { $0 != 0 }, as: UTF16.self)
            }
            return String(decoding: e.prefix(32).prefix { $0 != 0 }, as: UTF8.self)
        }
    }

    /// Gives font list entry `index` another name (Substitute Fonts): every run and style using the entry then uses
    /// the new font. Only 86-byte entries (InPage 3 and later) hold names this way; older ones are left alone.
    public mutating func renameFont(_ index: Int, to name: String) {
        guard text.fonts.indices.contains(index), text.fontEntrySize == 0x56 else { return }
        var e = text.fonts[index]
        for k in 0..<32 { e.put16(0, at: 2 * k) }
        for (k, u) in name.utf16.prefix(31).enumerated() { e.put16(u, at: 2 * k) }
        text.fonts[index] = e
    }

    /// The font list index of a font name, adding an entry when the document doesn't have it yet. A new entry
    /// holds the name and the tail most entries carry (bytes 64–67 = 5F 00 01 00, the rest 0; hypothesis).
    public mutating func fontIndex(named name: String) -> Int {
        if let i = fontListNames.firstIndex(of: name) { return i }
        var e = [UInt8](repeating: 0, count: text.fontEntrySize)
        for (k, u) in name.utf16.prefix(31).enumerated() { e.put16(u, at: 2 * k) }
        if e.count >= 68 { e[64] = 0x5F; e[66] = 0x01 }
        text.fonts.append(e)
        text.header.put16(UInt16(text.fonts.count), at: 20)     // the font count, as writing stores it
        return text.fonts.count - 1
    }

    /// Colour list names (entry bytes 6–69, UTF-16) with their RGB (bytes 70–72).
    public var colourList: [(name: String, rgb: (UInt8, UInt8, UInt8))] {
        (colours ?? []).map { e in
            let units = stride(from: 6, to: min(70, e.count - 1), by: 2).map { e.u16(at: $0) }
            let name = String(decoding: units.prefix { $0 != 0 }, as: UTF16.self)
            return (name, e.count >= 73 ? (e[70], e[71], e[72]) : (0, 0, 0))
        }
    }
}
