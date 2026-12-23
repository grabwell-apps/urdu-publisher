import Foundation
import InpFormat

/// File › Check for Table of Contents: whether the document has paragraphs marked for a table of contents, and
/// whether a generated one is in it (InPage's generator marks its paragraphs 0x7F97 = 2).
public enum ContentsCheck {
    public struct Result: Equatable {
        /// The marked paragraphs' text, in text order.
        public var entries: [String] = []
        /// Paragraphs of a generated table of contents.
        public var generated = 0
    }

    public static func scan(_ main: MainPart) -> Result {
        let units = main.textUnits
        var result = Result()
        var paragraphStart = true
        for run in FormatResolver(main).runs {
            for i in run.range where i < units.count {
                if paragraphStart {
                    paragraphStart = false
                    if run.para.generated == 2 { result.generated += 1 }
                    if run.para.contentsEntry {
                        var j = i
                        while j < units.count, units[j] != 0x0D { j += 1 }
                        let text = String(decoding: units[i..<j].filter { $0 >= 0x20 }, as: UTF16.self)
                        result.entries.append(text.trimmingCharacters(in: .whitespaces))
                    }
                }
                if units[i] == 0x0D { paragraphStart = true }
            }
        }
        return result
    }
}
