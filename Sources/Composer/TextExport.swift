import Foundation
import InpFormat

/// File › Export Text: a range of a story's text written as a text file. InPage writes paragraph ends as CR LF
/// and its RTF with the document's own font table, a colour table and the runs' formatting; the rest of the RTF
/// is ours.
public enum TextExport {
    public enum Kind: String, CaseIterable, Sendable {
        /// UTF-16 little-endian with a byte-order mark: what InPage reads as its Text Files (.txt).
        case unicodeText
        /// UTF-8, no byte-order mark (.txt), for other Mac and web tools.
        case utf8Text
        /// InPage's .uni: UTF-16 little-endian, no byte-order mark.
        case uni
        /// Rich Text Format with fonts, sizes, bold, italic, underline, colours and paragraph alignment.
        case rtf

        public var fileExtension: String {
            switch self {
            case .unicodeText, .utf8Text: "txt"
            case .uni: "uni"
            case .rtf: "rtf"
            }
        }
    }

    /// The text as it goes into a plain file: paragraph marks become CR LF, tabs stay, other control characters
    /// (object anchors, markers) are left out.
    public static func plainUnits(_ units: some Collection<UInt16>) -> [UInt16] {
        var out: [UInt16] = []
        out.reserveCapacity(units.count + units.count / 20)
        for u in units {
            if u == 0x0D { out += [0x0D, 0x0A] } else if u >= 0x20 || u == 0x09 { out.append(u) }
        }
        return out
    }

    public static func data(_ main: MainPart, range: Range<Int>, kind: Kind) -> Data {
        let units = main.textUnits
        let r = range.clamped(to: 0..<units.count)
        switch kind {
        case .unicodeText, .uni:
            var bytes: [UInt8] = kind == .unicodeText ? [0xFF, 0xFE] : []
            for u in plainUnits(units[r]) { bytes += [UInt8(u & 0xFF), UInt8(u >> 8)] }
            return Data(bytes)
        case .utf8Text:
            return Data(String(decoding: plainUnits(units[r]), as: UTF16.self).utf8)
        case .rtf:
            return Data(rtf(main, range: r).utf8)
        }
    }

    /// RTF for text units [range): one font table entry per font list entry, one colour per colour list entry,
    /// and per stretch of text its font (the Urdu font for Arabic-script text, the Latin font for the rest), size,
    /// weight, slant, underline and colour.
    public static func rtf(_ main: MainPart, range: Range<Int>) -> String {
        let resolver = FormatResolver(main)
        let units = main.textUnits
        let names = resolver.fontNames
        let urduFonts = Set(resolver.runs.map(\.char.urduFont))
        var s = "{\\rtf1\\ansi\\ansicpg1252\\uc0\\deff0\r\n{\\fonttbl"
        for (i, name) in names.enumerated() {
            let charset = urduFonts.contains(i) ? 178 : 0
            s += "{\\f\(i)\\fnil\\fcharset\(charset) \(escape(name.isEmpty ? "Times New Roman" : name));}"
        }
        if names.isEmpty { s += "{\\f0\\fnil Times New Roman;}" }
        s += "}\r\n{\\colortbl;"
        let colourCount = main.colours?.count ?? 0
        for i in 0..<colourCount {
            let c = resolver.colour(i) ?? (0, 0, 0)
            s += "\\red\(Int((c.r * 255).rounded()))\\green\(Int((c.g * 255).rounded()))\\blue\(Int((c.b * 255).rounded()));"
        }
        s += "}\r\n"

        let runs = resolver.runs.filter { $0.range.overlaps(range) }
        var atParagraphStart = true
        for run in runs {
            let a = max(run.range.lowerBound, range.lowerBound), b = min(run.range.upperBound, range.upperBound)
            var i = a
            while i < b {
                if atParagraphStart { s += paragraphStart(run.para); atParagraphStart = false }
                // A stretch of one script, up to the run's end or a paragraph mark.
                let urdu = isArabicScript(units[i])
                var j = i
                var stretch: [UInt16] = []
                while j < b, units[j] != 0x0D {
                    let u = units[j]
                    let letter = !(u == 0x20 || u == 0x09 || (0x30...0x39).contains(u) || u < 0x20)
                    if letter && isArabicScript(u) != urdu && !stretch.isEmpty { break }
                    stretch.append(u)
                    j += 1
                }
                if !stretch.isEmpty { s += group(stretch, run.char, urdu: urdu, fontCount: names.count, colourCount: colourCount) }
                if j < b, units[j] == 0x0D {
                    s += "\\par\r\n"
                    atParagraphStart = true
                    j += 1
                }
                i = j
            }
        }
        return s + "}\r\n"
    }

    static func paragraphStart(_ p: ParaFormat) -> String {
        var s = "\\pard" + (p.rightToLeft ? "\\rtlpar" : "\\ltrpar")
        switch p.alignment {
        case 1: s += "\\qr"
        case 2: s += "\\qc"
        case 3, 4: s += "\\qj"
        default: s += "\\ql"
        }
        let twips = { (pt: Double) in Int((pt * 20).rounded()) }
        if p.startIndent != 0 { s += (p.rightToLeft ? "\\ri" : "\\li") + "\(twips(p.startIndent))" }
        if p.endIndent != 0 { s += (p.rightToLeft ? "\\li" : "\\ri") + "\(twips(p.endIndent))" }
        if p.firstIndent != 0 { s += "\\fi\(twips(p.firstIndent))" }
        if p.spaceBefore != 0 { s += "\\sb\(twips(p.spaceBefore))" }
        if p.spaceAfter != 0 { s += "\\sa\(twips(p.spaceAfter))" }
        return s + " "
    }

    static func group(_ text: [UInt16], _ c: CharFormat, urdu: Bool, fontCount: Int, colourCount: Int) -> String {
        let font = urdu ? c.urduFont : c.latinFont
        var s = "{" + (urdu ? "\\rtlch" : "\\ltrch")
        if font >= 0 && font < max(fontCount, 1) { s += "\\f\(font)" }
        s += "\\fs\(max(1, Int((c.size * 2).rounded())))"
        if c.weight >= 600 { s += "\\b" }
        if c.italic { s += "\\i" }
        if c.underline != 0 { s += "\\ul" }
        if c.colourIndex >= 0 && c.colourIndex < colourCount { s += "\\cf\(c.colourIndex + 1)" }
        return s + " " + escape(text) + "}"
    }

    static func escape(_ s: String) -> String { escape(Array(s.utf16)) }

    /// Backslash, braces and tabs as RTF control words; anything outside ASCII as \uN (signed 16-bit, no
    /// fallback characters since the header says \uc0).
    static func escape(_ units: [UInt16]) -> String {
        var s = ""
        for u in units {
            switch u {
            case 0x5C: s += "\\\\"
            case 0x7B: s += "\\{"
            case 0x7D: s += "\\}"
            case 0x09: s += "\\tab "
            case 0x20..<0x7F: s.unicodeScalars.append(Unicode.Scalar(UInt8(u)))
            case 0..<0x20: break
            default: s += "\\u\(Int(Int16(bitPattern: u))) "
            }
        }
        return s
    }
}
