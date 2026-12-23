import AppKit
import InpFormat
import SwiftUI

/// File › New: page size and orientation, number of pages, margins, direction, columns and gutter,
/// automatic text box, double sided, facing pages, and Save as Default.
struct NewDocumentDialog: View {
    @State private var v: NewDocumentSettings
    @State private var saveAsDefault = false
    /// Format › Document…: the same dialog for an open document, without the choices only File › New makes
    /// (pages, direction, double sided, automatic text box, Save as Default).
    let existing: Bool
    let done: (NewDocumentSettings?) -> Void

    init(start: NewDocumentSettings, existing: Bool = false, done: @escaping (NewDocumentSettings?) -> Void) {
        _v = State(initialValue: start); self.existing = existing; self.done = done
    }

    private var presetBinding: Binding<Int> {
        Binding(get: { v.preset ?? -1 }, set: { i in
            guard NewDocumentSettings.presets.indices.contains(i) else { return }
            let p = NewDocumentSettings.presets[i], land = v.landscape
            v.width = land ? p.height : p.width; v.height = land ? p.width : p.height
        })
    }

    private var landscapeBinding: Binding<Bool> {
        Binding(get: { v.landscape }, set: { l in
            if l != v.landscape { (v.width, v.height) = (v.height, v.width) }
        })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(existing ? "Document" : "New Document").font(.headline)
            HStack(alignment: .top, spacing: 16) {
                Form {
                    Section("Page") {
                        Picker("Size", selection: presetBinding) {
                            ForEach(NewDocumentSettings.presets.indices, id: \.self) { i in
                                Text(LocalizedStringKey(NewDocumentSettings.presets[i].name)).tag(i)
                            }
                            Text("Custom").tag(-1)
                        }
                        number("Width", $v.width)
                        number("Height", $v.height)
                        Picker("Orientation", selection: landscapeBinding) {
                            Text("Portrait").tag(false)
                            Text("Landscape").tag(true)
                        }
                        .pickerStyle(.segmented)
                        if !existing { Stepper("Pages: \(v.pages)", value: $v.pages, in: 1...999) }
                    }
                    Section("Layout") {
                        Picker("Direction", selection: $v.rightToLeft) {
                            Text("Right to left").tag(true)
                            Text("Left to right").tag(false)
                        }
                        .disabled(existing)
                        Toggle("Double sided", isOn: $v.doubleSided)
                            .onChange(of: v.doubleSided) { _, on in if !on { v.facingPages = false } }
                            .disabled(existing)
                        Toggle("Facing pages", isOn: $v.facingPages).disabled(!v.doubleSided)
                        if existing {
                            Text("Direction and Double sided are set when a document is made.")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
                .formStyle(.grouped)
                .frame(width: 330)
                Form {
                    Section("Margins") {
                        number(v.doubleSided ? "Inside" : "Left", $v.marginLeft)
                        number(v.doubleSided ? "Outside" : "Right", $v.marginRight)
                        number("Top", $v.marginTop)
                        number("Bottom", $v.marginBottom)
                    }
                    Section(existing ? "Column guides" : "Columns") {
                        Stepper("Columns: \(v.columns)", value: $v.columns, in: 1...20)
                        number("Gutter", $v.gutter)
                        if existing {
                            Text("Columns set the grid of column guides; text boxes keep their own columns.")
                                .font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        } else {
                            Toggle("Automatic text box", isOn: $v.automaticTextBox)
                        }
                    }
                }
                .formStyle(.grouped)
                .frame(width: 300)
            }
            .frame(height: ScreenFit.height(500))
            if let p = v.problem {
                Text(Self.message(p)).font(.footnote).foregroundStyle(.red)
            }
            HStack {
                if !existing { Toggle("Save as Default", isOn: $saveAsDefault) }
                Spacer()
                Button("Cancel") { done(nil) }.keyboardShortcut(.cancelAction)
                Button("OK") {
                    if saveAsDefault { NewDocumentSettings.saved = v }
                    done(v)
                }
                .keyboardShortcut(.defaultAction).disabled(v.problem != nil)
            }
        }
        .padding(20)
    }

    static func message(_ p: String) -> LocalizedStringKey {
        switch p {
        case "pageSize": "The page must be between 1 and 48 inches (72–3456 pt) each way."
        case "pages": "A new document has 1 to 999 pages."
        case "columns": "A text box has 1 to 20 columns."
        case "negative": "Margins and the gutter can't be negative."
        default: "The margins and gutter leave no room for text."
        }
    }

    private func number(_ title: LocalizedStringKey, _ value: Binding<Double>) -> some View {
        LabeledContent(title) {
            HStack(spacing: 4) {
                TextField("", value: value, format: .number.precision(.fractionLength(0...2)))
                    .labelsHidden().frame(width: 70)
                Text("pt").foregroundStyle(.secondary)
            }
        }
    }
}

extension NewDocumentSettings {
    /// The dialog's starting values: the last ones saved with Save as Default (InPage keeps them in its INI file).
    static var saved: NewDocumentSettings {
        get {
            guard let d = UserDefaults.standard.data(forKey: "NewDocumentDefaults"),
                  let s = try? JSONDecoder().decode(NewDocumentSettings.self, from: d) else { return NewDocumentSettings() }
            return s
        }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: "NewDocumentDefaults") }
    }
}

/// Opens the New Document dialog in its own window, then a window for the new, untitled document.
@MainActor enum NewDocumentFlow {
    private(set) static var panel: NSWindow?

    /// File › New: the template chooser when the templates folder holds any (InPage's rule), else the New
    /// Document dialog.
    static func start(target: URL? = nil) {
        if let panel, panel.isVisible { panel.makeKeyAndOrderFront(nil); return }
        self.target = target
        // A document replacing a missing file goes straight to the New Document dialog.
        let groups = target == nil ? TemplateLibrary.groups() : []
        if !groups.isEmpty {
            let w = NSWindow(contentViewController: NSHostingController(rootView: TemplateChooser(groups: groups) { choice in
                panel?.close(); panel = nil
                switch choice {
                case .none: StartWindow.showIfNoDocuments()
                case .some(.none): showDialog()
                case .some(.some(let url)):
                    NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { _, _, error in
                        if let error { Alerts.present(error) }
                    }
                }
            }))
            w.title = String(localized: "New Document")
            w.styleMask = [.titled]
            w.center()
            panel = w
            w.makeKeyAndOrderFront(nil)
            return
        }
        showDialog()
    }

    /// Where the new document is to be saved: set when it replaces a file that couldn't be found.
    private static var target: URL?

    private static func showDialog() {
        // -DebugAcceptNew YES: accept the dialog's starting values at once (headless checks).
        if UserDefaults.standard.bool(forKey: "DebugAcceptNew") { finish(.saved); return }
        let w = NSWindow(contentViewController: NSHostingController(rootView: NewDocumentDialog(start: .saved) { s in
            finish(s)
        }))
        w.title = String(localized: "New Document")
        w.styleMask = [.titled]
        w.center()
        panel = w
        w.makeKeyAndOrderFront(nil)
    }

    static func finish(_ s: NewDocumentSettings?) {
        panel?.close(); panel = nil
        let target = self.target
        self.target = nil
        guard let s else { StartWindow.showIfNoDocuments(); return }
        do {
            let doc = try InpDocument(newWith: s)
            if let target { doc.takeName(of: target) }
            NSDocumentController.shared.addDocument(doc)
            doc.makeWindowControllers()
            doc.showWindows()
        } catch {
            Alerts.present(error)
        }
    }
}
