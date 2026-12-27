import CoreGraphics
import Foundation
import Testing
@testable import Composer
@testable import InpFormat

/// M112 objects: InPage 4.1's arrow-key distances, turning with the arrow keys, Duplicate's ranges, Lock/Unlock with
/// a mix, Object Lock with any number, and linking to a box in the middle of an empty chain.
@Suite struct ObjectRulesTests {
    private func blank() throws -> InpFile { try InpFile(bytes: try NewDocument.make(NewDocumentSettings()).bytes()) }

    @Test func arrowKeyDistances() {
        let mm = 72 / 25.4
        #expect(abs(ArrowKeyMovement.step(stored: nil, earlier: nil, small: false) - mm) < 1e-9)
        #expect(abs(ArrowKeyMovement.step(stored: nil, earlier: nil, small: true) - mm / 10) < 1e-9)
        // Values kept by earlier versions: their defaults give way to the new ones, anything else is kept.
        #expect(abs(ArrowKeyMovement.step(stored: nil, earlier: 1, small: false) - mm) < 1e-9)
        #expect(abs(ArrowKeyMovement.step(stored: nil, earlier: 0.1, small: true) - mm / 10) < 1e-9)
        #expect(ArrowKeyMovement.step(stored: nil, earlier: 3, small: false) == 3)
        #expect(ArrowKeyMovement.step(stored: nil, earlier: 0.5, small: true) == 0.5)
        #expect(ArrowKeyMovement.step(stored: nil, earlier: 200, small: false) == 72)
        // The current key wins, 1 pt included; 0–72 pt.
        #expect(ArrowKeyMovement.step(stored: 1, earlier: 5, small: false) == 1)
        #expect(ArrowKeyMovement.step(stored: 0, earlier: nil, small: false) == 0)
        #expect(ArrowKeyMovement.step(stored: 100, earlier: nil, small: true) == 72)
        #expect(ArrowKeyMovement.clamped(-4) == 0)
    }

