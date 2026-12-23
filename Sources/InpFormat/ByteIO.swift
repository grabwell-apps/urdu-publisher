import Foundation

public enum InpError: Error, CustomStringConvertible, Equatable {
    case notCompoundFile
    case damagedContainer(String)
    case noMainPart
    /// The file was made by another language edition of InPage (its marker differs).
    case otherEdition
    case truncated(at: Int, needed: Int)
    case unsupported(String)
    case malformed(String)

    public var description: String {
        switch self {
        case .notCompoundFile: return "Not an InPage document (not a compound file)."
        case .damagedContainer(let s): return "The document's container is damaged: \(s)."
        case .noMainPart: return "Not an InPage document (no InPage100 or InPage300 part)."
        case .otherEdition: return "Made by another language edition of InPage."
        case .truncated(let at, let n): return "The document ends early (needs \(n) bytes at \(at))."
        case .unsupported(let s): return "Unsupported document: \(s)."
        case .malformed(let s): return "The document is damaged: \(s)."
        }
    }
}

/// Little-endian reading from a byte buffer.
struct ByteReader {
    let bytes: [UInt8]
    var pos: Int

    init(_ bytes: [UInt8], at pos: Int = 0) {
        self.bytes = bytes
        self.pos = pos
    }

    var remaining: Int { bytes.count - pos }

    func need(_ n: Int) throws {
        if n < 0 || pos + n > bytes.count { throw InpError.truncated(at: pos, needed: n) }
    }

    mutating func u8() throws -> UInt8 {
        try need(1)
        defer { pos += 1 }
        return bytes[pos]
    }

    mutating func u16() throws -> UInt16 {
        try need(2)
        defer { pos += 2 }
        return UInt16(bytes[pos]) | UInt16(bytes[pos + 1]) << 8
    }

    mutating func u32() throws -> UInt32 {
        try need(4)
        defer { pos += 4 }
        return bytes.u32(at: pos)
    }

    mutating func raw(_ n: Int) throws -> [UInt8] {
        try need(n)
        defer { pos += n }
        return Array(bytes[pos..<pos + n])
    }

    func peekU32() throws -> UInt32 {
        try need(4)
        return bytes.u32(at: pos)
    }
}

/// Little-endian writing.
struct ByteWriter {
    var bytes: [UInt8] = []
    var count: Int { bytes.count }

    mutating func u8(_ v: UInt8) { bytes.append(v) }
    mutating func u16(_ v: UInt16) { bytes.append(UInt8(v & 0xFF)); bytes.append(UInt8(v >> 8)) }
    mutating func u32(_ v: UInt32) {
        for s in stride(from: 0, to: 32, by: 8) { bytes.append(UInt8((v >> UInt32(s)) & 0xFF)) }
    }
    mutating func u64(_ v: UInt64) {
        for s in stride(from: 0, to: 64, by: 8) { bytes.append(UInt8((v >> UInt64(s)) & 0xFF)) }
    }
    mutating func raw(_ b: [UInt8]) { bytes.append(contentsOf: b) }
}

extension Array where Element == UInt8 {
    public func u16(at i: Int) -> UInt16 { UInt16(self[i]) | UInt16(self[i + 1]) << 8 }
    public func u32(at i: Int) -> UInt32 {
        UInt32(self[i]) | UInt32(self[i + 1]) << 8 | UInt32(self[i + 2]) << 16 | UInt32(self[i + 3]) << 24
    }
    public func i32(at i: Int) -> Int32 { Int32(bitPattern: u32(at: i)) }
    public func u64(at i: Int) -> UInt64 { UInt64(u32(at: i)) | UInt64(u32(at: i + 4)) << 32 }

    public mutating func put16(_ v: UInt16, at i: Int) {
        self[i] = UInt8(v & 0xFF); self[i + 1] = UInt8(v >> 8)
    }
    public mutating func put32(_ v: UInt32, at i: Int) {
        for k in 0..<4 { self[i + k] = UInt8((v >> UInt32(8 * k)) & 0xFF) }
    }
    public mutating func putI32(_ v: Int32, at i: Int) { put32(UInt32(bitPattern: v), at: i) }
}
