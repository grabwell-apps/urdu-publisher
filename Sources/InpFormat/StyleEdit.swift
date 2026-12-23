import Foundation

/// One style sheet (paragraph or character) as the app shows it.
public struct StyleInfo: Equatable, Identifiable {
    public var slot: Int
    public var name: String
    /// The Ctrl+Shift shortcut letter or digit (nil = none).
    public var key: Character?
    /// The slot it is based on (nil = none; paragraph style 0 and character style 0, "None", set every value
    /// themselves).
    public var base: Int?
    public var id: Int { slot }

    public init(slot: Int, name: String, key: Character?, base: Int?) {
        self.slot = slot; self.name = name; self.key = key; self.base = base
    }
}

/// The two style tables of the text section. Paragraph styles are named by a run's record 0x0080 and based on
/// another through their own 0x0080; character styles (from text version 0x30003) are named by a run's record
/// 0x0004 and based on another through their own 0x0004.
public enum StyleTable: Equatable {
    case paragraph, character
    /// The record holding the style a run refers to, and, inside a style, the style it is based on.
    public var referenceCode: UInt16 { self == .paragraph ? 0x0080 : 0x0004 }
}

/// Why a style change was refused. The texts follow InPage's own messages (interface strings 7401, 7435,
/// 8037–8040).
public enum StyleError: Error, Equatable, CustomStringConvertible {
    case tooMany(Int)
    case basedOnItself
    case basedOnDescendant
    case nameUsed(String)
    case emptyName
    case keyUsed(Character, String)
    case inUse(String)
    case isBase(String, of: String)
    case normalStyle
    case noneStyle

    public var description: String {
        switch self {
        case .tooMany(let n): return String(localized: "Cannot define more than \(n) style sheets in a document.")
        case .basedOnItself: return String(localized: "A style sheet cannot be based on itself.")
        case .basedOnDescendant: return String(localized: "A style sheet cannot be based on one of the styles based on it.")
        case .nameUsed(let n): return String(localized: "The style sheet name \(n) has already been used.")
        case .emptyName: return String(localized: "A style sheet needs a name.")
        case .keyUsed(let k, let s): return String(localized: "The shortcut Control+Shift+\(String(k)) is already used by style sheet \(s).")
        case .inUse(let n): return String(localized: "Style sheet \(n) cannot be removed as it is being used in the document.")
        case .isBase(let n, let child): return String(localized: "Style sheet \(n) cannot be removed as \(child) is based on it.")
        case .normalStyle: return String(localized: "The first style sheet holds every default value and cannot be removed.")
        case .noneStyle: return String(localized: "The character style sheet None stands for no character style and cannot be removed.")
        }
    }
}

extension MainPart {
    /// Character and paragraph records that formatting commands set (codes the style dialogs and Format menu write).
    public static let characterCodes: Set<UInt16> = Set(0x7F00...0x7F10).union([0x0201, 0x0202])
    public static let paragraphCodes: Set<UInt16> = Set(0x7F80...0x7F9F)

    /// The text version from which files can hold character styles; our writer uses it when a document gets its
    /// first one.
    public static let characterStylesVersion: UInt32 = 0x30004

    /// The slots of a style table (empty for a character table the document doesn't have).
    public func styleSlots(_ t: StyleTable) -> [RecordList] {
        t == .paragraph ? text.styles : (text.secondStyles ?? [])
    }

    mutating func setStyleSlot(_ t: StyleTable, _ i: Int, _ v: RecordList) {
        if t == .paragraph { text.styles[i] = v } else { text.secondStyles![i] = v }
    }

    /// The paragraph style sheets in slot order (empty slots left out).
    public var styleList: [StyleInfo] { styleList(.paragraph) }

    /// The character style sheets in slot order, "None" first (empty when the document has no character table).
    public var charStyleList: [StyleInfo] { styleList(.character) }

    public func styleList(_ t: StyleTable) -> [StyleInfo] {
        styleSlots(t).enumerated().compactMap { i, s in
            guard !s.encoded.isEmpty else { return nil }
            let body = s.styleBody
            let name = body.first(0x7FE6)?.payload.map(Self.decodeName) ?? ""
            let k = s.styleHead?.key ?? 0
            let key = k == 0 ? nil : UnicodeScalar(k).map(Character.init)
            let base = body.first(t.referenceCode)?.u32.flatMap { $0 == 0xFFFF_FFFF || Int($0) == i ? nil : Int($0) }
            let fallback = t == .character && i == 0 ? String(localized: "None") : "Style \(i)"
            return StyleInfo(slot: i, name: name.isEmpty ? fallback : name, key: key, base: t == .character && i == 0 ? nil : base)
        }
    }

