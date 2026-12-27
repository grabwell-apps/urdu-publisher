import AppKit
import Composer
import InpFormat
import SwiftUI

/// The values of InPage's object dialogs, by record, in the units the dialogs show: points, degrees, percent, or
/// plain numbers.
enum ObjectValues {
    static let distances: Set<UInt16> = [0x7E00, 0x7E01, 0x7E02, 0x7E03, 0x7E05, 0x7E08, 0x7E09, 0x7E0A, 0x7E0B,
                                         0x7E11, 0x7E12, 0x7E13, 0x7E14, 0x0306, 0x030B, 0x030C, 0x0501, 0x0502, 0x0506]
    static let angles: Set<UInt16> = [0x7E1A, 0x050F]
    static let percents: Set<UInt16> = [0x0508, 0x0509]
    /// Brightness and contrast: signed tenths of a percent (−1,000…1,000), shown as −100…100%.
    static let signedPercents: Set<UInt16> = [0x0510, 0x0511]

    /// What an object shows when it has no record of its own (InPage's defaults for its kind; a new document's).
    static func defaultValue(_ code: UInt16, kind: UInt16, setup: PageSetup) -> Double {
        switch code {
        case 0x7E05: return 1
        case 0x7E06: return 2
        case 0x7E15: return kind == 4 ? 1 : 0
        case 0x7E0F: return kind == 3 || kind == 5 ? 1 : 0
        case 0x7E11, 0x7E13: return 2
        case 0x7E12, 0x7E14: return 1
        case 0x0305: return Double(setup.columns)
        case 0x0306: return setup.gutter
        case 0x0506: return 18
        case 0x0508, 0x0509: return 100
        case 0x030B: return 1
        case 0x030D: return 1
        case 0x030E: return 2
        default: return 0
        }
    }

    /// The value shown for `code` (a line's end point: its start plus its offset).
    static func value(_ o: PlacedObject, _ code: UInt16, setup: PageSetup, box: CGRect?) -> Double {
        if let e = o.lineEnds {
            switch code {
            case 0x7E00: return e.start.x
            case 0x7E01: return e.start.y
            case 0x7E02: return e.end.x
            case 0x7E03: return e.end.y
            default: break
            }
        }
        if let box, [0x7E00, 0x7E01, 0x7E02, 0x7E03].contains(code) {
            return [box.minX, box.minY, box.width, box.height][Int(code - 0x7E00)]
        }
        guard let r = o.records[code] else { return defaultValue(code, kind: o.kind, setup: setup) }
        if distances.contains(code) { return Double(r.i32 ?? 0) / 2000 }
        if angles.contains(code) { return Double(r.i32 ?? 0) / 1000 }
        if percents.contains(code) { return Double(r.u16 ?? 1000) / 10 }
        if signedPercents.contains(code) { return Double(Int16(bitPattern: r.u16 ?? 0)) / 10 }
        return Double(r.value.count == 4 ? Int(r.u32 ?? 0) : Int(r.u16 ?? 0))
    }

    /// The stored number for a shown value.
    static func raw(_ code: UInt16, _ v: Double) -> Int {
        if distances.contains(code) { return Int((v * 2000).rounded()) }
        if angles.contains(code) { return Int((v * 1000).rounded()) }
        if percents.contains(code) || signedPercents.contains(code) { return Int((v * 10).rounded()) }
        return Int(v.rounded())
    }

    /// The limits the dialogs keep to (InPage's own).
    static func limits(_ code: UInt16, kind: UInt16) -> ClosedRange<Double> {
        switch code {
        case 0x7E00, 0x7E01: return -1620...1620
        case 0x7E02, 0x7E03: return kind == 4 ? -1620...1620 : (kind == 3 ? 4 : 3)...1620
        case 0x7E05, 0x0306, 0x030B, 0x030C, 0x0506: return 0...3240
        case 0x7E11, 0x7E12, 0x7E13, 0x7E14, 0x0501, 0x0502: return -1620...1620
        case 0x7E08, 0x7E09, 0x7E0A, 0x7E0B: return 0...1620
        case 0x7E1A, 0x050F: return -360...360
        case 0x0508, 0x0509: return 1...1000
        case 0x0510, 0x0511: return -100...100
        case 0x0305: return 1...32
        case 0x0082: return 1...30000
        default: return -Double.greatestFiniteMagnitude...Double.greatestFiniteMagnitude
        }
    }
}

