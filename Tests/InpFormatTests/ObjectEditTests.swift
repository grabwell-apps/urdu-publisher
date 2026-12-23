import Foundation
import Testing
@testable import Composer
@testable import InpFormat

/// The arrow tool's edits and the object records the painter reads.
@Suite struct ObjectEditTests {
    func lite() throws -> InpFile? {
        guard let url = Samples.named("lite-sample-1.inp") else { return nil }
        return try InpFile(bytes: [UInt8](try Data(contentsOf: url)))
    }

    /// Lines keep their start and a signed offset to the end (seen: a horizontal line runs to the left).
    @Test func linesAndPolygons() throws {
        guard let f = try lite() else { return }
        let objects = f.main.placedObjects(group: 2)
        let line = try #require(objects.first { $0.index == 41 })
        let e = try #require(line.lineEnds)
        #expect(e.end.x < e.start.x && e.end.y == e.start.y)
        #expect(line.bounds?.height == 0 && (line.bounds?.width ?? 0) > 400)
        let poly = try #require(objects.first { $0.index == 26 })
        #expect(poly.polygon?.count == 4 && poly.polygon?.first?.kind == 6 && poly.polygon?.last?.kind == 3)
        #expect(poly.polygon?.first?.point.x == poly.bounds?.minX)
    }

    /// : a master object's copies on the pages; moving the master takes back a place a copy was given.
    @Test func masterCopiesFollowTheMaster() throws {
        var f = try InpFile(bytes: try NewDocument.make(NewDocumentSettings()).bytes())
        let added = f.main.addObject(.graphicBox(shape: 0), group: 1, bounds: ObjectBounds(x: 40, y: 40, width: 60, height: 30))
        let m = try #require(added)
        let copies = f.main.masterCopies(of: m)
        #expect(!copies.isEmpty && copies.allSatisfy { $0.group >= f.main.firstPageGroup })
        #expect(f.main.masterCopies(of: copies[0]).isEmpty)
        f.main.setObjectBounds([copies[0]: ObjectBounds(x: 200, y: 200, width: 60, height: 30)])
        #expect(f.main.placedObjects(group: copies[0].group)[copies[0].index].frame?.x == 200)
        f.main.setObjectBounds([m: ObjectBounds(x: 50, y: 40, width: 60, height: 30)])
        f.main.resetCopyGeometry(of: [m])
        let back = try InpFile(bytes: try f.bytes())
        #expect(back.main.placedObjects(group: copies[0].group)[copies[0].index].frame?.x == 50)
    }

    /// Moving a box and a line, then saving and reading back.
    @Test func moveAndResizeRoundTrip() throws {
        guard var f = try lite() else { return }
        let box = ObjectRef(group: 2, index: 29), line = ObjectRef(group: 2, index: 41)
        let lineBefore = try #require(f.main.placedObjects(group: 2)[41].lineEnds)
        f.main.setObjectBounds([box: ObjectBounds(x: 100, y: 500, width: 200, height: 120),
                                line: ObjectBounds(x: lineBefore.start.x + 10, y: lineBefore.start.y, width: -300, height: 0)])
        let again = try InpFile(bytes: try f.bytes())
        let o = again.main.placedObjects(group: 2)
        #expect(o[29].frame.map { [$0.x, $0.y, $0.width, $0.height] } == [100, 500, 200, 120])
        let e = try #require(o[41].lineEnds)
        #expect(abs(e.start.x - lineBefore.start.x - 10) < 0.001 && abs(e.end.x - e.start.x + 300) < 0.001)
        #expect(!f.main.storiesOn(groups: [2]).isEmpty)
    }

    /// Deleting: a line goes (later objects move up one place); a text box goes with the story it holds alone,
    /// and the stories after it keep their text and boxes.
    @Test func deleteObjects() throws {
        guard var f = try lite() else { return }
        let n = f.main.groups[2].objects.count
        let next = f.main.groups[2].objects[42].records
        let stories = f.main.storyIndexes, units = f.main.textUnits
        let own = try #require(stories.first { s in s.frames.contains { f.main.text.documentLists.frames[$0.entry].body.u16(at: 16) == 29 } })
        let after = Array(units[own.textRange.upperBound...])
        let done = f.main.deleteObjects([ObjectRef(group: 2, index: 41), ObjectRef(group: 2, index: 29)])
        #expect(done == 2)
        #expect(f.main.groups[2].objects.count == n - 2)
        #expect(f.main.groups[2].objects[40].records == next)
        #expect(f.main.groups[2].objects[40].id == 2 << 16 | 40)
        #expect(f.main.storyIndexes.count == stories.count - 1)
        #expect(Array(f.main.textUnits[own.textRange.lowerBound...]) == after)
        // The story after it still names its box (index 31 became 30).
        let moved = f.main.storyIndexes.first { $0.textRange.lowerBound == own.textRange.lowerBound }
        #expect(moved.map { f.main.text.documentLists.frames[$0.frames[0].entry].body.u16(at: 16) } == 30)
        _ = try InpFile(bytes: try f.bytes())
    }

