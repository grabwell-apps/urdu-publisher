import Foundation
import InpFormat

/// The document typography settings the composer applies. InPage reads a missing record as 0, so a file without
/// them gets no reduction, no extras and zero-width spaces. Stored values: tenths of a percent.
public struct TypeSettings: Equatable {
    /// Reduce Latin Fontsize (0x0216): text that isn't Urdu or Arabic digits is set this much smaller.
    public var latinReduction = 0
    /// First and Subsequent Space Width (0x0212, 0x0218): spaces in InPage's own Nastaliq engine.
    public var firstSpace = 0, subsequentSpace = 0
    /// Character Space Extra (0x021E): Latin spaces are this much wider (seen in one sample; hypothesis).
    public var latinSpaceExtra = 0
    /// Boxed Styles › Text (0x0206): a gap around runs with a box, pattern, reverse or overline, of the ascent.
    public var boxGap = 0
    /// Auto Kerning (0x0217): Nastaliq letter groups close up on each other (AutoKern).
    public var autoKerning = false

    public static let none = TypeSettings()
    public init() {}

    public init(_ main: MainPart) {
        let v = main.typography.values
        latinReduction = v[0x0216] ?? 0
        firstSpace = v[0x0212] ?? 0; subsequentSpace = v[0x0218] ?? 0
        latinSpaceExtra = v[0x021E] ?? 0
        boxGap = v[0x0206] ?? 0
        autoKerning = (v[0x0217] ?? 0) != 0
    }

    /// File units per point.
    static let u = unitsPerPoint

    /// The size Latin text is measured and drawn at: size × (1000 − reduction) ÷ 1000, fraction of a unit dropped.
    public func latinSize(_ size: Double) -> Double {
        guard latinReduction != 0 else { return size }
        return ((size * Self.u).rounded() * Double(1000 - latinReduction) / 1000).rounded(.towardZero) / Self.u
    }

    /// A space's width in InPage's Nastaliq engine: the first of a row size × first ÷ 1000, later ones size ×
    /// (first + subsequent) ÷ 1000, then scaled by the font width; fractions of a unit dropped.
    public func nastaliqSpace(size: Double, widthPermille: Double, later: Bool) -> Double {
        let k = later ? firstSpace + subsequentSpace : firstSpace
        var w = ((size * Self.u).rounded() * Double(k) / 1000).rounded(.towardZero)
        if widthPermille != 1000 && widthPermille > 0 { w = (w * widthPermille / 1000).rounded(.towardZero) }
        return w / Self.u
    }

    /// The gap around a boxed run, from its ascent (points).
    public func boxGap(ascent: Double) -> Double {
        ((ascent * Self.u).rounded() * Double(boxGap) / 1000).rounded(.towardZero) / Self.u
    }

    /// Whether a run's emphasis takes the box gap: InPage applies it to emphasis values from 3 on (Box, Pattern,
    /// Reverse and Overline; the spell checker's mark is left out).
    public static func takesBoxGap(_ underline: Int) -> Bool { underline & 7 >= 3 }

    /// InPage's line metrics: 0.75 × size above the baseline and size × 7031 ÷ 20000 below it, for every font
    /// (the composer asks its Nastaliq engine with no font, seen exactly in every sample).
    public static func lineMetrics(size: Double) -> (a: Double, d: Double) {
        let s = (size * u).rounded()
        return ((s * 0.75).rounded(.towardZero) / u, (s * 7031 / 20000).rounded(.towardZero) / u)
    }
}

extension FontMapper {
    /// Unicode Nastaliq fonts that InPage shapes through Windows (with its auto kerning) rather than its own
    /// Nastaliq engine (the program's list).
    static let shapedNastaliq = ["AlQalam Alvi Nastaleeq", "Alvi Nastaleeq", "Faiz Nastaliq", "Jameel Noori Nastaleeq",
                                 "Amar Nastaleeq", "AlQalam Taj Nastaleeq", "Faiz Lahori Nastaleeq"]

    /// Whether InPage sets text in this Urdu font with its own Nastaliq engine (its own Nastaliq fonts), where the
    /// Nastaliq space widths apply. Hypothesis for which names: any Nastaliq name not on the shaped list.
    public static func isOwnNastaliq(_ name: String) -> Bool {
        if name.isEmpty { return true }
        return isNastaliqName(name) && !shapedNastaliq.contains { name.lowercased().hasPrefix($0.lowercased()) }
    }
}
