import Foundation

/// Text in files before InPage 3: 8-bit. Urdu letters are `04 xx` pairs; Latin and control characters are single
/// bytes; the paragraph mark is 0x0D.
public enum LegacyText {
    public static func decode(_ b: [UInt8]) -> [UInt16] { decodeMapped(b).units }

    public struct Decoded {
        public var units: [UInt16]
        /// For each byte offset (and the end), the UTF-16 offset of the character it starts or falls in.
        public var unitAt: [Int]
        /// For each unit, whether it came from a single byte (Latin text and control characters).
        public var single: [Bool]
    }

    /// The text as UTF-16. `arabicCodePage`: single bytes are read in Windows code page 1256 (files from before
    /// compound files) instead of 1252 (hypothesis for the "system code page" InPage uses for the others).
    public static func decodeMapped(_ b: [UInt8], arabicCodePage: Bool = false) -> Decoded {
        var out: [UInt16] = [], map = [Int](repeating: 0, count: b.count + 1), single: [Bool] = [], i = 0
        out.reserveCapacity(b.count)
        func take(_ n: Int, _ u: [UInt16], _ s: Bool) {
            for k in 0..<n { map[i + k] = out.count }
            out += u; single += Array(repeating: s, count: u.count); i += n
        }
        while i < b.count {
            if b[i] == 0x04, i + 1 < b.count {
                if i + 3 < b.count, b[i + 2] == 0x04, let u = LegacyMap.pairs[[b[i], b[i + 1], b[i + 2], b[i + 3]]] {
                    take(4, u, false); continue
                }
                let c = b[i + 1]
                take(2, inpage[c].map { [$0] } ?? LegacyMap.single[c] ?? [0xFFFD], false)
            } else {
                take(1, [arabicCodePage ? arabic(b[i]) : latin(b[i])], true)
            }
        }
        map[b.count] = out.count
        return Decoded(units: out, unitAt: map, single: single)
    }

    /// InPage's own table where it differs from the public map, or fills a gap in it (the table InPage
    /// converts older text with). Its private-use outputs are left out: the public map's readable character
    /// stays for those.
    static let inpage: [UInt8: UInt16] = [
        0x08: 0x0655, 0x09: 0x06AA, 0x0B: 0x066F, 0x16: 0x06D7, 0x17: 0x06D8, 0x18: 0x06DE, 0x19: 0x06E2,
        0x1F: 0x0674, 0x21: 0x067C, 0x22: 0x0681, 0x23: 0x0685, 0x24: 0x0689, 0x25: 0x0693, 0x26: 0x0696,
        0x27: 0x069A, 0x28: 0x06AB, 0x29: 0x06BC, 0x2A: 0x06D0, 0x2B: 0x06CD, 0x2C: 0x0620, 0x2E: 0x06C4,
        0x30: 0xFDFD, 0x31: 0x06D9, 0x32: 0x06DD, 0x34: 0x0615, 0x36: 0x06DA, 0x37: 0x06ED, 0x38: 0x06DB,
        0x39: 0x06D6, 0x3A: 0x065B, 0x3B: 0x065A, 0x3C: 0x0654, 0x3D: 0x0655, 0x3F: 0x065F, 0x46: 0x06CB,
        0x5D: 0x0620, 0x5E: 0x0604, 0x5F: 0x0605, 0x60: 0x0606, 0x61: 0x0607, 0x62: 0x0608, 0x63: 0x0609,
        0x64: 0x060A, 0x66: 0x0023, 0x6B: 0x060B, 0x6C: 0x0680, 0x6D: 0x067F, 0x6E: 0x067D, 0xB1: 0x06E1,
        0xB2: 0x00A0, 0xB4: 0x0652, 0xB6: 0x0624, 0xB7: 0x0626, 0xB8: 0x064A, 0xC8: 0x0622, 0xC9: 0x0623,
        0xCA: 0x0625, 0xCB: 0xFDF2, 0xCD: 0x066E, 0xDB: 0x007D, 0xDC: 0x007B, 0xDD: 0x0024, 0xDE: 0x0025,
        0xE0: 0x2026, 0xE3: 0x002A, 0xF1: 0x060D, 0xFC: 0x06D4,
    ]

    /// A single-byte character in Windows code page 1252 (0x80–0x9F are the only bytes where it differs from
    /// Latin-1).
    public static func latin(_ b: UInt8) -> UInt16 {
        guard (0x80...0x9F).contains(b) else { return UInt16(b) }
        return cp1252[Int(b) - 0x80]
    }

    /// A single-byte character in Windows code page 1256 (Arabic).
    public static func arabic(_ b: UInt8) -> UInt16 {
        guard b >= 0x80 else { return UInt16(b) }
        return cp1256[Int(b) - 0x80]
    }

    static let cp1252: [UInt16] = [
        0x20AC, 0x0081, 0x201A, 0x0192, 0x201E, 0x2026, 0x2020, 0x2021, 0x02C6, 0x2030, 0x0160, 0x2039, 0x0152, 0x008D,
        0x017D, 0x008F, 0x0090, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014, 0x02DC, 0x2122, 0x0161, 0x203A,
        0x0153, 0x009D, 0x017E, 0x0178,
    ]

    static let cp1256: [UInt16] = {
        let enc = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.windowsArabic.rawValue)))
        return (0x80...0xFF).map { b in String(data: Data([UInt8(b)]), encoding: enc)?.utf16.first ?? 0xFFFD }
    }()
}
