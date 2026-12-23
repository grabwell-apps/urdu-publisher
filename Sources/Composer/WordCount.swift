import Foundation
import InpFormat

/// Word Count (InPage: Utilities › Word Count): words, lines, characters and paragraphs of one story (InPage: the
/// current text chain). Words are as the spell checker finds them (numbers count); characters leave out paragraph
/// marks and hidden index fields; lines are the story's composed lines; paragraphs are those with any text.
public struct TextCounts: Equatable {
    public var words = 0, lines = 0, characters = 0, paragraphs = 0

    public init(units: [UInt16], story: Range<Int>, lines: Int) {
        let m = IndexEntries.masked(units)
        let r = story.clamped(to: 0..<units.count)
        words = SpellChecker.words(in: units, within: r).count
        var hasText = false
        for i in r {
            let u = m[i]
            if u == 0x0D { if hasText { paragraphs += 1 }; hasText = false; continue }
            if u == 0x200B || (0xDC00...0xDFFF).contains(u) { continue }
            characters += 1
            if u != 0x20 && u != 0x09 && u != 0xA0 { hasText = true }
        }
        if hasText { paragraphs += 1 }
        self.lines = lines
    }
}

public extension PageRenderer {
    /// Composed lines with text in the story (a master page's lines once, however many pages show them).
    func lineCount(story: Range<Int>) -> Int {
        Set(textLines.filter { !$0.placed.line.isSpacer && $0.placed.line.textLength > 0 && story.contains($0.placed.line.textStart) }
            .map(\.placed.line.textStart)).count
    }

    func counts(story: Range<Int>) -> TextCounts {
        TextCounts(units: units, story: story, lines: lineCount(story: story))
    }
}