    /// The character styles as InPage's dialog lists them: "None" first, each style followed by those based on
    /// it (in slot order), with their depth in that tree.
    public var charStyleTree: [(style: StyleInfo, depth: Int)] {
        let list = charStyleList
        var out: [(StyleInfo, Int)] = [], seen = Set<Int>()
        func add(_ st: StyleInfo, _ depth: Int) {
            guard !seen.contains(st.slot) else { return }
            seen.insert(st.slot); out.append((st, depth))
            for child in list where child.base == st.slot { add(child, depth + 1) }
        }
        for st in list where st.base == nil || !list.contains(where: { $0.slot == st.base }) { add(st, 0) }
        for st in list where !seen.contains(st.slot) { add(st, 0) }
        return out
    }

    static func decodeName(_ p: [UInt8]) -> String {
        let units = stride(from: 0, to: p.count - 1, by: 2).map { p.u16(at: $0) }
        return String(decoding: units.prefix { $0 != 0 }, as: UTF16.self)
    }

    /// The 0x7FE6 value for a name: its byte length, then UTF-16 and a closing 0 (seen in every named style).
    static func nameRecord(_ name: String) -> Record {
        var bytes: [UInt8] = []
        for u in name.utf16 { bytes.append(UInt8(u & 0xFF)); bytes.append(UInt8(u >> 8)) }
        bytes += [0, 0]
        return Record(code: 0x7FE6, value: (0..<4).map { UInt8((bytes.count >> (8 * $0)) & 0xFF) } + bytes)
    }

    /// The character style a run's records name (record 0x0004, slot in its low 2 bytes; 0 = "None").
    public static func charStyleReference(_ recs: RecordList) -> Int {
        Int((recs.first(0x0004)?.u32 ?? 0) & 0xFFFF)
    }

    /// How many runs use each paragraph style.
    public var styleUsage: [Int: Int] { styleUsage(.paragraph) }
    /// How many runs use each character style (runs naming "None" are not counted).
    public var charStyleUsage: [Int: Int] { styleUsage(.character) }

    public func styleUsage(_ t: StyleTable) -> [Int: Int] {
        var out: [Int: Int] = [:]
        for run in text.runs {
            if t == .paragraph {
                if let v = run.records.first(0x0080)?.u32, v != 0xFFFF_FFFF { out[Int(v), default: 0] += 1 }
            } else {
                let v = Self.charStyleReference(run.records)
                if v != 0 { out[v, default: 0] += 1 }
            }
        }
        return out
    }

    /// Every paragraph style based on `slot`, directly or through others.
    public func styleDescendants(_ slot: Int) -> Set<Int> { styleDescendants(.paragraph, slot) }
    public func charStyleDescendants(_ slot: Int) -> Set<Int> { styleDescendants(.character, slot) }

    public func styleDescendants(_ t: StyleTable, _ slot: Int) -> Set<Int> {
        let list = styleList(t)
        var out = Set<Int>(), frontier = [slot]
        while let s = frontier.popLast() {
            for st in list where st.base == s && !out.contains(st.slot) && st.slot != slot {
                out.insert(st.slot); frontier.append(st.slot)
            }
        }
        return out
    }

    /// The first empty slot after slot 0.
    public var freeStyleSlot: Int? { freeStyleSlot(.paragraph) }

    public func freeStyleSlot(_ t: StyleTable) -> Int? {
        let slots = t == .character && text.secondStyles == nil ? Self.emptyCharacterTable : styleSlots(t)
        return slots.indices.dropFirst().first { slots[$0].encoded.isEmpty }
    }

    /// The values of InPage's built-in character style "None" (slot 0), which new character styles start from: 12 pt
    /// (24000 in 1/2000 pt), normal width and weight, colour 2 (black), spacing 0 as a per-mille, shade 1000, the
    /// rest 0. The fonts, which InPage takes from a built-in typeface name, come from the paragraph style Normal
    /// here.
    public func noneCharStyleRecords() -> [Record] {
        var out: [Record] = [
            Record(code: 0x7F00, u32: 24000), Record(code: 0x7F01, u16: 1000), Record(code: 0x7F02, u16: 400),
            Record(code: 0x7F03, u16: 0), Record(code: 0x7F04, u16: 0), Record(code: 0x7F05, u32: 0),
            Record(code: 0x7F06, u32: 0x3FFF_0000), Record(code: 0x7F07, u16: 2), Record(code: 0x7F08, u16: 0),
            Record(code: 0x7F09, u16: 0), Record(code: 0x7F0A, u16: 0), Record(code: 0x7F0B, u16: 1000),
        ] + (0x7F0C...0x7F10).map { Record(code: UInt16($0), u16: 0) }
        let normal = text.styles.first?.styleBody.records ?? []
        for code: UInt16 in [0x0201, 0x0202] { if let r = normal.first(where: { $0.code == code }) { out.append(r) } }
        return out
    }

