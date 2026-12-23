import AppKit
import InpFormat
import SwiftUI

/// Insert › Object Lock…: "Enter Object Number:" (the number in the object's Object dialog); OK types the
/// marker "{ OL n }" at the caret, and from then on the object follows that place in the text.
struct ObjectLockSheet: View {
    /// Whether a picture, drawn box or line has the number.
    let exists: (Int) -> Bool
    let done: (Int?) -> Void
    @State private var number: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Object Lock").font(.headline)
            HStack {
                Text("Enter Object Number:")
                TextField("", value: $number, format: .number.grouping(.never)).labelsHidden().frame(width: 80)
            }
            if let n = number, !exists(n) {
                Text("No picture, box or line has this number.").font(.callout).foregroundStyle(.red)
            }
            Text("The number is shown in the object's Object dialog (Format › Object…).").font(.callout).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancel") { done(nil) }.keyboardShortcut(.cancelAction)
                Button("OK") { done(number) }.keyboardShortcut(.defaultAction)
                    .disabled(number.map { !(1...30000).contains($0) || !exists($0) } ?? true)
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
        let view = ObjectLockSheet(exists: { [weak doc] n in doc?.file?.main.anchorableObject(numbered: UInt32(n)) != nil }) { [weak self] n in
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
