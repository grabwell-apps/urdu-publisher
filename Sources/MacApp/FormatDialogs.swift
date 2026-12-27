import AppKit
import Composer
import CoreText
import SwiftUI

/// Mac font families offered in the font menus, beside the document's own fonts. Urdu menus list families that
/// draw Arabic letters.
enum MacFonts {
    static let all: [String] = NSFontManager.shared.availableFontFamilies.filter { !$0.hasPrefix(".") }.sorted()
    static let arabic: [String] = all.filter { family in
        let font = CTFontCreateWithName(family as CFString, 12, nil)
        var glyph = CGGlyph(0)
        var ch: UniChar = 0x0627
        return CTFontGetGlyphsForCharacters(font, &ch, &glyph, 1) && glyph != 0
            && (CTFontCopyFamilyName(font) as String) == family
    }
}

/// A font name field with a menu of the document's fonts and the Mac's.
struct FontField: View {
    let title: LocalizedStringKey
    @Binding var name: String
    let documentFonts: [String]
    let macFonts: [String]

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 4) {
                TextField("", text: $name).labelsHidden()
                Menu {
                    Section("In This Document") {
                        ForEach(Array(Set(documentFonts)).sorted(), id: \.self) { n in Button(n) { name = n } }
                    }
                    Menu("Mac Fonts") {
                        ForEach(macFonts, id: \.self) { n in Button(n) { name = n } }
                    }
                } label: { Image(systemName: "chevron.up.chevron.down") }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            }
        }
    }
}

/// The size list beside a size field (InPage 4.1's: 7–72 pt); the first entry at or above the size shown is
/// ticked, as 4.1's list marks it. Any size can still be typed in the field.
struct SizeListMenu: View {
    let size: Double
    let pick: (Double) -> Void

    var body: some View {
        Menu {
            ForEach(SizeList.sizes, id: \.self) { s in
                Button { pick(s) } label: {
                    if SizeList.marked(for: size) == s { Label(s.formatted(), systemImage: "checkmark") } else { Text(s.formatted()) }
                }
            }
        } label: { Image(systemName: "chevron.up.chevron.down") }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
    }
}

/// Format › Character… (InPage's Character dialog): the fields our files and renderer support. Only the
/// fields the user changes are applied, so a selection with mixed formatting keeps what isn't touched.
struct CharacterDialog: View {
    struct Values: Equatable {
        var urduFont: String, latinFont: String
        var size: Double
        var bold: Bool, italic: Bool, outline: Bool
        var hatch: Int, kashida: Int
        var emphasis: Int, colour: Int
        var spacing: Double, scaling: Double, baselineShift: Double
        var language: Int

        init(_ f: SelectionFormat) {
            urduFont = f.urduFont; latinFont = f.latinFont
            size = f.char.size
            bold = f.char.weight >= 600; italic = f.char.italic; outline = f.char.outline
            hatch = f.char.hatch; kashida = f.char.kashida
            emphasis = f.char.underline; colour = f.char.colourIndex
            spacing = f.char.size > 0 ? (f.char.spacing / f.char.size * 1000).rounded() / 10 : 0
            scaling = (f.char.widthPermille / 10 * 10).rounded() / 10
            baselineShift = f.char.baselineShift
            language = f.char.language
        }
    }

    let start: Values
    let colours: [String]
    let documentFonts: [String]
    let done: (CharChange?) -> Void
    @State private var v: Values

    init(start: Values, colours: [String], documentFonts: [String], done: @escaping (CharChange?) -> Void) {
        self.start = start; self.colours = colours; self.documentFonts = documentFonts; self.done = done
        _v = State(initialValue: start)
    }

