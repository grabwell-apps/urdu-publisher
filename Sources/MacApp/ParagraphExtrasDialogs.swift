import AppKit
import Composer
import SwiftUI

/// Format › Borders…: a rule above and/or below the paragraph. For each: how far it runs (none, to the indents, or
/// only as far as the text), its line style, thickness, and foreground and background colours from the document's
/// colour list. InPage sets the line in a separate Style… dialog; here it sits inline.
struct BordersDialog: View {
    typealias Colour = (name: String, rgb: (UInt8, UInt8, UInt8))
    let start: ParaFormat
    let colours: [Colour]
    let done: (ParaChange?) -> Void
    @State private var above: RuleFormat
    @State private var below: RuleFormat

    init(start: ParaFormat, colours: [Colour], done: @escaping (ParaChange?) -> Void) {
        self.start = start; self.colours = colours; self.done = done
        _above = State(initialValue: start.ruleAbove)
        _below = State(initialValue: start.ruleBelow)
    }

    private var change: ParaChange {
        var c = ParaChange()
        func clean(_ r: RuleFormat) -> RuleFormat { var r = r; r.width = min(max(0.1, r.width), 100); return r }
        if above != start.ruleAbove { c.ruleAbove = clean(above) }
        if below != start.ruleBelow { c.ruleBelow = clean(below) }
        return c
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Borders").font(.headline)
            HStack(alignment: .top, spacing: 0) {
                Form { Section("Rule above") { RuleControls(rule: $above, colours: colours) } }
                Form { Section("Rule below") { RuleControls(rule: $below, colours: colours) } }
            }
            .formStyle(.grouped)
            .frame(height: 322)   // each side scrolls if its rows ever outgrow this
            Text("A rule above adds its thickness to the space before the paragraph, a rule below to the space after.")
                .font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel") { done(nil) }.keyboardShortcut(.cancelAction)
                Button("OK") { done(change) }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 760)
    }
}

/// One rule's settings, with a preview of the line.
private struct RuleControls: View {
    @Binding var rule: RuleFormat
    let colours: [BordersDialog.Colour]

    var body: some View {
        Picker("Extent", selection: $rule.extent) {
            Text("None").tag(RuleFormat.none)
            Text("Indents").tag(RuleFormat.toIndents)
            Text("Text").tag(RuleFormat.toText)
        }
        Group {
            Picker("Style", selection: $rule.style) {
                ForEach(RulePainter.styles.filter { $0 != 0 }, id: \.self) { s in
                    Image(nsImage: RulePreview.image(style: s, width: 3, size: CGSize(width: 120, height: 12))).tag(s)
                }
                if !RulePainter.styles.contains(rule.style) { Text("Style \(rule.style)").tag(rule.style) }
            }
            LabeledContent("Thickness") {
                HStack(spacing: 4) {
                    TextField("", value: $rule.width, format: .number.precision(.fractionLength(0...2)))
                        .labelsHidden().frame(width: 60)
                    Text("pt").foregroundStyle(.secondary)
                }
            }
            Picker("Foreground", selection: $rule.colour) {
                ForEach(colours.indices.dropFirst().filter { !colours[$0].name.isEmpty }, id: \.self) { i in Text(colours[i].name).tag(i) }
                if !colours.indices.dropFirst().contains(rule.colour) { Text("Colour \(rule.colour)").tag(rule.colour) }
            }
            Picker("Background", selection: $rule.background) {
                ForEach(colours.indices.filter { !colours[$0].name.isEmpty }, id: \.self) { i in Text(colours[i].name).tag(i) }
                if !colours.indices.contains(rule.background) { Text("Colour \(rule.background)").tag(rule.background) }
            }
            LabeledContent("Preview") {
                Image(nsImage: RulePreview.image(style: rule.style, width: min(max(rule.width, 0.25), 12),
                                                 size: CGSize(width: 180, height: 16),
                                                 colour: colour(rule.colour), background: colour(rule.background)))
            }
        }
        .disabled(!rule.isOn)
    }

    /// A colour list entry; nil for None (entry 0) or a number past the list.
    private func colour(_ i: Int) -> CGColor? {
        guard i > 0, colours.indices.contains(i) else { return nil }
        let c = colours[i].rgb
        return CGColor(red: Double(c.0) / 255, green: Double(c.1) / 255, blue: Double(c.2) / 255, alpha: 1)
    }
}

/// Draws a rule style into a small image for menus and previews (in the label colour unless given one).
enum RulePreview {
    static func image(style: Int, width: Double, size: CGSize, colour: CGColor? = nil,
                      background: CGColor? = nil) -> NSImage {
        NSImage(size: size, flipped: true) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            let w = min(width, size.height)
            RulePainter.draw(style: style, from: 2, to: size.width - 2, top: (size.height - w) / 2, width: w,
                             colour: colour ?? NSColor.labelColor.cgColor, background: background, in: ctx)
            return true
        }
    }
}

