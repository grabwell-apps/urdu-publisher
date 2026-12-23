import AppKit
import Composer
import InpFormat
import SwiftUI

/// InPage's Object Attributes ribbon in place of the formatting bar: with objects picked it shows their origin,
/// size, border, fill, hatch, columns and gutter, shape and roundness, and angle; with a drawing tool and nothing
/// picked it is in creation mode (type an origin and size, Return draws the object; InPage's "Ribbon" help).
/// Menus apply at once, typed values on Return; Escape goes back to the pages.
@MainActor final class ObjectBarModel: ObservableObject {
    /// off: the text ribbon (formatting bar); blank: an object tool with nothing picked (InPage's ribbon is
    /// blank then).
    enum Mode: Equatable { case off, objects, creation, paste, blank }
    @Published var mode: Mode = .off
    @Published var kind: ObjectDialogModel.Kind = .box
    @Published var isTitle = false
    /// A picture or graphic box (kind 5), which has shapes and roundness.
    @Published var isBox = false
    @Published var editable = false
    /// One picture box with a picture picked: the ribbon can show the picture's values (Picture Edit ribbon).
    @Published var hasPicture = false
    @Published var picture = false
    @Published var fileName = ""
    /// Values as shown (points, degrees, plain numbers), by record.
    @Published var v: [UInt16: Double] = [:]
    @Published var colours: [(name: String, rgb: (UInt8, UInt8, UInt8))] = []
    /// Bumped when the keyboard should leave the ribbon's fields.
    @Published var blurRequest = 0
    weak var view: PagesView?
    private var dialog: ObjectDialogModel?
    private var refs: [ObjectRef] = []
    private var picked: [PlacedObject] = []
    /// Creation mode's origin and size, kept for the next object drawn this way.
    static var creation = ObjectBounds(x: 72, y: 72, width: 144, height: 72)

    static let codes: [UInt16] = [0x7E00, 0x7E01, 0x7E02, 0x7E03, 0x7E05, 0x7E06, 0x7E07, 0x7E0E, 0x7E15, 0x7E19, 0x7E1A,
                                  0x0305, 0x0306, 0x0505, 0x0506,
                                  0x0501, 0x0502, 0x0508, 0x0509, 0x0510, 0x0511, 0x050F, 0x0512, 0x0513]

    /// Reads the picked objects (or, while a drag is going on, where it puts them).
    func load(_ view: PagesView) {
        self.view = view
        let doc = view.document
        editable = doc?.canEditText == true
        guard view.tabMode == nil, let main = doc?.file?.main else { mode = .off; return }
        // The Paste ribbon: where the pasted objects' corner goes (top-right in right-to-left documents).
        if let clip = view.pastingObjects {
            mode = .paste
            hasPicture = false; picture = false
            let b = clip.rect, rtl = view.renderer?.setup.rightToLeft ?? true
            v = [0x7E00: rtl ? b.maxX : b.minX, 0x7E01: b.minY]
            return
        }
        if view.tool == .arrow || view.tool == .rotate, !view.selectedObjects.isEmpty, let p = view.pickedForDialog() {
            mode = .objects
            let first = ObjectDialogModel(objects: p.objects, rects: p.rects, setup: main.pageSetup, colours: main.colourList, codes: [])
            let model = ObjectDialogModel(objects: p.objects, rects: p.rects, setup: main.pageSetup, colours: main.colourList,
                                          codes: Self.codes.filter { first.kind != .several || ObjectDialog.codes(for: .several).contains($0) })
            dialog = model
            refs = view.selectedObjectRects().map(\.ref)
            picked = p.objects
            kind = model.kind
            isTitle = model.kind == .textBox && p.objects[0].isTitleBox
            isBox = model.kind == .box && p.objects[0].kind == 5
            colours = main.colourList
            let o = p.objects[0]
            hasPicture = p.objects.count == 1 && o.isPictureBox && o.pictureName != nil
            picture = hasPicture && view.pictureMode
            fileName = o.picturePath.map { ($0 as NSString).lastPathComponent } ?? o.pictureName.map { String($0.drop { $0 == "*" }) } ?? ""
            var values = model.start
            if let d = view.pictureDrag, d.moved { values[0x0501] = d.across; values[0x0502] = d.down }
            // While a move or resize is dragged, the ribbon follows it (InPage shows position and size live).
            if let d = view.objectDrag, let ref = refs.first, let b = d.current[ref], model.kind != .several {
                values[0x7E00] = b.x; values[0x7E01] = b.y
                if model.kind == .line { values[0x7E02] = b.x + b.width; values[0x7E03] = b.y + b.height }
                else { values[0x7E02] = b.width; values[0x7E03] = b.height }
            }
            v = values
        } else if view.tool.newObject != nil {
            mode = .creation
            hasPicture = false; picture = false
            dialog = nil
            kind = view.tool == .line ? .line : .box
            var b = Self.creation
            if let c = view.creation { b = view.creationBounds(c, shift: view.creationShift) }
            v = [0x7E00: b.x, 0x7E01: b.y, 0x7E02: b.width, 0x7E03: b.height]
        } else if view.tool != .text {
            mode = .blank
        } else {
            mode = .off
        }
    }

