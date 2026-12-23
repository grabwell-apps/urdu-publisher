import AppKit
import Composer
import InpFormat
import SwiftUI
import UniformTypeIdentifiers

/// The working copy behind Format › Style Sheets… (…). Changes stay in the copy until Done or Apply; Cancel
/// drops them.
@MainActor final class StyleSheetsModel: ObservableObject {
    @Published var main: MainPart
    @Published var changed: Set<Int> = []
    @Published var selected: Int?
    @Published var message: String?

    init(main: MainPart, current: Int) {
        self.main = main
        selected = current
    }

    var styles: [StyleInfo] { main.styleList }
    var usage: [Int: Int] { main.styleUsage }
    func name(_ slot: Int?) -> String { slot.flatMap { s in styles.first { $0.slot == s }?.name } ?? String(localized: "None") }

    /// A style's resolved values (its base's, then its own), as the Character and Paragraph dialogs show them.
    func format(of slot: Int, in part: MainPart? = nil) -> SelectionFormat {
        let r = FormatResolver(part ?? main)
        let (c, p) = r.styleFormat(slot)
        let fonts = r.fontNames
        func n(_ k: Int) -> String { fonts.indices.contains(k) ? fonts[k] : "" }
        return SelectionFormat(char: c, para: p, urduFont: n(c.urduFont), latinFont: n(c.latinFont), style: slot)
    }

    /// The values a style would have with these changes (its base can change too).
    func preview(slot: Int?, base: Int?, char: CharChange, para: ParaChange, tabs: [TabStop]? = nil) -> SelectionFormat {
        var m = main
        guard let s = try? m.setStyle(slot: slot, name: "\u{1}preview", key: nil, base: base,
                                      set: char.records(&m) + para.records + tabRecords(tabs, base: base))
        else { return format(of: base ?? 0) }
        return format(of: s, in: m)
    }

    /// The style's own tab records that turn its base's stops into `tabs` (nil: no change). The first style has
    /// no base, so it lists its stops outright.
    func tabRecords(_ tabs: [TabStop]?, base: Int?) -> [Record] {
        guard let tabs else { return [] }
        let wanted = Array(tabs.sorted { $0.position < $1.position }.prefix(TabRecords.limit))
        let from = base.map { FormatResolver(main).styleTabs($0) } ?? []
        let recs = TabRecords.records(from: from, to: wanted)
        // A set that changes nothing still needs a record, so that the style's earlier own stops are dropped.
        return recs.isEmpty ? [Record(code: 0x7F93, value: [0xFF, 0x7F, 0xFF, 0x3F] + [UInt8](repeating: 0, count: 12))] : recs
    }

    func save(slot: Int?, name: String, key: Character?, base: Int?, char: CharChange, para: ParaChange,
              tabs: [TabStop]? = nil) -> Bool {
        var m = main
        do {
            let s = try m.setStyle(slot: slot, name: name, key: key, base: base,
                                   set: char.records(&m) + para.records + tabRecords(tabs, base: base))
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
        do { try main.removeStyle(slot); changed.remove(slot); selected = 0 } catch { message = "\(error)" }
    }

    func importStyles(from url: URL) {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        do {
            let other = try InpFile(bytes: [UInt8](try Data(contentsOf: url)))
            var m = main
            let names = try m.importStyles(from: other.main)
            main = m
            message = names.isEmpty
                ? String(localized: "\(url.lastPathComponent) has no style sheets this document lacks.")
                : String(localized: "Imported: \(names.joined(separator: ", ")).")
        } catch {
            message = String(localized: "Could not import style sheets: \(String(describing: error))")
        }
    }
}

/// Format › Style Sheets…: the document's paragraph style sheets with New, Modify, Remove, Import and Apply.
struct StyleSheetsDialog: View {
    @ObservedObject var model: StyleSheetsModel
    /// Called with nil (Cancel), or the slot to apply (Apply) / -1 (Done).
    let done: (Int?) -> Void
    @State private var editing: EditTarget?
    @State private var confirmRemove: StyleInfo?
    @State private var importing = false

