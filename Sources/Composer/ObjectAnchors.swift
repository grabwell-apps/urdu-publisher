import Foundation
import InpFormat

/// Objects anchored to the text with Insert › Object Lock follow their marker's line: when the line moves, the
/// object moves by as much, and to the line's page when the line goes to another page. Our reading of "the object
/// moves with that point in the text" (help); InPage's exact rule isn't known (the code moves the object "to
/// follow its line").
public enum ObjectAnchors {
    public struct Place: Equatable {
        public var group: Int
        public var y: Double
    }

    /// Where each Object Lock marker's line is: its page and the line's top, by object number. Empty when the text
    /// has no markers.
    public static func places(_ main: MainPart) -> [UInt32: Place] {
        let markers = main.objectLockMarkers
        guard !markers.isEmpty else { return [:] }
        let geo = FrameGeometry(main, rightToLeft: true)
        var out: [UInt32: Place] = [:]
        let stories = main.storedStories
        for m in markers where out[m.number] == nil {
            guard let story = stories.first(where: { $0.textRange.contains(m.position) }) else { continue }
            search: for f in story.frames {
                let rect = geo.columnRect(group: f.group, object: f.object, column: f.column, storedWidth: f.width, storedHeight: f.height)
                var y = 0.0
                for line in f.lines {
                    if m.position >= line.textStart && m.position < line.textStart + line.textLength {
                        out[m.number] = Place(group: f.group, y: Double(rect.minY) + y)
                        break search
                    }
                    y += line.height
                }
            }
        }
        return out
    }

    /// Moves each anchored object by as much as its marker's line moved since `before`; text on the pages it left
    /// or reached is laid out again (once).
    public static func follow(_ main: inout MainPart, from before: [UInt32: Place], calibration: Calibration) {
        guard !before.isEmpty else { return }
        let after = places(main)
        var touched = Set<Int>()
        for (n, old) in before {
            guard let new = after[n], new != old, var ref = main.anchorableObject(numbered: n) else { continue }
            let wraps = main.placedObjects(group: ref.group)[ref.index].wraps
            if new.group != old.group, ref.group == old.group, let moved = main.moveObject(ref, toGroup: new.group) {
                if wraps { touched.insert(ref.group) }
                ref = moved
            }
            main.shiftObject(ref, dx: 0, dy: new.y - old.y)
            if wraps { touched.insert(ref.group) }
        }
        guard !touched.isEmpty else { return }
        StoryComposer.recompose(&main, storiesStartingAt: main.storiesOn(groups: touched), calibration: calibration)
    }
}
