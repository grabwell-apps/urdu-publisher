import Foundation
import Testing
@testable import Composer

/// M114 view and prompting: each window's guide switches, which side the window's parts take in a right-to-left
/// application, and InPage 4.1's prompting keys, speeds and 10 ms steps.
@Suite struct ViewRulesTests {
    @Test func guideSwitchesOnOpen() {
        // Every window starts with guides shown, Snap to Guides on and Lock Guides off; nothing is read from settings.
        #expect(WindowGuides.onOpen == WindowGuides(shown: true, snap: true, locked: false))
        var a = WindowGuides.onOpen, b = WindowGuides.onOpen
        a.snap = false
        a.locked = true
        #expect(b.snap && !b.locked)          // another window keeps its own
        b = WindowGuides.onOpen
        #expect(a != b)
    }

    @Test func applicationSides() {
        let ltr = ApplicationSides(rightToLeft: false), rtl = ApplicationSides(rightToLeft: true)
        #expect(ltr.toolStrip == .left && ltr.verticalRuler == .left && ltr.verticalScroller == .right && ltr.originBox == .left)
        #expect(rtl.toolStrip == .right && rtl.verticalRuler == .right && rtl.verticalScroller == .left && rtl.originBox == .right)
    }

    @Test func rulerAndScrollerPlacement() {
        // Overlay scroll bars: the ruler (18 wide, at the left) goes to the right end, and the inset with it.
        let r = ApplicationSides.rulerOnRight(rulerX: 0, rulerWidth: 18, areaMinX: 0, areaMaxX: 946, leftInset: 18, rightInset: 0)
        #expect(r == .init(rulerX: 928, leftInset: 0, rightInset: 18))
        // Already on the right: nothing moves twice.
        #expect(ApplicationSides.rulerOnRight(rulerX: 928, rulerWidth: 18, areaMinX: 0, areaMaxX: 946, leftInset: 0, rightInset: 18)
                == .init(rulerX: 928, leftInset: 0, rightInset: 18))
        // No ruler shown.
        #expect(ApplicationSides.rulerOnRight(rulerX: 0, rulerWidth: 0, areaMinX: 0, areaMaxX: 946, leftInset: 0, rightInset: 0).rulerX == 0)
        // A scroll bar that takes room (always shown, 15 wide) moves to the left with its room.
        let s = ApplicationSides.scrollerOnLeft(scrollerX: 931, scrollerWidth: 15, areaMinX: 0, areaMaxX: 946, takesRoom: true,
                                                leftInset: 18, rightInset: 15)
        #expect(s == .init(rulerX: 0, leftInset: 33, rightInset: 0))
        // An overlay one floats: it moves, the insets don't.
        #expect(ApplicationSides.scrollerOnLeft(scrollerX: 930, scrollerWidth: 16, areaMinX: 0, areaMaxX: 946, takesRoom: false,
                                                leftInset: 18, rightInset: 0) == .init(rulerX: 0, leftInset: 18, rightInset: 0))
        // Already on the left.
        #expect(ApplicationSides.scrollerOnLeft(scrollerX: 0, scrollerWidth: 15, areaMinX: 0, areaMaxX: 946, takesRoom: true,
                                                leftInset: 15, rightInset: 18) == .init(rulerX: 0, leftInset: 15, rightInset: 18))
    }

    @Test func promptingKeys() {
        #expect(Prompter.key(keyCode: 0x7D, control: false) == .down)
        #expect(Prompter.key(keyCode: 0x7E, control: false) == .up)
        #expect(Prompter.key(keyCode: 0x45, control: false) == .keypadPlus)
        #expect(Prompter.key(keyCode: 0x4E, control: false) == .keypadMinus)
        // The main keys' = (+) and − act as the keypad's, since most Macs have no keypad.
        #expect(Prompter.key(keyCode: 0x18, control: false) == .keypadPlus)
        #expect(Prompter.key(keyCode: 0x1B, control: false) == .keypadMinus)
        #expect(Prompter.key(keyCode: 0x74, control: false) == .pageUp && Prompter.key(keyCode: 0x74, control: true) == .toStart)
        #expect(Prompter.key(keyCode: 0x79, control: false) == .pageDown && Prompter.key(keyCode: 0x79, control: true) == .toEnd)
        #expect(Prompter.key(keyCode: 0x31, control: false) == .spaceDown)
        #expect(Prompter.key(keyCode: 0x31, control: false, keyUp: true) == .spaceUp)
        #expect(Prompter.key(keyCode: 0x7D, control: false, keyUp: true) == .other)
        #expect(Prompter.key(keyCode: 0x35, control: false) == .escape)
    }

    @Test func promptingStartsOnDownOrKeypadPlus() {
        var p = Prompter(speedSetting: 1, contentHeight: 5000, viewHeight: 900)
        #expect(p.step == 30 && p.speed == 30 && !p.running)
        p.tick(100)
        #expect(p.position == 0)                         // nothing moves before a key
        #expect(p.press(.up) == .handled && !p.running && !p.forward)
        #expect(p.press(.keypadMinus) == .handled && !p.running && p.halfSteps == 1)   // slower, still waiting
        p = Prompter(speedSetting: 1, contentHeight: 5000, viewHeight: 900)
        _ = p.press(.keypadPlus)
        #expect(p.running && p.halfSteps == 2)          // the first + starts it at its speed
        p.tick(100)                                      // 100 steps of 10 ms: one second
        #expect(abs(p.position - 30) < 1e-9)
        var q = Prompter(speedSetting: 0, contentHeight: 5000, viewHeight: 900)
        _ = q.press(.down)
        #expect(q.running && q.forward && q.speed == 15)
    }

    @Test func promptingSpeedsInHalfSteps() {
        for (setting, step) in [(0, 15.0), (1, 30), (2, 60)] {
            var p = Prompter(speedSetting: setting, contentHeight: 1e6, viewHeight: 900)
            _ = p.press(.down)
            for _ in 0..<10 { _ = p.press(.keypadPlus) }
            #expect(p.halfSteps == 8 && p.speed == 4 * step)       // up to four steps
            for _ in 0..<20 { _ = p.press(.keypadMinus) }
            #expect(p.halfSteps == 1 && p.speed == step / 2)       // down to half a step
            _ = p.press(.keypadPlus)
            #expect(p.speed == step)
        }
        // Out-of-range settings take the nearest.
        #expect(Prompter(speedSetting: 7, contentHeight: 0, viewHeight: 0).step == 60)
        #expect(Prompter(speedSetting: -1, contentHeight: 0, viewHeight: 0).step == 15)
    }

    @Test func promptingDirectionPauseAndEnds() {
        var p = Prompter(speedSetting: 1, contentHeight: 2000, viewHeight: 900, position: 500)
        _ = p.press(.down)
        p.tick(100)
        #expect(abs(p.position - 530) < 1e-9)
        _ = p.press(.up)
        p.tick(200)
        #expect(abs(p.position - 470) < 1e-9 && p.running)
        // Holding Space pauses; releasing goes on.
        _ = p.press(.spaceDown)
        p.tick(100)
        #expect(abs(p.position - 470) < 1e-9 && p.paused && !p.moving)
        _ = p.press(.spaceUp)
        p.tick(100)
        #expect(abs(p.position - 440) < 1e-9)
        // Either end stops the text without ending prompting.
        p.tick(10_000)
        #expect(p.position == 0 && p.running)
        _ = p.press(.down)
        p.tick(1_000_000)
        #expect(p.position == p.maxPosition && p.maxPosition == 1100)
        #expect(p.press(.escape) == .end)
    }

    @Test func promptingPageKeys() {
        var p = Prompter(speedSetting: 1, contentHeight: 3000, viewHeight: 900, position: 100)
        _ = p.press(.down)
        _ = p.press(.pageDown)
        #expect(p.position == 1000 && !p.running)         // stops and jumps a screen
        p.tick(100)
        #expect(p.position == 1000)
        _ = p.press(.pageDown)
        _ = p.press(.pageDown)
        #expect(p.position == 2100)                       // not past the end
        _ = p.press(.pageUp)
        #expect(p.position == 1200)
        _ = p.press(.toStart)
        #expect(p.position == 0)
        _ = p.press(.toEnd)
        #expect(p.position == 2100 && !p.running)
        _ = p.press(.keypadPlus)                          // + starts it again
        #expect(p.running)
        // A short story doesn't scroll at all.
        let short = Prompter(speedSetting: 1, contentHeight: 400, viewHeight: 900, position: 300)
        #expect(short.maxPosition == 0 && short.position == 0)
        #expect(Prompter.textSize(storyEditorSize: 16) == 32 && Prompter.textSize(storyEditorSize: 900) == 1024)
    }
}
