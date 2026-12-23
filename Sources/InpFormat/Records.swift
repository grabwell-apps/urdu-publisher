import Foundation

/// One formatting record: a 2-byte code (high byte = group, low byte = index) and its value bytes.
public struct Record: Equatable, Hashable {
    public var code: UInt16
    public var value: [UInt8]

    public init(code: UInt16, value: [UInt8]) {
        self.code = code
        self.value = value
    }

    public init(code: UInt16, u16 v: UInt16) { self.init(code: code, value: [UInt8(v & 0xFF), UInt8(v >> 8)]) }
    public init(code: UInt16, u32 v: UInt32) {
        self.init(code: code, value: (0..<4).map { UInt8((v >> UInt32(8 * $0)) & 0xFF) })
    }

    public var name: String? { RecordTable.names[code] }
    public var u16: UInt16? { value.count >= 2 ? value.u16(at: 0) : nil }
    public var u32: UInt32? { value.count >= 4 ? value.u32(at: 0) : nil }
    public var i32: Int32? { value.count >= 4 ? value.i32(at: 0) : nil }
    /// For nested records (0x7F40, 0x7F9A, 0x7F9B): the record the value holds.
    public var inner: Record? {
        guard RecordTable.nested.contains(code), value.count >= 2 else { return nil }
        return Record(code: value.u16(at: 0), value: Array(value[2...]))
    }
    /// For length-prefixed records: the bytes after the 4-byte length.
    public var payload: [UInt8]? {
        guard RecordTable.lengthPrefixed.contains(code), value.count >= 4 else { return nil }
        return Array(value[4...])
    }
}

/// A run of formatting records. Runs that contain a code of unknown length are kept as raw bytes, so they can be
/// written back unchanged (record 0x0085 in InPage 3 files).
public enum RecordList: Equatable {
    case parsed([Record])
    case raw([UInt8])

    public static let empty = RecordList.parsed([])

    public var records: [Record] {
        if case .parsed(let r) = self { return r }
        return []
    }

    public var isRaw: Bool { if case .raw = self { return true } else { return false } }

    public func first(_ code: UInt16) -> Record? { records.first { $0.code == code } }
    public func contains(_ code: UInt16) -> Bool { records.contains { $0.code == code } }

    var encoded: [UInt8] {
        switch self {
        case .raw(let b): return b
        case .parsed(let recs):
            var w = ByteWriter()
            for r in recs { w.u16(r.code); w.raw(r.value) }
            return w.bytes
        }
    }

    /// Total length of the record starting at `q` (code + value), or nil if its length isn't known.
    static func recordLength(_ b: [UInt8], _ q: Int, end: Int, old: Bool = false) -> Int? {
        guard q + 2 <= end else { return nil }
        let code = b.u16(at: q)
        if old, let n = RecordList.oldValueBytes[code] { return 2 + n }
        if code == 0x2085 || code == 0x081D { return 4 }      // two old codes, always 4 bytes in all
        let group = UInt8(code >> 8), index = Int(code & 0xFF)
        guard let limit = RecordTable.groupLimit[group], index <= limit else { return nil }
        if RecordTable.nested.contains(code) {
            guard let inner = recordLength(b, q + 2, end: end, old: old) else { return nil }
            return 2 + inner
        }
        if RecordTable.lengthPrefixed.contains(code) {
            guard q + 6 <= end else { return nil }
            return 6 + Int(b.u32(at: q + 2))
        }
        return 2 + (RecordTable.valueBytes[code] ?? 0)
    }

    static func read(_ r: inout ByteReader, length n: Int) throws -> RecordList {
        try r.need(n)
        let start = r.pos, end = r.pos + n
        r.pos = end
        var q = start, out: [Record] = []
        while q < end {
            guard let len = recordLength(r.bytes, q, end: end), q + len <= end else {
                return .raw(Array(r.bytes[start..<end]))
            }
            out.append(Record(code: r.bytes.u16(at: q), value: Array(r.bytes[q + 2..<q + len])))
            q += len
        }
        return .parsed(out)
    }
}

/// The heads that start formatting runs and style slots (seen in every
/// run and style of the samples).
/// - A run: 01 00, then a 4-byte length of the records after it.
/// - A style slot: 01 00, the style's shortcut key (a character code, 0 = none), the slot's own number, 01 00,
///   then a 4-byte length of the records after it.
extension RecordList {
    /// Parses bytes the same way the reader does, so a rebuilt list compares equal to one read back.
    public static func decode(_ b: [UInt8]) -> RecordList {
        var r = ByteReader(b)
        return (try? read(&r, length: b.count)) ?? .raw(b)
    }

    /// A run's records after its head.
    public var runBody: RecordList {
        let b = encoded
        guard b.count >= 6, b.u16(at: 0) == 1 else { return self }
        return .decode(Array(b[6...]))
    }

    /// A run with this body and a matching head.
    public static func run(body: [UInt8]) -> RecordList {
        var w = ByteWriter()
        w.u16(1); w.u32(UInt32(body.count)); w.raw(body)
        return .decode(w.bytes)
    }

    public static func run(body: [Record]) -> RecordList { run(body: RecordList.parsed(body).encoded) }

    /// A style slot's shortcut key and slot number, when it has the usual head.
    public var styleHead: (key: UInt16, slot: UInt16)? {
        let b = encoded
        guard b.count >= 12, b.u16(at: 0) <= 1, b.u16(at: 6) == 1 else { return nil }
        return (b.u16(at: 2), b.u16(at: 4))
    }

    /// A style slot's records after its head.
    public var styleBody: RecordList {
        let b = encoded
        guard styleHead != nil else { return self }
        return .decode(Array(b[12...]))
    }

    public static func style(key: UInt16, slot: UInt16, body: [Record]) -> RecordList {
        let bytes = RecordList.parsed(body).encoded
        var w = ByteWriter()
        w.u16(1); w.u16(key); w.u16(slot); w.u16(1); w.u32(UInt32(bytes.count)); w.raw(bytes)
        return .decode(w.bytes)
    }
}
