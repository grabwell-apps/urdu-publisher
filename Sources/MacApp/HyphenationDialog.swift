import AppKit
import Composer
import SwiftUI

/// Format › Hyphenation… (InPage's dialog 5317): None, Light or Heavy, and the most hyphenated lines in a row, for
/// the selected paragraphs. Only English (left-to-right) words are hyphenated.
struct HyphenationDialog: View {
    let start: ParaFormat
    let done: (ParaChange?) -> Void
    @State private var kind: Int
    @State private var maxLines: Int

    init(start: ParaFormat, done: @escaping (ParaChange?) -> Void) {
        self.start = start; self.done = done
        _kind = State(initialValue: min(2, max(0, start.hyphenation)))
        _maxLines = State(initialValue: start.maxHyphenLines)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Hyphenation").font(.headline)
            Picker("Hyphenation:", selection: $kind) {
                Text("None").tag(0)
                Text("Light").tag(1)
                Text("Heavy").tag(2)
            }
            .pickerStyle(.radioGroup)
            Stepper(value: $maxLines, in: 0...99) {
                LabeledContent("Most hyphenated lines in a row:") {
                    TextField("", value: $maxLines, format: .number).frame(width: 50)
                }
            }
            .disabled(kind == 0)
            Text("0 sets no limit. Only English words are hyphenated. Light breaks only long words (9 letters or more); Heavy breaks words of 5 letters or more.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel") { done(nil) }.keyboardShortcut(.cancelAction)
                Button("OK") {
                    var c = ParaChange()
                    if kind != start.hyphenation { c.hyphenation = kind }
                    let m = min(99, max(0, maxLines))
                    if m != start.maxHyphenLines { c.maxHyphenLines = m }
                    done(c)
                }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 380)
    }
}

extension PagesView {
    @IBAction func showHyphenationDialog(_ sender: Any?) {
        guard let doc = document, let f = currentFormat, doc.canEditText else { NSSound.beep(); return }
        sheet { close in
            HyphenationDialog(start: f.para) { c in
                if let c, !c.isEmpty { doc.applyFormat(para: c, actionName: String(localized: "Hyphenation")) }
                close()
            }
        }
    }
}
