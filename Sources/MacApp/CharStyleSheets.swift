import AppKit
import Composer
import InpFormat
import SwiftUI
import UniformTypeIdentifiers

/// The working copy behind Format › Character Style Sheets…. Changes stay in the copy until Done or Apply; Cancel
/// drops them.
@MainActor final class CharStyleSheetsModel: ObservableObject {
    @Published var main: MainPart
    @Published var changed: Set<Int> = []
    @Published var selected: Int?
    @Published var message: String?

    init(main: MainPart, current: Int?) {
        self.main = main
        selected = current ?? 0
    }

    /// The styles as InPage lists them: "None" first, each followed by the styles based on it. A document without
    /// a character table still shows "None" (the table is made when a style is first saved).
    var tree: [(style: StyleInfo, depth: Int)] {
        let t = main.charStyleTree
        return t.isEmpty ? [(StyleInfo(slot: 0, name: String(localized: "None"), key: nil, base: nil), 0)] : t
    }
    var styles: [StyleInfo] { tree.map(\.style) }
    var usage: [Int: Int] { main.charStyleUsage }
    func name(_ slot: Int?) -> String { slot.flatMap { s in styles.first { $0.slot == s }?.name } ?? String(localized: "None") }

    /// A character style's resolved values (its base's, then its own) over the paragraph style Normal, as the
    /// Character dialog shows them.
    func format(of slot: Int?, in part: MainPart? = nil) -> SelectionFormat {
        let r = FormatResolver(part ?? main)
        var (c, p) = r.styleFormat(0)
        if let slot { FormatResolver.apply(r.charStyleRecords(slot), char: &c, para: &p) }
        let fonts = r.fontNames
        func n(_ k: Int) -> String { fonts.indices.contains(k) ? fonts[k] : "" }
        return SelectionFormat(char: c, para: p, urduFont: n(c.urduFont), latinFont: n(c.latinFont), style: 0)
    }

    /// The values a character style would have with these changes.
    func preview(slot: Int?, base: Int?, char: CharChange) -> SelectionFormat {
        var m = main
        guard let s = try? m.setCharStyle(slot: slot, name: "\u{1}preview", key: nil, base: base, set: char.records(&m))
        else { return format(of: base) }
        return format(of: s, in: m)
    }

    func save(slot: Int?, name: String, key: Character?, base: Int?, char: CharChange) -> Bool {
        var m = main
        do {
            let s = try m.setCharStyle(slot: slot, name: name, key: key, base: base, set: char.records(&m))
            main = m
            changed.insert(s)
            selected = s
            return true
        } catch {
            message = "\(error)"
            return false
        }
    }

    func remove(_ slot: Int) {
        do { try main.removeCharStyle(slot); changed.remove(slot); selected = styles.first?.slot } catch { message = "\(error)" }
    }

    func importStyles(from url: URL) {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        do {
            let other = try InpFile(bytes: [UInt8](try Data(contentsOf: url)))
            var m = main
            let names = try m.importCharStyles(from: other.main)
            main = m
            message = names.isEmpty
                ? String(localized: "\(url.lastPathComponent) has no character style sheets this document lacks.")
                : String(localized: "Imported: \(names.joined(separator: ", ")).")
        } catch {
            message = String(localized: "Could not import character style sheets: \(String(describing: error))")
        }
    }
}

/// Format › Character Style Sheets…: the document's character style sheets with New, Modify, Remove, Import and
/// Apply (InPage's Define Character Style Sheets).
struct CharStyleSheetsDialog: View {
    @ObservedObject var model: CharStyleSheetsModel
    /// Called with nil (Cancel), the slot to apply (Apply), or -1 (Done).
    let done: (Int?) -> Void
    @State private var editing: EditTarget?
    @State private var confirmRemove: StyleInfo?
    @State private var importing = false