/// What a dialog shows: the picked objects and their values.
struct ObjectDialogModel {
    enum Kind { case several, textBox, line, box }
    var kind: Kind
    var objectKind: UInt16
    var hasPicture: Bool
    var start: [UInt16: Double]
    var colours: [BordersDialog.Colour]

    init(objects: [PlacedObject], rects: [CGRect], setup: PageSetup, colours: [BordersDialog.Colour], codes: [UInt16]) {
        let first = objects[0]
        kind = objects.count > 1 ? .several : first.kind == 3 ? .textBox : first.kind == 4 ? .line : .box
        objectKind = first.kind
        hasPicture = first.kind == 5 && !first.frameOnly
        self.colours = colours
        // Several objects: the box around all of them.
        let union = objects.count > 1 ? rects.dropFirst().reduce(rects[0]) { $0.union($1) } : (first.kind == 4 ? nil : rects[0])
        var v = [UInt16: Double]()
        for c in codes { v[c] = ObjectValues.value(first, c, setup: setup, box: union) }
        start = v
    }
}

/// Format › Object… (or a double-click with the arrow tool): Modify Text Box, Modify Line, Modify Object, or Modify
/// Objects for several, with InPage's fields. OK writes the fields that changed, to every picked object.
struct ObjectDialog: View {
    let model: ObjectDialogModel
    let done: ([UInt16: Double]?) -> Void
    @State private var v: [UInt16: Double]

    init(model: ObjectDialogModel, done: @escaping ([UInt16: Double]?) -> Void) {
        self.model = model; self.done = done
        _v = State(initialValue: model.start)
    }

    static func codes(for kind: ObjectDialogModel.Kind) -> [UInt16] {
        let shared: [UInt16] = [0x7E00, 0x7E01, 0x7E05, 0x7E06, 0x7E0E, 0x7E07, 0x7E0F, 0x7E04, 0x7E18, 0x7E17, 0x7E19, 0x7E1A, 0x7E15]
        switch kind {
        case .several: return shared
        case .line: return shared + [0x7E02, 0x7E03]
        case .textBox: return shared + [0x7E02, 0x7E03, 0x0305, 0x0306, 0x0505, 0x030B, 0x030C, 0x030D, 0x030E, 0x0311, 0x0082]
        case .box: return shared + [0x7E02, 0x7E03, 0x0505, 0x0506, 0x0501, 0x0502, 0x0508, 0x0509, 0x050F, 0x0507, 0x0082]
        }
    }

