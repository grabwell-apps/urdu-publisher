import Foundation

/// Lengths in the file are 1/2000 of a point.
public let unitsPerPoint: Double = 2000

@inline(__always) public func points(_ units: Int32) -> Double { Double(units) / unitsPerPoint }
@inline(__always) public func points(_ units: UInt32) -> Double { Double(units) / unitsPerPoint }

/// Document-wide page setup, from the document object's group-1 records.
public struct PageSetup: Equatable {
    public var width: Double = 595.28, height: Double = 841.89
    public var marginLeft: Double = 36, marginTop: Double = 36, marginRight: Double = 36, marginBottom: Double = 36
    public var columns = 1
    public var gutter: Double = 12
    public var doubleSided = false
    public var facingPages = false
    public var firstPageNumber = 1
    /// Document direction (0x0111: 1 right to left).
    public var rightToLeft = true

    public init() {}

    init(_ recs: RecordList) {
        func p(_ c: UInt16) -> Double? { recs.first(c)?.i32.map(points) }
        width = p(0x0106) ?? width; height = p(0x0107) ?? height
        marginLeft = p(0x0108) ?? marginLeft; marginTop = p(0x0109) ?? marginTop
        marginRight = p(0x010A) ?? marginRight; marginBottom = p(0x010B) ?? marginBottom
        columns = Int(recs.first(0x0305)?.u16 ?? 1)
        gutter = p(0x0306) ?? gutter
        doubleSided = (recs.first(0x010C)?.u16 ?? 0) != 0
        facingPages = (recs.first(0x010F)?.u16 ?? 0) != 0
        firstPageNumber = Int(recs.first(0x0104)?.u16 ?? 1)
        rightToLeft = (recs.first(0x0111)?.u16 ?? 1) == 1
    }

    /// Whether a group is a left-hand page: by its place in the file, odd groups in a right-to-left document and
    /// even groups in a left-to-right one. On such a page the inside margin (0x0108) is on the right and the
    /// outside margin (0x010A) on the left.
    public static func isLeftHand(group: Int, rightToLeft: Bool) -> Bool {
        rightToLeft ? group % 2 == 1 : group % 2 == 0
    }

    /// The margins at a page's left and right edges. Mirrored on left-hand pages of double-sided documents only.
    public func edgeMargins(group: Int) -> (left: Double, right: Double) {
        doubleSided && Self.isLeftHand(group: group, rightToLeft: rightToLeft)
            ? (marginRight, marginLeft) : (marginLeft, marginRight)
    }

    /// A page's margin box (x, y, width, height in points): what guides 1-4 show and what a text box without
    /// geometry of its own fills.
    public func marginBox(group: Int) -> (x: Double, y: Double, width: Double, height: Double) {
        let m = edgeMargins(group: group)
        return (m.left, marginTop, width - m.left - m.right, height - marginTop - marginBottom)
    }
}

/// One segment of a stored line.
public struct StoredSegment: Equatable {
    public var kind: UInt16
    public var position: UInt16
    /// Byte offsets within the line's text.
    public var start: Int, end: Int
    /// Left and right edges from the column's left edge, in points.
    public var left: Double, right: Double
    public var count: UInt16
    /// Kashidas the segment is stretched by (offset 18).
    public var kashidas: UInt16 = 0
    public var justification: Int32
    /// Auto Kerning's carry at the segment's end (offset 30; 0xC0000001 none, 0xC0000002 underlined).
    public var carry: UInt32 = 0xC000_0001
}

/// A stored (composed) line.
public struct StoredLine: Equatable {
    /// Where the line's text starts in the whole text, in UTF-16 units.
    public var textStart: Int
    public var textLength: Int
    public var height: Double
    /// Baseline distance from the line's top.
    public var baseline: Double
    public var available: Double
    public var segments: [StoredSegment]
    /// Short records: no segments, a whole column's height (an empty frame or space taken by an object).
    public var isSpacer: Bool { segments.isEmpty }
}

