import Foundation

/// Text with its formatting, as our app puts it on the clipboard. It carries what is needed to paste the text
/// into any document: the formatting records of each run, and the names of the fonts, colours and paragraph
/// styles those records refer to, so the receiving document can match them by name. List markers and object,
/// note and automatic-text marks are left out; a pasted list paragraph gets its marker back from its formatting.
public struct TextClip: Codable, Equatable {
    public struct Run: Codable, Equatable {
        public var length: Int
        /// Each record as its code (2 bytes, low first) and value; nil when the run's records can't be read.
        public var records: [[UInt8]]?
        public init(length: Int, records: [[UInt8]]?) { self.length = length; self.records = records }
    }

    public struct Style: Codable, Equatable {
        public var slot: Int
        public var name: String
        public var key: String?
        public var base: Int?
        public var records: [[UInt8]]
    }

    public var units: [UInt16]
    public var runs: [Run]
    public var fonts: [String]
    public var colours: [[UInt8]]
    public var styles: [Style]
    /// The character styles the runs name (record 0x0004), with the styles they are based on ("None" left out).
    public var charStyles: [Style]? = nil

    /// Plain text for other apps: paragraph marks become line feeds.
    public var plainText: String {
        String(decoding: units.map { $0 == 0x0D ? 0x0A : $0 }, as: UTF16.self)
    }

    static func pack(_ r: Record) -> [UInt8] { [UInt8(r.code & 0xFF), UInt8(r.code >> 8)] + r.value }
    static func unpack(_ b: [UInt8]) -> Record? {
        b.count >= 2 ? Record(code: UInt16(b[0]) | UInt16(b[1]) << 8, value: Array(b[2...])) : nil
    }

    /// Run records worth carrying: the style references, fonts and the formatting attributes (0x7Fxx) except names.
    static func carried(_ code: UInt16) -> Bool {
        code == 0x0080 || code == 0x0004 || code == 0x0201 || code == 0x0202 || (code >> 8 == 0x7F && code != 0x7FE6)
    }

    /// Records holding a colour index directly, and nested records whose inner record holds
    /// one.
    static let colourCodes: Set<UInt16> = [0x7F07, 0x7F22, 0x7F24, 0x7F45]
    static let nestedColourCodes: Set<UInt16> = [0x7E06, 0x7E0E]
}

extension MainPart {
    /// The text of [range) with its formatting, ready for the clipboard.
    public func textClip(_ range: Range<Int>) -> TextClip {
        let all = textUnits
        let lo = max(0, min(range.lowerBound, all.count)), hi = max(lo, min(range.upperBound, all.count))
        let starts = runStarts
        var units: [UInt16] = [], runs: [TextClip.Run] = [], usedStyles = Set<Int>(), usedChar = Set<Int>()
        var k = 0, lastRun = -1
        var i = lo
        while i < hi {
            let u = all[i]
            // A list marker (U+0001 and its tab) is made again from the formatting when pasted.
            if u == 0x0001 && i + 1 < hi && all[i + 1] == 0x09 { i += 2; continue }
            if u < 0x20 && u != 0x0D && u != 0x09 { i += 1; continue }
            while k + 1 < starts.count && starts[k + 1] <= i { k += 1 }
            if k == lastRun, !runs.isEmpty {
                runs[runs.count - 1].length += 1
            } else {
                var recs: [[UInt8]]?
                if text.runs.indices.contains(k), case .parsed(let body) = text.runs[k].records.runBody {
                    let kept = body.filter { TextClip.carried($0.code) }
                    recs = kept.map(TextClip.pack)
                    if let s = kept.first(where: { $0.code == 0x0080 })?.u32, s != 0xFFFF_FFFF { usedStyles.insert(Int(s)) }
                    let c = Self.charStyleReference(.parsed(kept))
                    if c != 0 { usedChar.insert(c) }
                }
                runs.append(TextClip.Run(length: 1, records: recs))
                lastRun = k
            }
            units.append(u)
            i += 1
        }
        let charStyles = clipStyles(.character, usedChar)
        return TextClip(units: units, runs: runs, fonts: fontListNames, colours: colours ?? [],
                        styles: clipStyles(.paragraph, usedStyles), charStyles: charStyles.isEmpty ? nil : charStyles)
    }

