import AppKit
import InpFormat
import SwiftUI

/// Format › Document Preferences…: settings kept in the document object. OK writes them (one undo step) and sets
/// the window's view percentage; Save as Default keeps them for new documents; Defaults fills in the built-in
/// values (nothing is written until OK).
struct DocumentPreferencesDialog: View {
    let start: DocumentPreferences
    /// With no document open: the values new documents take; OK keeps them, so there's no Save as Default.
    var forNewDocuments = false
    let done: (DocumentPreferences?) -> Void

    @State private var p: DocumentPreferences
    @State private var acrossShare: Bool
    @State private var downShare: Bool
    @State private var acrossPercent: Double
    @State private var downPercent: Double
    @State private var acrossPoints: Double
    @State private var downPoints: Double
    @State private var startText: String
    @State private var viewText: String
    @State private var problem: LocalizedStringKey?
    @State private var saved = false
    @State private var spellCheck = Spelling.asYouType

    init(start: DocumentPreferences, forNewDocuments: Bool = false, done: @escaping (DocumentPreferences?) -> Void) {
        self.start = start; self.forNewDocuments = forNewDocuments; self.done = done
        _p = State(initialValue: start)
        func split(_ l: DocumentPreferences.Length) -> (Bool, Double, Double) {
            switch l {
            case .share(let s): return (true, Double(s) / 10, 72)
            case .points(let v): return (false, 15, v)
            }
        }
        let a = split(start.pasteboardAcross), d = split(start.pasteboardDown)
        _acrossShare = State(initialValue: a.0); _acrossPercent = State(initialValue: a.1); _acrossPoints = State(initialValue: a.2)
        _downShare = State(initialValue: d.0); _downPercent = State(initialValue: d.1); _downPoints = State(initialValue: d.2)
        _startText = State(initialValue: String(start.firstPageNumber))
        _viewText = State(initialValue: String(Self.percent(start.viewPermille)))
    }

