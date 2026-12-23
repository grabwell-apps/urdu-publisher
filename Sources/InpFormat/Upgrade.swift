import Foundation

/// Bringing an InPage 1 or 2 main part (header version below 3) up to InPage 3, as InPage does when it opens one:
/// after this the document edits and saves like any InPage 3 file.
extension MainPart {
    /// Whether the text is in the 8-bit form of InPage 1 and 2 (Lite files are version 20 and always UTF-16).
    public var needsUpgrade: Bool { !isUnicodeText }

    /// The text bytes of an older file, without the byte an empty chunk holds in the older chunk layout.
    var legacyTextBytes: [UInt8] {
        guard case .chain(let zeros) = text.layout else { return text.chunks.flatMap { $0 } }
        return text.chunks.enumerated().flatMap { i, c in zeros.contains(i) && c.count == 1 ? [] : c }
    }

    /// `flatFile`: the file had no container (the 32-byte "This is an InPage Document." form).
    public mutating func upgradeToInPage3(flatFile: Bool = false) {
        guard needsUpgrade else { return }
        // Digits stored in reverse order: files without a container, and those whose header starts 00 00 02 00
        // (the InPage 1 sample is one).
        let reverseDigits = flatFile || head.u32(at: 0) == 0x0002_0000

        // 1. Records whose length changed are read again with the old lengths and widened; names become UTF-16.
        text.styles = text.styles.map { $0.upgradedRecords(head: .style) }
        for i in text.runs.indices { text.runs[i].records = text.runs[i].records.upgradedRecords(head: .run) }
        document.records = document.records.upgradedRecords(head: .none)
        for g in groups.indices {
            for o in groups[g].objects.indices {
                groups[g].objects[o].records = groups[g].objects[o].records.upgradedRecords(head: .none)
            }
        }

        // 2. The text, decoded to UTF-16 chunk by chunk (chunk lengths are free).
        let oldChunks: [[UInt8]] = {
            guard case .chain(let zeros) = text.layout else { return text.chunks }
            return text.chunks.enumerated().map { i, c in zeros.contains(i) && c.count == 1 ? [] : c }
        }()
        let bytes = oldChunks.flatMap { $0 }
        let decoded = LegacyText.decodeMapped(bytes, arabicCodePage: flatFile)
        var units = decoded.units
        let unitAt = decoded.unitAt
        func at(_ b: Int) -> Int { 2 * unitAt[min(max(0, b), bytes.count)] }

        // Run lengths in UTF-16 bytes. Digits take Arabic shapes (U+0660…) in runs whose SubLanguage (0x7F0E) is
        // other than 0 or 2, Urdu ones (U+06F0…) otherwise; then SubLanguage is dropped.
        var pos = 0
        for i in text.runs.indices {
            let n = Int(text.runs[i].textLength)
            let a = unitAt[min(pos, bytes.count)], b = unitAt[min(pos + n, bytes.count)]
            let sub = text.runs[i].records.runBody.first(0x7F0E)?.u16 ?? 0
            if sub != 0 && sub != 2 {
                for k in a..<b where (0x06F0...0x06F9).contains(units[k]) && !decoded.single[k] { units[k] -= 0x06F0 - 0x0660 }
            }
            text.runs[i].textLength = UInt32(2 * (b - a))
            pos += n
        }
        text.runsEnd = 0
        Self.joinHamzaAndYeh(&units)
        if reverseDigits { Self.reverseDigitRuns(&units) }

        var chunks: [[UInt8]] = []
        pos = 0
        for c in oldChunks {
            let a = unitAt[pos], b = unitAt[pos + c.count]
            var out: [UInt8] = []
            out.reserveCapacity(2 * (b - a))
            for u in units[a..<b] { out.append(UInt8(u & 0xFF)); out.append(UInt8(u >> 8)) }
            chunks.append(out)
            pos += c.count
        }
        text.chunks = chunks
        text.layout = .sizesFirst(pad: nil)

        // 3. Stored lines re-measured in UTF-16 bytes, each segment with the kerning carry InPage 3 keeps. InPage
        // itself throws them away and composes every story again; the app does that after this, and the lines are
        // kept here so the composer can learn the fonts' widths from them first.
        func upgrade(_ lists: inout LineLists, from start: inout Int) {
            for i in lists.lines.indices {
                let l = lists.lines[i], n = Int(l.textLength)
                lists.lines[i].textLength = UInt32(at(start + n) - at(start))
                lists.lines[i].body = Self.upgradedLineBody(l.body) { at(start + $0) - at(start) }
                start += n
            }
        }
        pos = 0
        upgrade(&text.documentLists, from: &pos)
        for s in text.stories.indices { upgrade(&text.stories[s].lists, from: &pos) }

        // 4. Styles: 100 slots.
        text.styles += Array(repeating: .empty, count: max(0, 100 - text.styles.count))
        if text.styles[0].encoded.isEmpty {
            // No Normal style: a new document's, which every style and run falls back to (our choice; InPage has
            // no step for this, and the sample has a Normal).
            var s = NewDocumentSettings()
            s.rightToLeft = pageSetup.rightToLeft
            text.styles[0] = NewDocument.styles(s)[0]
        }
        // 5. Fonts: 86-byte entries with UTF-16 names, old names renamed as InPage does.
        if text.fontEntrySize != 0x56 {
            text.fonts = text.fonts.map { Self.upgradedFont($0) }
            text.fontEntrySize = 0x56
        }
        text.header.put32(0x30002, at: 0)

        // 6. Colours: 78-byte entries, from the 46-byte list or (versions below 2) the old colour table.
        if let table = oldColourTable {
            colours = Self.coloursFromOldTable(table)
            oldColourTable = nil
        } else if let c = colours, c.contains(where: { $0.count != DocColour.entrySize }) {
            colours = c.map(Self.upgradedColour)
        }
        head[0] = 100; head[1] = 0
        version = 3

        // 7. Now in UTF-16: characters that were single bytes get Language 1; SubLanguage goes.
        let total = units.count
        _ = try? updateRuns(0..<total) { $0.removeAll { $0.code == 0x7F0E } }
        var k = 0
        while k < total {
            guard decoded.single[k] else { k += 1; continue }
            var e = k
            while e < total && decoded.single[e] { e += 1 }
            _ = try? setRunRecords(k..<e, set: [Record(code: 0x7F08, u16: 1)])
            k = e
        }
    }

