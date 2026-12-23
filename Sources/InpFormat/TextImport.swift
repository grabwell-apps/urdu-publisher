import Foundation

/// File › Import Text: a text file's bytes as text for a story. InPage's import: "Text Files" are read as UTF-16
/// with a leading byte-order mark dropped; "Unicode Files" (.uni) as UTF-16 as they are; 8-bit text has InPage's
/// `04 xx` / `05 xx` letter pairs turned into characters through its old tables and other bytes kept as they are,
/// then ء becomes ئ unless a space or paragraph mark follows, and ے becomes ی before a letter. Ours tells the
/// encoding from the bytes, adding UTF-8 (what Mac text files usually are) and Windows Arabic text.
public enum TextImport {
    public enum Encoding: Equatable { case utf16LE, utf16BE, utf8, inpage8bit, windowsArabic, windowsLatin }

    public static func decode(_ b: [UInt8], fileExtension ext: String = "txt") -> (units: [UInt16], encoding: Encoding) {
        let e = ext.lowercased()
        func utf16(_ bytes: ArraySlice<UInt8>, big: Bool) -> [UInt16] {
            stride(from: bytes.startIndex, to: bytes.endIndex - 1, by: 2).map {
                big ? UInt16(bytes[$0]) << 8 | UInt16(bytes[$0 + 1]) : UInt16(bytes[$0]) | UInt16(bytes[$0 + 1]) << 8
            }
        }
        var units: [UInt16], enc: Encoding
        if b.starts(with: [0xFF, 0xFE]) {
            units = utf16(b[2...], big: false); enc = .utf16LE
        } else if b.starts(with: [0xFE, 0xFF]) {
            units = utf16(b[2...], big: true); enc = .utf16BE
        } else if b.starts(with: [0xEF, 0xBB, 0xBF]) {
            units = Array(String(decoding: b[3...], as: UTF8.self).utf16); enc = .utf8
        } else if e == "uni" || looksLikeUTF16LE(b) {
            units = utf16(b[...], big: false); enc = .utf16LE
        } else if b.contains(where: { $0 >= 0x80 }), let s = String(validatingUTF8: b.map { CChar(bitPattern: $0) } + [0]) {
            units = Array(s.utf16); enc = .utf8
        } else if hasLetterPairs(b) {
            units = LegacyText.decode(b); enc = .inpage8bit
            fixHamzaAndYeh(&units)
        } else if isArabicCodePage(b) {
            units = b.map(LegacyText.arabic); enc = .windowsArabic
        } else {
            units = b.map(LegacyText.latin); enc = .windowsLatin
        }
        return (paragraphs(units), enc)
    }

    /// Mostly zero bytes in odd places: UTF-16 little-endian without a byte-order mark.
    static func looksLikeUTF16LE(_ b: [UInt8]) -> Bool {
        guard b.count >= 4 else { return false }
        let odd = stride(from: 1, to: b.count, by: 2).filter { b[$0] == 0 || b[$0] == 0x06 }.count
        return odd * 10 >= (b.count / 2) * 7
    }

    /// InPage's 8-bit Urdu text: letters are `04 xx` (or `05 xx`) pairs.
    static func hasLetterPairs(_ b: [UInt8]) -> Bool {
        var pairs = 0
        for i in b.indices.dropLast() where (b[i] == 0x04 || b[i] == 0x05) && b[i + 1] >= 0x20 { pairs += 1 }
        return pairs >= 3
    }

    /// Windows code page 1256: most bytes above 0x7F are its Arabic letters (0xC1–0xFE).
    static func isArabicCodePage(_ b: [UInt8]) -> Bool {
        let high = b.filter { $0 >= 0x80 }
        guard !high.isEmpty else { return false }
        return high.filter { (0xC1...0xFE).contains($0) }.count * 10 >= high.count * 7
    }

    /// The import's letter fixes: ء → ئ unless a space or paragraph mark follows; ے → ی before a letter.
    static func fixHamzaAndYeh(_ u: inout [UInt16]) {
        func isLetter(_ c: UInt16) -> Bool {
            (0x0620...0x064A).contains(c) || (0x066E...0x06D3).contains(c) || (0x06FA...0x06FC).contains(c)
        }
        for i in u.indices.dropLast() {
            let next = u[i + 1]
            if u[i] == 0x0621, next != 0x20, next != 0x0D, next != 0x0A {
                u[i] = 0x0626
            } else if u[i] == 0x06D2, isLetter(next) {
                u[i] = 0x06CC
            }
        }
    }

    /// Line ends (CR LF, LF, CR, the Unicode line and paragraph separators) become paragraph marks; other control
    /// characters except tab are dropped.
    public static func paragraphs(_ u: [UInt16]) -> [UInt16] {
        var out: [UInt16] = []
        out.reserveCapacity(u.count)
        var i = 0
        while i < u.count {
            let c = u[i]
            switch c {
            case 0x0D:
                out.append(0x0D)
                if i + 1 < u.count, u[i + 1] == 0x0A { i += 1 }
            case 0x0A, 0x2028, 0x2029, 0x0B, 0x0C: out.append(0x0D)
            case 0x09: out.append(0x09)
            case 0..<0x20, 0x7F, 0xFEFF: break
            default: out.append(c)
            }
            i += 1
        }
        return out
    }
}