/// One column of one text box, as list A records it, with the lines that fill it.
public struct StoredFrame: Equatable {
    public var group: Int
    public var object: Int
    public var column: Int
    public var width: Double
    public var height: Double
    public var used: Double
    public var lines: [StoredLine]
}

public struct StoredStory: Equatable {
    public var frames: [StoredFrame]
    /// Text range (UTF-16 units) the story's lines cover.
    public var textRange: Range<Int>
}

/// A placed object with its records merged over those of the master object it comes from (record 0x0080).
public struct PlacedObject: Equatable {
    public var group: Int
    public var index: Int
    public var kind: UInt16
    public var records: [UInt16: Record]
    public var link: [UInt8]?

    public func value(_ code: UInt16) -> Record? { records[code] }
    public func points(_ code: UInt16) -> Double? { records[code]?.i32.map(InpFormat.points) }

    /// Object geometry (records 0x7E00–0x7E03) in points, if set.
    public var frame: (x: Double, y: Double, width: Double, height: Double)? {
        guard let x = points(0x7E00), let y = points(0x7E01), let w = points(0x7E02), let h = points(0x7E03),
              w > 0 || h > 0 else { return nil }
        return (x, y, w, h)
    }
    /// Rotation in degrees (record 0x7E1A, thousandths of a degree).
    public var rotation: Double { Double(records[0x7E1A]?.i32 ?? 0) / 1000 }
    /// For pictures: the picture part's name from record 0x0500.
    public var pictureName: String? {
        guard kind == 5, let p = records[0x0500]?.payload else { return nil }
        let units = stride(from: 0, to: p.count - 1, by: 2).map { p.u16(at: $0) }
        return String(decoding: units.prefix { $0 != 0 }, as: UTF16.self)
    }
    /// The file a picture was imported from (0x0500's second string), when recorded.
    public var picturePath: String? {
        guard kind == 5, let p = records[0x0500]?.payload else { return nil }
        let units = stride(from: 0, to: p.count - 1, by: 2).map { p.u16(at: $0) }
        guard let end = units.firstIndex(of: 0), end + 1 < units.count else { return nil }
        let path = String(decoding: units[(end + 1)...].prefix { $0 != 0 }, as: UTF16.self)
        return path.isEmpty ? nil : path
    }
    public var columns: Int { Int(records[0x0305]?.u16 ?? 1) }
    /// For pictures: where the picture itself goes, in points (InPage's rule). It is drawn at
    /// its natural size (0x0503/0x0504) times its scale (0x0508/0x0509, tenths of a percent; 100% when missing),
    /// never fitted to the frame. Its top is the frame's top plus the down offset (0x0502). Across, the offset
    /// (0x0501) runs from the frame's left edge in a left-to-right document and from its right edge in a
    /// right-to-left one. The frame clips it. Nil when the natural size isn't recorded.
    public func pictureBox(rightToLeft: Bool) -> (x: Double, y: Double, width: Double, height: Double)? {
        guard kind == 5, let f = frame, let w = points(0x0503), let h = points(0x0504), w > 0, h > 0 else { return nil }
        let sx = Double(records[0x0508]?.u16 ?? 1000) / 1000, sy = Double(records[0x0509]?.u16 ?? 1000) / 1000
        let dw = w * (sx > 0 ? sx : 1), dh = h * (sy > 0 ? sy : 1)
        let across = points(0x0501) ?? 0
        let x = rightToLeft ? f.x + f.width - across - dw : f.x + across
        return (x, f.y + (points(0x0502) ?? 0), dw, dh)
    }
    /// Picture frame shape (0x0505): 0 rectangle, 1 ellipse, 2 rounded rectangle, 6 and 7 polygon.
    public var frameShape: Int { Int(records[0x0505]?.u16 ?? 0) }
    /// Corner radius of a rounded frame (0x0506), in points; 18 pt when missing.
    public var cornerRadius: Double { points(0x0506) ?? 18 }
    /// What the frame holds (0x050A): 0 nothing, 4 a bitmap, 8 a metafile.
    public var pictureSource: Int { Int(records[0x050A]?.u16 ?? 0) }
    /// A frame drawn without its picture (0x050C not 0).
    public var frameOnly: Bool { (records[0x050C]?.u16 ?? 0) != 0 }
    /// Rotation of the picture inside its frame (0x050F, thousandths of a degree, positive anticlockwise).
    public var pictureRotation: Double { Double(records[0x050F]?.i32 ?? 0) / 1000 }
    /// Brightness (0x0510) and contrast (0x0511) of a bitmap picture, −1…1 (stored −1,000…1,000).
    public var pictureBrightness: Double { Double(Int16(bitPattern: records[0x0510]?.u16 ?? 0)) / 1000 }
    public var pictureContrast: Double { Double(Int16(bitPattern: records[0x0511]?.u16 ?? 0)) / 1000 }
    /// Mirrored left to right (0x0512) and top to bottom (0x0513).
    public var pictureMirror: (across: Bool, down: Bool) {
        ((records[0x0512]?.u16 ?? 0) != 0, (records[0x0513]?.u16 ?? 0) != 0)
    }
}