    /// The Modify dialogs' records: lock 0x7E04, don't print 0x7E17, template 0x7E18,
    /// hatch 0x7E19, border inside/outside 0x7E07.
    @Test func objectSwitches() throws {
        guard var f = try lite() else { return }
        let ref = ObjectRef(group: 2, index: 29)
        f.main.setObjectValue(ref, 0x7E04, 1, bytes: 2)
        f.main.setObjectValue(ref, 0x7E17, 1, bytes: 2)
        f.main.setObjectValue(ref, 0x7E19, 5, bytes: 2)
        let o = f.main.placedObjects(group: 2)[29]
        #expect(o.isLocked && o.doesNotPrint && !o.isTemplate && o.hatch == 5)
    }

    /// The tools' new objects: kinds and records as InPage's own; a master object gets a locked copy on each of its
    /// pages; the next object number moves on.
    @Test func newObjects() throws {
        var f = NewDocument.make({ var s = NewDocumentSettings(); s.pages = 2; return s }())
        let serial = f.main.text.header.u32(at: 22)
        let newBox = f.main.addObject(.graphicBox(shape: 1), group: 2, bounds: ObjectBounds(x: 50, y: 60, width: 100, height: 80))
        let newLine = f.main.addObject(.line, group: 1, bounds: ObjectBounds(x: 40, y: 700, width: 300, height: 0))
        let box = try #require(newBox), line = try #require(newLine)
        #expect(f.main.text.header.u32(at: 22) == serial + 2)
        let again = try InpFile(bytes: try f.bytes())
        let o = again.main.placedObjects(group: 2)
        let b = o[box.index]
        #expect(b.kind == 5 && b.frameShape == 1 && b.frameOnly && b.borderStyle == 1 && b.records[0x7E0F]?.u16 == 0)
        // Each page holds a copy of the master's line, locked.
        for g in 2...3 {
            let copy = try #require(again.main.placedObjects(group: g).last)
            #expect(copy.kind == 4 && copy.isMasterCopy && copy.isLocked && copy.lineEnds?.end.x == 340)
        }
        #expect(again.main.placedObjects(group: 1)[line.index].lineEnds?.start == CGPoint(x: 40, y: 700))
    }

    /// Format › Object…'s OK: border, background and lock written; a text box's columns 3 → 2 drops a frame entry
    /// and 2 → 4 adds two; everything reads back.
    @Test func modifyObjects() throws {
        guard var f = try lite() else { return }
        let ref = ObjectRef(group: 2, index: 31)
        func entries(_ m: MainPart) -> Int {
            m.text.documentLists.frames.filter { $0.body.count > 19 && $0.body.u16(at: 16) == 31 && $0.body.u16(at: 18) == 2 }.count
        }
        #expect(f.main.placedObjects(group: 2)[31].records[0x0305]?.u16 == 3)
        let before = entries(f.main), total = f.main.text.documentLists.frames.count
        #expect(before == 3)
        f.main.modifyObjects([ref], [0x0305: 2, 0x7E05: 6000, 0x7E0E: 5, 0x7E04: 1])
        #expect(entries(f.main) == 2 && f.main.text.documentLists.frames.count == total - 1)
        let again = try InpFile(bytes: try f.bytes())
        let o = again.main.placedObjects(group: 2)[31]
        #expect(o.records[0x0305]?.u16 == 2); #expect(o.borderWidth == 3); #expect(o.fillColour == 5); #expect(o.isLocked)
        f.main.modifyObjects([ref], [0x0305: 4])
        #expect(entries(f.main) == 4)
        _ = try InpFile(bytes: try f.bytes())
    }

    /// Format › Inset…: the column widths stored in the frame entries leave the inset out; "only with graphic frame"
    /// ignores it while the box has no border.
    @Test func insetNarrowsColumns() throws {
        guard var f = try lite() else { return }
        let ref = ObjectRef(group: 2, index: 31)
        func widths(_ m: MainPart) -> [Int32] {
            m.text.documentLists.frames.filter { $0.body.count > 19 && $0.body.u16(at: 16) == 31 && $0.body.u16(at: 18) == 2 }
                .map { $0.body.i32(at: 4) }
        }
        f.main.modifyObjects([ref], [0x7E15: 0])
        let plain = widths(f.main)
        f.main.modifyObjects([ref], [0x7E08: 30000, 0x7E0A: 30000])      // 15 pt each side, 3 columns
        #expect(zip(plain, widths(f.main)).allSatisfy { $0 - $1 == 20000 })
        f.main.modifyObjects([ref], [0x7E0C: 1])                         // only with a border: none here
        #expect(widths(f.main) == plain)
        _ = try InpFile(bytes: try f.bytes())
    }

