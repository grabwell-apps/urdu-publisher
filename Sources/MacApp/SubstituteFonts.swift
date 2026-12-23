import AppKit
import Composer
import InpFormat
import SwiftUI

/// Substitute Fonts: when a document uses fonts this Mac doesn't have, InPage lists each missing font with a
/// substitute to choose. OK puts the chosen fonts in their place in the document (so the choice is saved with it);
/// Cancel leaves the names as they are, and the stand-ins shown are drawn instead.
struct SubstituteFontsDialog: View {
    let documentName: String
    let missing: [MissingFont]
    let families: [String]
    let done: ([Int: String]?) -> Void
    @State private var choice: [Int: String]

    init(documentName: String, missing: [MissingFont], families: [String], done: @escaping ([Int: String]?) -> Void) {
        self.documentName = documentName
        self.missing = missing
        self.families = families
        self.done = done
        _choice = State(initialValue: Dictionary(uniqueKeysWithValues: missing.map { ($0.index, $0.standIn) }))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Substitute Fonts").font(.headline)
            Text("“\(documentName)” uses fonts that aren't on this Mac. Choose a font to use in place of each one.")
                .fixedSize(horizontal: false, vertical: true)
            ScrollView {
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 8) {
                    GridRow {
                        Text("Missing Font").foregroundStyle(.secondary)
                        Text("Substitute Font").foregroundStyle(.secondary)
                    }
                    ForEach(missing, id: \.index) { m in
                        GridRow {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(m.name)
                                Text(m.urdu ? "Urdu text" : "English text").font(.caption).foregroundStyle(.secondary)
                            }
                            Picker("", selection: Binding(get: { choice[m.index] ?? m.standIn },
                                                          set: { choice[m.index] = $0 })) {
                                ForEach(families, id: \.self) { Text($0).tag($0) }
                            }
                            .labelsHidden()
                            .frame(width: 220)
                        }
                    }
                }
                .padding(.vertical, 2)
            }
            .frame(minHeight: 60, maxHeight: 280)
            Text("Cancel keeps the missing fonts' names in the document; the fonts shown are drawn in their place.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel") { done(nil) }.keyboardShortcut(.cancelAction)
                Button("OK") { done(choice) }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 520)
    }
}

extension InpDocument {
    /// The font families offered as substitutes, with the stand-ins always among them.
    static func substituteFamilies(_ missing: [MissingFont]) -> [String] {
        Array(Set(NSFontManager.shared.availableFontFamilies + missing.map(\.standIn))).sorted {
            $0.localizedCaseInsensitiveCompare($1) == .orderedAscending
        }
    }

    /// Puts the chosen fonts in place of the missing ones (one undo step) and lays out again the stories using them.
    func substituteFonts(_ map: [Int: String]) {
        changeMain(actionName: String(localized: "Substitute Fonts")) { main, cal in
            for (i, name) in map { main.renameFont(i, to: name) }
            StoryComposer.recompose(&main, storiesStartingAt: FontCheck.stories(using: Set(map.keys), in: main),
                                    calibration: cal)
        }
    }

    /// Shows the dialog over the document's window when fonts are missing; `then` runs once it's dealt with.
    func checkMissingFonts(in window: NSWindow, then next: @escaping () -> Void) {
        guard let main = file?.main, main.isUnicodeText else { return next() }
        let missing = FontCheck.missing(main)
        guard !missing.isEmpty else { return next() }
        NSLog("fonts: missing %@", missing.map { "\($0.name) → \($0.standIn)" }.joined(separator: ", "))
        let debug = UserDefaults.standard.string(forKey: "DebugSubstitute")
        if Alerts.headless && UserDefaults.standard.string(forKey: "DebugSheet") != "fonts" {
            if debug == "ok" { substituteFonts(Dictionary(uniqueKeysWithValues: missing.map { ($0.index, $0.standIn) })) }
            return next()
        }
        var sheet: NSWindow?
        let view = SubstituteFontsDialog(documentName: displayName ?? "", missing: missing,
                                         families: Self.substituteFamilies(missing)) { [weak self] map in
            if let sheet { window.endSheet(sheet) }
            if let map { self?.substituteFonts(map) }
            next()
        }
        sheet = NSWindow(contentViewController: NSHostingController(rootView: view))
        window.beginSheet(sheet!)
    }
}
