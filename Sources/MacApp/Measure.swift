import SwiftUI

/// Distances typed in any unit (InPage's dialogs: points, millimetres, centimetres, inches, picas; baseline shift
/// also as a percent of the font size). Values are kept in points.
enum Measure {
    static let units: [(names: [String], points: Double)] = [
        (["pt", "point", "points"], 1), (["mm"], 72 / 25.4), (["cm"], 72 / 2.54),
        (["in", "inch", "inches", "\""], 72), (["pc", "pica", "picas", "p"], 12),
        (["cc", "cicero", "ciceros", "c"], 12 * 0.376065 * 72 / 25.4), (["q"], 0.25 * 72 / 25.4),
    ]
    /// InPage's unit numbers (Document Preferences): 0 inches, 1 picas, 2 points, 3 centimetres, 4
    /// millimetres, 5 ciceros, 6 Q; their size in points and how fields show them.
    static let documentUnits: [(points: Double, label: String)] = [
        (72, "in"), (12, "p"), (1, "pt"), (72 / 2.54, "cm"), (72 / 25.4, "mm"), (12 * 0.376065 * 72 / 25.4, "c"), (0.25 * 72 / 25.4, "Q"),
    ]
    /// The units distance fields show: the active document's general and character units (points until a document
    /// says otherwise).
    static var displayUnit = 2, characterUnit = 2

    /// "12", "12pt", "5 mm", "1.5cm", "0.5in", "3p6" (3 picas 6 points), "-20%" (with `percentOf`). Commas work as
    /// decimal points. Nil when it can't be read.
    static func parse(_ text: String, percentOf: Double? = nil, character: Bool = false) -> Double? {
        let t = text.trimmingCharacters(in: .whitespaces).lowercased().replacingOccurrences(of: ",", with: ".")
        guard !t.isEmpty else { return nil }
        if t.hasSuffix("%"), let base = percentOf, let v = Double(t.dropLast().trimmingCharacters(in: .whitespaces)) {
            return base * v / 100
        }
        // Picas and points: 3p6.
        if let p = t.firstIndex(of: "p"), let a = Double(t[..<p]), let b = Double(t[t.index(after: p)...]) {
            return a * 12 + (a < 0 ? -b : b)
        }
        var number = t
        // A bare number is in the units the field shows.
        let shown = character ? characterUnit : displayUnit
        var factor = documentUnits.indices.contains(shown) ? documentUnits[shown].points : 1
        for u in units {
            if let name = u.names.first(where: { t.hasSuffix($0) }) {
                number = String(t.dropLast(name.count)).trimmingCharacters(in: .whitespaces)
                factor = u.points
                break
            }
        }
        guard let v = Double(number) else { return nil }
        return v * factor
    }

    static func format(_ points: Double, character: Bool = false) -> String {
        let u = character ? characterUnit : displayUnit
        guard documentUnits.indices.contains(u), u != 2 else {
            return points.formatted(.number.precision(.fractionLength(0...2)).grouping(.never)) + " pt"
        }
        let unit = documentUnits[u]
        if u == 1 {
            // Picas and points: 3p6.
            let whole = (points / 12).rounded(.towardZero), rest = points - whole * 12
            return "\(Int(whole))p" + (abs(rest) < 0.005 ? "" : abs(rest).formatted(.number.precision(.fractionLength(0...2)).grouping(.never)))
        }
        let digits = u == 0 || u == 3 || u == 5 ? 0...3 : 0...2
        return (points / unit.points).formatted(.number.precision(.fractionLength(digits)).grouping(.never)) + " " + unit.label
    }
}

/// A distance field: shows the active document's units, takes any unit; the value changes as soon as the text reads as a distance.
struct MeasureField: View {
    let title: LocalizedStringKey
    @Binding var points: Double
    var percentOf: Double? = nil
    var width: CGFloat = 90
    /// A type measure (size, baseline shift): shown in the character units.
    var character = false
    @State private var text = ""

    var body: some View {
        LabeledContent(title) {
            TextField("", text: $text)
                .labelsHidden().frame(width: width)
                .onAppear { text = Measure.format(points, character: character) }
                .onChange(of: text) { _, t in if let v = Measure.parse(t, percentOf: percentOf, character: character) { points = v } }
                .onSubmit { text = Measure.format(points, character: character) }
                // Changed from outside (a size menu): show the new value.
                .onChange(of: points) { _, p in
                    if Measure.parse(text, percentOf: percentOf, character: character).map({ abs($0 - p) > 0.0001 }) ?? true { text = Measure.format(p, character: character) }
                }
                .help("Type a unit if you like: pt, mm, cm, in, p (picas), c (ciceros) or q\(percentOf != nil ? ", or % of the size" : "")")
        }
    }
}