    /// Copies (Edit › Duplicate…, a template's peeled-off copy): moved, a new number each, polygon corners moved
    /// too, Template dropped when asked; text boxes aren't copied.
    @Test func duplicateObjects() throws {
        guard var f = try lite() else { return }
        let n = f.main.groups[2].objects.count
        f.main.setObjectValue(ObjectRef(group: 2, index: 41), 0x7E18, 1, bytes: 2)
        let before = f.main.placedObjects(group: 2)
        let copies = f.main.duplicateObjects([ObjectRef(group: 2, index: 41), ObjectRef(group: 2, index: 26),
                                              ObjectRef(group: 2, index: 31)], dx: 10, dy: -5, keepTemplate: false)
        #expect(copies == [ObjectRef(group: 2, index: n), ObjectRef(group: 2, index: n + 1)])
        let again = try InpFile(bytes: try f.bytes())
        let o = again.main.placedObjects(group: 2)
        let line = try #require(o[n].lineEnds), was = try #require(before[41].lineEnds)
        #expect(abs(line.start.x - was.start.x - 10) < 0.001 && abs(line.end.y - was.end.y + 5) < 0.001)
        #expect(!o[n].isTemplate && before[41].isTemplate)
        let p0 = try #require(o[n + 1].polygon?.first?.point), q0 = try #require(before[26].polygon?.first?.point)
        #expect(abs(p0.x - q0.x - 10) < 0.001 && abs(p0.y - q0.y + 5) < 0.001)
        let numbers = Set([o[n].records[0x0082]?.u32, o[n + 1].records[0x0082]?.u32, before[41].records[0x0082]?.u32])
        #expect(numbers.count == 3)
    }

    /// The text box tool: a box with an empty story of its own after the document's stories; the further story
    /// lists keep their text; typing into it and laying it out works; it survives a save.
    @Test func newTextBox() throws {
        guard var f = try lite() else { return }
        let before = f.main.storyIndexes.count, units = f.main.textUnits
        let tail = f.main.storyIndexes.last!.textRange.upperBound
        let added = f.main.addTextBox(group: 2, bounds: ObjectBounds(x: 100, y: 200, width: 150, height: 80), columns: 2)
        let made = try #require(added)
        #expect(made.storyStart == tail)
        #expect(f.main.storyIndexes.count == before + 1)
        let s = try #require(f.main.storyIndexes.last)
        #expect(s.textRange == tail..<(tail + 1) && s.frames.count == 2)
        #expect(f.main.textUnits.count == units.count + 1 && Array(f.main.textUnits[(tail + 1)...]) == Array(units[tail...]))
        StoryComposer.recompose(&f.main, storiesStartingAt: [tail], calibration: .defaults(fontNames: FormatResolver(f.main).fontNames))
        let si = try StoryComposer().edit(&f.main, replacing: tail..<tail, with: Array("abc def".utf16))
        #expect(si == before)
        let again = try InpFile(bytes: try f.bytes())
        let t = try #require(again.main.storyIndexes.last)
        #expect(t.textRange == tail..<(tail + 8))
        let o = again.main.placedObjects(group: 2)[made.ref.index]
        #expect(o.kind == 3 && o.records[0x0305]?.u16 == 2 && o.frame?.width == 150)
        #expect(again.main.storedStories.last?.frames.first.map { $0.lines.count } ?? 0 >= 1)
    }

    /// A title text box: 0x0300 = 1, one column, and its height follows its text when laid out.
    @Test func titleBoxGrows() throws {
        guard var f = try lite() else { return }
        let added = f.main.addTextBox(group: 2, bounds: ObjectBounds(x: 100, y: 200, width: 30, height: 5), columns: 3, title: true)
        let made = try #require(added)
        let o = f.main.placedObjects(group: 2)[made.ref.index]
        #expect(o.isTitleBox && o.records[0x0305]?.u16 == 1)
        StoryComposer.recompose(&f.main, storiesStartingAt: [made.storyStart], calibration: .defaults(fontNames: FormatResolver(f.main).fontNames))
        let one = f.main.placedObjects(group: 2)[made.ref.index].frame?.height ?? 0
        #expect(one > 5)
        try StoryComposer().edit(&f.main, replacing: made.storyStart..<made.storyStart, with: Array(String(repeating: "word ", count: 20).utf16))
        let more = f.main.placedObjects(group: 2)[made.ref.index].frame?.height ?? 0
        #expect(more > one * 2)
        let used = f.main.storedStories.last.map { $0.frames[0].used } ?? 0
        #expect(abs(used - more) < 0.01)
    }

