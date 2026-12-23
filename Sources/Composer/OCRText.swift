import CoreGraphics
import Foundation

/// Turning recognised lines into a story's text.
public enum OCRText {
    /// Arabic letter forms that Urdu writes with its own letters: yeh and alef maksura → farsi yeh, kaf → keheh,
    /// heh → heh goal, and Arabic-Indic digits → Urdu (extended) digits. Used for a recogniser that reads Arabic.
    public static func urduLetters(_ s: String) -> String {
        var out = String.UnicodeScalarView()
        for c in s.unicodeScalars {
            switch c.value {
            case 0x064A, 0x0649: out.append(Unicode.Scalar(0x06CC)!)
            case 0x0643: out.append(Unicode.Scalar(0x06A9)!)
            case 0x0647: out.append(Unicode.Scalar(0x06C1)!)
            case 0x0660...0x0669: out.append(Unicode.Scalar(c.value - 0x0660 + 0x06F0)!)
            default: out.append(c)
            }
        }
        return String(out)
    }

    /// Lines with their boxes (y up, as Vision gives them, any unit) in reading order: top to bottom, and within a
    /// row right to left (or left to right), joined into paragraphs. A blank of more than 0.6 of a line height, or a short
    /// line before, starts a new paragraph.
    public static func paragraphs(_ lines: [(text: String, box: CGRect)], rightToLeft: Bool) -> String {
        let items = lines.filter { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }
        guard !items.isEmpty else { return "" }
        let heights = items.map(\.box.height).sorted()
        let lineHeight = max(heights[heights.count / 2], 0.0001)
        // Rows: lines whose middles are within half a line height.
        let sorted = items.sorted { $0.box.midY > $1.box.midY }
        var rows: [[(text: String, box: CGRect)]] = []
        for l in sorted {
            if let last = rows.last?.first, abs(last.box.midY - l.box.midY) < lineHeight / 2 { rows[rows.count - 1].append(l) }
            else { rows.append([l]) }
        }
        let widest = items.map(\.box.width).max() ?? 1
        var out = "", previous: CGRect?
        for row in rows {
            let ordered = row.sorted { rightToLeft ? $0.box.maxX > $1.box.maxX : $0.box.minX < $1.box.minX }
            let text = ordered.map { $0.text.trimmingCharacters(in: .whitespaces) }.joined(separator: " ")
            let box = ordered.dropFirst().reduce(ordered[0].box) { $0.union($1.box) }
            if let p = previous {
                let gap = p.minY - box.maxY
                let shortBefore = p.width < widest * 0.7
                out += gap > lineHeight * 0.6 || shortBefore ? "\n" : " "
            }
            out += text
            previous = box
        }
        return out
    }

    /// Tesseract's text: blank lines part paragraphs; other line ends become spaces.
    public static func paragraphs(tesseract s: String) -> String {
        s.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\u{000C}", with: "\n")
            .components(separatedBy: "\n\n")
            .map { $0.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ") }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }
}