    /// Hamza (U+0621) becomes ئ and ے becomes ی before another Arabic letter in the same word (InPage's second
    /// pass; the exact list of letters that don't count is not recorded, so ours is the Arabic letters).
    static func joinHamzaAndYeh(_ u: inout [UInt16]) {
        func isLetter(_ c: UInt16) -> Bool {
            (0x0620...0x064A).contains(c) || (0x066E...0x06D3).contains(c) || (0x06FA...0x06FC).contains(c)
        }
        for i in u.indices.dropLast() where isLetter(u[i + 1]) {
            if u[i] == 0x0621 { u[i] = 0x0626 } else if u[i] == 0x06D2 { u[i] = 0x06CC }
        }
    }

    /// Each run of digits (Urdu, Arabic, and the two signs InPage counts with them) turned end to end.
    static func reverseDigitRuns(_ u: inout [UInt16]) {
        func isDigit(_ c: UInt16) -> Bool {
            (0x06F0...0x06F9).contains(c) || (0x0660...0x0669).contains(c) || c == 0x2027 || c == 0x060B
        }
        var i = 0
        while i < u.count {
            guard isDigit(u[i]) else { i += 1; continue }
            var e = i
            while e < u.count && isDigit(u[e]) { e += 1 }
            u[i..<e].reverse()
            i = e
        }
    }

    /// The old colour table (versions below 2): 24 entries of an 8-bit name (32 bytes) and RGB, up to the first
    /// without a name; CMYK worked out from RGB.
    static func coloursFromOldTable(_ t: [UInt8]) -> [[UInt8]] {
        var out: [[UInt8]] = []
        for k in 0..<(t.count / 36) {
            let e = Array(t[(36 * k)..<(36 * k + 36)])
            guard e[0] != 0 else { break }
            var c = DocColour(name: String(decoding: e.prefix(32).prefix { $0 != 0 }.map { LegacyText.latin($0) }, as: UTF16.self),
                              red: e[32], green: e[33], blue: e[34])
            c.isNone = k == 0 && c.name == "None"
            out.append(c.entry)
        }
        return out
    }

