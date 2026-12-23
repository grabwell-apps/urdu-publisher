import Foundation

/// Edit › Preferences › Document: the document object's group-0 and group-1 settings that the Document
/// Preferences dialog shows.
public struct DocumentPreferences: Codable, Equatable {
    /// Units for lengths and for type: 0 inches, 1 picas, 2 points, 3 centimetres, 4 millimetres, 5 ciceros, 6 Q.
    public var generalUnits = 0, characterUnits = 2
    /// 1 2 3, i ii iii, I II III, Urdu numbers, Urdu letters, Arabic Abjad, a b c, A B C.
    public var pageNumberStyle = 0
    public var firstPageNumber = 1
    /// Snap distance in points.
    public var snapDistance: Double = 5.669
    /// Pasteboard beyond the page, across and down: a share of the page in thousandths, or a length in points.
    public var pasteboardAcross = Length.share(150), pasteboardDown = Length.points(70.866)
    public var guidesInFront = true
    public var rulersHidden = false
    /// Zero point of the rulers, in points from the page's top left.
    public var originX: Double = 0, originY: Double = 0
    /// Opening view, in thousandths (1000 = 100%).
    public var viewPermille = 1000

    public enum Length: Codable, Equatable {
        case points(Double)
        case share(Int)
    }

    public init() {}

    public static let unitNames = ["Inches", "Picas", "Points", "Centimetres", "Millimetres", "Ciceros", "Q"]
    public static let pageNumberStyleNames = ["1 2 3", "i ii iii", "I II III", "Urdu numbers", "Urdu letters",
                                              "Arabic Abjad", "a b c", "A B C"]

    init(_ recs: RecordList) {
        func i(_ c: UInt16) -> Int? { recs.first(c)?.u16.map(Int.init) }
        func pt(_ c: UInt16) -> Double? { recs.first(c)?.i32.map(points) }
        func length(_ c: UInt16) -> Length? {
            guard let v = recs.first(c)?.u32 else { return nil }
            return v >> 16 == 0x3FFF ? .share(Int(Int16(bitPattern: UInt16(v & 0xFFFF)))) : .points(points(Int32(bitPattern: v)))
        }
        let d = DocumentPreferences()
        generalUnits = i(0x0001) ?? d.generalUnits
        characterUnits = i(0x0002) ?? d.characterUnits
        pageNumberStyle = i(0x0003) ?? d.pageNumberStyle
        firstPageNumber = i(0x0104) ?? d.firstPageNumber
        snapDistance = pt(0x0100) ?? d.snapDistance
        pasteboardAcross = length(0x0101) ?? d.pasteboardAcross
        pasteboardDown = length(0x0102) ?? d.pasteboardDown
        guidesInFront = (i(0x0103) ?? 1) != 0
        viewPermille = i(0x0112) ?? d.viewPermille
        rulersHidden = (i(0x0113) ?? 1) == 0       // 1: visible (hypothesis; every sample has 1)
        originX = pt(0x0114) ?? 0
        originY = pt(0x0115) ?? 0
    }
}

extension MainPart {
    public var documentPreferences: DocumentPreferences { DocumentPreferences(document.records) }

    /// Writes the preferences into the document object. Returns whether anything changed.
    @discardableResult
    public mutating func setDocumentPreferences(_ p: DocumentPreferences) -> Bool {
        let before = document
        func units(_ pt: Double) -> Int { Int((pt * 2000).rounded()) }
        func length(_ l: DocumentPreferences.Length) -> Int {
            switch l {
            case .points(let v): return units(v)
            case .share(let s): return Int(Int32(bitPattern: 0x3FFF_0000 | UInt32(UInt16(bitPattern: Int16(clamping: s)))))
            }
        }
        setDocumentValue(0x0001, p.generalUnits, bytes: 2)
        setDocumentValue(0x0002, p.characterUnits, bytes: 2)
        setDocumentValue(0x0003, p.pageNumberStyle, bytes: 2)
        setDocumentValue(0x0100, units(p.snapDistance), bytes: 4)
        setDocumentValue(0x0101, length(p.pasteboardAcross), bytes: 4)
        setDocumentValue(0x0102, length(p.pasteboardDown), bytes: 4)
        setDocumentValue(0x0103, p.guidesInFront ? 1 : 0, bytes: 2)
        setDocumentValue(0x0104, p.firstPageNumber, bytes: 2)
        setDocumentValue(0x0112, p.viewPermille, bytes: 2)
        setDocumentValue(0x0113, p.rulersHidden ? 0 : 1, bytes: 2)
        setDocumentValue(0x0114, units(p.originX), bytes: 4)
        setDocumentValue(0x0115, units(p.originY), bytes: 4)
        return document != before
    }
}