    // MARK: applying

    /// A menu or button change: written at once.
    func set(_ code: UInt16, _ value: Double) {
        v[code] = value
        apply([code: value])
    }

    /// Typed values: those that differ from what was read are written (one undo step).
    func commit() {
        if mode == .creation { create(); return }
        if mode == .paste { pasteAt(original: false); return }
        guard let d = dialog else { return }
        var changes = [UInt16: Double]()
        for (c, x) in v where d.start[c].map({ abs($0 - x) > 0.0005 }) ?? true {
            changes[c] = min(ObjectValues.limits(c, kind: d.objectKind).upperBound, max(ObjectValues.limits(c, kind: d.objectKind).lowerBound, x))
        }
        apply(changes)
        backToPages()
    }

    private func apply(_ changes: [UInt16: Double]) {
        guard let view, let d = dialog, !changes.isEmpty, editable else { return }
        view.applyObjectChanges(changes, refs: refs, model: d, picked: picked)
        view.validateObjectSelection()
    }

    /// Creation mode: draws the tool's object at the typed origin and size on the page in view.
    func create() {
        guard let view, let kind = view.tool.newObject, let r = view.renderer, r.pages.indices.contains(view.currentPage) else { return }
        let b = ObjectBounds(x: v[0x7E00] ?? 72, y: v[0x7E01] ?? 72, width: v[0x7E02] ?? 144, height: v[0x7E03] ?? 72)
        guard view.tool == .line ? (b.width != 0 || b.height != 0) : (b.width >= 1 && b.height >= 1) else { NSSound.beep(); return }
        Self.creation = b
        view.finishCreation(kind, group: r.pages[view.currentPage].group, bounds: b)
        backToPages()
    }

    func backToPages() {
        blurRequest += 1
        if let view { view.window?.makeFirstResponder(view); load(view) }
    }

    /// The Paste ribbon's buttons: where the objects were (on the page in view), or at the typed corner.
    func pasteAt(original: Bool) {
        guard let view else { return }
        let page = view.currentPage
        view.placePastedObjects(page: page, at: original ? nil : CGPoint(x: v[0x7E00] ?? 0, y: v[0x7E01] ?? 0))
        backToPages()
    }

    /// The ribbon's Box / Picture switch.
    func showPicture(_ on: Bool) {
        guard let view else { return }
        view.pictureMode = on
        load(view)
    }

    func centre() { view?.centrePicture() }

    func runaround() { view?.showRunaroundDialog(nil) }
    func inset() { view?.showInsetDialog(nil) }
}

