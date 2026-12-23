import Foundation

/// One entry of the document's colour list: 78 bytes. Bytes 0–1 the mode (0 RGB, 1 CMYK), 2–5 kept as read, 6–69
/// the name (32 UTF-16 units), 70–72 red, green, blue, 73 0xFF for "None", 74–77 black, yellow, magenta, cyan
/// (0–255 each). A removed colour keeps its slot with an empty name.
public struct DocColour: Equatable {
    public static let entrySize = 78
    public var mode = 0
    public var name = ""
    public var red: UInt8 = 255, green: UInt8 = 255, blue: UInt8 = 255
    public var cyan: UInt8 = 0, magenta: UInt8 = 0, yellow: UInt8 = 0, black: UInt8 = 0
    public var isNone = false
    var kept: [UInt8] = [0, 0, 0, 0]

    public init(name: String = "", mode: Int = 0, red: UInt8 = 255, green: UInt8 = 255, blue: UInt8 = 255) {
        self.name = name; self.mode = mode; self.red = red; self.green = green; self.blue = blue
        setCMYKFromRGB()
    }

    public init(entry e: [UInt8]) {
        guard e.count >= DocColour.entrySize else { return }
        mode = Int(e.u16(at: 0))
        kept = Array(e[2..<6])
        let units = stride(from: 6, to: 70, by: 2).map { e.u16(at: $0) }
        name = String(decoding: units.prefix { $0 != 0 }, as: UTF16.self)
        red = e[70]; green = e[71]; blue = e[72]; isNone = e[73] == 0xFF
        black = e[74]; yellow = e[75]; magenta = e[76]; cyan = e[77]
    }

    public var entry: [UInt8] {
        var e = [UInt8](repeating: 0, count: DocColour.entrySize)
        e.put16(UInt16(clamping: mode), at: 0)
        for (i, b) in kept.prefix(4).enumerated() { e[2 + i] = b }
        for (k, u) in name.utf16.prefix(31).enumerated() { e.put16(u, at: 6 + 2 * k) }
        e[70] = red; e[71] = green; e[72] = blue; e[73] = isNone ? 0xFF : 0
        e[74] = black; e[75] = yellow; e[76] = magenta; e[77] = cyan
        return e
    }

    public var isRemoved: Bool { name.isEmpty }

    /// CMYK worked out from RGB with full black replacement (the stored basic colours fit it: red 0, 255, 255, 0;
    /// gray K 128). Our own conversion; InPage's own is not recorded.
    public mutating func setCMYKFromRGB() {
        let r = Double(red) / 255, g = Double(green) / 255, b = Double(blue) / 255
        let k = 1 - max(r, g, b)
        func part(_ v: Double) -> UInt8 { k >= 1 ? 0 : UInt8(((1 - v - k) / (1 - k) * 255).rounded()) }
        cyan = part(r); magenta = part(g); yellow = part(b); black = UInt8((k * 255).rounded())
    }

    /// RGB from CMYK, the inverse of `setCMYKFromRGB`.
    public mutating func setRGBFromCMYK() {
        let k = Double(black) / 255
        func part(_ v: UInt8) -> UInt8 { UInt8((255 * (1 - Double(v) / 255) * (1 - k)).rounded()) }
        red = part(cyan); green = part(magenta); blue = part(yellow)
    }
}

public enum ColourError: Error, Equatable {
    /// InPage's limit: 256 slots, removed ones included.
    case limit
    case nameEmpty
    case nameUsed(String)
    /// None, White and Black can't be changed or removed.
    case fixed(String)
    case inUse(String)
    /// The file's colour list isn't in the 78-byte form (InPage 1 and 2 files).
    case unsupported
}

extension MainPart {
    public static let colourLimit = 256
    public static let colourNameLimit = 24
    /// None, White and Black (slots 0–2) can't be modified or removed.
    public static let fixedColours = 3

    /// The colour list as entries (empty for files without a 78-byte list).
    public var documentColours: [DocColour] {
        (colours ?? []).map(DocColour.init(entry:))
    }

    var canEditColours: Bool { (colours ?? []).allSatisfy { $0.count == DocColour.entrySize } && colours != nil }

