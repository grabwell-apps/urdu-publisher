import CoreGraphics
import Foundation

// The object rules of M112, matching InPage 4.1's behaviour as recorded in the feature map (PARITY F-04, F-13, F-20,
// F-23, F-27; not yet checked on Windows). No UI here: the app keeps the settings, shows the dialogs and messages.

/// Application Preferences › Arrow Keys Movement: how far the arrow keys move picked objects, with and without the
/// smaller-step key (InPage's Control, our Option), in points.
public enum ArrowKeyMovement {
    /// 1 mm and 0.1 mm, InPage 4.1's built-in values.
    public static let defaultStep = 72 / 25.4
    public static let defaultSmallStep = 7.2 / 25.4
    /// Both distances take 0–72 pt (0: the arrow keys don't move objects).
    public static let range = 0.0...72.0
    /// The defaults of the app before M112 (1 pt and 0.1 pt). A value an earlier version stored under the old key
    /// that is still one of these is taken as "never changed", so the new default applies.
    public static let oldDefaultStep = 1.0
    public static let oldDefaultSmallStep = 0.1

    /// A distance brought into 0–72 pt.
    public static func clamped(_ v: Double) -> Double {
        v.isFinite ? min(max(v, range.lowerBound), range.upperBound) : defaultStep
    }

    /// The step in use: the value stored under the current key when there is one; else a value an earlier version
    /// stored under the old key, unless it is still that version's default; else the built-in default.
    public static func step(stored: Double?, earlier: Double?, small: Bool) -> Double {
        if let s = stored { return clamped(s) }
        let old = small ? oldDefaultSmallStep : oldDefaultStep
        if let e = earlier, e > 0, abs(e - old) > 1e-9 { return clamped(e) }
        return small ? defaultSmallStep : defaultStep
    }
}

/// The Rotation tool with the keyboard: Up and Down turn the picked objects about the centre of the box around them
/// all, 1° a press (0.1° with the smaller-step key), Up anticlockwise. Left, Right and Delete do nothing with it.
public enum RotationKeys {
    public enum Key { case up, down, left, right, delete }

    /// The turn for a key, positive anticlockwise; nil for keys that do nothing with the Rotation tool.
    public static func degrees(for key: Key, fine: Bool) -> Double? {
        let step = fine ? 0.1 : 1
        switch key {
        case .up: return step
        case .down: return -step
        case .left, .right, .delete: return nil
        }
    }

    /// The centre of the box around all the rectangles (nil for none).
    public static func pivot(of rects: [CGRect]) -> CGPoint? {
        guard let first = rects.first else { return nil }
        let box = rects.dropFirst().reduce(first) { $0.union($1) }
        return CGPoint(x: box.midX, y: box.midY)
    }
}

/// Edit › Duplicate…: rows and columns of copies and the spacing between them.
public struct DuplicateGrid: Equatable {
    /// Rows and Columns take 1–500; each spacing −1,620 pt to +1,620 pt.
    public static let countRange = 1...500
    public static let spacingRange = -1620.0...1620.0
    /// The dialog opens with these each time (values aren't remembered): 2 rows, 1 column, no spacing.
    public static let opening = DuplicateGrid(rows: 2, columns: 1, rowGap: 0, columnGap: 0)
    /// The most objects a page (or master page) can hold: an object's number on its page is stored in 16 bits.
    public static let objectsPerPage = 65_535

    public var rows: Int
    public var columns: Int
    public var rowGap: Double
    public var columnGap: Double

    public init(rows: Int, columns: Int, rowGap: Double, columnGap: Double) {
        self.rows = rows; self.columns = columns; self.rowGap = rowGap; self.columnGap = columnGap
    }

    /// The values brought into their ranges, as OK takes them.
    public var clamped: DuplicateGrid {
        func count(_ n: Int) -> Int { min(max(n, Self.countRange.lowerBound), Self.countRange.upperBound) }
        func gap(_ g: Double) -> Double { g.isFinite ? min(max(g, Self.spacingRange.lowerBound), Self.spacingRange.upperBound) : 0 }
        return DuplicateGrid(rows: count(rows), columns: count(columns), rowGap: gap(rowGap), columnGap: gap(columnGap))
    }

    /// How many sets of copies the grid makes (every cell but the original's).
    public var copySets: Int { rows * columns - 1 }

    /// Where each set of copies goes, relative to the original: a grid of rows × columns with the original in the
    /// first cell; columns run to the left in right-to-left documents.
    public func offsets(width: Double, height: Double, rightToLeft: Bool) -> [CGSize] {
        var out: [CGSize] = []
        for r in 0..<rows {
            for c in 0..<columns where r > 0 || c > 0 {
                let x = Double(c) * (width + columnGap) * (rightToLeft ? -1 : 1)
                out.append(CGSize(width: x, height: Double(r) * (height + rowGap)))
            }
        }
        return out
    }

    /// Whether the copies fit: for each page, the objects it holds now plus `perSet` new objects for every set of
    /// copies must stay within `objectsPerPage`. When they don't, InPage's "Not enough Memory…" is shown and none
    /// are made.
    public func fits(pages: [(existing: Int, perSet: Int)]) -> Bool {
        pages.allSatisfy { p in
            let (made, over) = p.perSet.multipliedReportingOverflow(by: copySets)
            return !over && p.existing + made <= Self.objectsPerPage
        }
    }
}

/// Edit › Lock/Unlock Objects: when none of the picked objects is locked they are all locked; when all are, or some
/// are, they are all unlocked. Every picked object is set, master copies included.
public enum ObjectLocking {
    /// Whether the command locks (true) or unlocks (false) objects in these lock states.
    public static func locks(_ states: [Bool]) -> Bool { !states.contains(true) }
}

/// Insert › Object Lock…: any whole number is taken; no object needs to have it. The marker is typed all the same;
/// a marker whose number no object has holds nothing in place until an object with that number exists.
public enum ObjectLockNumber {
    /// The whole number typed (spaces around it allowed), or nil when it isn't one.
    public static func parse(_ text: String) -> Int? {
        let t = text.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return nil }
        return Int(t)
    }
}
