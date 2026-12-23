import Foundation
import InpFormat

extension Formatter {
    /// Pastes text with its formatting over [range) and re-composes. Pasted list paragraphs get their marker back
    /// (U+0001 and a tab at their start). Returns the pasted text's range.
    @discardableResult
    public static func paste(_ clip: TextClip, over range: Range<Int>, in main: inout MainPart,
                             calibration: Calibration) throws -> Range<Int> {
        var range = range
        let before = main.storyIndexes
        let old = main.textUnits
        // A caret before a list marker: text without a paragraph mark goes after the marker.
        if range.isEmpty, range.lowerBound + 1 < old.count, old[range.lowerBound] == 0x0001,
           old[range.lowerBound + 1] == 0x09, range.lowerBound == 0 || old[range.lowerBound - 1] == 0x0D,
           !clip.units.contains(0x0D) {
            range = range.lowerBound + 2..<range.lowerBound + 2
        }
        let si = before.firstIndex(where: { $0.textRange.contains(range.lowerBound) })
            ?? before.lastIndex(where: { $0.textRange.upperBound == range.lowerBound && !$0.textRange.isEmpty })
        let atStoryStart = si.map { $0 > 0 && range.lowerBound == before[$0].textRange.lowerBound } ?? false
        // Inside a table cell, the pasted text joins that cell (its paragraphs take the cell's table settings), but
        // text holding cells is refused there, as InPage does. Elsewhere, copied cells come in as plain paragraphs.
        let cellRecords: [Record]? = TableEdit.table(at: range.lowerBound, in: main) == nil ? nil
            : main.runRecordsBody(at: range.lowerBound)?.filter { TableEdit.tableCodes.contains($0.code) }
        if cellRecords != nil, TableEdit.holdsCells(clip) { throw TableError.pasteCells }
        try main.replaceText(range, with: clip.units, atStoryStart: atStoryStart)
        try main.applyClipFormatting(clip, at: range.lowerBound)
        if !clip.units.isEmpty {
            let pasted = range.lowerBound..<(range.lowerBound + clip.units.count)
            if let cellRecords {
                try main.setRunRecords(pasted, set: cellRecords, remove: [])
            } else {
                try main.setRunRecords(pasted, set: [], remove: [0x7FE0])
            }
        }

        // List markers for pasted paragraphs whose formatting makes them list items, last first.
        let start = range.lowerBound
        var end = start + clip.units.count
        var units = main.textUnits
        var starts: [Int] = []
        if start == 0 || units[start - 1] == 0x0D { starts.append(start) }
        for i in start..<end where units[i] == 0x0D && i + 1 < end { starts.append(i + 1) }
        let runs = FormatResolver(main).runs
        for s in starts.reversed() {
            guard runs.first(where: { $0.range.contains(s) })?.para.bullet.isList == true else { continue }
            if units[s] == 0x0001 && s + 1 < units.count && units[s + 1] == 0x09 { continue }
            let first = main.runRecordsBody(at: s)
            try main.replaceText(s..<s, with: [0x0001, 0x09])
            if let first { try main.updateRuns(s..<s + 2) { $0 = first } }
            end += 2
        }
        units = main.textUnits

        let delta = end - start - range.count
        guard let si else { return start..<end }
        let story = before[si]
        var p0 = start
        while p0 > story.textRange.lowerBound && units[p0 - 1] != 0x0D { p0 -= 1 }
        StoryComposer().recompose(&main, story: story, from: p0, to: story.textRange.upperBound + delta,
                                  calibration: calibration, unchangedAfter: (range.upperBound, delta))
        return start..<end
    }
}
