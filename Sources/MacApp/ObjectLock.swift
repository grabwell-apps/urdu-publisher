import AppKit
import Composer
import InpFormat
import SwiftUI

/// Insert › Object Lock…: "Enter Object Number:" (the number in the object's Object dialog); OK types the
/// marker "{ OL n }" at the caret, and from then on the object with that number follows that place in the text.
/// As in InPage 4.1, any whole number is taken: OK needs only a whole number in the box, not an object that has it.
/// A marker whose number no object has is typed all the same and holds nothing in place until an object with
/// that number exists.
struct ObjectLockSheet: View {
    /// Whether a picture, drawn box or line has the number.
    let exists: (Int) -> Bool
    let done: (Int?) -> Void
    @State private var text = ""

    var body: some View {
        let number = ObjectLockNumber.parse(text)
        VStack(alignment: .leading, spacing: 12) {
            Text("Object Lock").font(.headline)
            HStack {
                Text("Enter Object Number:")
                TextField("", text: $text).labelsHidden().frame(width: 80)
            }
            if !text.trimmingCharacters(in: .whitespaces).isEmpty && number == nil {
                Text("Enter a whole number.").font(.callout).foregroundStyle(.red)
            } else if let n = number, !exists(n) {
                Text("No picture, box or line has this number yet: the marker is typed all the same, and nothing follows it until an object has the number.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Text("The number is shown in the object's Object dialog (Format › Object…).").font(.callout).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancel") { done(nil) }.keyboardShortcut(.cancelAction)
                Button("OK") { done(number) }.keyboardShortcut(.defaultAction)
                    .disabled(number == nil)
            }
        }
        .padding(20)
        .frame(width: 380)
    }
}

extension PagesView {
    @objc func showObjectLock(_ sender: Any?) {
        guard tool == .text, let window, let doc = document, doc.canEditText else { NSSound.beep(); return }
        var sheet: NSWindow?
        let view = ObjectLockSheet(exists: { [weak doc] n in UInt32(exactly: n).flatMap { doc?.file?.main.anchorableObject(numbered: $0) } != nil }) { [weak self] n in
            if let sheet { window.endSheet(sheet) }
            if let n { self?.insertObjectLock(n) }
        }
        sheet = NSWindow(contentViewController: NSHostingController(rootView: view))
        window.beginSheet(sheet!)
    }

    func insertObjectLock(_ n: Int) {
        edit(selection, with: MainPart.objectLockText(n), action: String(localized: "Object Lock"))
    }
}