    @Test func rotationKeys() throws {
        #expect(RotationKeys.degrees(for: .up, fine: false) == 1)
        #expect(RotationKeys.degrees(for: .down, fine: false) == -1)
        #expect(RotationKeys.degrees(for: .up, fine: true) == 0.1)
        #expect(RotationKeys.degrees(for: .down, fine: true) == -0.1)
        for k in [RotationKeys.Key.left, .right, .delete] { #expect(RotationKeys.degrees(for: k, fine: false) == nil) }
        #expect(RotationKeys.pivot(of: []) == nil)
        let rects = [CGRect(x: 0, y: 0, width: 10, height: 10), CGRect(x: 30, y: 20, width: 10, height: 20)]
        #expect(RotationKeys.pivot(of: rects) == CGPoint(x: 20, y: 20))

        // Two boxes turned about the centre of the box around both: each turns by 1°, and that centre stays put.
        var f = try blank()
        let g = f.main.firstPageGroup
        let a0 = f.main.addObject(.graphicBox(shape: 0), group: g, bounds: ObjectBounds(x: 100, y: 100, width: 60, height: 40))
        let b0 = f.main.addObject(.graphicBox(shape: 0), group: g, bounds: ObjectBounds(x: 300, y: 200, width: 40, height: 40))
        let a = try #require(a0), b = try #require(b0)
        func rect(_ r: ObjectRef) -> CGRect? { f.main.placedObjects(group: r.group)[r.index].bounds }
        let ra = try #require(rect(a)), rb = try #require(rect(b))
        let pivot = try #require(RotationKeys.pivot(of: [ra, rb]))
        let up = try #require(RotationKeys.degrees(for: .up, fine: false)), fineDown = try #require(RotationKeys.degrees(for: .down, fine: true))
        for _ in 0..<3 { f.main.rotateObjects([a, b], about: (pivot.x, pivot.y), by: up) }
        f.main.rotateObjects([a, b], about: (pivot.x, pivot.y), by: fineDown)
        let again = try InpFile(bytes: try f.bytes())
        for r in [a, b] { #expect(abs(again.main.placedObjects(group: r.group)[r.index].rotation - 2.9) < 0.001) }
        // Boxes keep their size; their centres turned about the pivot, so the midpoint of the two stays.
        let ca = try #require(again.main.placedObjects(group: g)[a.index].bounds), cb = try #require(again.main.placedObjects(group: g)[b.index].bounds)
        #expect(abs(ca.width - 60) < 0.01 && abs(cb.height - 40) < 0.01)
        let d0 = hypot(130 - pivot.x, 120 - pivot.y), d1 = hypot(ca.midX - pivot.x, ca.midY - pivot.y)
        #expect(abs(d0 - d1) < 0.01 && abs(ca.midX - 130) > 0.5)
    }

    @Test func duplicateGrid() {
        #expect(DuplicateGrid.opening == DuplicateGrid(rows: 2, columns: 1, rowGap: 0, columnGap: 0))
        let big = DuplicateGrid(rows: 900, columns: 0, rowGap: 2000, columnGap: -5000).clamped
        #expect(big == DuplicateGrid(rows: 500, columns: 1, rowGap: 1620, columnGap: -1620))
        let g = DuplicateGrid(rows: 3, columns: 4, rowGap: 10, columnGap: 5)
        #expect(g.copySets == 11)
        let ltr = g.offsets(width: 20, height: 30, rightToLeft: false), rtl = g.offsets(width: 20, height: 30, rightToLeft: true)
        #expect(ltr.count == 11 && ltr[0] == CGSize(width: 25, height: 0) && ltr[3] == CGSize(width: 0, height: 40))
        #expect(rtl[0] == CGSize(width: -25, height: 0))
        // A page holds at most 65,535 objects; too many copies and none are made.
        #expect(DuplicateGrid.opening.fits(pages: [(existing: 10, perSet: 3)]))
        let most = DuplicateGrid(rows: 500, columns: 500, rowGap: 0, columnGap: 0)
        #expect(!most.fits(pages: [(existing: 10, perSet: 1)]))
        #expect(DuplicateGrid(rows: 500, columns: 131, rowGap: 0, columnGap: 0).fits(pages: [(existing: 36, perSet: 1)]))
        #expect(!DuplicateGrid(rows: 500, columns: 131, rowGap: 0, columnGap: 0).fits(pages: [(existing: 37, perSet: 1)]))
        #expect(!most.fits(pages: [(existing: 1, perSet: 1), (existing: 0, perSet: Int.max)]))
    }

    /// Lock/Unlock: none locked → all locked; all or some locked → all unlocked, copies of master objects too.
    @Test func lockUnlockWithAMix() throws {
        #expect(ObjectLocking.locks([]) && ObjectLocking.locks([false, false]))
        #expect(!ObjectLocking.locks([true, false]) && !ObjectLocking.locks([true, true]))
        var f = try blank()
        let m0 = f.main.addObject(.graphicBox(shape: 0), group: 1, bounds: ObjectBounds(x: 40, y: 40, width: 60, height: 30))
        let m = try #require(m0)
        let copy = try #require(f.main.masterCopies(of: m).first)
        let own0 = f.main.addObject(.graphicBox(shape: 1), group: copy.group, bounds: ObjectBounds(x: 200, y: 200, width: 30, height: 30))
        let own = try #require(own0)
        func locked(_ r: ObjectRef, _ main: MainPart) -> Bool { main.placedObjects(group: r.group)[r.index].isLocked }
        #expect(locked(copy, f.main) && !locked(own, f.main))
        let lock = ObjectLocking.locks([locked(copy, f.main), locked(own, f.main)])
        #expect(!lock)
        f.main.modifyObjects([copy, own], [0x7E04: lock ? 1 : 0])
        let again = try InpFile(bytes: try f.bytes())
        #expect(!locked(copy, again.main) && !locked(own, again.main))
        #expect(again.main.placedObjects(group: copy.group)[copy.index].isMasterCopy)
        // Now none is locked: the same command locks both.
        #expect(ObjectLocking.locks([locked(copy, again.main), locked(own, again.main)]))
    }

    /// Object Lock takes any whole number; a marker whose number no object has is typed and holds nothing.
    @Test func objectLockAnyNumber() throws {
        #expect(ObjectLockNumber.parse("12") == 12 && ObjectLockNumber.parse(" 7 ") == 7)
        #expect(ObjectLockNumber.parse("-3") == -3 && ObjectLockNumber.parse("4000000") == 4_000_000)
        #expect(ObjectLockNumber.parse("") == nil && ObjectLockNumber.parse("1.5") == nil && ObjectLockNumber.parse("abc") == nil)
        var f = try blank()
        let cal = Calibration.defaults(fontNames: FormatResolver(f.main).fontNames)
        let start = try #require(f.main.storyIndexes.first?.textRange.lowerBound)
        try StoryComposer().edit(&f.main, replacing: start..<start, with: MainPart.objectLockText(4_000_000), calibration: cal)
        #expect(f.main.objectLockMarkers.map(\.number) == [4_000_000])
        #expect(f.main.anchorableObject(numbered: 4_000_000) == nil)
        let before = ObjectAnchors.places(f.main)
        try StoryComposer().edit(&f.main, replacing: start..<start, with: Array("\u{0627}\u{0631}\u{062F}\u{0648}\r".utf16), calibration: cal)
        let objects = f.main.groups.map(\.objects.count)
        ObjectAnchors.follow(&f.main, from: before, calibration: cal)
        #expect(f.main.groups.map(\.objects.count) == objects)
        _ = try InpFile(bytes: try f.bytes())
    }

    /// Linking to a box in the middle of an empty chain detaches it and the boxes after it, then links; a chain
    /// holding text is refused with InPage's message; a box's own chain is refused.
    @Test func linkIntoTheMiddleOfAnEmptyChain() throws {
        var f = try blank()
        let cal = Calibration.defaults(fontNames: FormatResolver(f.main).fontNames)
        let g = f.main.firstPageGroup
        func box(_ x: Double) throws -> (ref: ObjectRef, storyStart: Int) {
            let made = f.main.addTextBox(group: g, bounds: ObjectBounds(x: x, y: 300, width: 80, height: 100))
            return try #require(made)
        }
        let a = try box(40)
        StoryComposer.recompose(&f.main, storiesStartingAt: [a.storyStart], calibration: cal)
        try StoryComposer().edit(&f.main, replacing: a.storyStart..<a.storyStart, with: Array(String(repeating: "word ", count: 80).utf16))
        let b = try box(140), c = try box(240), e = try box(340)
        func chain(_ r: ObjectRef) -> [ObjectRef] { f.main.storyIndex(of: r).map { f.main.chainBoxes(story: $0) } ?? [] }
        guard case .linked = f.main.linkTextBoxes(from: b.ref, to: c.ref) else { Issue.record("b→c"); return }
        guard case .linked = f.main.linkTextBoxes(from: c.ref, to: e.ref) else { Issue.record("c→e"); return }
        #expect(chain(b.ref) == [b.ref, c.ref, e.ref])
        // A box can't link into its own chain.
        #expect(f.main.linkTextBoxes(from: b.ref, to: e.ref) == .refused)
        let stories = f.main.storyIndexes.count
        // c is in the middle of the empty chain b > c > e: c and e leave it and follow a.
        let result = f.main.linkTextBoxes(from: a.ref, to: c.ref)
        guard case .linked(let starts) = result else { Issue.record("a→c: \(result)"); return }
        #expect(starts.count == 2 && f.main.storyIndexes.count == stories)
        StoryComposer.recompose(&f.main, storiesStartingAt: starts, calibration: cal)
        #expect(chain(a.ref) == [a.ref, c.ref, e.ref] && chain(b.ref) == [b.ref])
        let ai = try #require(f.main.storyIndex(of: a.ref)), bi = try #require(f.main.storyIndex(of: b.ref))
        #expect(f.main.storyIndexes[ai].textRange.count > 1 && f.main.storyIndexes[bi].textRange.count == 1)
        // The text flows on into c.
        let inC = f.main.storedStories[ai].frames.filter { $0.object == c.ref.index }.flatMap(\.lines)
        #expect(!inC.isEmpty)
        // Chains holding text are refused with the message, the first box or one in the middle alike.
        #expect(f.main.linkTextBoxes(from: b.ref, to: a.ref) == .chainHasText)
        #expect(f.main.linkTextBoxes(from: b.ref, to: e.ref) == .chainHasText)
        let again = try InpFile(bytes: try f.bytes())
        let ri = try #require(again.main.storyIndex(of: a.ref))
        #expect(again.main.chainBoxes(story: ri) == [a.ref, c.ref, e.ref])
    }
}