    /// Linking: a new box joins a story's chain and the story's text flows on into it; delinking splits it off
    /// again as an empty chain, and the text goes back to the first box. Both survive a save.
    @Test func linkAndDelink() throws {
        guard var f = try lite() else { return }
        let cal = Calibration.defaults(fontNames: FormatResolver(f.main).fontNames)
        let a0 = f.main.addTextBox(group: 2, bounds: ObjectBounds(x: 100, y: 200, width: 60, height: 20))
        let a = try #require(a0)
        StoryComposer.recompose(&f.main, storiesStartingAt: [a.storyStart], calibration: cal)
        try StoryComposer().edit(&f.main, replacing: a.storyStart..<a.storyStart, with: Array(String(repeating: "word ", count: 40).utf16))
        let b0 = f.main.addTextBox(group: 2, bounds: ObjectBounds(x: 300, y: 200, width: 60, height: 200))
        let b = try #require(b0)
        let stories = f.main.storyIndexes.count
        let j0 = f.main.linkTextBoxes(from: a.ref, to: b.ref)
        let joined = try #require(j0)
        #expect(joined == a.storyStart && f.main.storyIndexes.count == stories - 1)
        StoryComposer.recompose(&f.main, storiesStartingAt: [joined], calibration: cal)
        let si = try #require(f.main.storyIndex(of: b.ref))
        #expect(f.main.chainBoxes(story: si) == [a.ref, b.ref])
        let inB = f.main.storedStories[si].frames.filter { $0.object == b.ref.index }.flatMap(\.lines)
        #expect(!inB.isEmpty)
        // A box with text can't be linked to; a box can't link to its own chain.
        let refused = f.main.linkTextBoxes(from: b.ref, to: a.ref)
        #expect(refused == nil)
        var g = try InpFile(bytes: try f.bytes())
        let s0 = g.main.delinkTextBox(b.ref)
        let split = try #require(s0)
        StoryComposer.recompose(&g.main, storiesStartingAt: [split.kept, split.new], calibration: cal)
        #expect(g.main.storyIndexes.count == stories)
        let back = try #require(g.main.storyIndex(of: b.ref))
        #expect(g.main.storyIndexes[back].textRange.count == 1)
        #expect(g.main.chainBoxes(story: try #require(g.main.storyIndex(of: a.ref))) == [a.ref])
        _ = try InpFile(bytes: try g.bytes())
    }

    /// Polygons: moving and stretching the frame moves the corners; reshaping sets the corners and the frame around
    /// them; a new polygon starts with the frame's four corners as a closed figure.
    @Test func polygons() throws {
        guard var f = try lite() else { return }
        let ref = ObjectRef(group: 2, index: 26)
        let o = f.main.placedObjects(group: 2)[26]
        let fr = try #require(o.frame), pts = try #require(o.polygonPoints)
        f.main.setObjectBounds([ref: ObjectBounds(x: fr.x + 10, y: fr.y, width: fr.width * 2, height: fr.height)])
        let moved = try #require(f.main.placedObjects(group: 2)[26].polygonPoints)
        #expect(moved.count == pts.count)
        #expect(abs(moved[1].x - (fr.x + 10 + (pts[1].x - fr.x) * 2)) < 0.01 && abs(moved[1].y - pts[1].y) < 0.01)
        f.main.reshapePolygon(ref, [(0, 0), (100, 10), (50, 80)])
        let r = f.main.placedObjects(group: 2)[26]
        #expect(r.frame.map { [$0.x, $0.y, $0.width, $0.height] } == [0, 0, 100, 80])
        #expect(r.polygon?.map(\.kind) == [6, 2, 3])
        let added = f.main.addObject(.polygon, group: 2, bounds: ObjectBounds(x: 10, y: 20, width: 30, height: 40))
        let n = try #require(added)
        let again = try InpFile(bytes: try f.bytes())
        let q = again.main.placedObjects(group: 2)[n.index]
        #expect(q.polygon?.map(\.kind) == [6, 2, 2, 3] && q.polygonPoints?[2].x == 40 && q.polygonPoints?[2].y == 60)
        #expect(q.records[0x0505]?.u16 == 6 && q.frameOnly)
    }

