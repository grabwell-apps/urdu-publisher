import AppKit
import Composer
import InpFormat
import SwiftUI

/// Edit › Find › Quranic Search… (InPage's dialog 5363): Sura and Aya lists, Find, << < > >>, From Beginning and Close.
/// As in QPS 4.1, << and >> choose the previous and next Sura, < and > the previous and next Aya, and each searches at
/// once; they stop at the first and last entry. A Sura or Aya missing from the document is looked for in the other
/// InPage documents in its folder, and the first that has it is opened and searched without a question (QPS 4.1
/// never shows its questions 7454, 7455; it opens its Para files). How Suras and Ayas are found:
/// Composer/QuranSearch.swift.
@MainActor final class QuranModel: ObservableObject {
    static let shared = QuranModel()
    @Published var sura = 1 { didSet { aya = QuranSearch.aya(aya, keptIn: sura) } }
    @Published var aya = 1
    @Published var fromBeginning = false
    @Published var status = ""

    var target: PagesView? { FindModel.shared.target }

    /// Find: in the front document (or `view`, the document just opened for the search, which never looks further).
    func find(in view: PagesView? = nil) {
        guard let v = view ?? target else { NSSound.beep(); return }
        let u = v.units
        let from = fromBeginning ? nil : v.selection.upperBound
        switch QuranSearch.find(sura: sura, aya: aya, in: u, within: 0..<u.count, from: from) {
        case .found(let r, _, _): show(r, in: v)
        case .suraMissing where view == nil: elsewhere(ayaMissing: false, from: v)
        case .ayaMissing where view == nil: elsewhere(ayaMissing: true, from: v)
        default: NSSound.beep(); NSLog("quran: sura %d aya %d not in the opened document", sura, aya)
        }
    }

    /// One of the four arrows: moves the Sura or Aya chosen and searches at once; at the first or last entry it
    /// stops (a beep, no search).
    func arrow(_ a: QuranSearch.Arrow) {
        guard let next = QuranSearch.arrow(a, sura: sura, aya: aya) else {
            NSSound.beep(); NSLog("quran: %@ stops at sura %d aya %d", a.rawValue, sura, aya); return
        }
        sura = next.sura; aya = next.aya
        NSLog("quran: %@ to sura %d aya %d", a.rawValue, sura, aya)
        find()
    }

    private func show(_ r: Range<Int>, in v: PagesView) {
        v.window?.makeFirstResponder(v)
        v.select(r)
        status = String(localized: "Sura \(sura), Aya \(aya)")
        NSLog("quran: sura %d aya %d at %@", sura, aya, "\(r)")
    }

    /// Not in this document: the first other InPage document in its folder that has it is opened (or brought
    /// forward) and searched from its start, without a question.
    private func elsewhere(ayaMissing: Bool, from v: PagesView) {
        NSLog("quran: sura %d aya %d not in this document (%d Suras found: %@; text starts %@)", sura, aya,
              QuranSearch.suras(in: v.units, within: 0..<v.units.count).count,
              QuranSearch.suras(in: v.units, within: 0..<v.units.count).map { "\($0.number):\($0.ayas.count)" }.joined(separator: " "),
              String(decoding: v.units.prefix(50).map { $0 == 0x0D ? 0x23 : $0 }, as: UTF16.self))
        let missing = ayaMissing ? String(localized: "This Aya isn’t in the current document or the other InPage documents in its folder.")
                                 : String(localized: "This Sura isn’t in the current document or the other InPage documents in its folder.")
        guard let url = v.document?.fileURL,
              let names = try? FileManager.default.contentsOfDirectory(atPath: url.deletingLastPathComponent().path) else {
            NSSound.beep(); status = missing; return
        }
        let folder = url.deletingLastPathComponent()
        let (s, a) = (sura, aya)
        for name in names.sorted() where ["inp", "qps"].contains((name as NSString).pathExtension.lowercased()) {
            let other = folder.appendingPathComponent(name)
            guard other.standardizedFileURL != url.standardizedFileURL,
                  let data = try? Data(contentsOf: other), let f = try? InpFile(bytes: [UInt8](data)) else { continue }
            let u = f.main.textUnits
            guard case .found = QuranSearch.find(sura: s, aya: a, in: u, within: 0..<u.count) else { continue }
            status = String(localized: "Opening “\(name)”…")
            NSLog("quran: opening %@", name)
            NSDocumentController.shared.openDocument(withContentsOf: other, display: true) { doc, _, _ in
                DispatchQueue.main.async {
                    guard let wc = doc?.windowControllers.first as? DocumentWindowController else { NSSound.beep(); return }
                    // The Sura and Aya asked for, searched from the top of the opened document; From Beginning
                    // goes back as it was.
                    let ticked = self.fromBeginning
                    self.sura = s; self.aya = a
                    self.fromBeginning = true
                    self.find(in: wc.pagesView)
                    self.fromBeginning = ticked
                }
            }
            return
        }
        NSSound.beep()
        status = missing
    }
}

struct QuranicSearchView: View {
    @ObservedObject var model = QuranModel.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 8) {
                GridRow {
                    Text("Sura:")
                    Picker("", selection: $model.sura) {
                        ForEach(1...114, id: \.self) { n in Text("\(n). \(QuranSearch.suraNames[n - 1])").tag(n) }
                    }
                    .labelsHidden().frame(width: 220)
                }
                GridRow {
                    Text("Aya:")
                    Picker("", selection: $model.aya) {
                        ForEach(1...QuranSearch.ayaCounts[model.sura - 1], id: \.self) { Text("\($0)").tag($0) }
                    }
                    .labelsHidden().frame(width: 100)
                }
            }
            Toggle("From beginning", isOn: $model.fromBeginning)
            HStack {
                Button("<<") { model.arrow(.previousSura) }.help(String(localized: "Previous Sura"))
                Button("<") { model.arrow(.previousAya) }.help(String(localized: "Previous Aya"))
                Button(">") { model.arrow(.nextAya) }.help(String(localized: "Next Aya"))
                Button(">>") { model.arrow(.nextSura) }.help(String(localized: "Next Sura"))
                Spacer()
                Button("Find") { model.find() }.keyboardShortcut(.defaultAction)
            }
            Text(model.status.isEmpty ? " " : model.status).font(.callout).foregroundStyle(.secondary)
                .frame(maxWidth: 320, alignment: .leading).fixedSize(horizontal: false, vertical: true)
            HStack { Spacer(); Button("Close") { QuranPanel.shared.close() } }
        }
        .padding(16)
        .frame(minWidth: 340)
    }
}

@MainActor final class QuranPanel: NSObject {
    static let shared = QuranPanel()
    private var panel: NSPanel?

    func show() {
        if panel == nil {
            let p = NSPanel(contentRect: .zero, styleMask: [.titled, .closable, .utilityWindow], backing: .buffered, defer: false)
            p.title = String(localized: "Quranic Search")
            p.contentViewController = NSHostingController(rootView: QuranicSearchView())
            p.isReleasedWhenClosed = false
            p.hidesOnDeactivate = true
            if !Alerts.headless { p.setFrameAutosaveName("QuranicSearch") }   // a check saves no window place
            if p.frame.origin == .zero { p.center() }
            panel = p
        }
        panel?.makeKeyAndOrderFront(nil)
    }

    func close() { panel?.orderOut(nil) }
}

extension AppDelegate {
    @IBAction func showQuranicSearch(_ sender: Any?) { QuranPanel.shared.show() }
}