    /// An old line body (16-byte head, then 30-byte segments) with 34-byte segments: edges remeasured, and the
    /// kerning carry InPage 3 keeps at offset 30 set to "none".
    static func upgradedLineBody(_ b: [UInt8], edge: (Int) -> Int) -> [UInt8] {
        guard b.count >= 16 else { return b }
        let n = Int(b.u16(at: 4))
        guard b.count == 16 + 30 * n else { return b }
        var out = Array(b[0..<16])
        for k in 0..<n {
            var s = Array(b[(16 + 30 * k)..<(16 + 30 * k + 30)])
            s.put16(UInt16(clamping: edge(Int(s.u16(at: 4)))), at: 4)
            s.put16(UInt16(clamping: edge(Int(s.u16(at: 6)))), at: 6)
            out += s + [0x01, 0x00, 0x00, 0xC0]
        }
        return out
    }

    /// A 54-byte (8-bit name in 32 bytes, kept data at 32–35) or 33-byte font entry as 86 bytes, with the name in
    /// UTF-16 and renamed as InPage renames older fonts. A name starting with 0 is an empty slot and stays empty.
    static func upgradedFont(_ e: [UInt8]) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: 0x56)
        var name = String(decoding: e.prefix(32).prefix { $0 != 0 }.map { LegacyText.latin($0) }, as: UTF16.self)
        if let new = fontRenames[name.lowercased()] { name = new }
        for (k, u) in name.utf16.prefix(31).enumerated() { out.put16(u, at: 2 * k) }
        if e.count >= 36 { for i in 0..<4 { out[64 + i] = e[32 + i] } } else { out[64] = 0x5F; out[66] = 0x01 }
        return out
    }

    /// InPage's renames of older font names (whole names, any case). Kept as InPage lists them, including names
    /// our Macs won't have: the font mapper picks a stand-in. Fonts InPage draws with its own engine (lower
    /// case): the names its font list offers (strings 30060–30067) and every name in its table of old and new
    /// font names. They are never "missing" on a Mac.
    public static let inPageOwnFonts: Set<String> = {
        let offered = ["InPage Nastaliq", "InPage Character", "1 MUHAMMADI QURANIC", "Aasaar", "Aasaar Bold",
                       "Trad Arabic", "Masjid", "Mahal"]
        return Set(offered.map { $0.lowercased() } + fontRenames.keys + fontRenames.values.map { $0.lowercased() })
    }()

    static let fontRenames: [String: String] = {
        let pairs: [(String, String)] = [
            ("Aasaar", "Aasar Unicode"), ("Aasaar Bold", "Aasar Unicode"), ("Aasaar Contour", "Aasar Unicode"),
            ("Aasaar Persian", "Aasar Unicode"), ("Akram Italic", "Akram Unicode"),
            ("Akram Italic Shadow", "Akram Unicode"), ("Aswad", "Javed"), ("Aswad Old", "Javed"),
            ("Batool Bold", "Batool Unicode"), ("Burhani", "Ahmed"), ("Buridah", "Abbas"), ("Diwani", "Mohsin"),
            ("Farsi", "Fazal"), ("Firoz", "Kaneez"), ("Ghalib", "Asad"), ("Haidar", "Asad"),
            ("Jaben", "Aseer Unicode"), ("Jaben Italic", "Aseer Unicode"), ("Jaben Narrow", "Aseer Unicode"),
            ("Kurdish", "Ahmed"), ("Mahal", "Javed"), ("Mahal Italic", "Javed"), ("Manzor", "Shamsheer unicode"),
            ("Zohra", "Zoya"), ("Makka Contour", "Akram Unicode"), ("Masjid", "Javed"), ("Naskh", "Nihal"),
            ("Rouqa", "Zafar"), ("Shifa Italic", "Akram Unicode"), ("Sulus", "Abbas"), ("Talat Narrow", "Aadil"),
            ("Talat", "Aadil"), ("Trad Arabic", "Trad Arabic Bold Unicode"), ("Xebec", "Kumail"),
            ("Akram", "Akram Unicode"), ("Akram Outline", "Akram Unicode"), ("Aseer", "Aseer Unicode"),
            ("Batool", "Batool Unicode"), ("Bombay Black", "Bombay Black Unicode"), ("Dubai", "Dubai Unicode"),
            ("Ebham", "Kumail"), ("Ebham Italic", "Kumail"), ("Ebham Outline", "Kumail"), ("Electron", "Parvez"),
            ("Electron Contour", "Parvez"), ("Firoz Bold", "Asad"), ("Ibteda", "Parvez"),
            ("Ibteda Outline", "Parvez"), ("Iqram", "Rehan"), ("Iqram Italic", "Rehan"), ("Iqram Outline", "Rehan"),
            ("Jameel", "Jameel Unicode"), ("kafeel", "Hader"), ("Kalam", "Aadil"), ("Kalam Italic", "Aadil"),
            ("Kalam Narrow", "Aadil"), ("Kalam Outline", "Aadil"), ("Labeb", "Basheer"),
            ("Labeb Italic", "Basheer"), ("Labeb Outline", "Basheer"), ("Lakht", "Basheer"),
            ("Lakht Italic", "Basheer"), ("Lakht Outline", "Basheer"), ("Riyaz", "Haider"),
            ("Sadaf", "Sadaf Unicode"), ("Shamsheer", "Shamsheer Unicode"),
            ("Trad Arabic Bold", "Trad Arabic Bold Unicode"),
        ]
        var d: [String: String] = [:]
        for (a, b) in pairs where d[a.lowercased()] == nil { d[a.lowercased()] = b }   // the first match wins
        return d
    }()

    /// A 46-byte colour entry (8-bit name in 32 bytes) as 78 bytes: mode, kept bytes, RGB, None flag and CMYK carry
    /// over; the name becomes UTF-16.
    static func upgradedColour(_ e: [UInt8]) -> [UInt8] {
        guard e.count == 0x2E else { return e }
        var c = DocColour()
        c.mode = Int(e.u16(at: 0))
        c.kept = Array(e[2..<6])
        c.name = String(e[6..<38].prefix { $0 != 0 }.map { Character(Unicode.Scalar(LegacyText.latin($0))!) })
        c.red = e[38]; c.green = e[39]; c.blue = e[40]; c.isNone = e[41] == 0xFF
        c.black = e[42]; c.yellow = e[43]; c.magenta = e[44]; c.cyan = e[45]
        return c.entry
    }

}

