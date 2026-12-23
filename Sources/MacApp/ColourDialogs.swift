import AppKit
import Composer
import InpFormat
import SwiftUI
import UniformTypeIdentifiers

/// The working copy behind Format › Define Colours…. Changes are kept in the copy and become one undoable change
/// when the sheet closes.
@MainActor final class ColoursModel: ObservableObject {
    @Published var main: MainPart
    @Published var selected: Int?
    @Published var message: String?

    init(main: MainPart) { self.main = main }

    /// Colours a user can see: every slot with a name (removed colours keep an empty slot).
    var colours: [(slot: Int, colour: DocColour)] {
        main.documentColours.enumerated().filter { !$0.element.isRemoved }.map { ($0.offset, $0.element) }
    }
    var canEdit: Bool { !(main.colours ?? []).isEmpty && (main.colours ?? []).allSatisfy { $0.count == DocColour.entrySize } }
    func isFixed(_ slot: Int) -> Bool { slot < MainPart.fixedColours }

    func run(_ body: (inout MainPart) throws -> Void) -> Bool {
        var m = main
        do { try body(&m); main = m; return true } catch let e as ColourError {
            message = Self.describe(e)
        } catch { message = "\(error)" }
        return false
    }

    static func describe(_ e: ColourError) -> String {
        switch e {
        case .limit: return String(localized: "A document can't have more than \(MainPart.colourLimit) colours.")
        case .nameEmpty: return String(localized: "Enter a name for the colour.")
        case .nameUsed(let n): return String(localized: "The name \(n) is already used.")
        case .fixed(let n): return String(localized: "\(n) can't be changed or removed.")
        case .inUse(let n): return String(localized: "\(n) can't be removed because the document uses it.")
        case .unsupported: return String(localized: "This document's colours can't be edited (an InPage 1 or 2 colour list).")
        }
    }

    func importColours(from url: URL) {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        do {
            let other = try InpFile(bytes: [UInt8](try Data(contentsOf: url)))
            var names: [String] = []
            if run({ names = try $0.importColours(from: other.main) }) {
                message = names.isEmpty
                    ? String(localized: "\(url.lastPathComponent) has no colours this document lacks.")
                    : String(localized: "Imported \(names.count) colours: \(names.joined(separator: ", ")).")
            }
        } catch {
            message = String(localized: "Could not import colours: \(String(describing: error))")
        }
    }
}

/// A colour list entry as a SwiftUI colour.
extension DocColour {
    var swiftUIColor: Color { Color(red: Double(red) / 255, green: Double(green) / 255, blue: Double(blue) / 255) }
}

/// A small square showing a colour; None is drawn as a white square with a red diagonal.
struct ColourSwatch: View {
    let colour: DocColour
    var size: CGFloat = 14
    var body: some View {
        ZStack {
            Rectangle().fill(colour.isNone ? Color.white : colour.swiftUIColor)
            if colour.isNone {
                Path { p in p.move(to: CGPoint(x: 0, y: size)); p.addLine(to: CGPoint(x: size, y: 0)) }
                    .stroke(Color.red, lineWidth: 1)
            }
        }
        .frame(width: size, height: size)
        .overlay(Rectangle().stroke(Color.secondary.opacity(0.6), lineWidth: 0.5))
    }
}

/// Format › Define Colours… (InPage's Define Colors): the document's colours with New, Modify, Remove and Import.
/// None, White and Black can't be modified or removed; a colour the document uses can't be removed.
struct DefineColoursDialog: View {
    @ObservedObject var model: ColoursModel
    let close: () -> Void
    @State private var editing: EditTarget?
    @State private var confirmRemove: Int?
    @State private var importing = false