struct ObjectRibbon: View {
    @ObservedObject var model: ObjectBarModel
    @FocusState private var focused: Bool

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 10) {
                if model.hasPicture {
                    Picker("", selection: Binding(get: { model.picture }, set: { model.showPicture($0) })) {
                        Image(systemName: "square.dashed").help("The box's values").tag(false)
                        Image(systemName: "photo").help("The picture's values (picture edit mode)").tag(true)
                    }
                    .pickerStyle(.segmented).labelsHidden().frame(width: 70).help("Box or picture")
                }
                if model.mode == .paste {
                    VStack(alignment: .leading, spacing: 4) {
                        number("X", 0x7E00, help: "Across: where the pasted objects' corner goes (their right edge in right-to-left documents)")
                        number("Y", 0x7E01, help: "Down: where the pasted objects' top goes")
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Button("Paste Here") { model.pasteAt(original: false) }.help("Pastes at the typed position, on the page in view (Return)")
                        Button { model.pasteAt(original: true) } label: { Label("Original Position", systemImage: "doc.on.doc") }
                            .help("Pastes the objects where they were copied from, on the page in view")
                    }
                    Text("Or click on a page.").foregroundStyle(.secondary)
                } else if !model.picture {
                VStack(alignment: .leading, spacing: 4) {
                    number("X", 0x7E00, help: model.kind == .line ? "Start across" : "Origin across")
                    number("Y", 0x7E01, help: model.kind == .line ? "Start down" : "Origin down")
                }
                if model.kind != .several {
                    VStack(alignment: .leading, spacing: 4) {
                        number(model.kind == .line ? "X₂" : "W", 0x7E02, help: model.kind == .line ? "End across" : "Width")
                        number(model.kind == .line ? "Y₂" : "H", 0x7E03, help: model.kind == .line ? "End down" : "Height")
                            .disabled(model.isTitle)
                    }
                }
                }
                if model.mode == .objects && model.picture { pictureAttributes }
                else if model.mode == .objects { attributes }
                if model.mode == .creation {
                    Button("Draw") { model.commit() }
                        .help("Draws the tool's object at this origin and size on the page in view (Return)")
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
        }
        .frame(height: FormattingBar.height)
        .disabled(!model.editable)
        .onChange(of: model.blurRequest) { _ in focused = false }
    }

    @ViewBuilder private var attributes: some View {
        if model.kind != .line {
            VStack(alignment: .leading, spacing: 4) {
                Picker("", selection: pick(0x7E07)) {
                    Image(systemName: "square.inset.filled").help("Border inside").tag(0.0)
                    Image(systemName: "square.dashed.inset.filled").help("Border outside").tag(1.0)
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 70).help("Border inside or outside the box")
                HStack(spacing: 4) {
                    Button { model.runaround() } label: { Image(systemName: "text.and.command.macwindow") }.help("Runaround…")
                    Button { model.inset() } label: { Image(systemName: "rectangle.inset.filled") }.help("Inset…")
                }
            }
        }
        VStack(alignment: .leading, spacing: 4) {
            colour(0x7E06, none: false, help: model.kind == .line ? "Line colour" : "Border colour")
            if model.kind != .line { colour(0x7E0E, none: true, help: "Fill colour") }
        }
        VStack(alignment: .leading, spacing: 4) {
            pattern(0x7E15, line: model.kind == .line)
            number("pt", 0x7E05, help: model.kind == .line ? "Line width" : "Border width", trailing: true)
        }
        if model.kind == .textBox && !model.isTitle {
            VStack(alignment: .leading, spacing: 4) {
                number("Cols", 0x0305, help: "Columns", digits: 0)
                number("Gutter", 0x0306, help: "Gutter")
            }
        }
        if model.isBox {
            VStack(alignment: .leading, spacing: 4) {
                Picker("", selection: pick(0x0505)) {
                    Image(systemName: "rectangle").help("Rectangle").tag(0.0)
                    Image(systemName: "capsule").help("Rounded rectangle").tag(2.0)
                    Image(systemName: "oval").help("Ellipse").tag(1.0)
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 100).help("Box shape")
                number("Round", 0x0506, help: "Roundness").disabled(model.v[0x0505] != 2)
            }
        }
        if model.kind != .line {
            VStack(alignment: .leading, spacing: 4) {
                number("°", 0x7E1A, help: "Angle (positive turns anticlockwise)", digits: 3, trailing: true)
                Picker("", selection: pick(0x7E19)) {
                    ForEach(0..<7) { Text(LocalizedStringKey(ObjectDialog.hatchNames[$0])).tag(Double($0)) }
                }
                .labelsHidden().frame(width: 120).help("Hatch")
            }
        }
    }

    /// The Picture Edit ribbon: the picture's place and scale in its box, its file, brightness, contrast, angle,
    /// centring and mirroring.
    @ViewBuilder private var pictureAttributes: some View {
        VStack(alignment: .leading, spacing: 4) {
            number("↔", 0x0501, help: "Picture offset across (from the box's right edge in right-to-left documents)")
            number("↕", 0x0502, help: "Picture offset down")
        }
        VStack(alignment: .leading, spacing: 4) {
            number("%", 0x0508, help: "Scale across", digits: 1, trailing: true)
            number("%", 0x0509, help: "Scale down", digits: 1, trailing: true)
        }
        VStack(alignment: .leading, spacing: 4) {
            Text(model.fileName).lineLimit(1).truncationMode(.middle).frame(width: 140, alignment: .leading)
                .foregroundStyle(.secondary).help("The file the picture came from")
            HStack(spacing: 4) {
                Button { model.centre() } label: { Image(systemName: "align.horizontal.center") }.help("Centre the picture in its box")
                Toggle(isOn: Binding(get: { (model.v[0x0512] ?? 0) != 0 }, set: { model.set(0x0512, $0 ? 1 : 0) })) {
                    Image(systemName: "arrow.left.and.right.righttriangle.left.righttriangle.right")
                }.help("Mirror left to right")
                Toggle(isOn: Binding(get: { (model.v[0x0513] ?? 0) != 0 }, set: { model.set(0x0513, $0 ? 1 : 0) })) {
                    Image(systemName: "arrow.up.and.down.righttriangle.up.righttriangle.down")
                }.help("Mirror top to bottom")
            }
            .toggleStyle(.button)
        }
        VStack(alignment: .leading, spacing: 4) {
            number("☀︎", 0x0510, help: "Brightness (−100% black … 100% white)", digits: 0)
            number("◐", 0x0511, help: "Contrast (−100% … 100%)", digits: 0)
        }
        VStack(alignment: .leading, spacing: 4) {
            number("°", 0x050F, help: "The picture's angle inside its box (positive turns anticlockwise)", digits: 3, trailing: true)
        }
    }

    private func pick(_ code: UInt16) -> Binding<Double> {
        Binding(get: { model.v[code] ?? 0 }, set: { model.set(code, $0) })
    }

    private func number(_ label: String, _ code: UInt16, help: LocalizedStringKey, digits: Int = 2, trailing: Bool = false) -> some View {
        HStack(spacing: 3) {
            if !trailing { Text(label).foregroundStyle(.secondary).frame(minWidth: 14, alignment: .trailing) }
            TextField("", value: Binding(get: { model.v[code] ?? 0 }, set: { model.v[code] = $0 }),
                      format: .number.precision(.fractionLength(0...digits)))
                .labelsHidden().frame(width: 62).focused($focused)
                .onSubmit { model.commit() }.onExitCommand { model.backToPages() }
            if trailing { Text(label).foregroundStyle(.secondary) }
        }
        .help(help)
    }

    private func colour(_ code: UInt16, none: Bool, help: LocalizedStringKey) -> some View {
        let cs = model.colours
        let shown = cs.indices.filter { !cs[$0].name.isEmpty && (none || $0 > 0) }
        let current = Int(model.v[code] ?? 0)
        return Picker("", selection: pick(code)) {
            ForEach(shown, id: \.self) { i in
                Label { Text(cs[i].name) } icon: { Image(nsImage: Self.swatch(cs[i].rgb, none: i == 0)) }.tag(Double(i))
            }
            if !shown.contains(current) { Text("Colour \(current)").tag(Double(current)) }
        }
        .labelsHidden().frame(width: 130).help(help)
    }

    private func pattern(_ code: UInt16, line: Bool) -> some View {
        let styles = line ? Array(1...23) + [1000, 1001, 1002, 1003] : Array(0...23)
        let current = Int(model.v[code] ?? 0)
        return Picker("", selection: pick(code)) {
            ForEach(styles, id: \.self) { s in
                if s == 0 { Text("None").tag(0.0) }
                else { Image(nsImage: RulePreview.image(style: s, width: 3, size: CGSize(width: 90, height: 10))).tag(Double(s)) }
            }
            if !styles.contains(current) { Text("Pattern \(current)").tag(Double(current)) }
        }
        .labelsHidden().frame(width: 130).help(line ? "Line pattern" : "Border pattern")
    }

    static func swatch(_ rgb: (UInt8, UInt8, UInt8), none: Bool) -> NSImage {
        NSImage(size: NSSize(width: 12, height: 12), flipped: false) { r in
            (none ? NSColor.white : NSColor(srgbRed: Double(rgb.0) / 255, green: Double(rgb.1) / 255, blue: Double(rgb.2) / 255, alpha: 1)).setFill()
            r.fill()
            NSColor.secondaryLabelColor.setStroke()
            NSBezierPath(rect: r.insetBy(dx: 0.5, dy: 0.5)).stroke()
            if none {
                NSColor.systemRed.setStroke()
                let p = NSBezierPath(); p.move(to: NSPoint(x: 0, y: 0)); p.line(to: NSPoint(x: 12, y: 12)); p.stroke()
            }
            return true
        }
    }
}

/// The ribbon place above the pages: the Object Attributes ribbon while objects are picked or a drawing tool is
/// on, else the formatting bar.
struct MainRibbon: View {
    @ObservedObject var format: FormatBarModel
    @ObservedObject var objects: ObjectBarModel

    var body: some View {
        switch objects.mode {
        case .off: FormattingBar(model: format)
        case .blank:
            Text("Pick objects to see their attributes here.")
                .font(.callout).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading).padding(.horizontal, 16)
        default: ObjectRibbon(model: objects)
        }
    }
}

extension PagesView {
    /// Re-reads the Object Attributes ribbon (after picks, tools, drags or the document change).
    func refreshObjectBar() {
        guard let wc = window?.windowController as? DocumentWindowController, wc.showsFormatBar else { return }
        wc.objectBar.load(self)
    }
}
