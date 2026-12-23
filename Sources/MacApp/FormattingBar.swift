import AppKit
import Composer
import InpFormat
import SwiftUI

/// The formatting bar above the pages: InPage's Text Attributes ribbon. It shows the formatting at the selection
/// and applies a change as soon as it is made: menus and buttons at once, typed values on Return (the keyboard
/// then goes back to the text; Escape goes back without applying). Tab mode puts the tabs ribbon in its place,
/// as InPage does.
@MainActor final class FormatBarModel: ObservableObject {
    @Published var enabled = false
    @Published var styles: [StyleInfo] = []
    @Published var style = 0
    /// Character styles in InPage's tree order, names indented by depth ("None" first).
    @Published var charStyles: [StyleInfo] = []
    @Published var charStyle = 0
    @Published var alignment = 0
    @Published var rightToLeft = true
    @Published var lineSpacing: Double = 0          // 0 = automatic
    @Published var interLine: Double = 0
    @Published var documentFonts: [String] = []
    @Published var latinFont = ""
    @Published var urduFont = ""
    @Published var size: Double = 12
    @Published var bold = false
    @Published var italic = false
    @Published var outline = false
    @Published var colours: [(slot: Int, colour: DocColour)] = []
    @Published var colour = 2
    @Published var emphasis = 0
    @Published var language = 0
    @Published var kashida = 0
    @Published var spacing: Double = 0
    @Published var scaling: Double = 100
    @Published var list = BulletFormat()
    @Published var tabMode = false
    /// Bumped when the keyboard should leave the bar's fields.
    @Published var blurRequest = 0
    weak var view: PagesView?
    private var loaded: SelectionFormat?

    /// Reads the formatting at the selection (the same values the Character and Paragraph dialogs start from).
    func load(_ f: SelectionFormat?, main: MainPart?, editable: Bool) {
        loaded = f
        enabled = editable && f != nil
        guard let f, let main else { return }
        styles = main.styleList
        style = f.style
        let tree = main.charStyleTree
        charStyles = tree.isEmpty ? [StyleInfo(slot: 0, name: String(localized: "None"), key: nil, base: nil)]
            : tree.map { e in var st = e.style; st.name = String(repeating: "  ", count: e.depth) + st.name; return st }
        charStyle = f.charStyle
        alignment = f.para.alignment; rightToLeft = f.para.rightToLeft
        lineSpacing = f.para.lineSpacing; interLine = f.para.interLineSpacing
        documentFonts = Array(Set(main.fontListNames)).sorted()
        latinFont = f.latinFont; urduFont = f.urduFont
        size = f.char.size
        bold = f.char.weight >= 600; italic = f.char.italic; outline = f.char.outline
        colours = main.documentColours.enumerated().filter { !$0.element.isRemoved }.map { ($0.offset, $0.element) }
        colour = f.char.colourIndex
        emphasis = f.char.underline
        language = f.char.subLanguage; kashida = f.char.kashida
        spacing = f.char.size > 0 ? (f.char.spacing / f.char.size * 1000).rounded() / 10 : 0
        scaling = (f.char.widthPermille / 10 * 10).rounded() / 10
        list = f.para.bullet
        tabMode = view?.tabMode != nil
    }

    // MARK: applying

    func char(_ name: String, _ build: (inout CharChange) -> Void) {
        var c = CharChange()
        build(&c)
        guard !c.isEmpty else { return }
        view?.document?.applyFormat(char: c, actionName: name)
        view?.refreshFormatBar()
    }

    func para(_ name: String, _ build: (inout ParaChange) -> Void) {
        var p = ParaChange()
        build(&p)
        guard !p.isEmpty else { return }
        view?.document?.applyFormat(para: p, actionName: name)
    }

    func setStyle(_ slot: Int) { view?.document?.applyStyle(slot) }
    func setCharStyle(_ slot: Int) { view?.document?.applyCharStyle(slot); view?.refreshFormatBar() }
    func setAlignment(_ a: Int) { para(String(localized: "Alignment")) { $0.alignment = a } }
    func setDirection(_ rtl: Bool) { para(String(localized: "Paragraph Direction")) { $0.rightToLeft = rtl } }
    func setLatinFont(_ n: String) { char(String(localized: "Font")) { $0.latinFont = n } }
    func setUrduFont(_ n: String) { char(String(localized: "Font")) { $0.urduFont = n } }
    func setBold(_ v: Bool) { char(String(localized: "Bold")) { $0.bold = v } }
    func setItalic(_ v: Bool) { char(String(localized: "Italic")) { $0.italic = v } }
    func setOutline(_ v: Bool) { char(String(localized: "Outline")) { $0.outline = v } }
    func setColour(_ i: Int) { char(String(localized: "Colour")) { $0.colourIndex = i } }
    func setEmphasis(_ e: Int) { char(String(localized: "Emphasis")) { $0.emphasis = e } }
    /// InPage: double-clicking the ribbon opens Typographic Preferences.
    func openTypography() {
        (view?.window?.windowController as? DocumentWindowController)?.showTypographicPreferences(nil)
    }
    func setLanguage(_ l: Int) { char(String(localized: "Language")) { $0.subLanguage = l } }
    func setKashida(_ k: Int) { char(String(localized: "Kashida")) { $0.kashida = k } }
    func toggleList(_ tag: Int) { view?.document?.toggleList(PagesView.listKind(tag)) }
    func changeLevel(_ step: Int) { view?.document?.changeListLevel(by: step) }
    func toggleTabs() { view?.toggleTabMode(nil) }

