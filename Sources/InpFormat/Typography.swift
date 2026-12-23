import Foundation

/// The document's typography settings (Typographic Preferences). InPage keeps them as records of the first style
/// ("Normal"). Auto Line Spacing is the Normal style's paragraph record 0x7F96, so paragraphs that don't set
/// their own take it too.
public struct TypographyField: Sendable, Identifiable {
    public enum Kind: Sendable {
        /// Stored in tenths of a percent, shown as a percentage with at most one decimal.
        case percent
        /// Stored and shown as a whole number.
        case number
        /// 0 or 1.
        case flag
    }

    public let code: UInt16
    public let kind: Kind
    public let range: ClosedRange<Int>
    public let defaultValue: Int
    public var id: UInt16 { code }

    /// Spin step in stored units: 1% for percentages, 1 otherwise.
    public var step: Int { kind == .percent ? 10 : 1 }
    var signed: Bool { range.lowerBound < 0 }
}

public struct Typography: Equatable, Codable, Sendable {
    /// Stored values by record code. A code that's absent here is absent from the file.
    public var values: [UInt16: Int]

    public init(values: [UInt16: Int]) { self.values = values }

    // Ranges and defaults: InPage's dialog. The kashida priorities aren't in Lite's dialog: we show them
    // because our kashida engine uses them, with our own range.
    public static let fields: [TypographyField] = [
        .init(code: 0x0212, kind: .percent, range: 0...20000, defaultValue: 0),       // First Space Width
        .init(code: 0x0218, kind: .percent, range: 0...20000, defaultValue: 250),     // Subsequent Space Width
        .init(code: 0x7F96, kind: .percent, range: 0...20000, defaultValue: 500),     // Auto Line Spacing
        .init(code: 0x0216, kind: .percent, range: 0...500, defaultValue: 180),       // Reduce Latin Fontsize
        .init(code: 0x021E, kind: .percent, range: 0...500, defaultValue: 200),       // Character Space Extra
        .init(code: 0x0211, kind: .number, range: 0...20000, defaultValue: 10),       // Nastaliq Space priority
        .init(code: 0x020A, kind: .number, range: 0...20000, defaultValue: 10),       // Latin Space priority
        .init(code: 0x020B, kind: .number, range: 0...1000, defaultValue: 12),        // kashida: joining letters
        .init(code: 0x020C, kind: .number, range: 0...1000, defaultValue: 14),        // kashida: Ra and Ba
        .init(code: 0x020D, kind: .number, range: 0...1000, defaultValue: 16),        // kashida: Alef
        .init(code: 0x020E, kind: .number, range: 0...1000, defaultValue: 18),        // kashida: Ha
        .init(code: 0x020F, kind: .number, range: 0...1000, defaultValue: 20),        // kashida: Seen
        .init(code: 0x0203, kind: .percent, range: -1000...20000, defaultValue: 100), // Boxed: Above
        .init(code: 0x0204, kind: .percent, range: -1000...20000, defaultValue: 150), // Boxed: Below
        .init(code: 0x0206, kind: .percent, range: 0...20000, defaultValue: 70),      // Boxed: Text
        .init(code: 0x0207, kind: .percent, range: -1000...20000, defaultValue: 400), // Underline: Shift
        .init(code: 0x0208, kind: .percent, range: 0...20000, defaultValue: 70),      // Underline: Width
        .init(code: 0x0217, kind: .flag, range: 0...1, defaultValue: 1),              // Auto Kerning
        .init(code: 0x021B, kind: .flag, range: 0...1, defaultValue: 1),              // Auto Kashida
        .init(code: 0x0214, kind: .flag, range: 0...1, defaultValue: 0),              // Use Printer Widths
        .init(code: 0x0220, kind: .percent, range: 100...2000, defaultValue: 750),    // Footnote Size
        .init(code: 0x0221, kind: .number, range: -2000...2000, defaultValue: 250),   // Footnote Shift
        .init(code: 0x0223, kind: .number, range: 0...10, defaultValue: 1),           // Footnote Line Width
        .init(code: 0x0224, kind: .number, range: 0...1000, defaultValue: 500),       // Footnote Line Length
    ]

    public static func field(_ code: UInt16) -> TypographyField? { fields.first { $0.code == code } }

    /// The built-in values (Defaults button).
    public static let defaults = Typography(values: Dictionary(uniqueKeysWithValues: fields.map { ($0.code, $0.defaultValue) }))

    /// The value the dialog shows: the stored one; when the file has none, a checkbox reads as off (InPage treats
    /// a missing record as 0) and a number shows the built-in default.
    public subscript(code: UInt16) -> Int {
        get {
            if let v = values[code] { return v }
            guard let f = Self.field(code) else { return 0 }
            return f.kind == .flag ? 0 : f.defaultValue
        }
        set { values[code] = newValue }
    }

    /// The codes whose value differs from `old` (what OK writes).
    public func changes(from old: Typography) -> [UInt16] {
        Self.fields.map(\.code).filter { self[$0] != old[$0] }
    }

    /// A value as the dialog shows it: percentages as stored ÷ 10 with at most one decimal and a "%".
    public static func text(_ value: Int, kind: TypographyField.Kind) -> String {
        guard kind == .percent else { return String(value) }
        let whole = value / 10, tenth = abs(value % 10)
        let sign = value < 0 && whole == 0 ? "-" : ""
        return tenth == 0 ? "\(sign)\(whole)%" : "\(sign)\(whole).\(tenth)%"
    }

    /// Reads what the user typed: a percentage with or without "%", at most one decimal counted; nil when it
    /// isn't a number.
    public static func parse(_ text: String, kind: TypographyField.Kind) -> Int? {
        var t = text.trimmingCharacters(in: .whitespaces)
        if kind == .percent, t.hasSuffix("%") { t = String(t.dropLast()).trimmingCharacters(in: .whitespaces) }
        guard !t.isEmpty, let d = Double(t.replacingOccurrences(of: ",", with: ".")), d.isFinite else { return nil }
        if kind == .percent { return Int((d * 10).rounded()) }
        return d == d.rounded() ? Int(d) : nil
    }
}

extension MainPart {
    /// The typography settings held by the first style.
    public var typography: Typography {
        let recs = text.styles.first?.styleBody.records ?? []
        var out = [UInt16: Int]()
        for f in Typography.fields {
            guard let v = recs.first(where: { $0.code == f.code })?.u16 else { continue }
            out[f.code] = f.signed ? Int(Int16(bitPattern: v)) : Int(v)
        }
        return Typography(values: out)
    }

    /// Writes the settings that differ from the document's into the first style; the others stay as they are
    /// (absent ones stay absent). Returns the codes written.
    @discardableResult
    public mutating func setTypography(_ t: Typography) throws -> [UInt16] {
        let changed = t.changes(from: typography)
        for code in changed {
            try setTypographySetting(code, to: UInt16(truncatingIfNeeded: t[code]))
        }
        return changed
    }
}
