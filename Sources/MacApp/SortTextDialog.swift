import AppKit
import Composer
import InpFormat
import SwiftUI

/// Format › Sort Text… (InPage's Sort Text dialog): Delimiter None or Urdu colon, Ignore Aeraabs; the
/// paragraphs the selection touches are sorted in Urdu order.
struct SortTextDialog: View {
    let done: (TextSort.Delimiter?, Bool) -> Void
    @State private var delimiter = TextSort.Delimiter.none
    @State private var ignoreAeraab = true

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Sort Text").font(.headline)
            Picker("Delimiter:", selection: $delimiter) {
                Text("None (the whole paragraph)").tag(TextSort.Delimiter.none)
                Text("Urdu colon ( : )").tag(TextSort.Delimiter.urduColon)
            }
            .frame(maxWidth: 320)
            Toggle("Ignore aeraab", isOn: $ignoreAeraab)
            Text("The selected paragraphs are put in Urdu alphabetical order, each by its text up to the delimiter.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel") { done(nil, false) }.keyboardShortcut(.cancelAction)
                Button("OK") { done(delimiter, ignoreAeraab) }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 400)
    }
}

extension PagesView {
    @IBAction func showSortText(_ sender: Any?) {
        guard let doc = document, doc.canEditText, tool == .text else { NSSound.beep(); return }
        sheet { close in
            SortTextDialog { delimiter, ignore in
                close()
                if let delimiter { doc.sortText(self.selection, delimiter: delimiter, ignoreAeraab: ignore) }
            }
        }
    }
}

extension InpDocument {
    func sortText(_ range: Range<Int>, delimiter: TextSort.Delimiter, ignoreAeraab: Bool) {
        guard let main = file?.main else { return }
        let units = main.textUnits
        guard let story = main.storyIndexes.map(\.textRange).first(where: { $0.contains(range.lowerBound) || $0.upperBound == range.lowerBound }) else { return }
        let block = TextSort.paragraphs(around: range, in: units, story: story)
        do {
            guard let clip = try TextSort.sortedClip(block, in: main, delimiter: delimiter, ignoreAeraab: ignoreAeraab) else {
                NSLog("sort: already in order"); return
            }
            changeFile(actionName: String(localized: "Sort Text"), selection: { _ in block.lowerBound..<(block.lowerBound + clip.units.count) }) { f, cal in
                try Formatter.paste(clip, over: block, in: &f.main, calibration: cal)
            }
            NSLog("sort: %d units sorted at %d", block.count, block.lowerBound)
        } catch let e as TextSort.SortError {
            let a = NSAlert()
            a.messageText = String(localized: "Can't sort this text")
            a.informativeText = switch e {
            case .nothingToSort: String(localized: "Select two or more paragraphs to sort.")
            case .holdsObjects: String(localized: "The paragraphs hold objects or notes, which sorting would lose.")
            case .holdsTables: String(localized: "The paragraphs hold table cells.")
            }
            a.addButton(withTitle: String(localized: "OK"))
            Alerts.run(a, for: windowForSheet) { _ in }
        } catch {
            NSLog("sort: %@", "\(error)")
        }
    }
}
