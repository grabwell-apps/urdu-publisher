import Foundation
import InpFormat

/// Fonts a document uses that this Mac doesn't have (Substitute Fonts). InPage asks for a substitute for each
/// missing font when a document opens. InPage's own Nastaliq fonts are never missing for us: they are drawn by our
/// stand-in (FontMapper), as InPage draws them with its own engine.
public struct MissingFont: Equatable {
    /// Index in the document's font list.
    public var index: Int
    public var name: String
    /// Used for Urdu (Arabic-script) text rather than Latin text.
    public var urdu: Bool
    /// The font drawn in its place unless another is chosen.
    public var standIn: String
}

public enum FontCheck {
    /// Font list entries used by the text (Urdu fonts by Arabic-script characters, Latin fonts by the others) and
    /// whether each is used for Urdu.
    public static func usedFonts(_ main: MainPart) -> [Int: Bool] {
        let units = main.textUnits
        var used: [Int: Bool] = [:]
        for run in FormatResolver(main).runs {
            var arabic = false, other = false
            for i in run.range where i < units.count {
                let u = units[i]
                if u == 0x0D || u == 0x20 || u == 0x09 { continue }
                if isArabicScript(u) { arabic = true } else { other = true }
                if arabic && other { break }
            }
            if arabic { used[run.char.urduFont] = true }
            if other, used[run.char.latinFont] == nil { used[run.char.latinFont] = false }
        }
        return used
    }

    /// The used fonts that aren't installed and aren't InPage's own, in font list order.
    public static func missing(_ main: MainPart) -> [MissingFont] {
        let names = FormatResolver(main).fontNames, used = usedFonts(main)
        return used.keys.sorted().compactMap { i in
            guard names.indices.contains(i) else { return nil }
            let name = names[i], urdu = used[i] ?? false
            guard !name.isEmpty, !FontMapper.isNastaliqName(name), !MainPart.inPageOwnFonts.contains(name.lowercased()),
                  !FontMapper.isInstalled(name) else { return nil }
            return MissingFont(index: i, name: name, urdu: urdu,
                               standIn: FontMapper.shared.family(for: name, urdu: urdu))
        }
    }

    /// Text starts of the stories with text in any of these fonts (re-composed after a substitution).
    public static func stories(using fonts: Set<Int>, in main: MainPart) -> Set<Int> {
        let runs = FormatResolver(main).runs.filter { fonts.contains($0.char.urduFont) || fonts.contains($0.char.latinFont) }
        return Set(main.storyIndexes.filter { s in runs.contains { $0.range.overlaps(s.textRange) } }
            .map(\.textRange.lowerBound))
    }
}