    struct EditTarget: Identifiable { var slot: Int?; var id: Int { slot ?? -1 } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Character Style Sheets").font(.headline)
            HStack(alignment: .top, spacing: 12) {
                List(selection: $model.selected) {
                    ForEach(model.tree, id: \.style.slot) { entry in
                        let st = entry.style
                        HStack {
                            Text(st.name).padding(.leading, CGFloat(entry.depth) * 12)
                            Spacer()
                            if let k = st.key { Text("⌃⇧\(String(k))").foregroundStyle(.secondary).monospaced() }
                        }
                        .tag(st.slot)
                        .contentShape(Rectangle())
                        .onTapGesture(count: 2) { editing = EditTarget(slot: st.slot) }
                    }
                }
                .frame(width: 240, height: 260)
                VStack(alignment: .leading, spacing: 8) {
                    Button("New…") { editing = EditTarget(slot: nil) }
                    Button("Modify…") { if let s = model.selected { editing = EditTarget(slot: s) } }
                        .disabled(model.selected == nil)
                    Button("Remove…") { confirmRemove = model.styles.first { $0.slot == model.selected } }
                        .disabled(model.selected == nil || model.selected == 0)
                    Button("Import…") { importing = true }
                    Spacer()
                    if let s = model.selected, let st = model.styles.first(where: { $0.slot == s }) {
                        if s == 0 { Text("Text with no character style takes its paragraph style's values.").font(.footnote).fixedSize(horizontal: false, vertical: true) }
                        else { Text("Based on: \(model.name(st.base))").font(.footnote) }
                        Text("Used in \(model.usage[s, default: 0]) runs").font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .frame(width: 150, height: 260, alignment: .topLeading)
            }
            HStack {
                Spacer()
                Button("Cancel") { done(nil) }.keyboardShortcut(.cancelAction)
                Button("Apply") { if let s = model.selected { done(s) } }.disabled(model.selected == nil)
                Button("Done") { done(-1) }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .sheet(item: $editing) { target in
            CharStyleEditor(model: model, slot: target.slot) { editing = nil }
        }
        .alert("Remove character style sheet?", isPresented: Binding(get: { confirmRemove != nil }, set: { if !$0 { confirmRemove = nil } }),
               presenting: confirmRemove) { st in
            Button("Remove", role: .destructive) { model.remove(st.slot) }
            Button("Cancel", role: .cancel) {}
        } message: { st in
            Text("Do you really want to remove character style sheet \(st.name)?")
        }
        .alert(model.message ?? "", isPresented: Binding(get: { model.message != nil }, set: { if !$0 { model.message = nil } })) {
            Button("OK") {}
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [UTType.inpage]) { result in
            if case .success(let url) = result { model.importStyles(from: url) }
        }
    }
}

/// New or Modify in the Character Style Sheets dialog (InPage's Edit Character Style Sheet): name, Ctrl+Shift key,
/// base, and the Character dialog. Values not set come from the base style.
struct CharStyleEditor: View {
    @ObservedObject var model: CharStyleSheetsModel
    let slot: Int?
    let close: () -> Void
    @State private var name: String
    @State private var key: String
    @State private var base: Int?
    @State private var char = CharChange()
    @State private var showCharacter = false

    init(model: CharStyleSheetsModel, slot: Int?, close: @escaping () -> Void) {
        self.model = model; self.slot = slot; self.close = close
        let st = slot.flatMap { s in model.styles.first { $0.slot == s } }
        _name = State(initialValue: st?.name ?? "")
        _key = State(initialValue: st?.key.map { String($0) } ?? "")
        _base = State(initialValue: slot == 0 ? nil : (st?.base ?? 0))
    }

    private var current: SelectionFormat { model.preview(slot: slot, base: slot == 0 ? nil : base, char: char) }

    private var bases: [StyleInfo] {
        let excluded = slot.map { model.main.charStyleDescendants($0).union([$0]) } ?? []
        return model.tree.filter { !excluded.contains($0.style.slot) }.map { e in
            var st = e.style
            st.name = String(repeating: "  ", count: e.depth) + st.name
            return st
        }
    }

    private var summary: String {
        let f = current
        var parts = ["\(f.urduFont) / \(f.latinFont)", "\(f.char.size.formatted()) pt"]
        if f.char.weight >= 600 { parts.append(String(localized: "bold")) }
        if f.char.italic { parts.append(String(localized: "italic")) }
        if f.char.outline { parts.append(String(localized: "outline")) }
        return parts.joined(separator: ", ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(slot == nil ? "New Character Style Sheet" : "Edit Character Style Sheet").font(.headline)
            Form {
                TextField("Name", text: $name)
                LabeledContent("Key") {
                    HStack(spacing: 4) {
                        Text("⌃⇧").foregroundStyle(.secondary)
                        TextField("", text: Binding(get: { key }, set: { key = String($0.filter { $0.isLetter || $0.isNumber }.suffix(1)).uppercased() }))
                            .labelsHidden().frame(width: 36)
                    }
                }
                if slot != 0 {
                    Picker("Based on", selection: Binding(get: { base ?? 0 }, set: { base = $0 })) {
                        ForEach(bases) { st in Text(st.name).tag(st.slot) }
                    }
                }
                LabeledContent("Looks like") { Text(summary).foregroundStyle(.secondary).lineLimit(2) }
            }
            HStack {
                Button("Character…") { showCharacter = true }
                Spacer()
                Button("Cancel") { close() }.keyboardShortcut(.cancelAction)
                Button("OK") {
                    if model.save(slot: slot, name: name, key: key.first, base: slot == 0 ? nil : base, char: char) { close() }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 400)
        .sheet(isPresented: $showCharacter) {
            CharacterDialog(start: CharacterDialog.Values(current), colours: model.main.colourList.map(\.name),
                            documentFonts: model.main.fontListNames) { c in
                if let c { char.merge(c) }
                showCharacter = false
            }
        }
        .alert(model.message ?? "", isPresented: Binding(get: { model.message != nil }, set: { if !$0 { model.message = nil } })) {
            Button("OK") {}
        }
    }
}

/// The Format › Character Style submenu: "None" and each character style sheet with its ⌃⇧ key, rebuilt each time
/// it opens.
final class CharStyleMenuDelegate: NSObject, NSMenuDelegate {
    static let shared = CharStyleMenuDelegate()

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let main = (NSDocumentController.shared.currentDocument as? InpDocument)?.file?.main
        var tree = main?.charStyleTree ?? []
        if tree.isEmpty { tree = [(StyleInfo(slot: 0, name: String(localized: "None"), key: nil, base: nil), 0)] }
        for (st, depth) in tree {
            let item = NSMenuItem(title: st.name, action: #selector(PagesView.applyCharStyleSheet(_:)), keyEquivalent: "")
            item.tag = st.slot
            item.indentationLevel = min(depth, 15)
            if let k = st.key { item.keyEquivalent = String(k).lowercased(); item.keyEquivalentModifierMask = [.control, .shift] }
            menu.addItem(item)
        }
    }
}