    /// Typed values: applied when they differ from the selection's.
    func commitNumbers() {
        guard let f = loaded else { return }
        let oldSpacing = f.char.size > 0 ? (f.char.spacing / f.char.size * 1000).rounded() / 10 : 0
        let oldScaling = (f.char.widthPermille / 10 * 10).rounded() / 10
        char(String(localized: "Character")) { c in
            if size != f.char.size { c.size = min(1024, max(1, size)) }
            if spacing != oldSpacing { c.spacingPercent = spacing }
            if scaling != oldScaling { c.widthPercent = min(400, max(10, scaling)) }
        }
        para(String(localized: "Line Spacing")) { p in
            if lineSpacing != f.para.lineSpacing { p.lineSpacing = max(0, lineSpacing) }
            if interLine != f.para.interLineSpacing { p.interLineSpacing = interLine }
        }
        backToText()
    }

    func backToText() {
        blurRequest += 1
        if let v = view { v.window?.makeFirstResponder(v) }
        view?.refreshFormatBar()
    }
}

struct FormattingBar: View {
    static let height: CGFloat = 64
    @ObservedObject var model: FormatBarModel
    @FocusState private var focused: Bool

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    stylePicker
                    number("arrow.up.and.down.text.horizontal", value: $model.lineSpacing, unit: "pt", width: 50,
                           help: "Line height (0 = automatic)")
                    fontMenu(model.latinFont, help: "Latin font", mac: MacFonts.all, set: model.setLatinFont)
                    toggles
                    sizeField
                    number("character.cursor.ibeam", value: $model.spacing, unit: "%", width: 44, help: "Character spacing (% of the size)")
                    languagePicker
                    Divider().frame(height: 20)
                    listButtons
                    Button { model.toggleTabs() } label: { Image(systemName: "ruler") }
                        .help("Tabs and indents (⌃⌘T)")
                        .background(model.tabMode ? Color.accentColor.opacity(0.25) : .clear, in: RoundedRectangle(cornerRadius: 4))
                }
                HStack(spacing: 8) {
                    alignmentPicker
                    number("text.line.first.and.arrowtriangle.forward", value: $model.interLine, unit: "pt", width: 50,
                           help: "Space between lines")
                    fontMenu(model.urduFont, help: "Urdu font", mac: MacFonts.arabic, set: model.setUrduFont)
                    colourPicker
                    directionPicker
                    emphasisPicker
                    number("arrow.left.and.right.text.vertical", value: $model.scaling, unit: "%", width: 44, help: "Character scaling")
                    kashidaPicker
                    Divider().frame(height: 20)
                    charStylePicker
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 5)
            .controlSize(.small)
            .disabled(!model.enabled)
            .background(Color.clear.contentShape(Rectangle()).onTapGesture(count: 2) { model.openTypography() })
        }
        .frame(height: Self.height)
        .onChange(of: model.blurRequest) { _, _ in focused = false }
    }

    private var charStylePicker: some View {
        Picker("", selection: Binding(get: { model.charStyle }, set: { model.setCharStyle($0) })) {
            ForEach(model.charStyles) { Text($0.name).tag($0.slot) }
            if !model.charStyles.contains(where: { $0.slot == model.charStyle }) { Text("Style \(model.charStyle)").tag(model.charStyle) }
        }
        .labelsHidden().frame(width: 140).help("Character style sheet")
    }

    private var stylePicker: some View {
        Picker("", selection: Binding(get: { model.style }, set: { model.setStyle($0) })) {
            ForEach(model.styles) { Text($0.name).tag($0.slot) }
            if !model.styles.contains(where: { $0.slot == model.style }) { Text("Style \(model.style)").tag(model.style) }
        }
        .labelsHidden().frame(width: 140).help("Style sheet")
    }

    private var alignmentPicker: some View {
        Picker("", selection: Binding(get: { model.alignment }, set: { model.setAlignment($0) })) {
            Image(systemName: "text.alignleft").tag(0).help("Left")
            Image(systemName: "text.alignright").tag(1).help("Right")
            Image(systemName: "text.aligncenter").tag(2).help("Centre")
            Image(systemName: "text.justify.trailing").tag(3).help("Justify")
            Image(systemName: "text.justify").tag(4).help("Justify all lines")
        }
        .pickerStyle(.segmented).labelsHidden().frame(width: 140).help("Alignment")
    }

    private var directionPicker: some View {
        Picker("", selection: Binding(get: { model.rightToLeft }, set: { model.setDirection($0) })) {
            Image(systemName: "arrow.right").tag(false).help("Left to right")
            Image(systemName: "arrow.left").tag(true).help("Right to left")
        }
        .pickerStyle(.segmented).labelsHidden().frame(width: 60).help("Line direction")
    }

    private var toggles: some View {
        HStack(spacing: 2) {
            Toggle(isOn: Binding(get: { model.bold }, set: { model.setBold($0) })) { Image(systemName: "bold") }.help("Bold (⌘B)")
            Toggle(isOn: Binding(get: { model.italic }, set: { model.setItalic($0) })) { Image(systemName: "italic") }.help("Italic (⌘I)")
            Toggle(isOn: Binding(get: { model.outline }, set: { model.setOutline($0) })) { Image(systemName: "character.textbox") }.help("Outline")
        }
        .toggleStyle(.button)
    }

    private var sizeField: some View {
        HStack(spacing: 2) {
            TextField("", value: $model.size, format: .number.precision(.fractionLength(0...2)))
                .labelsHidden().frame(width: 44).focused($focused)
                .onSubmit { model.commitNumbers() }.onExitCommand { model.backToText() }
            Menu {
                ForEach([9, 10, 11, 12, 14, 16, 18, 20, 24, 28, 32, 36, 48, 60, 72], id: \.self) { s in
                    Button("\(s)") { model.char(String(localized: "Size")) { $0.size = Double(s) } }
                }
            } label: { Image(systemName: "chevron.up.chevron.down") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            Text("pt").foregroundStyle(.secondary)
        }
        .help("Size (⇧⌘> bigger, ⇧⌘< smaller)")
    }

    private var colourPicker: some View {
        Picker("", selection: Binding(get: { model.colour }, set: { model.setColour($0) })) {
            ForEach(model.colours, id: \.slot) { item in
                Label { Text(item.colour.name) } icon: { Image(nsImage: Self.swatch(item.colour)) }.tag(item.slot)
            }
            if !model.colours.contains(where: { $0.slot == model.colour }) { Text("Colour \(model.colour)").tag(model.colour) }
        }
        .labelsHidden().frame(width: 130).help("Text colour")
    }

    private var emphasisPicker: some View {
        Picker("", selection: Binding(get: { model.emphasis }, set: { model.setEmphasis($0) })) {
            ForEach(PageRenderer.Emphasis.names.indices, id: \.self) { i in
                Text(LocalizedStringKey(PageRenderer.Emphasis.names[i])).tag(i)
            }
            if !PageRenderer.Emphasis.names.indices.contains(model.emphasis) { Text("Other (\(model.emphasis))").tag(model.emphasis) }
        }
        .labelsHidden().frame(width: 130).help("Emphasis")
    }

    /// InPage's text ribbon has the Character dialog's Language and Kashida lists too (0x021C).
    private var languagePicker: some View {
        Picker("", selection: Binding(get: { model.language }, set: { model.setLanguage($0) })) {
            Text("Urdu").tag(0); Text("Arabic").tag(1); Text("Persian").tag(2)
            if !(0...2).contains(model.language) { Text("Other (\(model.language))").tag(model.language) }
        }
        .labelsHidden().frame(width: 84).help("Language")
    }

    private var kashidaPicker: some View {
        Picker("", selection: Binding(get: { model.kashida }, set: { model.setKashida($0) })) {
            Text("K-None").tag(0); Text("K-Auto").tag(1); Text("K-Always").tag(2)
            if !(0...2).contains(model.kashida) { Text("Other (\(model.kashida))").tag(model.kashida) }
        }
        .labelsHidden().frame(width: 84).help("Kashida")
    }

    private var listButtons: some View {
        HStack(spacing: 2) {
            Toggle(isOn: Binding(get: { model.list.isBullet }, set: { _ in model.toggleList(0) })) { Image(systemName: "list.bullet") }
                .help("Bulleted list")
            Toggle(isOn: Binding(get: { model.list.isNumbering }, set: { _ in model.toggleList(1) })) { Image(systemName: "list.number") }
                .help("Numbered list")
            Toggle(isOn: Binding(get: { model.list.isMultiLevel }, set: { _ in model.toggleList(2) })) { Image(systemName: "list.bullet.indent") }
                .help("Multi-level list")
            Button { model.changeLevel(-1) } label: { Image(systemName: "decrease.indent") }
                .help("Decrease list level (⌃⌘[)").disabled(!model.list.isList)
            Button { model.changeLevel(1) } label: { Image(systemName: "increase.indent") }
                .help("Increase list level (⌃⌘])").disabled(!model.list.isList)
        }
        .toggleStyle(.button)
    }

    private func fontMenu(_ name: String, help: LocalizedStringKey, mac: [String], set: @escaping (String) -> Void) -> some View {
        Menu {
            Section("In This Document") { ForEach(model.documentFonts, id: \.self) { n in Button(n) { set(n) } } }
            Menu("Mac Fonts") { ForEach(mac, id: \.self) { n in Button(n) { set(n) } } }
        } label: {
            Text(name.isEmpty ? "—" : name).lineLimit(1)
        }
        .frame(width: 170).help(help)
    }

    private func number(_ symbol: String, value: Binding<Double>, unit: String, width: CGFloat,
                        help: LocalizedStringKey) -> some View {
        HStack(spacing: 2) {
            Image(systemName: symbol).foregroundStyle(.secondary)
            TextField("", value: value, format: .number.precision(.fractionLength(0...2)))
                .labelsHidden().frame(width: width).focused($focused)
                .onSubmit { model.commitNumbers() }.onExitCommand { model.backToText() }
            Text(unit).foregroundStyle(.secondary)
        }
        .help(help)
    }

    static func swatch(_ c: DocColour) -> NSImage {
        NSImage(size: NSSize(width: 12, height: 12), flipped: false) { r in
            (c.isNone ? NSColor.white : NSColor(srgbRed: Double(c.red) / 255, green: Double(c.green) / 255,
                                                 blue: Double(c.blue) / 255, alpha: 1)).setFill()
            r.fill()
            NSColor.secondaryLabelColor.setStroke()
            NSBezierPath(rect: r.insetBy(dx: 0.5, dy: 0.5)).stroke()
            if c.isNone {
                NSColor.systemRed.setStroke()
                let p = NSBezierPath(); p.move(to: NSPoint(x: 0, y: 0)); p.line(to: NSPoint(x: 12, y: 12)); p.stroke()
            }
            return true
        }
    }
}

