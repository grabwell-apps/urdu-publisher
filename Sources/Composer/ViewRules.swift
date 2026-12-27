import CoreFoundation
import Foundation

// The view and prompting rules of M114, matching InPage 4.1's behaviour as recorded in the feature map (PARITY K-10,
// K-11, K-17, B-20, T-04; not yet checked on Windows). No UI here: the app draws the windows and moves the text.

/// The guide switches of one document window (K-05, K-10, K-11). Every window starts this way whenever a document
/// opens, and none of them is saved, in the document or in the app's settings; the View and Edit menus' ticks show
/// the front window's.
public struct WindowGuides: Equatable {
    /// View › Show/Hide Guides.
    public var shown: Bool
    /// View › Snap to Guides (F9).
    public var snap: Bool
    /// Edit › Lock Guides.
    public var locked: Bool

    public init(shown: Bool, snap: Bool, locked: Bool) {
        self.shown = shown
        self.snap = snap
        self.locked = locked
    }

    /// A window as a document opens: guides shown, Snap to Guides on, Lock Guides off.
    public static let onOpen = WindowGuides(shown: true, snap: true, locked: false)
}

/// Which side of a document window each part sits on, by Application Preferences › Application Type (K-17, W-02):
/// a right-to-left application mirrors the left-to-right one.
public struct ApplicationSides: Equatable {
    public enum Side: Equatable { case left, right }
    public var toolStrip: Side
    /// The vertical ruler, next to the page area.
    public var verticalRuler: Side
    public var verticalScroller: Side
    /// The origin box, where the rulers meet (above the vertical ruler).
    public var originBox: Side { verticalRuler }

    public init(rightToLeft: Bool) {
        toolStrip = rightToLeft ? .right : .left
        verticalRuler = rightToLeft ? .right : .left
        verticalScroller = rightToLeft ? .left : .right
    }

    /// A part's new place across (`rulerX`: the ruler's or the scroll bar's left edge) and the pages' insets.
    /// The vertical ruler moved from the page area's left to its right. The Mac's scroll view puts the ruler at the
    /// left of its content area (`areaMinX`…`areaMaxX`) and keeps the pages clear of it with a left inset; here the
    /// ruler goes to the right end and the inset with it. A ruler already at the right (or no ruler) is left alone.
    public struct RulerPlacement: Equatable {
        public var rulerX: Double
        public var leftInset: Double
        public var rightInset: Double
        public init(rulerX: Double, leftInset: Double, rightInset: Double) {
            self.rulerX = rulerX
            self.leftInset = leftInset
            self.rightInset = rightInset
        }
    }

    public static func rulerOnRight(rulerX: Double, rulerWidth: Double, areaMinX: Double, areaMaxX: Double,
                                    leftInset: Double, rightInset: Double) -> RulerPlacement {
        let unchanged = RulerPlacement(rulerX: rulerX, leftInset: leftInset, rightInset: rightInset)
        guard rulerWidth > 0, rulerX < areaMinX + leftInset - rulerWidth + 0.5, leftInset >= rulerWidth - 0.5 else { return unchanged }
        return RulerPlacement(rulerX: areaMaxX - rightInset - rulerWidth, leftInset: leftInset - rulerWidth,
                              rightInset: rightInset + rulerWidth)
    }

    /// The vertical scroll bar moved from the right edge to the left. When it takes room from the pages (scroll bars
    /// always shown), the room moves with it: the right inset shrinks and the left one grows by its width. Overlay
    /// scroll bars float over the pages and change no inset. One already on the left is left alone.
    public static func scrollerOnLeft(scrollerX: Double, scrollerWidth: Double, areaMinX: Double, areaMaxX: Double,
                                      takesRoom: Bool, leftInset: Double, rightInset: Double) -> RulerPlacement {
        let unchanged = RulerPlacement(rulerX: scrollerX, leftInset: leftInset, rightInset: rightInset)
        guard scrollerWidth > 0, scrollerX + scrollerWidth / 2 > (areaMinX + areaMaxX) / 2 else { return unchanged }
        guard takesRoom else { return RulerPlacement(rulerX: areaMinX, leftInset: leftInset, rightInset: rightInset) }
        return RulerPlacement(rulerX: areaMinX, leftInset: leftInset + scrollerWidth, rightInset: max(0, rightInset - scrollerWidth))
    }
}