    static let emptyCharacterTable = [RecordList](repeating: .empty, count: 100)

    /// Gives the document a character style table holding only "None", when it has none yet, and raises the text
    /// version to one that stores the table.
    public mutating func ensureCharacterTable() {
        guard text.secondStyles == nil else { return }
        var table = Self.emptyCharacterTable
        table[0] = .style(key: 0, slot: 0, body: noneCharStyleRecords() + [Self.nameRecord(String(localized: "None"))])
        text.secondStyles = table
        if text.version < Self.characterStylesVersion { text.header.put32(Self.characterStylesVersion, at: 0) }
    }

    /// Creates (slot nil) or changes a paragraph style: name, shortcut key, base, and records to set or remove.
    /// Returns its slot.
    @discardableResult
    public mutating func setStyle(slot: Int?, name: String, key: Character?, base: Int?, set: [Record] = [],
                                  remove: Set<UInt16> = []) throws -> Int {
        try setStyle(.paragraph, slot: slot, name: name, key: key, base: base, set: set, remove: remove)
    }

    /// Creates (slot nil) or changes a character style. A new one takes every value it doesn't set from its base.
    @discardableResult
    public mutating func setCharStyle(slot: Int?, name: String, key: Character?, base: Int?, set: [Record] = [],
                                      remove: Set<UInt16> = []) throws -> Int {
        try setStyle(.character, slot: slot, name: name, key: key, base: base, set: set, remove: remove)
    }