/// Format › Bullets… and Numbering… (InPage's Define Bullet and Define Numbering). Two modes:
/// - Selected Paragraphs: none, one of InPage's 40 bullets, or a number format with its start number. List items
///   keep their level; other paragraphs become level-1 items.
/// - Level Defaults: the bullet and number format of each of the five levels, and the indent step. New items and
///   level changes use them (InPage edits these when no text is selected; they belong to the app, not the file).
struct BulletsDialog: View {
    enum Kind: Int { case none, bullet, number }
    enum Mode: Int { case paragraphs, defaults }

    let done: (BulletChange?, ListDefaults?) -> Void
    private let startDefaults: ListDefaults
    @State private var mode = Mode.paragraphs
    @State private var kind: Kind
    @State private var bullet: UInt16
    @State private var format: Int
    @State private var startNumber: Int
    @State private var defaults: ListDefaults
    @State private var level = 1

    init(start: ParaFormat, defaults: ListDefaults, preferNumbers: Bool,
         done: @escaping (BulletChange?, ListDefaults?) -> Void) {
        self.done = done
        startDefaults = defaults
        let b = start.bullet
        let k: Kind = b.isNumbering || b.isMultiLevel ? .number : b.isBullet ? .bullet : (preferNumbers ? .number : .bullet)
        _kind = State(initialValue: k)
        _bullet = State(initialValue: b.isBullet ? b.bullet : defaults.bullet(level: max(1, b.level)))
        _format = State(initialValue: b.isNumbering || b.isMultiLevel ? b.type : defaults.number(level: max(1, b.level)))
        _startNumber = State(initialValue: b.isNumbering && b.start > 0 ? b.start : 1)
        _defaults = State(initialValue: defaults)
        _level = State(initialValue: b.isList ? b.level : 1)
        // -DebugBulletsMode defaults opens on the level defaults (for snapshots).
        if UserDefaults.standard.string(forKey: "DebugBulletsMode") == "defaults" { _mode = State(initialValue: .defaults) }
    }

