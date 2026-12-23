import AppKit
import SwiftUI

/// Insert › Date & Time… (InPage: Available Formats, then OK puts the current date or time at the cursor).
/// InPage's list (help picture): Urdu dates with Urdu digits and names first, then English ones. Ours has the same
/// kinds plus times; the last format chosen is kept.
enum DateFormats {
    struct Format: Identifiable, Hashable { let id: String; let locale: String; let pattern: String }

    static let urdu = "ur_PK@numbers=arabext"
    static let english = "en_US_POSIX"
    static let all: [Format] = [
        Format(id: "ur-numeric", locale: urdu, pattern: "d/M/yyyy"),
        Format(id: "ur-long", locale: urdu, pattern: "d MMMM yyyy"),
        Format(id: "ur-full", locale: urdu, pattern: "EEEE، d MMMM yyyy"),
        Format(id: "ur-time", locale: urdu, pattern: "H:mm"),
        Format(id: "ur-datetime", locale: urdu, pattern: "d MMMM yyyy، H:mm"),
        Format(id: "en-numeric", locale: english, pattern: "M/d/yyyy"),
        Format(id: "en-full", locale: english, pattern: "EEEE, MMMM d, yyyy"),
        Format(id: "en-short", locale: english, pattern: "d MMM, yyyy"),
        Format(id: "en-iso", locale: english, pattern: "yyyy-MM-dd"),
        Format(id: "en-time", locale: english, pattern: "h:mm a"),
        Format(id: "en-time24", locale: english, pattern: "HH:mm:ss"),
        Format(id: "en-datetime", locale: english, pattern: "M/d/yyyy h:mm a"),
    ]

    static func string(_ f: Format, _ date: Date = Date()) -> String {
        let df = DateFormatter()
        df.locale = Locale(identifier: f.locale)
        df.dateFormat = f.pattern
        return df.string(from: date)
    }
}

struct InsertDateSheet: View {
    @State var choice: String = UserDefaults.standard.string(forKey: "DateFormat") ?? DateFormats.all[0].id
    let now = Date()
    var done: (String?) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Date and Time").font(.headline)
            Text("Available formats:").foregroundStyle(.secondary)
            List(DateFormats.all, selection: Binding(get: { choice }, set: { if let v = $0 { choice = v } })) { f in
                Text(DateFormats.string(f, now)).font(.system(size: 15))
                    .frame(maxWidth: .infinity, alignment: f.locale == DateFormats.urdu ? .trailing : .leading)
                    .tag(f.id)
            }
            .frame(minHeight: 260)
            HStack {
                Spacer()
                Button("Cancel") { done(nil) }.keyboardShortcut(.cancelAction)
                Button("Insert") {
                    UserDefaults.standard.set(choice, forKey: "DateFormat")
                    done(DateFormats.all.first { $0.id == choice }.map { DateFormats.string($0, now) })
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