    @discardableResult
    public mutating func setStyle(_ t: StyleTable, slot: Int?, name: String, key: Character?, base: Int?,
                                  set: [Record] = [], remove: Set<UInt16> = []) throws -> Int {
        let name = name.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { throw StyleError.emptyName }
        let list = styleList(t)
        guard let i = slot ?? freeStyleSlot(t) else { throw StyleError.tooMany(t == .paragraph ? text.styles.count : 100) }
        // Every style but the first is based on one; without a base it would start from all zeros.
        let base = i == 0 ? nil : (base ?? 0)
        if list.contains(where: { $0.slot != i && $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
            throw StyleError.nameUsed(name)
        }
        let key = key.map { Character($0.uppercased()) }
        // A key is refused when any style sheet of either kind has it: InPage looks paragraph styles up first, so
        // a character style sharing a paragraph style's key could never be reached by it.
        if let key {
            if let other = list.first(where: { $0.slot != i && $0.key == key }) { throw StyleError.keyUsed(key, other.name) }
            if let other = styleList(t == .paragraph ? .character : .paragraph).first(where: { $0.key == key }) {
                throw StyleError.keyUsed(key, other.name)
            }
        }
        if let base {
            if base == i { throw StyleError.basedOnItself }
            if styleDescendants(t, i).contains(base) { throw StyleError.basedOnDescendant }
        }
        if t == .character { ensureCharacterTable() }
        let slots = styleSlots(t)
        // A new style holds only the values set for it; the rest come from its base. (InPage copies "None"'s values
        // into a new character style, which looks the same while it is based on "None"; our decision.)
        var recs = slots[i].encoded.isEmpty ? [] : slots[i].styleBody.records
        // Base first, name last (the order seen in every style).
        recs.removeAll { $0.code == t.referenceCode || $0.code == 0x7FE6 }
        let setCodes = Set(set.map(\.code))
        recs.removeAll { remove.contains($0.code) && !setCodes.contains($0.code) }
        // Tab stops (0x7F93) come as a set: the new ones replace all the style's own. Rule records (0x7F9A, 0x7F9B)
        // are told apart by the record inside them.
        if setCodes.contains(0x7F93) { recs.removeAll { $0.code == 0x7F93 } }
        for r in set {
            if r.code == 0x7F93 { recs.append(r); continue }
            let nested = r.code == 0x7F9A || r.code == 0x7F9B
            if let j = recs.firstIndex(where: { $0.code == r.code && (!nested || $0.inner?.code == r.inner?.code) }) {
                recs[j] = r
            } else { recs.append(r) }
        }
        if let base { recs.insert(Record(code: t.referenceCode, u32: UInt32(base)), at: 0) }
        recs.append(Self.nameRecord(name))
        let k = key.flatMap { $0.unicodeScalars.first.map { UInt16(clamping: $0.value) } } ?? 0
        setStyleSlot(t, i, .style(key: k, slot: UInt16(i), body: recs))
        return i
    }

    /// Sets a document typography setting (group 0x02, 2 bytes). InPage keeps them as records of the first style
    /// ("Normal"; seen in every InPage 3 sample), placed in code order.
    public mutating func setTypographySetting(_ code: UInt16, to value: UInt16) throws {
        guard let first = text.styles.first, let head = first.styleHead else { throw InpError.unsupported("typography settings without a first style") }
        var recs = first.styleBody.records
        let r = Record(code: code, u16: value)
        if let i = recs.firstIndex(where: { $0.code == code }) { recs[i] = r }
        else { recs.insert(r, at: recs.firstIndex { $0.code > code && $0.code != 0x7FE6 } ?? recs.firstIndex { $0.code == 0x7FE6 } ?? recs.count) }
        text.styles[0] = .style(key: head.key, slot: head.slot, body: recs)
    }

    /// Empties a paragraph style's slot. Style 0, styles in use and styles others are based on are kept.
    public mutating func removeStyle(_ slot: Int) throws { try removeStyle(.paragraph, slot) }
    /// Empties a character style's slot. "None", styles in use and styles others are based on are kept; the other
    /// slots keep their numbers.
    public mutating func removeCharStyle(_ slot: Int) throws { try removeStyle(.character, slot) }

    public mutating func removeStyle(_ t: StyleTable, _ slot: Int) throws {
        guard slot != 0 else { throw t == .paragraph ? StyleError.normalStyle : StyleError.noneStyle }
        let list = styleList(t)
        guard let st = list.first(where: { $0.slot == slot }) else { return }
        if styleUsage(t)[slot, default: 0] > 0 { throw StyleError.inUse(st.name) }
        if let child = list.first(where: { $0.base == slot }) { throw StyleError.isBase(st.name, of: child.name) }
        setStyleSlot(t, slot, .empty)
    }

    /// Copies the paragraph styles of another document whose names this one doesn't have. Fonts are matched by
    /// name (and added when missing), colours by name, bases to the copied or existing style of the same name. A
    /// shortcut key already used here is dropped. Returns the names copied.
    public mutating func importStyles(from other: MainPart) throws -> [String] {
        try importStyles(.paragraph, from: other)
    }

    /// The same for character styles ("None" is never copied; one named like a style here maps to it).
    public mutating func importCharStyles(from other: MainPart) throws -> [String] {
        try importStyles(.character, from: other)
    }

    public mutating func importStyles(_ t: StyleTable, from other: MainPart) throws -> [String] {
        let otherFonts = other.fontListNames
        let myColours = colourList.map(\.name), otherColours = other.colourList.map(\.name)
        let theirs = other.styleList(t).filter { t == .paragraph || $0.slot != 0 }.map { st in
            ImportedStyle(slot: st.slot, name: st.name, key: st.key, base: st.base,
                          records: other.styleSlots(t)[st.slot].styleBody.records)
        }
        if t == .character && !theirs.isEmpty { ensureCharacterTable() }
        // Fonts of the styles to be copied, matched by name (added when missing).
        let mine = styleList(t)
        var fonts: [Int: Int] = [:]
        for st in theirs where !mine.contains(where: { $0.name.caseInsensitiveCompare(st.name) == .orderedSame }) {
            for r in st.records where r.code == 0x0201 || r.code == 0x0202 {
                let k = Int(r.u16 ?? 0)
                if fonts[k] == nil { fonts[k] = otherFonts.indices.contains(k) ? fontIndex(named: otherFonts[k]) : k }
            }
        }
        return try importStyleEntries(t, theirs) { recs in
            recs.compactMap { r in
                switch r.code {
                case 0x0201, 0x0202:
                    let k = Int(r.u16 ?? 0)
                    return Record(code: r.code, u16: UInt16(clamping: fonts[k] ?? k))
                case 0x7F07:
                    let k = Int(r.u16 ?? 0)
                    if otherColours.indices.contains(k), let mineIdx = myColours.firstIndex(of: otherColours[k]) {
                        return Record(code: r.code, u16: UInt16(clamping: mineIdx))
                    }
                    return myColours.indices.contains(k) ? r : nil
                default:
                    return r
                }
            }
        }.copied
    }
}
