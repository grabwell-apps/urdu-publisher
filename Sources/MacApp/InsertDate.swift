import AppKit
import Composer
import SwiftUI

/// Insert › Date & Time… (InPage's Available Formats, then OK puts the current date or time at the cursor). The list
/// is InPage 4.1's 15 formats in its order, then our Urdu ones (Composer's DateTimeFormats); the first is selected
/// each time, as in 4.1, and the text goes in as plain text.
struct InsertDateSheet: View {
    @State var choice: String = DateTimeFormats.first.id
    let now = Date()
    var done: (String?) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Date and Time").font(.headline)
            Text("Available formats:").foregroundStyle(.secondary)
            List(DateTimeFormats.all, selection: Binding(get: { choice }, set: { if let v = $0 { choice = v } })) { f in
                Text(DateTimeFormats.string(f, now)).font(.system(size: 15))
                    .frame(maxWidth: .infinity, alignment: f.locale == DateTimeFormats.urdu ? .trailing : .leading)
                    .tag(f.id)
            }
            .frame(minHeight: 300)
            HStack {
                Spacer()
                Button("Cancel") { done(nil) }.keyboardShortcut(.cancelAction)
                Button("Insert") {
                    done(DateTimeFormats.all.first { $0.id == choice }.map { DateTimeFormats.string($0, now) })
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 360)
    }
}

extension PagesView {
    @objc func insertDateTime(_ sender: Any?) {
        guard let window, document?.canEditText == true else { NSSound.beep(); return }
        var sheet: NSWindow?
        let view = InsertDateSheet { [weak self] text in
            if let sheet { window.endSheet(sheet) }
            if let text { self?.insertDate(text) }
        }
        sheet = NSWindow(contentViewController: NSHostingController(rootView: view))
        window.beginSheet(sheet!)
    }

    func insertDate(_ text: String) {
        edit(selection, with: Array(text.utf16), action: String(localized: "Insert Date & Time"))
        NSLog("date: inserted %@", text)
    }
}