public struct PageInfo: Equatable {
    /// Object group number (0 pasteboard, 1 master, 2… pages: hypothesis consistent with every sample).
    public var group: Int
    public var objects: [PlacedObject]
}

extension MainPart {
    public var pageSetup: PageSetup { PageSetup(document.records) }

    /// View › Facing Pages: the document's own setting (0x010F), kept in order of code. InPage keeps it only for
    /// double-sided documents.
    public mutating func setFacingPages(_ on: Bool) {
        guard case .parsed(var recs) = document.records else { return }
        let r = Record(code: 0x010F, u16: on ? 1 : 0)
        if let i = recs.firstIndex(where: { $0.code == 0x010F }) { recs[i] = r }
        else { recs.insert(r, at: recs.firstIndex { $0.code > 0x010F } ?? recs.count) }
        document.records = .parsed(recs)
    }

    /// Facing-pages spreads: an even-numbered page opens a spread with the page after it; any other page stands
    /// alone. With pages numbered from 1: page 1 alone, then 2 and 3, 4 and 5, … Indexes into `pages`.
    public static func spreads(pageCount n: Int, firstNumber: Int) -> [[Int]] {
        var out: [[Int]] = [], i = 0
        while i < n {
            if (firstNumber + i) % 2 == 0 && i + 1 < n { out.append([i, i + 1]); i += 2 } else { out.append([i]); i += 1 }
        }
        return out
    }

    /// Objects of one group, each merged with the master object it refers to.
    public func placedObjects(group g: Int) -> [PlacedObject] {
        guard g < groups.count else { return [] }
        return groups[g].objects.enumerated().map { i, o in
            var recs: [UInt16: Record] = [:]
            if let base = o.records.first(0x0080)?.u32, base != 0xFFFF_FFFF {
                let bg = Int(base >> 16), bi = Int(base & 0xFFFF)
                if bg < groups.count, bi < groups[bg].objects.count {
                    for r in groups[bg].objects[bi].records.records { recs[r.code] = r }
                }
            }
            for r in o.records.records { recs[r.code] = r }
            return PlacedObject(group: g, index: i, kind: o.kind, records: recs, link: o.link)
        }
    }

    /// The first page's group: after the pasteboard and the master pages (one, or two when double sided). The
    /// 178-byte block holds it at offset 48 (seen 2 in every single-sided sample).
    public var firstPageGroup: Int {
        let g = settings.count >= 50 ? Int(settings.u16(at: 48)) : 0
        return (2..<max(3, groups.count)).contains(g) ? g : 2
    }