    struct EditTarget: Identifiable { var slot: Int?; var id: Int { slot ?? -1 } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Style Sheets").font(.headline)
            HStack(alignment: .top, spacing: 12) {
                List(selection: $model.selected) {
                    ForEach(model.styles) { st in
                        HStack {
                            Text(st.name)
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
                        Text("Based on: \(model.name(st.base))").font(.footnote)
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
            StyleEditor(model: model, slot: target.slot) { editing = nil }
        }
        .alert("Remove style sheet?", isPresented: Binding(get: { confirmRemove != nil }, set: { if !$0 { confirmRemove = nil } }),
               presenting: confirmRemove) { st in
            Button("Remove", role: .destructive) { model.remove(st.slot) }
            Button("Cancel", role: .cancel) {}
        } message: { st in
            Text("Do you really want to remove style sheet \(st.name)?")
        }
        .alert(model.message ?? "", isPresented: Binding(get: { model.message != nil }, set: { if !$0 { model.message = nil } })) {
            Button("OK") {}
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [UTType.inpage]) { result in
            if case .success(let url) = result { model.importStyles(from: url) }
        }
    }
}

/// New or Modify in the Style Sheets dialog (InPage's Edit Style Sheet): name, Ctrl+Shift key, base, and the
/// Character and Paragraph dialogs for the style. Values not set come from the base style.
struct StyleEditor: View {
    @ObservedObject var model: StyleSheetsModel
    let slot: Int?
    let close: () -> Void
    @State private var name: String
    @State private var key: String
    @State private var base: Int?
    @State private var char = CharChange()
    @State private var para = ParaChange()
    @State private var tabs: [TabStop]?
    @State private var dialog: Dialog?

    enum Dialog: Int, Identifiable { case character, paragraph, borders, tabs, bullets, numbering, hyphenation; var id: Int { rawValue } }

    init(model: StyleSheetsModel, slot: Int?, close: @escaping () -> Void) {
        self.model = model; self.slot = slot; self.close = close
        let st = slot.flatMap { s in model.styles.first { $0.slot == s } }
        _name = State(initialValue: st?.name ?? "")
        _key = State(initialValue: st?.key.map { String($0) } ?? "")
        _base = State(initialValue: slot == 0 ? nil : (st?.base ?? 0))
    }

    /// What the style looks like with the changes made here (worked out on a scratch copy of the document).
    private var current: SelectionFormat { model.preview(slot: slot, base: slot == 0 ? nil : base, char: char, para: para, tabs: tabs) }

    private var bases: [StyleInfo] {
        let excluded = slot.map { model.main.styleDescendants($0).union([$0]) } ?? []
        return model.styles.filter { !excluded.contains($0.slot) }
    }

    private var summary: String {
        let f = current
        var parts = ["\(f.urduFont) / \(f.latinFont)", "\(f.char.size.formatted()) pt"]
        if f.char.weight >= 600 { parts.append(String(localized: "bold")) }
        if f.char.italic { parts.append(String(localized: "italic")) }
        if f.para.bullet.isBullet { parts.append(String(localized: "bullet, level \(f.para.bullet.level)")) }
        else if f.para.bullet.isList {
            parts.append((BulletFormat.formatNames[f.para.bullet.type] ?? "") + String(localized: ", level \(f.para.bullet.level)"))
        }
        parts.append(String(localized: String.LocalizationValue(ParagraphDialog.alignments[min(4, max(0, f.para.alignment))])).lowercased())
        return parts.joined(separator: ", ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(slot == nil ? "New Style Sheet" : "Edit Style Sheet").font(.headline)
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
                Button("Character…") { dialog = .character }
                Button("Paragraph…") { dialog = .paragraph }
                Button("Border…") { dialog = .borders }
            }
            HStack {
                Button("Tabs…") { dialog = .tabs }
                Button("Bullets…") { dialog = .bullets }
                Button("Numbering…") { dialog = .numbering }
                Button("Hyphenation…") { dialog = .hyphenation }
            }
            HStack {
                Spacer()
                Button("Cancel") { close() }.keyboardShortcut(.cancelAction)
                Button("OK") {
                    if model.save(slot: slot, name: name, key: key.first, base: slot == 0 ? nil : base, char: char, para: para,
                                  tabs: tabs) { close() }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 400)
        .sheet(item: $dialog) { d in
            switch d {
            case .character:
                CharacterDialog(start: CharacterDialog.Values(current), colours: model.main.colourList.map(\.name),
                                documentFonts: model.main.fontListNames) { c in
                    if let c { char.merge(c) }
                    dialog = nil
                }
            case .paragraph:
                ParagraphDialog(start: ParagraphDialog.Values(current.para)) { p in
                    if let p { para.merge(p) }
                    dialog = nil
                }
            case .borders:
                BordersDialog(start: current.para, colours: model.main.colourList) { p in
                    if let p { para.merge(p) }
                    dialog = nil
                }
            case .tabs:
                TabsDialog(tabs: current.para.tabs, defaultTab: current.para.defaultTab,
                           rightToLeft: current.para.rightToLeft) { t, d in
                    if let t { tabs = t }
                    if let d { para.defaultTab = d }
                    dialog = nil
                }
            case .hyphenation:
                HyphenationDialog(start: current.para) { p in
                    if let p { para.merge(p) }
                    dialog = nil
                }
            case .bullets, .numbering:
                StyleListDialog(start: current.para.bullet, preferNumbers: d == .numbering, defaults: ListDefaults.saved) { b in
                    if let b { para.bullet = b }
                    dialog = nil
                }
            }
        }
        .alert(model.message ?? "", isPresented: Binding(get: { model.message != nil }, set: { if !$0 { model.message = nil } })) {
            Button("OK") {}
        }
    }
}

/// The Format › Style submenu: one item per style sheet with its ⌃⇧ key, rebuilt each time it opens.
final class StyleMenuDelegate: NSObject, NSMenuDelegate {
    static let shared = StyleMenuDelegate()

    func menuNeedsUpdate(_ menu: NSMenu) {
        let fixed = menu.items.prefix { $0.tag != Self.firstStyleTag }
        menu.removeAllItems()
        for i in fixed { menu.addItem(i) }
        guard let doc = NSDocumentController.shared.currentDocument as? InpDocument, let main = doc.file?.main else { return }
        for (n, st) in main.styleList.enumerated() {
            let item = NSMenuItem(title: st.name, action: #selector(PagesView.applyStyleSheet(_:)), keyEquivalent: "")
            item.tag = st.slot
            if let k = st.key { item.keyEquivalent = String(k).lowercased(); item.keyEquivalentModifierMask = [.control, .shift] }
            if n == 0 { item.tag = Self.firstStyleTag; item.representedObject = st.slot }
            menu.addItem(item)
        }
    }

    /// Marks where the style items start (the first one carries its slot in representedObject).
    static let firstStyleTag = -1000
}