extension RecordList {
    /// Value lengths that differ in files before InPage 3 (header version below 3).
    static let oldValueBytes: [UInt16: Int] = [
        0x7F93: 10,     // a tab stop: position (4), alignment (2), four 1-byte fields (seen); 16 bytes since
    ]

    enum Head { case none, run, style }

    /// This list read with the older record lengths, each record widened to its InPage 3 length. A list that
    /// can't be read that way stays as it is.
    func upgradedRecords(head: Head) -> RecordList {
        let b = encoded
        var start = 0
        switch head {
        case .run: if b.count >= 6, b.u16(at: 0) == 1 { start = 6 }
        case .style: if styleHead != nil { start = 12 }
        case .none: break
        }
        var q = start, recs: [Record] = []
        while q < b.count {
            guard let len = RecordList.recordLength(b, q, end: b.count, old: true), q + len <= b.count else { return self }
            var r = Record(code: b.u16(at: q), value: Array(b[(q + 2)..<(q + len)]))
            if r.code == 0x7F93, r.value.count == 10 {
                // Position and alignment stay; the four 1-byte fields become 2-byte ones (sign-extended) at 6–13;
                // bytes 14–15 are 0.
                var v = Array(r.value[0..<6])
                for k in 6..<10 { let x = Int16(Int8(bitPattern: r.value[k])); v += [UInt8(UInt16(bitPattern: x) & 0xFF), UInt8(UInt16(bitPattern: x) >> 8)] }
                r.value = v + [0, 0]
            }
            if r.code == 0x7FE6 || r.code == 0x0500, let p = r.payload {
                // Names (style names, picture names) from 8-bit to UTF-16.
                var w: [UInt8] = []
                for c in p { let u = LegacyText.latin(c); w.append(UInt8(u & 0xFF)); w.append(UInt8(u >> 8)) }
                var v: [UInt8] = [0, 0, 0, 0]
                v.put32(UInt32(w.count), at: 0)
                r.value = v + w
            }
            recs.append(r)
            q += len
        }
        switch head {
        case .run where start == 6: return .run(body: recs)
        case .style where start == 12:
            let h = styleHead!
            return .style(key: h.key, slot: h.slot, body: recs)
        default: return .parsed(recs)
        }
    }
}