    /// The colour slots something in the document refers to: character colour and the other colour records of text
    /// runs and style sheets (0x7F07, 0x7F22, 0x7F24, 0x7F45), the line inside rules and inline objects
    /// (0x7E06, 0x7E0E inside 0x7F9A, 0x7F9B, 0x7F40), and the colours of every object on every page, master page
    /// and the pasteboard (0x7E06, 0x7E0E). Lists kept as raw bytes are searched byte by byte, which can only
    /// find too much.
    public func colourUsage() -> Set<Int> {
        let textCodes: Set<UInt16> = [0x7F07, 0x7F22, 0x7F24, 0x7F45]
        let lineCodes: Set<UInt16> = [0x7E06, 0x7E0E]
        var used = Set<Int>()
        func scan(_ list: RecordList, codes: Set<UInt16>) {
            switch list {
            case .parsed(let recs):
                for r in recs {
                    if codes.contains(r.code), let v = r.u16 { used.insert(Int(v)) }
                    if let inner = r.inner, lineCodes.contains(inner.code), let v = inner.u16 { used.insert(Int(v)) }
                }
            case .raw(let b):
                let all = codes.union(lineCodes)
                var i = 0
                while i + 3 < b.count {
                    if all.contains(b.u16(at: i)) { used.insert(Int(b.u16(at: i + 2))) }
                    i += 1
                }
            }
        }
        for run in text.runs { scan(run.records, codes: textCodes) }
        for s in text.styles { scan(s.styleBody, codes: textCodes) }
        for s in text.secondStyles ?? [] { scan(s.styleBody, codes: textCodes) }
        scan(document.records, codes: textCodes.union(lineCodes))
        if let x = extraObject { scan(x.records, codes: textCodes.union(lineCodes)) }
        for g in groups { for o in g.objects { scan(o.records, codes: lineCodes.union(textCodes)) } }
        return used
    }

    /// Adds a colour at the end of the list and returns its slot. The name must be new (ignoring case, removed
    /// colours aside), not blank, and is cut to 24 characters.
    @discardableResult
    public mutating func addColour(_ c: DocColour) throws -> Int {
        guard canEditColours else { throw ColourError.unsupported }
        let list = documentColours
        guard list.count < Self.colourLimit else { throw ColourError.limit }
        var c = c
        c.name = String(c.name.prefix(Self.colourNameLimit))
        guard !c.name.trimmingCharacters(in: .whitespaces).isEmpty else { throw ColourError.nameEmpty }
        if list.contains(where: { !$0.isRemoved && $0.name.caseInsensitiveCompare(c.name) == .orderedSame }) {
            throw ColourError.nameUsed(c.name)
        }
        c.isNone = false
        colours!.append(c.entry)
        return colours!.count - 1
    }

    /// Changes a colour's mode and values; its name stays (InPage has no renaming).
    public mutating func modifyColour(_ i: Int, to c: DocColour) throws {
        guard canEditColours else { throw ColourError.unsupported }
        let list = documentColours
        guard list.indices.contains(i), !list[i].isRemoved else { return }
        guard i >= Self.fixedColours else { throw ColourError.fixed(list[i].name) }
        var n = c
        n.name = list[i].name; n.isNone = false; n.kept = list[i].kept
        colours![i] = n.entry
    }

    /// Removes an unused colour: its name is emptied and its slot kept, so no reference moves (InPage does the same).
    public mutating func removeColour(_ i: Int) throws {
        guard canEditColours else { throw ColourError.unsupported }
        let list = documentColours
        guard list.indices.contains(i), !list[i].isRemoved else { return }
        guard i >= Self.fixedColours else { throw ColourError.fixed(list[i].name) }
        guard !colourUsage().contains(i) else { throw ColourError.inUse(list[i].name) }
        var c = list[i]
        c.name = ""
        colours![i] = c.entry
    }

    /// Copies the colours of another document whose names this one lacks (ignoring case), up to the limit.
    /// Returns the names added.
    public mutating func importColours(from other: MainPart) throws -> [String] {
        guard canEditColours else { throw ColourError.unsupported }
        var added: [String] = []
        for c in other.documentColours where !c.isRemoved && !c.isNone {
            if documentColours.count >= Self.colourLimit { break }
            if (try? addColour(c)) != nil { added.append(c.name) }
        }
        return added
    }
}
