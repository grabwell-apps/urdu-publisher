import CoreGraphics
import Foundation
import InpFormat

/// Hyperlinks and bookmarks on text. InPage keeps them as character records holding a 260-byte, zero-ended
/// 8-bit text: 0x7F4B the address of a hyperlink, 0x7F47 the name of a bookmark.
public enum LinkText {
    public static let length = 260

    /// Windows code page 1256 (Arabic), bytes 0x80–0xFF, from Microsoft's published table. It holds the Urdu
    /// letters (ٹ ڈ ڑ ں ہ ھ ے …); ASCII is itself below 0x80 (hypothesis: InPage's 8-bit text is in this code page).
    static let highHalf: [UInt16] = [
        0x20AC, 0x067E, 0x201A, 0x0192, 0x201E, 0x2026, 0x2020, 0x2021,
        0x02C6, 0x2030, 0x0679, 0x2039, 0x0152, 0x0686, 0x0698, 0x0688,
        0x06AF, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014,
        0x06A9, 0x2122, 0x0691, 0x203A, 0x0153, 0x200C, 0x200D, 0x06BA,
        0x00A0, 0x060C, 0x00A2, 0x00A3, 0x00A4, 0x00A5, 0x00A6, 0x00A7,
        0x00A8, 0x00A9, 0x06BE, 0x00AB, 0x00AC, 0x00AD, 0x00AE, 0x00AF,
        0x00B0, 0x00B1, 0x00B2, 0x00B3, 0x00B4, 0x00B5, 0x00B6, 0x00B7,
        0x00B8, 0x00B9, 0x061B, 0x00BB, 0x00BC, 0x00BD, 0x00BE, 0x061F,
        0x06C1, 0x0621, 0x0622, 0x0623, 0x0624, 0x0625, 0x0626, 0x0627,
        0x0628, 0x0629, 0x062A, 0x062B, 0x062C, 0x062D, 0x062E, 0x062F,
        0x0630, 0x0631, 0x0632, 0x0633, 0x0634, 0x0635, 0x0636, 0x00D7,
        0x0637, 0x0638, 0x0639, 0x063A, 0x0640, 0x0641, 0x0642, 0x0643,
        0x00E0, 0x0644, 0x00E2, 0x0645, 0x0646, 0x0647, 0x0648, 0x00E7,
        0x00E8, 0x00E9, 0x00EA, 0x00EB, 0x0649, 0x064A, 0x00EE, 0x00EF,
        0x064B, 0x064C, 0x064D, 0x064E, 0x00F4, 0x064F, 0x0650, 0x00F7,
        0x0651, 0x00F9, 0x0652, 0x00FB, 0x00FC, 0x200E, 0x200F, 0x06D2
    ]
    static let byUnit: [UInt16: UInt8] = Dictionary(uniqueKeysWithValues: highHalf.enumerated().map { ($0.element, UInt8(0x80 + $0.offset)) })

    static func encode(_ text: String) -> [UInt8]? {
        var out: [UInt8] = []
        for u in text.utf16 {
            if u < 0x80 { out.append(UInt8(u)) } else if let b = byUnit[u] { out.append(b) } else { return nil }
        }
        return out
    }

    public static func decode(_ r: Record) -> String? {
        let bytes = r.value.prefix { $0 != 0 }
        guard !bytes.isEmpty else { return nil }
        return String(decoding: bytes.map { $0 < 0x80 ? UInt16($0) : highHalf[Int($0) - 0x80] }, as: UTF16.self)
    }

    /// The record for `text`, cut to what fits (259 bytes and the zero); letters the code page lacks become "?".
    public static func record(_ code: UInt16, _ text: String) -> Record {
        var bytes = encode(text) ?? text.unicodeScalars.map { s in
            s.value < 0x80 ? UInt8(s.value) : (s.value <= 0xFFFF ? byUnit[UInt16(s.value)] : nil) ?? 0x3F
        }
        if bytes.count > length - 1 { bytes = Array(bytes.prefix(length - 1)) }
        return Record(code: code, value: bytes + [UInt8](repeating: 0, count: length - bytes.count))
    }

    /// Whether the text keeps all its letters in the record.
    public static func fits(_ text: String) -> Bool {
        guard let b = encode(text) else { return false }
        return b.count < length
    }
}

extension PageRenderer {
    /// Text carrying a hyperlink, runs with the same address joined.
    public var hyperlinks: [(range: Range<Int>, address: String)] { joined(\.link) }

    /// Bookmarked text, runs with the same name joined.
    public var bookmarks: [(range: Range<Int>, name: String)] { joined(\.bookmark).map { ($0.range, $0.address) } }

    private func joined(_ key: KeyPath<CharFormat, String?>) -> [(range: Range<Int>, address: String)] {
        var out: [(range: Range<Int>, address: String)] = []
        for r in runs {
            guard let a = r.char[keyPath: key], !r.range.isEmpty else { continue }
            if let last = out.last, last.address == a, last.range.upperBound == r.range.lowerBound {
                out[out.count - 1].range = last.range.lowerBound..<r.range.upperBound
            } else {
                out.append((r.range, a))
            }
        }
        return out
    }

    /// The hyperlinks on page `index`: one rectangle per piece of a line (page coordinates).
    public func linkAreas(page index: Int) -> [(rect: CGRect, address: String)] {
        hyperlinks.flatMap { l in selectionRects(l.range).filter { $0.page == index }.map { ($0.rect, l.address) } }
    }

    /// The hyperlink at text position `pos`, if any.
    public func hyperlink(at pos: Int) -> (range: Range<Int>, address: String)? {
        hyperlinks.first { $0.range.contains(pos) }
    }
}

extension Formatter {
    /// Puts a hyperlink on [range), or takes it away (`address` nil or empty). A bookmark there goes, as InPage
    /// keeps one or the other.
    public static func setHyperlink(_ address: String?, on range: Range<Int>, in main: inout MainPart,
                                    calibration: Calibration) throws {
        try setLinkText(0x7F4B, other: 0x7F47, address, on: range, in: &main, calibration: calibration)
    }

    /// Names [range) as a bookmark, or takes the bookmark away.
    public static func setBookmark(_ name: String?, on range: Range<Int>, in main: inout MainPart,
                                   calibration: Calibration) throws {
        try setLinkText(0x7F47, other: 0x7F4B, name, on: range, in: &main, calibration: calibration)
    }

    static func setLinkText(_ code: UInt16, other: UInt16, _ text: String?, on range: Range<Int>,
                            in main: inout MainPart, calibration: Calibration) throws {
        guard !range.isEmpty else { return }
        let t = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if t.isEmpty {
            try main.setRunRecords(range, set: [], remove: [code])
        } else {
            try main.setRunRecords(range, set: [LinkText.record(code, t)], remove: [other])
        }
        StoryComposer().reflow(&main, range: range, calibration: calibration)
    }
}