    /// The master pages in order: one, or the right-hand and left-hand masters of a double-sided document.
    public var masterPages: [PageInfo] {
        (1..<min(firstPageGroup, groups.count)).map { PageInfo(group: $0, objects: placedObjects(group: $0)) }
    }

    /// Pages in order.
    public var pages: [PageInfo] {
        (firstPageGroup..<max(firstPageGroup, groups.count)).map { PageInfo(group: $0, objects: placedObjects(group: $0)) }
    }

    /// Text as UTF-16 code units (InPage 3 and Lite files). Older files use an 8-bit encoding (see `LegacyText`).
    public var isUnicodeText: Bool { version >= 3 && text.version >= 0x30002 }

    public var textUnits: [UInt16] {
        if !isUnicodeText { return LegacyText.decode(legacyTextBytes) }
        let b = text.chunks.flatMap { $0 }
        return stride(from: 0, to: b.count - 1, by: 2).map { b.u16(at: $0) }
    }

    public static func parseLine(_ l: LineRecord, start: Int) -> StoredLine {
        let b = l.body
        var line = StoredLine(textStart: start, textLength: Int(l.textLength) / 2, height: points(l.height),
                              baseline: 0, available: 0, segments: [])
        guard b.count >= 16 else { return line }
        line.baseline = points(b.i32(at: 0))
        line.available = points(b.i32(at: 12))
        let n = Int(b.u16(at: 4))
        guard b.count >= 16 + 34 * n else { return line }
        for k in 0..<n {
            let o = 16 + 34 * k
            line.segments.append(StoredSegment(kind: b.u16(at: o), position: b.u16(at: o + 2),
                                               start: Int(b.u16(at: o + 4)), end: Int(b.u16(at: o + 6)),
                                               left: points(b.i32(at: o + 8)), right: points(b.i32(at: o + 12)),
                                               count: b.u16(at: o + 16), kashidas: b.u16(at: o + 18),
                                               justification: b.i32(at: o + 22), carry: b.u32(at: o + 30)))
        }
        return line
    }

    /// The stored layout of the document's lists: stories, their frames (columns) and lines, in order.
    /// List A's frames are filled by list B's lines in order until each frame's used height is reached; an entry
    /// with no size closes a story (seen in every sample).
    public var storedStories: [StoredStory] {
        let lists = text.documentLists
        var stories: [StoredStory] = [], frames: [StoredFrame] = []
        var li = 0, textPos = 0, storyStart = 0
        func take(height: UInt32) -> [StoredLine] {
            var out: [StoredLine] = [], sum: UInt32 = 0
            while li < lists.lines.count, sum < height {
                let l = lists.lines[li]
                out.append(MainPart.parseLine(l, start: textPos))
                sum += l.height; textPos += Int(l.textLength) / 2; li += 1
            }
            return out
        }
        for f in lists.frames {
            let b = f.body
            let width = b.count >= 8 ? points(b.i32(at: 4)) : 0, colHeight = b.count >= 8 ? points(b.i32(at: 0)) : 0
            if width == 0 && colHeight == 0 {
                // Story end: lines still owed to it (e.g. spacer lines) belong to the story's last frame.
                let rest = take(height: f.height)
                if !rest.isEmpty, !frames.isEmpty { frames[frames.count - 1].lines += rest }
                stories.append(StoredStory(frames: frames, textRange: storyStart..<textPos))
                frames = []; storyStart = textPos
                continue
            }
            frames.append(StoredFrame(group: b.count >= 20 ? Int(b.u16(at: 18)) : 0,
                                      object: b.count >= 18 ? Int(b.u16(at: 16)) : 0,
                                      column: b.count >= 34 ? Int(b.u16(at: 32)) : 0,
                                      width: width, height: colHeight, used: points(f.height),
                                      lines: take(height: f.height)))
        }
        if !frames.isEmpty { stories.append(StoredStory(frames: frames, textRange: storyStart..<textPos)) }
        return stories
    }
}