    private var change: CharChange {
        var c = CharChange()
        if v.urduFont != start.urduFont, !v.urduFont.isEmpty { c.urduFont = v.urduFont }
        if v.latinFont != start.latinFont, !v.latinFont.isEmpty { c.latinFont = v.latinFont }
        if v.size != start.size { c.size = SizeList.clamped(v.size) }
        if v.bold != start.bold { c.bold = v.bold }
        if v.italic != start.italic { c.italic = v.italic }
        if v.outline != start.outline { c.outline = v.outline }
        if v.hatch != start.hatch { c.hatch = v.hatch }
        if v.kashida != start.kashida { c.kashida = v.kashida }
        if v.emphasis != start.emphasis { c.emphasis = v.emphasis }
        if v.colour != start.colour { c.colourIndex = v.colour }
        if v.spacing != start.spacing { c.spacingPercent = v.spacing }
        if v.scaling != start.scaling { c.widthPercent = FormatSteps.clampedScaling(v.scaling) }
        if v.baselineShift != start.baselineShift { c.baselineShift = v.baselineShift }
        if v.language != start.language { c.language = v.language }
        return c
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Character").font(.headline)
            Form {
                FontField(title: "Urdu font", name: $v.urduFont, documentFonts: documentFonts, macFonts: MacFonts.arabic)
                FontField(title: "Latin font", name: $v.latinFont, documentFonts: documentFonts, macFonts: MacFonts.all)
                LabeledContent("Size") {
                    HStack(spacing: 4) {
                        MeasureField(title: "", points: $v.size, character: true).labelsHidden()
                        SizeListMenu(size: v.size) { v.size = $0 }
                    }
                }
                LabeledContent("Style") {
                    HStack {
                        Toggle("Bold", isOn: $v.bold)
                        Toggle("Italic", isOn: $v.italic)
                        Toggle("Outline", isOn: $v.outline)
                    }
                }
                Picker("Emphasis", selection: $v.emphasis) {
                    ForEach(PageRenderer.Emphasis.names.indices, id: \.self) { i in
                        Text(LocalizedStringKey(PageRenderer.Emphasis.names[i])).tag(PageRenderer.Emphasis.values[i])
                    }
                    if !PageRenderer.Emphasis.values.contains(start.emphasis) {
                        Text("Other (\(start.emphasis))").tag(start.emphasis)
                    }
                }
                Picker("Colour", selection: $v.colour) {
                    ForEach(colours.indices.filter { !colours[$0].isEmpty }, id: \.self) { i in Text(colours[i]).tag(i) }
                    if !colours.indices.contains(start.colour) { Text("Colour \(start.colour)").tag(start.colour) }
                }
                // InPage: the Character dialog's Hatch list; hatched letters are filled with lines in the text
                // colour and outlined.
                Picker("Hatch", selection: $v.hatch) {
                    ForEach(0..<7) { Text(LocalizedStringKey(ObjectDialog.hatchNames[$0])).tag($0) }
                    if !(0...6).contains(start.hatch) { Text("Other (\(start.hatch))").tag(start.hatch) }
                }
                // InPage: the Character dialog's Kashida list (record 0x021C).
                Picker("Kashida", selection: $v.kashida) {
                    Text("None").tag(0); Text("Auto").tag(1); Text("Always").tag(2)
                    if !(0...2).contains(start.kashida) { Text("Other (\(start.kashida))").tag(start.kashida) }
                }
                .help("Always: justified text in a Naskh font stretches with kashidas even when Format › Auto Kashida is off.")
                number("Spacing", $v.spacing, unit: "% of size")
                number("Scaling", $v.scaling, unit: "% (10–2000)")
                MeasureField(title: "Baseline shift", points: $v.baselineShift, percentOf: v.size, character: true)
                // InPage 4.1's Language list (0x7F08). Arabic and Persian shapes come from Format › Number Shapes.
                Picker("Language", selection: $v.language) {
                    ForEach(TextLanguage.names.indices, id: \.self) { i in Text(LocalizedStringKey(TextLanguage.names[i])).tag(i) }
                    if !TextLanguage.names.indices.contains(start.language) { Text("Other (\(start.language))").tag(start.language) }
                }
            }
            Text("Baseline shift moves text down (negative: up); as in InPage, Nastaliq text stays on the line. Language marks the text as Urdu or English, as InPage does.")
                .font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel") { done(nil) }.keyboardShortcut(.cancelAction)
                Button("OK") { done(change) }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 440)
    }

    private func number(_ title: LocalizedStringKey, _ value: Binding<Double>, unit: LocalizedStringKey) -> some View {
        LabeledContent(title) {
            HStack(spacing: 4) {
                TextField("", value: value, format: .number.precision(.fractionLength(0...2)))
                    .labelsHidden().frame(width: 70)
                Text(unit).foregroundStyle(.secondary)
            }
        }
    }
}

/// Format › Paragraph… (InPage's Paragraph dialog): alignment, direction, indents, line height, space
/// before/after and the keep options. Applies to every paragraph the selection touches; untouched fields stay.
struct ParagraphDialog: View {
    struct Values: Equatable {
        var alignment: Int, rightToLeft: Bool
        var startIndent: Double, endIndent: Double, firstIndent: Double
        var autoLine: Bool, lineSpacing: Double, interLine: Double
        var spaceBefore: Double, spaceAfter: Double
        var keepTogether: Bool, keepWithNext: Bool
        var widows: Int, orphans: Int
        var defaultTab: Double, contentsEntry: Bool, startAt: Int

        init(_ p: ParaFormat) {
            alignment = p.alignment; rightToLeft = p.rightToLeft
            startIndent = p.startIndent; endIndent = p.endIndent; firstIndent = p.firstIndent
            autoLine = p.lineSpacing == 0; lineSpacing = p.lineSpacing; interLine = p.interLineSpacing
            spaceBefore = p.spaceBefore; spaceAfter = p.spaceAfter
            keepTogether = p.keepTogether; keepWithNext = p.keepWithNext
            widows = p.widows; orphans = p.orphans
            defaultTab = p.defaultTab; contentsEntry = p.contentsEntry; startAt = p.startAt
        }
    }