    /// The Rotation tool: a line's ends and a polygon's corners turn about the pivot; a box keeps its size, its
    /// centre turns and its angle grows. A turned text box's text is clicked where it is drawn.
    @Test func rotation() throws {
        guard var f = try lite() else { return }
        let line = try #require(f.main.placedObjects(group: 2)[41].lineEnds)
        f.main.rotateObjects([ObjectRef(group: 2, index: 41)], about: (line.start.x, line.start.y), by: 90)
        let turned = try #require(f.main.placedObjects(group: 2)[41].lineEnds)
        let length = line.start.x - line.end.x
        #expect(abs(turned.end.x - line.start.x) < 0.01 && abs(turned.end.y - (line.start.y + length)) < 0.01)

        let poly = try #require(f.main.placedObjects(group: 2)[26].frame)
        f.main.rotateObjects([ObjectRef(group: 2, index: 26)], about: (poly.x + poly.width / 2, poly.y + poly.height / 2), by: 180)
        let p2 = try #require(f.main.placedObjects(group: 2)[26].frame)
        #expect(abs(p2.width - poly.width) < 0.01 && abs(p2.x - poly.x) < 0.01 && f.main.placedObjects(group: 2)[26].rotation == 0)

        let added = f.main.addTextBox(group: 2, bounds: ObjectBounds(x: 100, y: 200, width: 150, height: 80))
        let made = try #require(added)
        StoryComposer.recompose(&f.main, storiesStartingAt: [made.storyStart], calibration: .defaults(fontNames: FormatResolver(f.main).fontNames))
        try StoryComposer().edit(&f.main, replacing: made.storyStart..<made.storyStart, with: Array("one two three four".utf16))
        let flat = PageRenderer(file: f)
        let page = try #require(flat.pages.firstIndex { $0.group == 2 })
        let caret = try #require(flat.caret(at: made.storyStart + 6)).rect
        let mid = CGPoint(x: caret.midX, y: caret.midY)
        let at = flat.index(page: page, at: mid)

        // About a point inside the box, so that the box stays clear of the page's other text.
        f.main.rotateObjects([made.ref], about: (170, 235), by: 30)
        let box = f.main.placedObjects(group: 2)[made.ref.index]
        #expect(box.rotation == 30)
        let c = MainPart.turned((175, 240), about: (170, 235), by: 30)
        let fr = try #require(box.frame)
        #expect(abs(fr.x + 75 - c.x) < 0.01 && abs(fr.y + 40 - c.y) < 0.01 && fr.width == 150)
        let again = try InpFile(bytes: try f.bytes())
        #expect(again.main.placedObjects(group: 2)[made.ref.index].records[0x7E1A]?.i32 == 30000)

        // The same spot of text, now drawn turned about the box's new centre.
        let r = PageRenderer(file: again)
        let shift = CGAffineTransform(translationX: fr.x - 100, y: fr.y - 200)
        let t = try #require(r.textTurns[2 << 16 | made.ref.index])
        let seen = mid.applying(shift).applying(t)
        #expect(r.index(page: page, at: seen) == at)
        #expect(r.textTurn(page: page, unturned: mid.applying(shift)) != nil)
    }