extension DocumentWindowController {
    static let formatBarKey = "ShowFormattingBar"
    var showsFormatBar: Bool {
        get { UserDefaults.standard.object(forKey: Self.formatBarKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: Self.formatBarKey) }
    }

    /// Puts the formatting bar (or nothing, when it is switched off) above the pages; tab mode uses the same place
    /// for its ribbon.
    func showFormatBar() {
        guard pagesView.tabMode == nil else { return }
        guard showsFormatBar else { installRibbon(nil, height: 0); return }
        formatBar.view = pagesView
        objectBar.view = pagesView
        let host = NSHostingView(rootView: MainRibbon(format: formatBar, objects: objectBar))
        host.sizingOptions = []
        installRibbon(host, height: FormattingBar.height)
        pagesView.refreshFormatBar()
        pagesView.refreshObjectBar()
    }

    /// View › Show/Hide Formatting Bar.
    @IBAction func toggleFormatBar(_ sender: Any?) {
        showsFormatBar.toggle()
        showFormatBar()
    }

    func installRibbon(_ host: NSView?, height: CGFloat) {
        ribbonBox.subviews.forEach { $0.removeFromSuperview() }
        ribbonHeight.constant = 0
        guard let host else { window?.contentView?.layoutSubtreeIfNeeded(); return }
        let line = NSBox()
        line.boxType = .separator
        for v in [host, line] { v.translatesAutoresizingMaskIntoConstraints = false; ribbonBox.addSubview(v) }
        NSLayoutConstraint.activate([
            host.topAnchor.constraint(equalTo: ribbonBox.topAnchor),
            host.leadingAnchor.constraint(equalTo: ribbonBox.leadingAnchor),
            host.trailingAnchor.constraint(equalTo: ribbonBox.trailingAnchor),
            host.bottomAnchor.constraint(equalTo: line.topAnchor),
            line.leadingAnchor.constraint(equalTo: ribbonBox.leadingAnchor),
            line.trailingAnchor.constraint(equalTo: ribbonBox.trailingAnchor),
            line.bottomAnchor.constraint(equalTo: ribbonBox.bottomAnchor),
        ])
        ribbonHeight.constant = height + 1
        window?.contentView?.layoutSubtreeIfNeeded()
    }
}

extension PagesView {
    /// Re-reads the formatting bar after the selection or the document changed.
    func refreshFormatBar() {
        guard let wc = window?.windowController as? DocumentWindowController, wc.showsFormatBar, tabMode == nil else { return }
        wc.formatBar.load(currentFormat, main: document?.file?.main, editable: document?.canEditText == true)
    }
}
