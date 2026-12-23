import AppKit
import InpFormat
import SwiftUI

/// Format › Typographic Preferences…: the document's typography settings, kept in its Normal style. OK
/// writes the changed ones and composes the document again; Save as Default keeps them for new documents;
/// Defaults fills in the built-in values (nothing is written until OK). With no document open
/// (`forNewDocuments`), it edits the values new documents take, and OK keeps them.
struct TypographyDialog: View {
    let start: Typography
    var forNewDocuments = false
    let done: (Typography?) -> Void

    @State private var texts: [UInt16: String]
    @State private var flags: [UInt16: Bool]
    @State private var problem: LocalizedStringKey?
    @State private var saved = false
    @FocusState private var focus: UInt16?

    init(start: Typography, forNewDocuments: Bool = false, done: @escaping (Typography?) -> Void) {
        self.start = start; self.forNewDocuments = forNewDocuments; self.done = done
        var t = [UInt16: String](), f = [UInt16: Bool]()
        for field in Typography.fields {
            if field.kind == .flag { f[field.code] = start[field.code] != 0 }
            else { t[field.code] = Typography.text(start[field.code], kind: field.kind) }
        }
        _texts = State(initialValue: t); _flags = State(initialValue: f)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Typographic Preferences").font(.headline)
            if forNewDocuments {
                Text("No document is open: these values are for new documents.").font(.callout).foregroundStyle(.secondary)
            }
            HStack(alignment: .top, spacing: 12) {
                Form {
                    Section {
                        field("First Space Width", 0x0212)
                        field("Subsequent Space Width", 0x0218)
                    } header: { Text("Nastaliq Space Width") } footer: {
                        note("Spaces in InPage's Nastaliq fonts: the first after a word, and each one after it.")
                    }
                    Section("Line Spacing") {
                        field("Auto Line Spacing", 0x7F96)
                    }
                    Section {
                        field("Reduce Latin Fontsize", 0x0216)
                        field("Character Space Extra", 0x021E)
                    } header: { Text("Size and Spacing") } footer: {
                        note("Latin text is set smaller beside Urdu; Latin spaces are widened by Character Space Extra.")
                    }
                    Section {
                        field("Nastaliq Space", 0x0211)
                        field("Latin Space", 0x020A)
                    } header: { Text("Justification Priorities") } footer: {
                        note("Kept in the document; InPage's own justification doesn't use them either.")
                    }
                    Section("Kashida Priorities") {
                        field("Joining letters", 0x020B)
                        field("Ra and Ba", 0x020C)
                        field("Alef", 0x020D)
                        field("Ha", 0x020E)
                        field("Seen", 0x020F)
                    }
                }
                .formStyle(.grouped)
                .frame(width: 330)
                Form {
                    Section {
                        field("Above", 0x0203)
                        field("Below", 0x0204)
                        field("Text", 0x0206)
                    } header: { Text("Boxed Styles") } footer: {
                        note("Text is the space between boxed text and the text before and after it.")
                    }
                    Section("Underlines") {
                        field("Shift", 0x0207)
                        field("Width", 0x0208)
                    }
                    Section {
                        flag("Auto Kerning", 0x0217)
                        flag("Auto Kashida", 0x021B)
                        flag("Use Printer Widths", 0x0214)
                    } header: { Text("Options") } footer: {
                        note("Use Printer Widths is kept in the document: this app measures one way for screen and print.")
                    }
                    Section {
                        field("Size", 0x0220)
                        field("Shift", 0x0221)
                        field("Line Width", 0x0223)
                        field("Line Length", 0x0224)
                    } header: { Text("Footnotes") } footer: { note("Kept in the document; this app has no footnotes yet.") }
                }
                .formStyle(.grouped)
                .frame(width: 330)
            }
            .frame(height: ScreenFit.height(540))
            if let problem {
                Text(problem).font(.footnote).foregroundStyle(.red)
            } else if saved {
                Text("Saved as the default for new documents.").font(.footnote).foregroundStyle(.secondary)
            }
            HStack {
                Button("Defaults") { fill(.defaults) }
                if !forNewDocuments {
                    Button("Save as Default") {
                        guard let t = read() else { return }
                        Typography.saved = t; saved = true
                    }
                }
                Spacer()
                Button("Cancel") { done(nil) }.keyboardShortcut(.cancelAction)
                Button("OK") { if let t = read() { done(t) } }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
    }

    private func note(_ text: LocalizedStringKey) -> some View {
        Text(text).font(.footnote).foregroundStyle(.secondary)
    }

    private func fill(_ t: Typography) {
        for f in Typography.fields {
            if f.kind == .flag { flags[f.code] = t[f.code] != 0 }
            else { texts[f.code] = Typography.text(t[f.code], kind: f.kind) }
        }
        problem = nil; saved = false
    }

    /// The values in the dialog, or nil after showing what's wrong with the first bad field. Fields the user
    /// hasn't changed aren't checked (a file may hold a value outside the dialog's range).
    private func read() -> Typography? {
        var t = start
        for f in Typography.fields {
            if f.kind == .flag { t[f.code] = flags[f.code] == true ? 1 : 0; continue }
            let text = texts[f.code] ?? ""
            if text == Typography.text(start[f.code], kind: f.kind) { continue }
            guard let v = Typography.parse(text, kind: f.kind) else {
                return fail(f, "“\(text)” isn't a number.")
            }
            guard f.range.contains(v) else {
                let lo = Typography.text(f.range.lowerBound, kind: f.kind)
                let hi = Typography.text(f.range.upperBound, kind: f.kind)
                return fail(f, "Enter a value from \(lo) to \(hi).")
            }
            t[f.code] = v
        }
        // Unchanged fields keep the file's value; only ones the user changed count as changes.
        for f in Typography.fields where t[f.code] == start[f.code] { t.values[f.code] = start.values[f.code] }
        problem = nil
        return t
    }

    private func fail(_ f: TypographyField, _ message: LocalizedStringKey) -> Typography? {
        NSSound.beep()
        problem = message; saved = false
        focus = f.code
        return nil
    }

    private func field(_ title: LocalizedStringKey, _ code: UInt16) -> some View {
        let f = Typography.field(code)!
        let text = Binding(get: { texts[code] ?? "" }, set: { texts[code] = $0; saved = false })
        return LabeledContent(title) {
            HStack(spacing: 4) {
                TextField("", text: text)
                    .labelsHidden().frame(width: 70).multilineTextAlignment(.trailing)
                    .focused($focus, equals: code)
                Stepper("", onIncrement: { step(f, by: 1) }, onDecrement: { step(f, by: -1) }).labelsHidden()
            }
        }
    }

    private func step(_ f: TypographyField, by n: Int) {
        let now = Typography.parse(texts[f.code] ?? "", kind: f.kind) ?? f.defaultValue
        let v = min(f.range.upperBound, max(f.range.lowerBound, now + n * f.step))
        texts[f.code] = Typography.text(v, kind: f.kind); saved = false
    }

    private func flag(_ title: LocalizedStringKey, _ code: UInt16) -> some View {
        Toggle(title, isOn: Binding(get: { flags[code] ?? false }, set: { flags[code] = $0; saved = false }))
    }
}

extension Typography {
    /// The values new documents take: the last ones saved with Save as Default (InPage keeps them in its INI
    /// file), or nil for the built-in ones.
    static var saved: Typography? {
        get {
            guard let d = UserDefaults.standard.data(forKey: "TypographyDefaults") else { return nil }
            return try? JSONDecoder().decode(Typography.self, from: d)
        }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: "TypographyDefaults") }
    }
}