    var title: LocalizedStringKey {
        switch model.kind {
        case .several: return "Modify Objects"
        case .textBox: return "Modify Text Box"
        case .line: return "Modify Line"
        case .box: return "Modify Object"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline)
            HStack(alignment: .top, spacing: 12) {
                Form {
                    Section(model.kind == .line ? "Start Point" : "Position") {
                        distance(model.kind == .several ? "Across (all)" : "Across", 0x7E00)
                        distance(model.kind == .several ? "Down (all)" : "Down", 0x7E01)
                        if model.kind == .textBox || model.kind == .box {
                            distance("Width", 0x7E02)
                            distance("Height", 0x7E03)
                        }
                        if model.kind != .several { number("Angle (°)", 0x7E1A, digits: 3) }
                    }
                    if model.kind == .line {
                        Section("End Point") {
                            distance("Across", 0x7E02)
                            distance("Down", 0x7E03)
                        }
                    }
                    Section(model.kind == .line ? "Line" : "Border") {
                        distance("Width", 0x7E05)
                        colour("Colour", 0x7E06, none: false)
                        pattern(0x7E15, line: model.kind == .line)
                        if model.kind != .line {
                            Picker("Side", selection: binding(0x7E07)) {
                                Text("Inside").tag(0.0)
                                Text("Outside").tag(1.0)
                            }
                            .pickerStyle(.segmented)
                        }
                    }
                    if model.kind != .line {
                        Section("Background") {
                            colour("Colour", 0x7E0E, none: true)
                            Picker("Hatch", selection: binding(0x7E19)) {
                                ForEach(0..<7) { Text(LocalizedStringKey(Self.hatchNames[$0])).tag(Double($0)) }
                            }
                        }
                    }
                }
                .formStyle(.grouped)
                .frame(width: 330)
                Form {
                    if model.kind == .textBox {
                        Section("Columns") {
                            number("Columns", 0x0305)
                            distance("Gutter", 0x0306)
                            Picker("Shape", selection: binding(0x0505)) {
                                Text("Rectangular").tag(0.0)
                                Text("Elliptical").tag(1.0)
                            }
                            Picker("Direction", selection: binding(0x0311)) {
                                Text("As the text").tag(0.0)
                                Text("Right to Left").tag(1.0)
                                Text("Left to Right").tag(2.0)
                            }
                        }
                        Section("Rule Between Columns") {
                            distance("Size", 0x030B)
                            distance("Inset", 0x030C)
                            pattern(0x030D, line: true)
                            colour("Colour", 0x030E, none: false)
                        }
                    }
                    if model.kind == .box {
                        Section("Shape") {
                            Picker("Shape", selection: binding(0x0505)) {
                                Text("Rectangular").tag(0.0)
                                Text("Elliptical").tag(1.0)
                                Text("Rounded").tag(2.0)
                                if ![0.0, 1.0, 2.0].contains(v[0x0505] ?? 0) { Text("Polygon").tag(v[0x0505] ?? 6) }
                            }
                            distance("Roundness", 0x0506).disabled(v[0x0505] != 2)
                        }
                        if model.hasPicture {
                            Section("Picture") {
                                distance("Origin Across", 0x0501)
                                distance("Origin Down", 0x0502)
                                number("Scaling Across (%)", 0x0508, digits: 1)
                                number("Scaling Down (%)", 0x0509, digits: 1)
                                number("Angle in Box (°)", 0x050F, digits: 3)
                                toggle("White Transparent", 0x0507)
                            }
                        }
                    }
                    Section("Options") {
                        toggle("Run Around", 0x7E0F)
                        toggle("Lock", 0x7E04)
                        toggle("Template", 0x7E18)
                        toggle("Don’t Print", 0x7E17)
                        if model.kind == .textBox || model.kind == .box { number("Number", 0x0082) }
                    }
                }
                .formStyle(.grouped)
                .frame(width: 330)
            }
            .frame(height: ScreenFit.height(560))
            HStack {
                Spacer()
                Button("Cancel") { done(nil) }.keyboardShortcut(.cancelAction)
                Button("OK") { done(changes()) }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
    }

    static let hatchNames = ["None", "Horizontal", "Vertical", "Diagonal ╲", "Diagonal ╱", "Cross", "Diagonal Cross"]

    /// The fields the user changed, kept within InPage's limits.
    private func changes() -> [UInt16: Double] {
        var out = [UInt16: Double]()
        for (c, x) in v where model.start[c].map({ abs($0 - x) > 0.0001 }) ?? true {
            let r = ObjectValues.limits(c, kind: model.objectKind)
            out[c] = min(r.upperBound, max(r.lowerBound, x))
        }
        return out
    }

    private func binding(_ code: UInt16) -> Binding<Double> {
        Binding(get: { v[code] ?? 0 }, set: { v[code] = $0 })
    }

    private func distance(_ title: LocalizedStringKey, _ code: UInt16) -> some View {
        MeasureField(title: title, points: binding(code))
    }

    private func number(_ title: LocalizedStringKey, _ code: UInt16, digits: Int = 0) -> some View {
        LabeledContent(title) {
            TextField("", value: binding(code), format: .number.precision(.fractionLength(0...digits)).grouping(.never))
                .labelsHidden().frame(width: 90).multilineTextAlignment(.trailing)
        }
    }

    private func toggle(_ title: LocalizedStringKey, _ code: UInt16) -> some View {
        Toggle(title, isOn: Binding(get: { (v[code] ?? 0) != 0 }, set: { v[code] = $0 ? 1 : 0 }))
    }

    private func colour(_ title: LocalizedStringKey, _ code: UInt16, none: Bool) -> some View {
        let cs = model.colours
        let shown = cs.indices.filter { !cs[$0].name.isEmpty && (none || $0 > 0) }
        return Picker(title, selection: binding(code)) {
            ForEach(shown, id: \.self) { i in Text(cs[i].name).tag(Double(i)) }
            if !shown.contains(Int(v[code] ?? 0)) { Text("Colour \(Int(v[code] ?? 0))").tag(v[code] ?? 0) }
        }
    }

    /// Border patterns: none, solid, 2–23; line patterns: 1–23, then 1000–1003 (no "none").
    private func pattern(_ code: UInt16, line: Bool) -> some View {
        let styles = line ? Array(1...23) + [1000, 1001, 1002, 1003] : Array(0...23)
        return Picker("Pattern", selection: binding(code)) {
            ForEach(styles, id: \.self) { s in
                if s == 0 { Text("None").tag(0.0) }
                else { Image(nsImage: RulePreview.image(style: s, width: 3, size: CGSize(width: 120, height: 12))).tag(Double(s)) }
            }
            if !styles.contains(Int(v[code] ?? 0)) { Text("Pattern \(Int(v[code] ?? 0))").tag(v[code] ?? 0) }
        }
    }
}

/// Format › Runaround… (D5337) and Format › Inset… (D5320): four distances and a switch.
struct EdgesDialog: View {
    enum Which { case runaround, inset }
    let which: Which
    let start: [UInt16: Double]
    let isLine: Bool
    let done: ([UInt16: Double]?) -> Void
    @State private var v: [UInt16: Double]