/// Prompting (B-20, T-04): the story in a full-screen black window, scrolled by itself for a newsreader. Nothing
/// moves until Down Arrow or keypad + is pressed. Down and Up set the direction; only the numeric keypad's + and −
/// change the speed, half a step of Story Editor Preferences › Prompting Speed at a time, from half a step up to four
/// steps; Page Up and Page Down stop the scrolling and jump a screen (with Control: to the start or the end); holding
/// Space pauses; Escape ends it. The text moves every 10 ms (100 steps a second) and stops at either end of the
/// story without ending prompting.
public struct Prompter: Equatable {
    /// One step of the timer, in seconds.
    public static let tickSeconds = 0.01
    /// One whole step of Prompting Speed, in points a second, for Low, Medium and High (ours; InPage's units of
    /// movement aren't known). Prompting starts at one whole step.
    public static let stepSpeeds: [Double] = [15, 30, 60]
    /// The speed, counted in half steps: from half a step to four steps, starting at one.
    public static let halfStepRange = 1...8
    public static let startHalfSteps = 2

    public enum Key: Equatable {
        case down, up, keypadPlus, keypadMinus, pageUp, pageDown, toStart, toEnd, spaceDown, spaceUp, escape, other
    }

    public enum Outcome: Equatable {
        /// The key changed the prompting (or was taken and does nothing).
        case handled
        /// Prompting ends.
        case end
    }

    /// The Mac key code of a key pressed during prompting. Keypad + is 0x45 and keypad − 0x4E. The main keys' = (+)
    /// and − (0x18, 0x1B) act the same, because most Macs have no keypad (our choice; InPage takes only the keypad).
    /// `keyUp` is true for a released key (only Space counts then).
    public static func key(keyCode: UInt16, control: Bool, keyUp: Bool = false) -> Key {
        if keyUp { return keyCode == 0x31 ? .spaceUp : .other }
        switch keyCode {
        case 0x7D: return .down
        case 0x7E: return .up
        case 0x45, 0x18: return .keypadPlus
        case 0x4E, 0x1B: return .keypadMinus
        case 0x74: return control ? .toStart : .pageUp
        case 0x79: return control ? .toEnd : .pageDown
        case 0x31: return .spaceDown
        case 0x35: return .escape
        default: return .other
        }
    }

    /// One whole step in points a second.
    public let step: Double
    /// How far the story has moved up, in points from its top.
    public private(set) var position: Double
    /// The height of the whole story and of the screen, in points.
    public var contentHeight: Double { didSet { position = min(position, maxPosition) } }
    public var viewHeight: Double { didSet { position = min(position, maxPosition) } }
    /// Scrolling started (Down or keypad +) and not stopped by a Page key.
    public private(set) var running = false
    /// Down Arrow: reading on (the text moves up); Up Arrow: back.
    public private(set) var forward = true
    public private(set) var halfSteps = Prompter.startHalfSteps
    /// Space is held.
    public private(set) var paused = false

    public init(speedSetting: Int, contentHeight: Double, viewHeight: Double, position: Double = 0) {
        step = Self.stepSpeeds[min(max(speedSetting, 0), Self.stepSpeeds.count - 1)]
        self.contentHeight = contentHeight
        self.viewHeight = viewHeight
        self.position = 0
        self.position = min(max(0, position), maxPosition)
    }

    /// Points a second while moving.
    public var speed: Double { Double(halfSteps) * step / 2 }
    public var maxPosition: Double { max(0, contentHeight - viewHeight) }
    /// Whether the next tick moves the text.
    public var moving: Bool { running && !paused }

    public mutating func press(_ key: Key) -> Outcome {
        switch key {
        case .down:
            forward = true
            running = true
        case .up:
            forward = false
        case .keypadPlus:
            if running { halfSteps = min(halfSteps + 1, Self.halfStepRange.upperBound) } else { running = true }
        case .keypadMinus:
            halfSteps = max(halfSteps - 1, Self.halfStepRange.lowerBound)
        case .pageUp:
            running = false
            position = max(0, position - viewHeight)
        case .pageDown:
            running = false
            position = min(maxPosition, position + viewHeight)
        case .toStart:
            running = false
            position = 0
        case .toEnd:
            running = false
            position = maxPosition
        case .spaceDown: paused = true
        case .spaceUp: paused = false
        case .escape: return .end
        case .other: break
        }
        return .handled
    }

    /// `count` steps of the 10 ms timer.
    public mutating func tick(_ count: Int = 1) {
        guard moving, count > 0 else { return }
        let move = speed * Self.tickSeconds * Double(count) * (forward ? 1 : -1)
        position = min(max(0, position + move), maxPosition)
    }

    /// The text size in the prompting window: twice the Story Editor's (ours; InPage's isn't known).
    public static func textSize(storyEditorSize: Double) -> Double { min(1024, max(8, storyEditorSize * 2)) }
}