    static let alignments = ["Left", "Right", "Centre", "Justify", "Justify All Lines"]

    let start: Values
    let done: (ParaChange?) -> Void
    @State private var v: Values

    init(start: Values, done: @escaping (ParaChange?) -> Void) {
        self.start = start; self.done = done
        _v = State(initialValue: start)
    }

    private var change: ParaChange {
        var p = ParaChange()
        if v.alignment != start.alignment { p.alignment = v.alignment }
        if v.rightToLeft != start.rightToLeft { p.rightToLeft = v.rightToLeft }
        if v.startIndent != start.startIndent { p.startIndent = v.startIndent }
        if v.endIndent != start.endIndent { p.endIndent = v.endIndent }
        if v.firstIndent != start.firstIndent { p.firstIndent = v.firstIndent }
        let line = v.autoLine ? 0 : max(1, v.lineSpacing)
        if line != (start.autoLine ? 0 : start.lineSpacing) { p.lineSpacing = line }
        if v.interLine != start.interLine { p.interLineSpacing = v.interLine }
        if v.spaceBefore != start.spaceBefore { p.spaceBefore = max(0, v.spaceBefore) }
        if v.spaceAfter != start.spaceAfter { p.spaceAfter = max(0, v.spaceAfter) }
        if v.keepTogether != start.keepTogether { p.keepTogether = v.keepTogether }
        if v.keepWithNext != start.keepWithNext { p.keepWithNext = v.keepWithNext }
        if v.widows != start.widows { p.widows = v.widows }
        if v.orphans != start.orphans { p.orphans = v.orphans }
        if v.defaultTab != start.defaultTab { p.defaultTab = max(0, v.defaultTab) }
        if v.contentsEntry != start.contentsEntry { p.contentsEntry = v.contentsEntry }
        if v.startAt != start.startAt { p.startAt = v.startAt }
        return p
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Paragraph").font(.headline)
            Form {
                Picker("Alignment", selection: $v.alignment) {
                    ForEach(Self.alignments.indices, id: \.self) { i in Text(LocalizedStringKey(Self.alignments[i])).tag(i) }
                    if !Self.alignments.indices.contains(start.alignment) { Text("Other (\(start.alignment))").tag(start.alignment) }
                }
                Picker("Direction", selection: $v.rightToLeft) {
                    Text("Right to left (Urdu)").tag(true)
                    Text("Left to right (Latin)").tag(false)
                }
                Section("Indents") {
                    number("Start", $v.startIndent)
                    number("End", $v.endIndent)
                    number("First line", $v.firstIndent)
                }
                Section("Lines") {
                    Toggle("Automatic line height", isOn: $v.autoLine)
                    if !v.autoLine { number("Line height", $v.lineSpacing) }
                    number("Inter-line gap", $v.interLine)
                    number("Space before", $v.spaceBefore)
                    number("Space after", $v.spaceAfter)
                }
                Section("Breaks") {
                    Toggle("Keep lines together", isOn: $v.keepTogether)
                    Toggle("Keep with next paragraph", isOn: $v.keepWithNext)
                    Stepper("Widows: \(v.widows)", value: $v.widows, in: 0...9)
                    Stepper("Orphans: \(v.orphans)", value: $v.orphans, in: 0...9)
                    // InPage 4.1's Breaks list (0x7F89 = 0–6). Section starts a page-numbering section (in documents
                    // with a section table) and Chapter a chapter; neither moves the paragraph.
                    Picker("Start", selection: $v.startAt) {
                        Text("Anywhere").tag(0); Text("In a new column").tag(1); Text("On a new page").tag(2)
                        Text("On an odd page").tag(3); Text("On an even page").tag(4)
                        Text("Section").tag(ParagraphBreak.section); Text("Chapter").tag(ParagraphBreak.chapter)
                        if !ParagraphBreak.names.indices.contains(start.startAt) { Text("Other (\(start.startAt))").tag(start.startAt) }
                    }
                }
                Section("Other") {
                    number("Default tab stop", $v.defaultTab)
                    Toggle("Add to Table of Contents", isOn: $v.contentsEntry)
                }
            }
            Text("At a column's end: Widows is the fewest lines of a paragraph left at the foot of the column, Orphans the fewest carried to the next. Values below 2 turn them off.")
                .font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel") { done(nil) }.keyboardShortcut(.cancelAction)
                Button("OK") { done(change) }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 420)
    }

    private func number(_ title: LocalizedStringKey, _ value: Binding<Double>) -> some View {
        MeasureField(title: title, points: value)
    }
}