    static func percent(_ permille: Int) -> String {
        (Double(permille) / 10).formatted(.number.precision(.fractionLength(0...1)).grouping(.never))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(forNewDocuments ? "Document Preferences for New Documents" : "Document Preferences").font(.headline)
            HStack(alignment: .top, spacing: 12) {
                Form {
                    Section {
                        Picker("General", selection: $p.generalUnits) { units }
                        Picker("Character", selection: $p.characterUnits) { units }
                    } header: { Text("Measurement Units") } footer: {
                        note("Kept in the document. Distance fields in this app take any unit: type mm, cm, in or p.")
                    }
                    Section("Guides") {
                        MeasureField(title: "Snap Distance", points: $p.snapDistance)
                        Picker("Position", selection: $p.guidesInFront) {
                            Text("Front").tag(true)
                            Text("Behind").tag(false)
                        }
                        .pickerStyle(.segmented)
                    }
                    Section {
                        LabeledContent("Start") {
                            HStack(spacing: 4) {
                                TextField("", text: $startText).labelsHidden().frame(width: 70)
                                    .multilineTextAlignment(.trailing)
                                Stepper("", onIncrement: { stepStart(1) }, onDecrement: { stepStart(-1) }).labelsHidden()
                            }
                        }
                        Picker("Style", selection: $p.pageNumberStyle) {
                            ForEach(DocumentPreferences.pageNumberStyleNames.indices, id: \.self) { i in
                                Text(LocalizedStringKey(DocumentPreferences.pageNumberStyleNames[i])).tag(i)
                            }
                        }
                    } header: { Text("Page Number") } footer: {
                        note("A start number lets a book run on from another file.")
                    }
                }
                .formStyle(.grouped)
                .frame(width: 340)
                Form {
                    Section {
                        pasteboard("Across", share: $acrossShare, percent: $acrossPercent, points: $acrossPoints)
                        pasteboard("Down", share: $downShare, percent: $downPercent, points: $downPoints)
                    } header: { Text("Pasteboard Size") } footer: {
                        note("The space around the pages, as a percentage of the page or as a distance.")
                    }
                    Section {
                        Toggle("Visible", isOn: Binding(get: { !p.rulersHidden }, set: { p.rulersHidden = !$0 }))
                        MeasureField(title: "Origin Across", points: $p.originX)
                        MeasureField(title: "Origin Down", points: $p.originY)
                    } header: { Text("Rulers") } footer: {
                        note("Visible sets whether rulers show when the document opens. The rulers count from the origin, across from the right edge in a right-to-left document.")
                    }
                    Section {
                        Toggle("Check spelling while typing", isOn: $spellCheck)
                    } header: { Text("Spell Check") } footer: {
                        note("The same as Edit › Spelling › Check Spelling While Typing; it applies to every document.")
                    }
                    Section("View") {
                        LabeledContent("View %") {
                            TextField("", text: $viewText).labelsHidden().frame(width: 70)
                                .multilineTextAlignment(.trailing)
                        }
                    }
                }
                .formStyle(.grouped)
                .frame(width: 340)
            }
            .frame(height: ScreenFit.height(600))
            if let problem {
                Text(problem).font(.footnote).foregroundStyle(.red)
            } else if saved {
                Text("Saved as the default for new documents.").font(.footnote).foregroundStyle(.secondary)
            }
            HStack {
                Button("Defaults") { fill(DocumentPreferences.builtIn) }
                if !forNewDocuments {
                    Button("Save as Default") {
                        guard let r = read() else { return }
                        DocumentPreferences.saved = r; saved = true
                    }
                }
                Spacer()
                Button("Cancel") { done(nil) }.keyboardShortcut(.cancelAction)
                Button("OK") {
                    guard let r = read() else { return }
                    if spellCheck != Spelling.asYouType { Spelling.asYouType = spellCheck }
                    done(r)
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .onChange(of: p) { _, _ in saved = false }
    }

    private var units: some View {
        ForEach(DocumentPreferences.unitNames.indices, id: \.self) { i in
            Text(LocalizedStringKey(DocumentPreferences.unitNames[i])).tag(i)
        }
    }

    private func note(_ text: LocalizedStringKey) -> some View {
        Text(text).font(.footnote).foregroundStyle(.secondary)
    }

    private func pasteboard(_ title: LocalizedStringKey, share: Binding<Bool>, percent: Binding<Double>,
                            points: Binding<Double>) -> some View {
        Group {
            Picker(title, selection: share) {
                Text("% of page").tag(true)
                Text("Distance").tag(false)
            }
            if share.wrappedValue {
                LabeledContent("Percent") {
                    TextField("", value: percent, format: .number.precision(.fractionLength(0...1)))
                        .labelsHidden().frame(width: 70).multilineTextAlignment(.trailing)
                }
            } else {
                MeasureField(title: "Distance", points: points)
            }
        }
    }

    private func stepStart(_ n: Int) {
        let now = Int(startText.trimmingCharacters(in: .whitespaces)) ?? p.firstPageNumber
        startText = String(min(9999, max(1, now + n)))
    }

    /// Defaults: everything but the view percentage, which is the window's.
    private func fill(_ d: DocumentPreferences) {
        p = d
        p.viewPermille = start.viewPermille
        switch d.pasteboardAcross {
        case .share(let s): acrossShare = true; acrossPercent = Double(s) / 10
        case .points(let v): acrossShare = false; acrossPoints = v
        }
        switch d.pasteboardDown {
        case .share(let s): downShare = true; downPercent = Double(s) / 10
        case .points(let v): downShare = false; downPoints = v
        }
        startText = String(d.firstPageNumber)
        problem = nil; saved = false
    }

    /// The dialog's values, or nil after saying what's wrong.
    private func read() -> DocumentPreferences? {
        var r = p
        guard let first = Int(startText.trimmingCharacters(in: .whitespaces)), (1...9999).contains(first) else {
            return fail("Enter a start page number from 1 to 9999.")
        }
        r.firstPageNumber = first
        let v = viewText.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "%", with: "")
            .replacingOccurrences(of: ",", with: ".")
        guard let view = Double(v), (10...800).contains(view) else { return fail("Enter a view percentage from 10 to 800.") }
        r.viewPermille = Int((view * 10).rounded())
        guard (0...1000).contains(acrossPercent), (0...1000).contains(downPercent) else {
            return fail("Enter a pasteboard percentage from 0 to 1000.")
        }
        guard (0...2000).contains(acrossPoints), (0...2000).contains(downPoints),
              (0...300).contains(p.snapDistance) else {
            return fail("Enter a distance from 0 to 2000 pt (snap distance up to 300 pt).")
        }
        r.pasteboardAcross = acrossShare ? .share(Int((acrossPercent * 10).rounded())) : .points(acrossPoints)
        r.pasteboardDown = downShare ? .share(Int((downPercent * 10).rounded())) : .points(downPoints)
        problem = nil
        return r
    }

    private func fail(_ message: LocalizedStringKey) -> DocumentPreferences? {
        NSSound.beep()
        problem = message; saved = false
        return nil
    }
}

extension DocumentPreferences {
    /// A new document's values: those of the built-in new document.
    static var builtIn: DocumentPreferences {
        NewDocument.make(NewDocumentSettings(), typography: nil).main.documentPreferences
    }

    /// The values new documents take (Save as Default), or nil for the built-in ones.
    static var saved: DocumentPreferences? {
        get {
            guard let d = UserDefaults.standard.data(forKey: "DocumentPreferencesDefaults") else { return nil }
            return try? JSONDecoder().decode(DocumentPreferences.self, from: d)
        }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: "DocumentPreferencesDefaults") }
    }
}