    struct EditTarget: Identifiable { var slot: Int?; var id: Int { slot ?? -1 } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Define Colours").font(.headline)
            HStack(alignment: .top, spacing: 12) {
                List(selection: $model.selected) {
                    ForEach(model.colours, id: \.slot) { item in
                        HStack(spacing: 8) {
                            ColourSwatch(colour: item.colour)
                            Text(item.colour.name)
                            Spacer()
                            Text(item.colour.mode == 1 ? "CMYK" : "RGB").font(.caption).foregroundStyle(.secondary)
                        }
                        .tag(item.slot)
                        .contentShape(Rectangle())
                        .onTapGesture(count: 2) { if !model.isFixed(item.slot) && model.canEdit { editing = EditTarget(slot: item.slot) } }
                    }
                }
                .frame(width: 260, height: 300)
                VStack(alignment: .leading, spacing: 8) {
                    Button("New…") { editing = EditTarget(slot: nil) }
                        .disabled(!model.canEdit || (model.main.colours?.count ?? 0) >= MainPart.colourLimit)
                    Button("Modify…") { if let s = model.selected { editing = EditTarget(slot: s) } }
                        .disabled(!model.canEdit || model.selected.map(model.isFixed) ?? true)
                    Button("Remove…") { removeSelected() }
                        .disabled(!model.canEdit || model.selected.map(model.isFixed) ?? true)
                    Button("Import…") { importing = true }.disabled(!model.canEdit)
                    Spacer()
                    Text("\(model.colours.count) colours").font(.footnote).foregroundStyle(.secondary)
                }
                .frame(width: 130, height: 300, alignment: .topLeading)
            }
            HStack {
                Spacer()
                Button("Close") { close() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .sheet(item: $editing) { target in
            let start = target.slot.map { model.main.documentColours[$0] }
                ?? model.selected.map { s -> DocColour in
                    var c = model.main.documentColours[s]; c.name = ""; c.isNone = false
                    if c.mode == 0 { c.setCMYKFromRGB() }
                    return c
                } ?? DocColour()
            ColourEditor(isNew: target.slot == nil, start: start) { c in
                guard let c else { editing = nil; return }
                if let s = target.slot {
                    if model.run({ try $0.modifyColour(s, to: c) }) { editing = nil }
                } else {
                    var slot = 0
                    if model.run({ slot = try $0.addColour(c) }) { model.selected = slot; editing = nil }
                }
            }
            .alert(model.message ?? "", isPresented: Binding(get: { model.message != nil && editing != nil },
                                                             set: { if !$0 { model.message = nil } })) {
                Button("OK") {}
            }
        }
        .alert("Remove colour?", isPresented: Binding(get: { confirmRemove != nil }, set: { if !$0 { confirmRemove = nil } }),
               presenting: confirmRemove) { slot in
            Button("Remove", role: .destructive) {
                let visible = model.colours.map(\.slot)
                let at = visible.firstIndex(of: slot) ?? 0
                if model.run({ try $0.removeColour(slot) }) {
                    let rest = model.colours.map(\.slot)
                    model.selected = rest.isEmpty ? nil : rest[min(at, rest.count - 1)]
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: { slot in
            Text("Do you really want to remove \(model.main.documentColours[slot].name)? The document doesn't use it.")
        }
        .alert(model.message ?? "", isPresented: Binding(get: { model.message != nil && editing == nil },
                                                         set: { if !$0 { model.message = nil } })) {
            Button("OK") {}
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [UTType.inpage]) { result in
            if case .success(let url) = result { model.importColours(from: url) }
        }
    }

    private func removeSelected() {
        guard let s = model.selected else { return }
        if model.main.colourUsage().contains(s) {
            model.message = ColoursModel.describe(.inUse(model.main.documentColours[s].name))
        } else {
            confirmRemove = s
        }
    }
}

/// New or Modify in Define Colours (InPage's Define Color): name (new colours only; names can't change later),
/// colour mode, and the values for that mode. Changing RGB updates CMYK and the other way round.
struct ColourEditor: View {
    let isNew: Bool
    let done: (DocColour?) -> Void
    @State private var c: DocColour

    init(isNew: Bool, start: DocColour, done: @escaping (DocColour?) -> Void) {
        self.isNew = isNew; self.done = done
        _c = State(initialValue: start)
    }

    private var picked: Binding<Color> {
        Binding(get: { c.swiftUIColor }, set: { new in
            guard let s = NSColor(new).usingColorSpace(.sRGB) else { return }
            c.red = UInt8((s.redComponent * 255).rounded()); c.green = UInt8((s.greenComponent * 255).rounded())
            c.blue = UInt8((s.blueComponent * 255).rounded())
            c.setCMYKFromRGB()
        })
    }

    private func rgb(_ title: LocalizedStringKey, _ k: WritableKeyPath<DocColour, UInt8>) -> some View {
        LabeledContent(title) {
            TextField("", value: Binding(get: { Int(c[keyPath: k]) },
                                         set: { c[keyPath: k] = UInt8(clamping: $0); c.setCMYKFromRGB() }),
                      format: .number).labelsHidden().frame(width: 60)
        }
        .disabled(c.mode != 0)
    }

    private func cmyk(_ title: LocalizedStringKey, _ k: WritableKeyPath<DocColour, UInt8>) -> some View {
        LabeledContent(title) {
            HStack(spacing: 4) {
                TextField("", value: Binding(get: { Int((Double(c[keyPath: k]) * 100 / 255).rounded()) },
                                             set: { c[keyPath: k] = UInt8(min(255, (Double(max(0, $0)) * 255 / 100).rounded())); c.setRGBFromCMYK() }),
                          format: .number).labelsHidden().frame(width: 60)
                Text("%").foregroundStyle(.secondary)
            }
        }
        .disabled(c.mode != 1)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(isNew ? "New Colour" : "Modify Colour").font(.headline)
            HStack(alignment: .top, spacing: 16) {
                Form {
                    if isNew {
                        TextField("Name", text: Binding(get: { c.name }, set: { c.name = String($0.prefix(MainPart.colourNameLimit)) }))
                    } else {
                        LabeledContent("Name") { Text(c.name) }
                    }
                    Picker("Colour mode", selection: $c.mode) {
                        Text("RGB").tag(0)
                        Text("CMYK").tag(1)
                    }
                    rgb("Red", \.red); rgb("Green", \.green); rgb("Blue", \.blue)
                    cmyk("Cyan", \.cyan); cmyk("Magenta", \.magenta); cmyk("Yellow", \.yellow); cmyk("Black", \.black)
                }
                VStack(spacing: 10) {
                    Rectangle().fill(c.swiftUIColor).frame(width: 90, height: 90)
                        .overlay(Rectangle().stroke(Color.secondary.opacity(0.6), lineWidth: 0.5))
                    ColorPicker("Pick…", selection: picked, supportsOpacity: false).disabled(c.mode != 0)
                }
            }
            HStack {
                Spacer()
                Button("Cancel") { done(nil) }.keyboardShortcut(.cancelAction)
                Button("OK") { done(c) }.keyboardShortcut(.defaultAction)
                    .disabled(isNew && c.name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 440)
    }
}

extension PagesView {
    @IBAction func showDefineColours(_ sender: Any?) {
        guard let doc = document, let main = doc.file?.main, doc.canEditText, let window else { NSSound.beep(); return }
        let model = ColoursModel(main: main)
        var sheet: NSWindow?
        let view = DefineColoursDialog(model: model) { [weak window, weak doc] in
            if let sheet { window?.endSheet(sheet) }
            guard let doc, model.main.colours != main.colours else { return }
            let colours = model.main.colours
            doc.changeMain(actionName: String(localized: "Define Colours")) { m, _ in m.colours = colours }
        }
        sheet = NSWindow(contentViewController: NSHostingController(rootView: view))
        window.beginSheet(sheet!)
    }
}
