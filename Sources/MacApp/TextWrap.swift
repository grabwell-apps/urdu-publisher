import AppKit
import Composer
import InpFormat

/// Format › Text Wrap: whether the current text chain's text goes round objects with Run Around on.
extension PagesView {
    /// The text position of the chain the command acts on: the caret's with the text tool, or the one picked
    /// text box's with the arrow.
    var textWrapTarget: Int? {
        guard let main = document?.file?.main else { return nil }
        if tool == .arrow || tool == .rotate {
            let boxes = selectedObjectRects().filter { $0.object.kind == 3 }
            guard boxes.count == 1, let si = main.storyIndex(of: boxes[0].ref) else { return nil }
            return main.storyIndexes[si].textRange.lowerBound
        }
        guard tool == .text, let pos = document?.selection.lowerBound else { return nil }
        return pos
    }

    @IBAction func toggleTextWrap(_ sender: Any?) {
        guard let pos = textWrapTarget, let doc = document, let on = doc.file?.main.textWrap(at: pos) else { NSSound.beep(); return }
        doc.setTextWrap(at: pos, on: !on)
        needsDisplay = true
    }

    func validateTextWrap(_ item: NSMenuItem) -> Bool {
        guard let pos = textWrapTarget, let on = document?.file?.main.textWrap(at: pos) else { item.state = .off; return false }
        item.state = on ? .on : .off
        return document?.canEditText == true
    }
}

extension InpDocument {
    /// Format › Text Wrap: one undo step; the chain is laid out again.
    func setTextWrap(at pos: Int, on: Bool) {
        changeMain(actionName: String(localized: "Text Wrap")) { main, cal in
            guard let start = main.setTextWrap(at: pos, on: on) else { return }
            StoryComposer.recompose(&main, storiesStartingAt: [start], calibration: cal)
        }
    }
}
