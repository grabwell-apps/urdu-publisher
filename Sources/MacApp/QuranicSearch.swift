import AppKit
import Composer
import InpFormat
import SwiftUI

/// Edit › Find › Quranic Search… (InPage's dialog 5363): Sura and Aya lists, Find, << < > >> (first, previous, next
/// and last Aya of the Sura at the text cursor), From Beginning and Close. A Sura or Aya missing from the document
/// is looked for in the other InPage documents in its folder, and InPage's question offers to open the one holding
/// it (strings 7454, 7455). How Suras and Ayas are found: Composer/QuranSearch.swift.
@MainActor final class QuranModel: ObservableObject {
    static let shared = QuranModel()
    @Published var sura = 1 { didSet { if aya > QuranSearch.ayaCounts[sura - 1] { aya = 1 } } }
    @Published var aya = 1
    @Published var fromBeginning = false
    @Published var status = ""

    var target: PagesView? { FindModel.shared.target }

    func find() {
        guard let v = target else { NSSound.beep(); return }
        let u = v.units
        let from = fromBeginning ? nil : v.selection.upperBound
        switch QuranSearch.find(sura: sura, aya: aya, in: u, within: 0..<u.count, from: from) {
        case .found(let r, _, _): show(r, in: v)
        case .suraMissing: elsewhere(ayaMissing: false, from: v)
        case .ayaMissing: elsewhere(ayaMissing: true, from: v)
        }
    }

    func step(_ s: QuranSearch.Step) {
        guard let v = target else { NSSound.beep(); return }
        let u = v.units
        if case .found(let r, let su, let a) = QuranSearch.step(s, at: v.selection.lowerBound, in: u, within: 0..<u.count) {
            sura = su; aya = a
            show(r, in: v)
        } else {
            NSSound.beep(); status = String(localized: "No Sura was found in this document.")
        }
    }

    private func show(_ r: Range<Int>, in v: PagesView) {
        v.window?.makeFirstResponder(v)
        v.select(r)
        status = String(localized: "Sura \(sura), Aya \(aya)")
        NSLog("quran: sura %d aya %d at %@", sura, aya, "\(r)")
    }

    /// Not in this document: the first other InPage document in its folder that has it, if the user wants it opened.
    private func elsewhere(ayaMissing: Bool, from v: PagesView) {
        let question = ayaMissing ? String(localized: "This Aya isn’t in the current document.")
                                  : String(localized: "This Sura isn’t in the current document.")
        status = question
        NSLog("quran: sura %d aya %d not in this document (%d Suras found: %@; text starts %@)", sura, aya,
              QuranSearch.suras(in: v.units, within: 0..<v.units.count).count,
              QuranSearch.suras(in: v.units, within: 0..<v.units.count).map { "\($0.number):\($0.ayas.count)" }.joined(separator: " "),
              String(decoding: v.units.prefix(50).map { $0 == 0x0D ? 0x23 : $0 }, as: UTF16.self))
        guard let url = v.document?.fileURL,
              let names = try? FileManager.default.contentsOfDirectory(atPath: url.deletingLastPathComponent().path) else { NSSound.beep(); return }
        let folder = url.deletingLastPathComponent()
        let (s, a) = (sura, aya)
        for name in names.sorted() where ["inp", "qps"].contains((name as NSString).pathExtension.lowercased()) {
            let other = folder.appendingPathComponent(name)
            guard other.standardizedFileURL != url.standardizedFileURL,
                  let data = try? Data(contentsOf: other), let f = try? InpFile(bytes: [UInt8](data)) else { continue }
            let u = f.main.textUnits
            guard case .found = QuranSearch.find(sura: s, aya: a, in: u, within: 0..<u.count) else { continue }
            let alert = NSAlert()
            alert.messageText = question
            alert.informativeText = ayaMissing ? String(localized: "Open “\(name)”, which has this Aya?")
                                               : String(localized: "Open “\(name)”, which has this Sura?")
            alert.addButton(withTitle: String(localized: "Open"))
            alert.addButton(withTitle: String(localized: "Cancel"))
            Alerts.run(alert, for: v.window) { r in
                guard r == .alertFirstButtonReturn || r.rawValue == 1000 else { return }
                NSLog("quran: opening %@", name)
                NSDocumentController.shared.openDocument(withContentsOf: other, display: true) { _, _, _ in
                    DispatchQueue.main.async { self.fromBeginning = true; self.find() }
                }
            }
            return
        }
        NSSound.beep()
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
                Button("<<") { model.step(.first) }.help(String(localized: "First Aya of the Sura"))
                Button("<") { model.step(.previous) }.help(String(localized: "Previous Aya"))
                Button(">") { model.step(.next) }.help(String(localized: "Next Aya"))
                Button(">>") { model.step(.last) }.help(String(localized: "Last Aya of the Sura"))
                Spacer()
                Button("Find") { model.find() }.keyboardShortcut(.defaultAction)
            }
            Text(model.status.isEmpty ? " " : model.status).font(.callout).foregroundStyle(.secondary)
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
            p.setFrameAutosaveName("QuranicSearch")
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