    init(which: Which, start: [UInt16: Double], isLine: Bool, done: @escaping ([UInt16: Double]?) -> Void) {
        self.which = which; self.start = start; self.isLine = isLine; self.done = done
        _v = State(initialValue: start)
    }

    static func codes(_ w: Which) -> [UInt16] {
        w == .runaround ? [0x7E0F, 0x7E11, 0x7E12, 0x7E13, 0x7E14] : [0x7E08, 0x7E09, 0x7E0A, 0x7E0B, 0x7E0C]
    }

    var body: some View {
        let c = Self.codes(which)
        let e = which == .runaround ? Array(c[1...4]) : Array(c[0...3])     // left, top, right, bottom
        VStack(alignment: .leading, spacing: 12) {
            Text(which == .runaround ? "Text Run Around Offset" : "Inset").font(.headline)
            Form {
                if which == .runaround {
                    Toggle("Run Around", isOn: flag(c[0]))
                }
                Group {
                    MeasureField(title: "Left", points: value(e[0]))
                    MeasureField(title: "Top", points: value(e[1]))
                    MeasureField(title: "Right", points: value(e[2]))
                    MeasureField(title: "Bottom", points: value(e[3]))
                }
                .disabled(which == .runaround && isLine)
                if which == .inset {
                    Toggle("Only with graphic frame", isOn: flag(c[4]))
                }
            }
            .formStyle(.grouped)
            .frame(width: 320, height: which == .runaround ? 260 : 260)
            HStack {
                Spacer()
                Button("Cancel") { done(nil) }.keyboardShortcut(.cancelAction)
                Button("OK") {
                    var out = [UInt16: Double]()
                    for (k, x) in v where start[k].map({ abs($0 - x) > 0.0001 }) ?? true {
                        let r = ObjectValues.limits(k, kind: 5)
                        out[k] = min(r.upperBound, max(r.lowerBound, x))
                    }
                    done(out)
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
    }

    private func value(_ code: UInt16) -> Binding<Double> { Binding(get: { v[code] ?? 0 }, set: { v[code] = $0 }) }
    private func flag(_ code: UInt16) -> Binding<Bool> {
        Binding(get: { (v[code] ?? 0) != 0 }, set: { v[code] = $0 ? 1 : 0 })
    }
}

extension PagesView {
    /// The picked objects (unless only `editable`), with their rectangles.
    func pickedForDialog() -> (objects: [PlacedObject], rects: [CGRect])? {
        let s = selectedObjectRects()
        guard !s.isEmpty else { return nil }
        return (s.map(\.object), s.map(\.rect))
    }

    /// Format › Object….
    @IBAction func showObjectDialog(_ sender: Any?) {
        guard let doc = document, doc.canEditText, let main = doc.file?.main, let window, let picked = pickedForDialog() else {
            NSSound.beep(); return
        }
        let first = ObjectDialogModel(objects: picked.objects, rects: picked.rects, setup: main.pageSetup, colours: main.colourList, codes: [])
        let model = ObjectDialogModel(objects: picked.objects, rects: picked.rects, setup: main.pageSetup,
                                      colours: main.colourList, codes: ObjectDialog.codes(for: first.kind))
        let refs = selectedObjectRects().map(\.ref)
        presentObjectSheet(ObjectDialog(model: model) { [weak self] changes in
            self?.applyObjectChanges(changes, refs: refs, model: model, picked: picked.objects)
        }, in: window)
    }

    /// Format › Runaround… and Inset….
    @IBAction func showRunaroundDialog(_ sender: Any?) { showEdges(.runaround) }
    @IBAction func showInsetDialog(_ sender: Any?) { showEdges(.inset) }

    func showEdges(_ which: EdgesDialog.Which) {
        guard let doc = document, doc.canEditText, let main = doc.file?.main, let window, let picked = pickedForDialog() else {
            NSSound.beep(); return
        }
        var start = [UInt16: Double]()
        for c in EdgesDialog.codes(which) { start[c] = ObjectValues.value(picked.objects[0], c, setup: main.pageSetup, box: nil) }
        let refs = selectedObjectRects().map(\.ref)
        let isLine = picked.objects.contains { $0.kind == 4 }
        presentObjectSheet(EdgesDialog(which: which, start: start, isLine: isLine) { [weak self] changes in
            self?.closeObjectSheet()
            guard let changes, !changes.isEmpty else { return }
            let raw = changes.reduce(into: [UInt16: Int]()) { $0[$1.key] = ObjectValues.raw($1.key, $1.value) }
            self?.document?.modifyObjects(refs, raw, actionName: which == .runaround ? String(localized: "Runaround") : String(localized: "Inset"))
        }, in: window)
    }

    func presentObjectSheet<V: View>(_ view: V, in window: NSWindow) {
        let sheet = NSWindow(contentViewController: NSHostingController(rootView: view))
        objectSheet = sheet
        window.beginSheet(sheet)
    }

    func closeObjectSheet() {
        if let s = objectSheet, let w = window { w.endSheet(s) }
        objectSheet = nil
    }

    /// Writes a dialog's changes: positions of several objects move them all by the same distance; a line's end
    /// point becomes its offset from the (new) start.
    func applyObjectChanges(_ changes: [UInt16: Double]?, refs: [ObjectRef], model: ObjectDialogModel, picked: [PlacedObject]) {
        closeObjectSheet()
        guard var changes, !changes.isEmpty, let doc = document else { return }
        // : a text box copied from the master page takes its columns and line direction from the master.
        if picked.contains(where: { $0.isMasterCopy && $0.kind == 3 }) {
            var said: [String] = []
            if changes.removeValue(forKey: 0x0305) != nil {
                said.append(String(localized: "The columns of a text box from the master page can be changed only on the master page."))
            }
            if changes.removeValue(forKey: 0x0311) != nil {
                said.append(String(localized: "The line direction of a text box from the master page can be changed only on the master page."))
            }
            if !said.isEmpty { masterOnly(said.joined(separator: " ")) }
            if changes.isEmpty { return }
        }
        var raw = [UInt16: Int]()
        if model.kind == .several {
            // Across/Down move every object by the change.
            let dx = changes.removeValue(forKey: 0x7E00).map { $0 - (model.start[0x7E00] ?? 0) } ?? 0
            let dy = changes.removeValue(forKey: 0x7E01).map { $0 - (model.start[0x7E01] ?? 0) } ?? 0
            for (c, x) in changes { raw[c] = ObjectValues.raw(c, x) }
            var bounds = [ObjectRef: ObjectBounds]()
            if dx != 0 || dy != 0 {
                for s in selectedObjectRects() {
                    var b = Self.stored(s); b.x += dx; b.y += dy
                    bounds[s.ref] = b
                }
            }
            doc.modifyObjects(refs, raw, bounds: bounds, actionName: String(localized: "Modify Objects"))
            return
        }
        if model.kind == .line {
            let sx = changes[0x7E00] ?? model.start[0x7E00] ?? 0, sy = changes[0x7E01] ?? model.start[0x7E01] ?? 0
            let ex = changes[0x7E02] ?? model.start[0x7E02] ?? 0, ey = changes[0x7E03] ?? model.start[0x7E03] ?? 0
            if changes.keys.contains(where: { (0x7E00...0x7E03).contains($0) }) {
                changes[0x7E00] = sx; changes[0x7E01] = sy; changes[0x7E02] = ex - sx; changes[0x7E03] = ey - sy
            }
        }
        // A box's position and size go as a move or resize does: a polygon's corners follow, and a box with no
        // geometry of its own (the automatic text box fills the margins) takes all four values.
        var bounds = [ObjectRef: ObjectBounds]()
        if model.kind != .line, refs.count == 1, changes.keys.contains(where: { (0x7E00...0x7E03).contains($0) }) {
            func value(_ c: UInt16) -> Double { changes.removeValue(forKey: c) ?? model.start[c] ?? 0 }
            bounds[refs[0]] = ObjectBounds(x: value(0x7E00), y: value(0x7E01), width: value(0x7E02), height: value(0x7E03))
        }
        for (c, x) in changes { raw[c] = ObjectValues.raw(c, x) }
        doc.modifyObjects(refs, raw, bounds: bounds, actionName: String(localized: "Modify Object"))
    }
}

/// Edit › Duplicate…: rows and columns of copies and the gaps between them (the rules are Composer's DuplicateGrid).
typealias DuplicateSettings = DuplicateGrid

struct DuplicateDialog: View {
    let done: (DuplicateSettings?) -> Void
    /// Opens with 2 rows, 1 column and no spacing each time, as InPage 4.1's does.
    @State private var s = DuplicateGrid.opening

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Duplicate").font(.headline)
            Form {
                Section {
                    count("Rows", $s.rows)
                    count("Columns", $s.columns)
                }
                Section("Spacing") {
                    MeasureField(title: "Row", points: $s.rowGap)
                    MeasureField(title: "Column", points: $s.columnGap)
                }
            }
            .formStyle(.grouped)
            .frame(width: 320, height: 270)
            HStack {
                Spacer()
                Button("Cancel") { done(nil) }.keyboardShortcut(.cancelAction)
                Button("OK") { done(s.clamped) }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
    }

    private func count(_ title: LocalizedStringKey, _ v: Binding<Int>) -> some View {
        LabeledContent(title) {
            HStack(spacing: 4) {
                TextField("", value: v, format: .number).labelsHidden().frame(width: 50).multilineTextAlignment(.trailing)
                Stepper("", value: v, in: DuplicateGrid.countRange).labelsHidden()
            }
        }
    }
}

extension PagesView {
    /// Edit › Duplicate…: copies the picked objects in a grid; the originals and all copies end up picked.
    @IBAction func showDuplicateDialog(_ sender: Any?) {
        guard tool == .arrow, let doc = document, doc.canEditText, let window else { NSSound.beep(); return }
        let picked = selectedObjectRects().filter { [3, 4, 5].contains($0.object.kind) && !$0.object.isMasterCopy }
        guard !picked.isEmpty else { NSSound.beep(); return }
        presentObjectSheet(DuplicateDialog { [weak self] settings in
            self?.closeObjectSheet()
            guard let settings else { return }
            self?.duplicate(picked.map(\.ref), rects: picked.map(\.rect), settings: settings)
        }, in: window)
    }

    func duplicate(_ refs: [ObjectRef], rects: [CGRect], settings: DuplicateSettings) {
        guard let doc = document, let main = doc.file?.main, let r = renderer, let first = rects.first else { return }
        let settings = settings.clamped
        let box = rects.dropFirst().reduce(first) { $0.union($1) }
        let offsets = settings.offsets(width: box.width, height: box.height, rightToLeft: r.setup.rightToLeft)
        guard !offsets.isEmpty else { return }
        // Every page must still be able to hold its objects; a master object's copies go on the pages made from
        // that master as well. When they don't fit, InPage's message, and no copies are made.
        var perSet = [Int: Int]()
        for ref in refs {
            perSet[ref.group, default: 0] += 1
            if ref.group >= 1, ref.group < main.firstPageGroup {
                for g in main.firstPageGroup..<main.groups.count where main.masterGroup(ofPage: g) == ref.group {
                    perSet[g, default: 0] += 1
                }
            }
        }
        let pages = perSet.map { (existing: main.groups[$0.key].objects.count, perSet: $0.value) }
        guard settings.fits(pages: pages) else {
            let a = NSAlert()
            a.messageText = String(localized: "Not enough Memory to complete the current operation.")
            a.informativeText = String(localized: "A page can hold at most 65,535 objects; no copies were made.")
            a.addButton(withTitle: String(localized: "OK"))
            Alerts.run(a, for: window) { _ in }
            return
        }
        let copies = doc.duplicateObjects(refs, offsets: offsets, actionName: String(localized: "Duplicate"))
        selectedObjects = refs + copies
        needsDisplay = true
    }
}