    /// Stacking order: Bring to Front and Send to Back move the picked objects past the others, keeping their
    /// own order; a text box's columns, master copies' links and ids follow; Top Most toggles 0x7E1D.
    @Test func stacking() throws {
        guard var f = try lite() else { return }
        let added = f.main.addTextBox(group: 2, bounds: ObjectBounds(x: 100, y: 200, width: 150, height: 80))
        let made = try #require(added)
        let cal = Calibration.defaults(fontNames: FormatResolver(f.main).fontNames)
        StoryComposer.recompose(&f.main, storiesStartingAt: [made.storyStart], calibration: cal)
        try StoryComposer().edit(&f.main, replacing: made.storyStart..<made.storyStart, with: Array("stacked".utf16))
        let count = f.main.groups[2].objects.count
        let line = f.main.groups[2].objects[41]
        // Send both to the back: they come straight after the page (and any master copies in front of it).
        let back = f.main.restackObjects([ObjectRef(group: 2, index: 41), made.ref], toFront: false)
        #expect(back.count == 2 && back[0].index < back[1].index && f.main.groups[2].objects.count == count)
        #expect(f.main.groups[2].objects[back[0].index].records == line.records)
        let lead = f.main.placedObjects(group: 2).prefix { $0.index == 0 || $0.isMasterCopy || $0.kind == 6 }.count
        #expect(back[0].index == lead)
        for (i, o) in f.main.groups[2].objects.enumerated() { #expect(o.id == UInt32(2 << 16 | i)) }
        // The text box's column now points at its new place.
        let flat = PageRenderer(file: f)
        let cols = flat.columnsByGroup[2] ?? []
        #expect(cols.contains { $0.object == back[1].index && $0.lines.contains { $0.line.textStart == made.storyStart } })
        // Bring to front: last in the list, the line still behind the box.
        let front = f.main.restackObjects(back, toFront: true)
        #expect(front.map(\.index) == [count - 2, count - 1])
        // Master objects: the pages' copies keep pointing at the same objects.
        if let m = f.main.placedObjects(group: 1).first(where: { [3, 4, 5].contains($0.kind) }) {
            let id = UInt32(1 << 16 | m.index)
            let copies = (2..<f.main.groups.count).map { g in f.main.groups[g].objects.filter { $0.records.first(0x0080)?.u32 == id }.count }
            let records = f.main.groups[1].objects[m.index].records
            let moved = f.main.restackObjects([m.ref], toFront: true)
            let newId = UInt32(1 << 16 | moved[0].index)
            let after = (2..<f.main.groups.count).map { g in f.main.groups[g].objects.filter { $0.records.first(0x0080)?.u32 == newId }.count }
            #expect(copies == after && f.main.groups[1].objects[moved[0].index].records == records)
        }
        // Top Most: on for both, off again when both have it; it survives a save.
        f.main.toggleTopMost(front)
        #expect(f.main.placedObjects(group: 2)[front[0].index].isTopMost && f.main.placedObjects(group: 2)[front[1].index].isTopMost)
        let again = try InpFile(bytes: try f.bytes())
        #expect(again.main.placedObjects(group: 2)[front[1].index].isTopMost)
        #expect(again.main.groups[2].objects.count == count)
        f.main.toggleTopMost([front[0]])
        f.main.toggleTopMost(front)
        #expect(f.main.placedObjects(group: 2)[front[0].index].isTopMost && f.main.placedObjects(group: 2)[front[1].index].isTopMost)
        f.main.toggleTopMost(front)
        #expect(!f.main.placedObjects(group: 2)[front[0].index].isTopMost)
    }

    /// An elliptical text box: every line sits within the ellipse at its top and bottom, and the box holds fewer
    /// words per line than the same box as a rectangle.
    @Test func ellipticalTextBox() throws {
        guard var f = try lite() else { return }
        let cal = Calibration.defaults(fontNames: FormatResolver(f.main).fontNames)
        let added = f.main.addTextBox(group: 0, bounds: ObjectBounds(x: 100, y: 100, width: 220, height: 180))
        let made = try #require(added)
        StoryComposer.recompose(&f.main, storiesStartingAt: [made.storyStart], calibration: cal)
        let words = Array(String(repeating: "one two three four five six ", count: 12).utf16)
        try StoryComposer().edit(&f.main, replacing: made.storyStart..<made.storyStart, with: words)
        func lines() -> [PlacedLine] {
            let r = PageRenderer(file: f)
            return (r.columnsByGroup[0] ?? []).filter { $0.object == made.ref.index }.flatMap(\.lines).filter { $0.line.textLength > 0 }
        }
        let square = lines()
        f.main.modifyObjects([made.ref], [0x0505: 1])
        StoryComposer.recompose(&f.main, storiesStartingAt: [made.storyStart], calibration: cal)
        let round = lines()
        #expect(!round.isEmpty)
        let box = try #require(f.main.placedObjects(group: 0)[made.ref.index].frame)
        let a = box.width / 2, b = box.height / 2, cx = box.x + a, cy = box.y + b
        func half(_ y: Double) -> Double { let t = (y - cy) / b; return t * t >= 1 ? 0 : a * (1 - t * t).squareRoot() }
        for pl in round {
            let w = min(half(pl.origin.y), half(pl.origin.y + pl.line.height))
            for seg in pl.line.segments where seg.end > seg.start {
                #expect(pl.origin.x + seg.left >= cx - w - 0.5 && pl.origin.x + seg.right <= cx + w + 0.5)
            }
        }
        let fitted = { (ls: [PlacedLine]) in ls.reduce(0) { $0 + $1.line.textLength } }
        #expect(fitted(round) < fitted(square))
    }

    /// Text boxes push the text of boxes behind them, not of boxes in front; Format › Text Wrap turns that off for
    /// a chain, as lite-sample-1's title boxes have it.
    @Test func textWrap() throws {
        guard var f = try lite() else { return }
        let cal = Calibration.defaults(fontNames: FormatResolver(f.main).fontNames)
        #expect(f.main.textWrap(at: 98) == false && f.main.textWrap(at: 550) == true)
        func box(_ y: Double) throws -> (ref: ObjectRef, start: Int) {
            let added = f.main.addTextBox(group: 0, bounds: ObjectBounds(x: 100, y: y, width: 200, height: 150))
            let made = try #require(added)
            StoryComposer.recompose(&f.main, storiesStartingAt: [made.storyStart], calibration: cal)
            let words = Array(String(repeating: "one two three four five six ", count: 30).utf16)
            try StoryComposer().edit(&f.main, replacing: made.storyStart..<made.storyStart, with: words)
            return (made.ref, made.storyStart)
        }
        let back = try box(100)
        func fitted(_ ref: ObjectRef) -> Int {
            let r = PageRenderer(file: f)
            return (r.columnsByGroup[0] ?? []).filter { $0.object == ref.index }.flatMap(\.lines).reduce(0) { $0 + $1.line.textLength }
        }
        StoryComposer.recompose(&f.main, storiesStartingAt: [back.start], calibration: cal)
        let alone = fitted(back.ref)
        // A box in front, over the middle of the first: the first one's text goes round it.
        let added = f.main.addTextBox(group: 0, bounds: ObjectBounds(x: 150, y: 140, width: 100, height: 60))
        let front = try #require(added)
        let start = try #require(f.main.storyAt(back.start)).textRange.lowerBound
        StoryComposer.recompose(&f.main, storiesStartingAt: [start, front.storyStart], calibration: cal)
        let pushed = fitted(back.ref)
        #expect(pushed < alone)
        // The box in front isn't pushed by the one behind.
        #expect(FrameGeometry(f.main, rightToLeft: true).wrapRects(group: 0, excluding: front.ref.index).isEmpty)
        // Text Wrap off: the text ignores the box in front; it survives a save.
        let s2 = f.main.setTextWrap(at: back.start, on: false)
        let s = try #require(s2)
        StoryComposer.recompose(&f.main, storiesStartingAt: [s], calibration: cal)
        #expect(fitted(back.ref) == alone && f.main.textWrap(at: back.start) == false)
        let again = try InpFile(bytes: try f.bytes())
        #expect(again.main.textWrap(at: back.start) == false)
    }

    /// The Bezier polygon and freehand tools: a drawn stroke becomes curves through its thinned points; clicked
    /// corners become straight or curved segments; both are kept as polygons with curve points and survive a save.
    @Test func pathTools() throws {
        guard var f = try lite() else { return }
        // A circle drawn by hand, 200 points, closed.
        let ring = (0..<200).map { k -> PathPoint in
            let a = Double(k) / 200 * 2 * .pi
            return PathPoint(300 + 50 * cos(a), 400 + 50 * sin(a))
        }
        // Ending where it began keeps its shape too.
        let loop = try #require(MainPart.smoothPath(ring + [ring[0]], closed: true))
        #expect(loop.points.count > 12)
        let smooth = try #require(MainPart.smoothPath(ring, closed: true))
        #expect(smooth.kinds.first == 6 && smooth.kinds.last == 5 && smooth.kinds.dropFirst().dropLast().allSatisfy { $0 == 4 })
        #expect(smooth.points.count == smooth.kinds.count && smooth.points.count < 200 && (smooth.points.count - 1) % 3 == 0)
        let added = f.main.addPath(group: 2, points: smooth.points, kinds: smooth.kinds)
        let ref = try #require(added)
        let again = try InpFile(bytes: try f.bytes())
        let o = again.main.placedObjects(group: 2)[ref.index]
        #expect(o.kind == 5 && o.frameShape == 6 && o.polygon?.map(\.kind) == smooth.kinds)
        let frame = try #require(o.frame)
        #expect(abs(frame.x - 250) < 3 && abs(frame.width - 100) < 6)
        // Clicked corners: straight where there are no handles, a curve where one was dragged out.
        let corners: [(point: PathPoint, handle: PathPoint?)] = [(PathPoint(0, 0), nil), (PathPoint(100, 0), PathPoint(120, 30)), (PathPoint(100, 100), nil)]
        let open = try #require(MainPart.bezierPath(corners, closed: false))
        #expect(open.kinds == [6, 4, 4, 4, 4, 4, 4])
        #expect(open.points[2] == PathPoint(80, -30))         // the incoming handle, mirrored
        let straight = try #require(MainPart.bezierPath(corners.map { ($0.point, nil) }, closed: true))
        #expect(straight.kinds == [6, 2, 3] && straight.points.count == 3)
        #expect(MainPart.bezierPath([corners[0]], closed: false) == nil)
    }

    /// Insert › Object Lock: "{ OL n }" in the text anchors object n; when its line moves, the object moves by as
    /// much.
    @Test func objectLock() throws {
        guard var f = try lite() else { return }
        let cal = Calibration.defaults(fontNames: FormatResolver(f.main).fontNames)
        let pic = try #require(f.main.placedObjects(group: 2).first { $0.kind == 5 && $0.records[0x0082] != nil && !$0.isMasterCopy })
        let n = try #require(pic.records[0x0082]?.u32)
        #expect(f.main.anchorableObject(numbered: n) == pic.ref)
        // The marker at the start of the box below the three-column box, then words typed before it.
        let at = 1265
        try StoryComposer().edit(&f.main, replacing: at..<at, with: MainPart.objectLockText(Int(n)), calibration: cal)
        #expect(f.main.objectLockMarkers.map(\.number) == [n] && f.main.objectLockMarkers[0].position == at)
        let before = ObjectAnchors.places(f.main)
        let old = try #require(before[n])
        let y0 = try #require(f.main.placedObjects(group: 2)[pic.ref.index].frame).y
        let words = Array(String(repeating: "\u{0627}\u{0631}\u{062F}\u{0648} ", count: 60).utf16 + [0x0D])
        try StoryComposer().edit(&f.main, replacing: at..<at, with: words, calibration: cal)
        let after = try #require(ObjectAnchors.places(f.main)[n])
        #expect(after.y > old.y || after.group != old.group)
        ObjectAnchors.follow(&f.main, from: before, calibration: cal)
        let now = try #require(f.main.anchorableObject(numbered: n))
        let y1 = try #require(f.main.placedObjects(group: now.group)[now.index].frame).y
        if after.group == old.group { #expect(abs((y1 - y0) - (after.y - old.y)) < 0.01) } else { #expect(now.group == after.group) }
    }

    /// Group / Ungroup: members share 0x0081, which survives a save; any member brings the group; copies form
    /// groups of their own; Ungroup takes the record off.
    @Test func grouping() throws {
        guard var f = try lite() else { return }
        let a = ObjectRef(group: 2, index: 41), b = ObjectRef(group: 2, index: 26), page = ObjectRef(group: 2, index: 0)
        let grouped = f.main.groupObjects([a, b, page])
        #expect(grouped)
        let n = try #require(f.main.placedObjects(group: 2)[41].groupNumber)
        #expect(f.main.placedObjects(group: 2)[26].groupNumber == n && f.main.placedObjects(group: 2)[0].groupNumber == nil)
        #expect(Set(f.main.groupMembers(of: b)) == [a, b])
        let again = try InpFile(bytes: try f.bytes())
        #expect(Set(again.main.groupMembers(of: a)) == [a, b])
        // A second group gets a number of its own.
        let second = f.main.groupObjects([ObjectRef(group: 2, index: 42), ObjectRef(group: 2, index: 43)])
        #expect(second)
        #expect(f.main.placedObjects(group: 2)[42].groupNumber != n)
        // Copies of both members are a new group; a copy of one member alone is in none.
        let both = f.main.duplicateObjects([a, b], dx: 5, dy: 5)
        let m = f.main.placedObjects(group: 2)
        #expect(both.count == 2 && m[both[0].index].groupNumber != nil && m[both[0].index].groupNumber == m[both[1].index].groupNumber
                && m[both[0].index].groupNumber != n)
        let one = f.main.duplicateObjects([a], dx: 5, dy: 5)
        #expect(f.main.placedObjects(group: 2)[one[0].index].groupNumber == nil)
        f.main.ungroupObjects([a, b])
        #expect(f.main.groupMembers(of: a) == [a] && f.main.placedObjects(group: 2)[26].groupNumber == nil)
    }

    /// Cut, Copy and Paste of objects: a text box with its text, a picture with its data and a line go from one
    /// document into another, moved; a picture gets a part of its own; everything survives a save.
    @Test func objectClipboard() throws {
        guard var f = try lite(), let url = Samples.named("two-page-native.inp") else { return }
        var other = try InpFile(bytes: [UInt8](try Data(contentsOf: url)))
        let added = f.main.addTextBox(group: 2, bounds: ObjectBounds(x: 100, y: 200, width: 150, height: 80))
        let made = try #require(added)
        StoryComposer.recompose(&f.main, storiesStartingAt: [made.storyStart], calibration: .defaults(fontNames: FormatResolver(f.main).fontNames))
        try StoryComposer().edit(&f.main, replacing: made.storyStart..<made.storyStart, with: Array("copied words".utf16))
        f.main.modifyObjects([made.ref], [0x7E05: 4000, 0x7E15: 1])
        let picture = try #require(f.main.placedObjects(group: 2).first { $0.kind == 5 && $0.pictureName != nil && !$0.frameOnly })
        let clip = try #require(f.objectClip([made.ref, picture.ref, ObjectRef(group: 2, index: 41)]))
        #expect(clip.items.count == 3 && clip.items[0].text?.units == Array("copied words".utf16) && clip.items[1].picture != nil)
        let data = try JSONEncoder().encode(clip)
        let back = try JSONDecoder().decode(ObjectClip.self, from: data)

        let g = other.main.firstPageGroup, before = other.main.groups[g].objects.count, parts = other.container.parts.count
        let stories = other.main.storyIndexes.count
        let pasted = other.pasteObjects(back, group: g, dx: 10, dy: 20)
        #expect(pasted.count == 3 && other.container.parts.count == parts + 1)
        let start = try #require(pasted[0].storyStart)
        try Formatter.paste(try #require(pasted[0].text), over: start..<start, in: &other.main,
                            calibration: .defaults(fontNames: FormatResolver(other.main).fontNames))
        let again = try InpFile(bytes: try other.bytes())
        #expect(again.main.groups[g].objects.count >= before + 3 && again.main.storyIndexes.count == stories + 1)
        let box = again.main.placedObjects(group: g)[pasted[0].ref.index]
        #expect(box.kind == 3 && box.frame?.x == 110 && box.frame?.y == 220 && box.records[0x7E05]?.u32 == 4000)
        let r = try #require(again.main.storyIndexes.last).textRange
        #expect(Array(again.main.textUnits[r]) == Array("copied words".utf16) + [0x0D])
        let pic = again.main.placedObjects(group: g)[pasted[1].ref.index]
        let name = try #require(pic.pictureName)
        #expect(again.container[String(name.dropFirst())] == clip.items[1].picture && name != picture.pictureName)
        let line = try #require(again.main.placedObjects(group: g)[pasted[2].ref.index].lineEnds)
        let old = try #require(f.main.placedObjects(group: 2)[41].lineEnds)
        #expect(abs(line.start.x - old.start.x - 10) < 0.01 && abs(line.start.y - old.start.y - 20) < 0.01)
    }
}