    private var change: BulletChange? {
        guard mode == .paragraphs else { return nil }
        switch kind {
        case .none: return BulletChange(type: 0, indent: defaults.indent)
        case .bullet: return BulletChange(type: BulletFormat.bulletType, bullet: bullet, start: 0, indent: defaults.indent)
        case .number: return BulletChange(type: format, start: max(1, startNumber), indent: defaults.indent)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Bullets and Numbering").font(.headline)
            Picker("", selection: $mode) {
                Text("Selected Paragraphs").tag(Mode.paragraphs)
                Text("Level Defaults").tag(Mode.defaults)
            }
            .pickerStyle(.segmented).labelsHidden()
            Picker("", selection: $kind) {
                if mode == .paragraphs { Text("None").tag(Kind.none) }
                Text("Bullets").tag(Kind.bullet)
                Text("Numbers").tag(Kind.number)
            }
            .pickerStyle(.segmented).labelsHidden()
            .onChange(of: mode) { _, m in if m == .defaults && kind == .none { kind = .bullet } }
            Form {
                if mode == .defaults {
                    Picker("Level", selection: $level) {
                        ForEach(1...5, id: \.self) { Text("\($0)").tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
                switch (mode, kind) {
                case (_, .none):
                    Text("Takes each selected paragraph out of its list: removes the marker and its tab, and moves the start indent back by the indent step.")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                case (.paragraphs, .bullet):
                    VStack(alignment: .leading, spacing: 6) { Text("Bullet"); BulletGrid(selection: $bullet) }
                case (.defaults, .bullet):
                    VStack(alignment: .leading, spacing: 6) { Text("Bullet"); BulletGrid(selection: levelBullet) }
                case (.paragraphs, .number):
                    Picker("Format", selection: $format) {
                        ForEach(1...9, id: \.self) { Text(BulletFormat.formatNames[$0] ?? "").tag($0) }
                    }
                    LabeledContent("Start with") {
                        HStack(spacing: 4) {
                            TextField("", value: $startNumber, format: .number).labelsHidden().frame(width: 60)
                            Stepper("", value: $startNumber, in: 1...9999).labelsHidden()
                        }
                    }
                    .disabled(format == BulletFormat.multiLevelType)
                case (.defaults, .number):
                    Picker("Format", selection: levelNumber) {
                        ForEach(1...8, id: \.self) { Text(BulletFormat.formatNames[$0] ?? "").tag($0) }
                    }
                }
                if kind != .none {
                    Picker("Character style", selection: .constant(0)) { Text("None").tag(0) }.disabled(true)
                }
                if mode == .defaults {
                    LabeledContent("Indent step") {
                        HStack(spacing: 4) {
                            TextField("", value: $defaults.indent, format: .number.precision(.fractionLength(0...2)))
                                .labelsHidden().frame(width: 60)
                            Text("pt").foregroundStyle(.secondary)
                        }
                    }
                }
            }
            Text(mode == .paragraphs
                 ? "List items keep their level; other paragraphs start a list at level 1, indented by the indent step. Start with applies to level 1."
                 : "New list items and Increase or Decrease List Level use these, unless a neighbouring item at the same level has its own. They apply to every document.")
                .font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel") { done(nil, nil) }.keyboardShortcut(.cancelAction)
                Button("OK") {
                    defaults.indent = min(max(1, defaults.indent), 360)
                    done(change, defaults == startDefaults ? nil : defaults)
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 560)
    }

    private var levelBullet: Binding<UInt16> {
        Binding(get: { defaults.bullet(level: level) },
                set: { v in defaults.bullets[level - 1] = BulletFormat.bullets.firstIndex(of: v) ?? BulletFormat.defaultBulletIndex })
    }
    private var levelNumber: Binding<Int> {
        Binding(get: { defaults.number(level: level) }, set: { defaults.numbers[level - 1] = $0 })
    }
}

/// InPage's 40 bullets, ten to a row.
struct BulletGrid: View {
    @Binding var selection: UInt16
    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(30), spacing: 4), count: 10), spacing: 4) {
            ForEach(BulletFormat.bullets, id: \.self) { code in
                Button { selection = code } label: {
                    Text(BulletFormat.bulletText(code)).font(.system(size: 17)).frame(width: 28, height: 28)
                        .background(RoundedRectangle(cornerRadius: 5)
                            .fill(selection == code ? Color.accentColor.opacity(0.25) : Color.clear))
                        .overlay(RoundedRectangle(cornerRadius: 5)
                            .stroke(selection == code ? Color.accentColor : Color.secondary.opacity(0.3)))
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// Edit Style Sheet › Bullets… and Numbering…: the list a style gives its paragraphs: level, bullet or
/// number format (multi-level decimal included, as in InPage's style version) and start number.
struct StyleListDialog: View {
    enum Kind: Int { case none, bullet, number }
    let start: BulletFormat
    let done: (BulletFormat?) -> Void
    @State private var kind: Kind
    @State private var level: Int
    @State private var bullet: UInt16
    @State private var format: Int
    @State private var startNumber: Int

    init(start: BulletFormat, preferNumbers: Bool, defaults: ListDefaults, done: @escaping (BulletFormat?) -> Void) {
        self.start = start; self.done = done
        _kind = State(initialValue: start.isBullet ? .bullet : start.isList ? .number : preferNumbers ? .number : .bullet)
        let lv = start.isList ? start.level : 1
        _level = State(initialValue: lv)
        _bullet = State(initialValue: start.isBullet ? start.bullet : defaults.bullet(level: lv))
        _format = State(initialValue: start.isList && !start.isBullet ? start.type : defaults.number(level: lv))
        _startNumber = State(initialValue: start.isList && !start.isBullet && start.start > 0 ? start.start : 1)
    }

    private var result: BulletFormat {
        switch kind {
        case .none: return BulletFormat()
        case .bullet:
            return BulletFormat(level: level, type: BulletFormat.bulletType, characterStyle: start.characterStyle, bullet: bullet)
        case .number:
            let s = level == 1 && format != BulletFormat.multiLevelType ? max(1, startNumber) : 1
            return BulletFormat(level: level, type: format, characterStyle: start.characterStyle, start: s)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Style Bullets and Numbering").font(.headline)
            Picker("", selection: $kind) {
                Text("None").tag(Kind.none)
                Text("Bullets").tag(Kind.bullet)
                Text("Numbers").tag(Kind.number)
            }
            .pickerStyle(.segmented).labelsHidden()
            Form {
                if kind != .none {
                    Picker("Level", selection: $level) { ForEach(1...5, id: \.self) { Text("\($0)").tag($0) } }
                        .pickerStyle(.segmented)
                }
                switch kind {
                case .none:
                    Text("Paragraphs with this style aren't list items.").foregroundStyle(.secondary)
                case .bullet:
                    VStack(alignment: .leading, spacing: 6) { Text("Bullet"); BulletGrid(selection: $bullet) }
                case .number:
                    Picker("Format", selection: $format) {
                        ForEach(1...9, id: \.self) { Text(BulletFormat.formatNames[$0] ?? "").tag($0) }
                    }
                    LabeledContent("Start with") {
                        HStack(spacing: 4) {
                            TextField("", value: $startNumber, format: .number).labelsHidden().frame(width: 60)
                            Stepper("", value: $startNumber, in: 1...9999).labelsHidden()
                        }
                    }
                    .disabled(level != 1 || format == BulletFormat.multiLevelType)
                }
                if kind != .none {
                    Picker("Character style", selection: .constant(0)) { Text("None").tag(0) }.disabled(true)
                }
            }
            Text("Applying the style adds the marker and a tab to each paragraph, or takes them away when the style has no list.")
                .font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel") { done(nil) }.keyboardShortcut(.cancelAction)
                Button("OK") { done(result) }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 560)
    }
}

/// The list defaults kept in the app's settings.
extension ListDefaults {
    static var saved: ListDefaults {
        get {
            guard let d = UserDefaults.standard.data(forKey: "ListDefaults"),
                  let v = try? JSONDecoder().decode(ListDefaults.self, from: d) else { return ListDefaults() }
            return v
        }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: "ListDefaults") }
    }
}