    /// The styles used, with the styles they are based on ("None" of the character table left out).
    func clipStyles(_ t: StyleTable, _ used: Set<Int>) -> [TextClip.Style] {
        let list = styleList(t), slots = styleSlots(t)
        var todo = Array(used), styles: [TextClip.Style] = [], seen = Set<Int>()
        while let s = todo.popLast() {
            guard !seen.contains(s), !(t == .character && s == 0), let st = list.first(where: { $0.slot == s }) else { continue }
            seen.insert(s)
            let recs = slots[s].styleBody.records.filter { $0.code != t.referenceCode && $0.code != 0x7FE6 }
            styles.append(TextClip.Style(slot: s, name: st.name, key: st.key.map(String.init), base: st.base,
                                         records: recs.map(TextClip.pack)))
            if let b = st.base { todo.append(b) }
        }
        return styles.sorted { $0.slot < $1.slot }
    }

    /// Puts the clip's formatting on the text just inserted at `start` (the clip's units are already there).
    /// Fonts and colours are matched by name; a colour this document lacks is added (when its list can be
    /// changed). Paragraph styles are matched by name; ones this document lacks are copied in. Paragraph
    /// formatting follows the paragraph mark: a paragraph that now ends in a pasted mark takes that mark's
    /// paragraph formatting, and pasted text after the last pasted mark takes the formatting of the paragraph it
    /// joined.
    public mutating func applyClipFormatting(_ clip: TextClip, at start: Int) throws {
        // Fonts and colours.
        var fontFor: [Int: Int] = [:]
        for (k, name) in clip.fonts.enumerated() where !name.isEmpty { fontFor[k] = fontIndex(named: name) }
        let mine = documentColours
        var colourFor: [Int: Int] = [:]
        for (k, e) in clip.colours.enumerated() {
            let c = DocColour(entry: e)
            if c.isRemoved { continue }
            if let j = documentColours.firstIndex(where: { !$0.isRemoved && $0.name.caseInsensitiveCompare(c.name) == .orderedSame }) {
                colourFor[k] = j
            } else if !c.isNone, let j = try? addColour(c) {
                colourFor[k] = j
            } else if k < mine.count, !mine[k].isRemoved {
                colourFor[k] = k
            }
        }
        let remap: ([Record]) -> [Record] = { recs in
            recs.compactMap { r in
                switch r.code {
                case 0x0201, 0x0202:
                    guard let v = r.u16 else { return r }
                    return Record(code: r.code, u16: UInt16(clamping: fontFor[Int(v)] ?? Int(v)))
                case let c where TextClip.colourCodes.contains(c):
                    guard let v = r.u16 else { return r }
                    guard let j = colourFor[Int(v)] else { return nil }
                    var out = r
                    out.value[0] = UInt8(j & 0xFF); out.value[1] = UInt8(j >> 8)
                    return out
                case let c where RecordTable.nested.contains(c):
                    guard let inner = r.inner, TextClip.nestedColourCodes.contains(inner.code), let v = inner.u16 else { return r }
                    guard let j = colourFor[Int(v)] else { return nil }
                    var out = r
                    out.value[2] = UInt8(j & 0xFF); out.value[3] = UInt8(j >> 8)
                    return out
                default:
                    return r
                }
            }
        }
        // Styles: same name, else copied in; with no free slot left, Normal.
        let theirs = clip.styles.map { s in
            ImportedStyle(slot: s.slot, name: s.name, key: s.key?.first, base: s.base,
                          records: s.records.compactMap(TextClip.unpack))
        }
        let slotFor = (try? importStyleEntries(.paragraph, theirs, remap: remap).slots)
            ?? importStyleEntries(matchingOnly: theirs)
        // Character styles the same way; one that can't be matched or copied becomes "None".
        let theirChar = (clip.charStyles ?? []).map { s in
            ImportedStyle(slot: s.slot, name: s.name, key: s.key?.first, base: s.base,
                          records: s.records.compactMap(TextClip.unpack))
        }
        var charFor: [Int: Int] = [0: 0]
        if !theirChar.isEmpty {
            var trial = self
            trial.ensureCharacterTable()
            if let m = try? trial.importStyleEntries(.character, theirChar, remap: remap).slots {
                self = trial
                charFor.merge(m) { a, _ in a }
            } else if text.secondStyles != nil {
                charFor.merge(importStyleEntries(.character, matchingOnly: theirChar)) { a, _ in a }
            }
        }

        // The runs.
        var pos = start
        for run in clip.runs {
            defer { pos += run.length }
            guard let packed = run.records else { continue }
            var recs = remap(packed.compactMap(TextClip.unpack))
            if let j = recs.firstIndex(where: { $0.code == 0x0080 }), let s = recs[j].u32, s != 0xFFFF_FFFF {
                recs[j] = Record(code: 0x0080, u32: UInt32(slotFor[Int(s)] ?? 0))
            }
            if let j = recs.firstIndex(where: { $0.code == 0x0004 }) {
                let c = Self.charStyleReference(.parsed([recs[j]]))
                if let here = charFor[c], here != 0 { recs[j] = Record(code: 0x0004, u32: UInt32(here)) }
                else { recs.remove(at: j) }
            }
            try updateRuns(pos..<pos + run.length) { $0 = recs }
        }

        // Paragraph formatting follows the paragraph mark.
        let units = textUnits
        let end = start + clip.units.count
        var tail = start..<end
        if let first = clip.units.firstIndex(of: 0x0D), let last = clip.units.lastIndex(of: 0x0D) {
            var a = start
            while a > 0 && units[a - 1] != 0x0D { a -= 1 }
            if a < start { try takeParagraphFormat(a..<start, from: start + first) }
            tail = start + last + 1..<end
        }
        if !tail.isEmpty, let m = units[end...].firstIndex(of: 0x0D) { try takeParagraphFormat(tail, from: m) }
    }

    /// Gives [range) the paragraph records and style of the run holding text unit `mark`.
    mutating func takeParagraphFormat(_ range: Range<Int>, from mark: Int) throws {
        guard let src = runRecordsBody(at: mark) else { return }
        let isPara = { (r: Record) in r.code == 0x0080 || Self.paragraphCodes.contains(r.code) }
        let style = src.first { $0.code == 0x0080 }
        let para = src.filter { isPara($0) && $0.code != 0x0080 }
        try updateRuns(range) { recs in
            recs.removeAll(where: isPara)
            if let style { recs.insert(style, at: 0) }
            recs += para
        }
    }
}

/// A paragraph style from another document, to be copied in.
struct ImportedStyle {
    var slot: Int
    var name: String
    var key: Character?
    var base: Int?
    var records: [Record]
}

extension MainPart {
    /// Copies styles this document doesn't have by name into free slots of table `t` (bases pointing at the copied
    /// or the same-named style; a shortcut key already used here, by a style of either kind, is dropped), with
    /// their records passed through `remap`. Returns the slot each of `theirs` maps to here, and the names copied.
    /// Throws, changing nothing, when there aren't enough free slots.
    mutating func importStyleEntries(_ t: StyleTable, _ theirs: [ImportedStyle],
                                     remap: ([Record]) -> [Record]) throws -> (slots: [Int: Int], copied: [String]) {
        let mine = styleList(t)
        var slotFor = importStyleEntries(t, matchingOnly: theirs)
        var reserved = Set<Int>()
        let slots = styleSlots(t)
        for st in theirs where slotFor[st.slot] == nil {
            guard let free = slots.indices.dropFirst().first(where: {
                slots[$0].encoded.isEmpty && !reserved.contains($0)
            }) else { throw StyleError.tooMany(t == .paragraph ? text.styles.count : 100) }
            slotFor[st.slot] = free
            reserved.insert(free)
        }
        let usedKeys = Set((mine + styleList(t == .paragraph ? .character : .paragraph)).compactMap(\.key))
        var copied: [String] = []
        let ref = t.referenceCode
        for st in theirs where !mine.contains(where: { $0.name.caseInsensitiveCompare(st.name) == .orderedSame }) {
            guard let slot = slotFor[st.slot] else { continue }
            // Written straight into the reserved slot (bases may point at styles copied later in this loop).
            var recs = remap(st.records.filter { $0.code != ref && $0.code != 0x7FE6 })
            if let b = st.base { recs.insert(Record(code: ref, u32: UInt32(slotFor[b] ?? 0)), at: 0) }
            recs.append(Self.nameRecord(st.name))
            let key = st.key.flatMap { usedKeys.contains($0) ? nil : $0.unicodeScalars.first.map { UInt16(clamping: $0.value) } } ?? 0
            setStyleSlot(t, slot, .style(key: key, slot: UInt16(slot), body: recs))
            copied.append(st.name)
        }
        return (slotFor, copied)
    }

    /// The slots here of the styles with the same names as `theirs` (ignoring case).
    func importStyleEntries(_ t: StyleTable = .paragraph, matchingOnly theirs: [ImportedStyle]) -> [Int: Int] {
        let mine = styleList(t)
        var slotFor: [Int: Int] = [:]
        for st in theirs {
            if let same = mine.first(where: { $0.name.caseInsensitiveCompare(st.name) == .orderedSame }) {
                slotFor[st.slot] = same.slot
            }
        }
        return slotFor
    }
}
