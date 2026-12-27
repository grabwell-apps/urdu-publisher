import AppKit
import Composer
import InpFormat
import SwiftUI

/// File › Edit Links… and Update Links. InPage keeps the path of the file each picture was placed from; Edit Links
/// lists those pictures with their state ("Locate Missing Pictures") and lets the user point a picture at another
/// file, or point every missing picture at a folder; Update Links reads changed files again. The document always
/// keeps the whole picture, so a missing file is never a loss: the copy inside is drawn and printed.
typealias LinkStatus = PictureLinkState

extension PictureLinkState {
    var title: String {
        switch self {
        case .upToDate: String(localized: "Up to date")
        case .modified: String(localized: "Modified")
        case .missing: String(localized: "Missing")
        case .unreadable: String(localized: "Can't be read")
        }
    }
}

/// One row of the Edit Links list.
struct LinkRow: Identifiable, Equatable {
    let id: Int
    let link: PictureLink
    var status: LinkStatus
    /// Where the picture will be read from on OK (Locate File or Locate Folder).
    var newLocation: URL?

    /// The file name the link names, from a Windows or a Mac path.
    var fileName: String {
        link.path.flatMap { $0.split(whereSeparator: { $0 == "\\" || $0 == "/" }).last.map(String.init) } ?? link.name
    }
    /// "Source Directory": the folder of the original path, as written.
    var sourceDirectory: String {
        guard let p = link.path, let cut = p.lastIndex(where: { $0 == "\\" || $0 == "/" }) else { return "" }
        return String(p[..<cut])
    }
}

extension InpDocument {
    /// The linked pictures of the document and the state of their files. Pictures with no file path (pasted ones)
    /// aren't listed: they have nothing to update.
    static func linkRows(_ f: InpFile) -> [LinkRow] {
        PictureLinkCheck.linkedPictures(f).enumerated().map { k, link in
            LinkRow(id: k, link: link, status: PictureLinkCheck.state(link, in: f))
        }
    }

    /// Reads each (row, file) pair into its picture as one undo step. Returns the files that couldn't be read.
    @discardableResult
    func relinkPictures(_ changes: [(PictureLink, URL)], actionName: String) -> [URL] {
        var bad: [URL] = [], ready: [(PictureLink, PictureFiles.Prepared, URL)] = []
        for (link, url) in changes {
            if let data = try? Data(contentsOf: url), let p = PictureFiles.prepare(data) { ready.append((link, p, url)) }
            else { bad.append(url) }
        }
        guard !ready.isEmpty else { return bad }
        // The boxes keep their size and place, so no text moves.
        changeFile(actionName: actionName) { f, _ in
            for (link, p, url) in ready {
                f.replacePicture(group: link.group, object: link.object, with: p.bytes, metafile: p.metafile,
                                 natural: p.natural, path: url.path)
            }
        }
        return bad
    }

    /// File › Update Links: every picture whose file has changed is read again. "No links to update." when none has.
    @IBAction func updateLinks(_ sender: Any?) {
        guard let f = file else { NSSound.beep(); return }
        let changed = Self.linkRows(f).filter { $0.status == .modified }
        NSLog("update links: %d changed", changed.count)
        guard !changed.isEmpty else {
            let a = NSAlert()
            a.messageText = String(localized: "No links to update.")
            a.informativeText = String(localized: "Every picture whose file is on this Mac matches its file.")
            Alerts.run(a, for: windowForSheet) { _ in }
            return
        }
        let bad = relinkPictures(changed.map { ($0.link, URL(fileURLWithPath: $0.link.path!)) },
                                 actionName: String(localized: "Update Links"))
        if !bad.isEmpty { Alerts.run(Self.unreadableLinks(bad), for: windowForSheet) { _ in } }
    }

    static func unreadableLinks(_ urls: [URL]) -> NSAlert {
        let a = NSAlert()
        a.messageText = String(localized: "Some pictures couldn't be read.")
        a.informativeText = urls.map(\.lastPathComponent).joined(separator: "\n")
            + "\n\n" + String(localized: "Those pictures keep the copy kept in the document.")
        return a
    }

    /// File › Edit Links…: the list of linked pictures ("Locate Missing Pictures").
    @IBAction func editLinks(_ sender: Any?) {
        guard let f = file, let window = windowForSheet else { NSSound.beep(); return }
        let rows = Self.linkRows(f)
        guard !rows.isEmpty else {
            let a = NSAlert()
            a.messageText = String(localized: "No links to edit.")
            a.informativeText = String(localized: "None of the document's pictures was placed from a file.")
            Alerts.run(a, for: window) { _ in }
            return
        }
        let model = EditLinksModel(rows: rows, folder: fileURL?.deletingLastPathComponent())
        var sheet: NSWindow?
        let view = EditLinksView(model: model) { [weak self] ok in
            if let sheet { window.endSheet(sheet) }
            guard ok, let self else { return }
            let bad = self.relinkPictures(model.changes, actionName: String(localized: "Edit Links"))
            if !bad.isEmpty { Alerts.run(Self.unreadableLinks(bad), for: window) { _ in } }
        }
        sheet = NSWindow(contentViewController: NSHostingController(rootView: view))
        sheet?.setContentSize(NSSize(width: 640, height: 340))
        sheet?.contentMinSize = NSSize(width: 520, height: 260)
        sheet?.styleMask.insert(.resizable)
        model.window = sheet
        window.beginSheet(sheet!)
    }
}

extension InpDocument {
    /// Before File › Print and Save as PDF (InPage's Locate Missing Pictures): when linked pictures are missing or
    /// their files have changed, the Edit Links list comes up with just those pictures. OK reads the located and
    /// changed files into their boxes and goes on (pictures not located print from the copies kept in the
    /// document); Cancel stops the print or export. With nothing to locate, `go` runs at once.
    /// Self-tests (headless runs) don't show the list: it is logged and answered with `-DebugLocateMissing`
    /// (`ok`, the default; `cancel`; or `folder=PATH`, Locate Folder… then OK).
    func locateMissingPictures(then go: @escaping () -> Void) {
        guard let f = file else { return go() }
        let rows = Self.linkRows(f).filter { $0.status != .upToDate }
        guard !rows.isEmpty else { return go() }
        let model = EditLinksModel(rows: rows, folder: fileURL?.deletingLastPathComponent())
        if Alerts.headless {
            let answer = UserDefaults.standard.string(forKey: "DebugLocateMissing") ?? "ok"
            NSLog("locate missing pictures: %@; answered %@",
                  rows.map { "\($0.fileName) \($0.status.title)" }.joined(separator: ", "), answer)
            if answer == "cancel" { return }
            if answer.hasPrefix("folder=") {
                NSLog("Locate Folder: %d found", model.locate(in: URL(fileURLWithPath: String(answer.dropFirst(7)))))
            }
            relinkPictures(model.changes, actionName: String(localized: "Locate Missing Pictures"))
            return go()
        }
        guard let window = windowForSheet else { return go() }
        var sheet: NSWindow?
        let view = EditLinksView(model: model, title: String(localized: "Locate Missing Pictures"),
                                 footnote: String(localized: "Pictures you don't locate are printed from the copies kept in the document.")) { [weak self] ok in
            if let sheet { window.endSheet(sheet) }
            guard ok, let self else { return }
            let bad = self.relinkPictures(model.changes, actionName: String(localized: "Locate Missing Pictures"))
            // The print panel or the Save panel comes up once this sheet (and any message) has gone.
            if !bad.isEmpty { Alerts.run(Self.unreadableLinks(bad), for: window) { _ in DispatchQueue.main.async { go() } } }
            else { DispatchQueue.main.async { go() } }
        }
        sheet = NSWindow(contentViewController: NSHostingController(rootView: view))
        sheet?.setContentSize(NSSize(width: 640, height: 340))
        sheet?.contentMinSize = NSSize(width: 520, height: 260)
        sheet?.styleMask.insert(.resizable)
        model.window = sheet
        window.beginSheet(sheet!)
    }
}

@MainActor final class EditLinksModel: ObservableObject {
    @Published var rows: [LinkRow]
    @Published var selection = Set<Int>()
    @Published var note = ""
    /// Where Locate starts: the document's folder.
    let folder: URL?
    weak var window: NSWindow?

    init(rows: [LinkRow], folder: URL?) {
        self.rows = rows
        self.folder = folder
        // InPage's list is "Locate Missing Pictures": the first missing one starts picked.
        if let first = rows.first(where: { $0.status == .missing }) ?? rows.first { selection = [first.id] }
    }

    /// The pictures to read again on OK: those given a new location, and those whose file changed.
    var changes: [(PictureLink, URL)] {
        rows.compactMap { r in
            if let u = r.newLocation { return (r.link, u) }
            if r.status == .modified, let p = r.link.path { return (r.link, URL(fileURLWithPath: p)) }
            return nil
        }
    }

    var picked: LinkRow? { rows.first { selection.contains($0.id) } }

    /// Locate File…: a picture file for the picked row.
    func locateFile() {
        guard let row = picked else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = PagesView.pictureTypes
        panel.message = String(localized: "Choose the file for “\(row.fileName)”.")
        panel.directoryURL = folder
        let finish: (NSApplication.ModalResponse) -> Void = { [weak self] r in
            guard r == .OK, let url = panel.url else { return }
            self?.setLocation(url, for: row.id)
        }
        if let window { panel.beginSheetModal(for: window, completionHandler: finish) } else { finish(panel.runModal()) }
    }

    func setLocation(_ url: URL, for id: Int) {
        guard let i = rows.firstIndex(where: { $0.id == id }) else { return }
        rows[i].newLocation = url
        note = ""
    }

    /// Locate Folder…: every missing picture whose file name is in the folder (any case) is found there.
    func locateFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.message = String(localized: "Choose a folder. Missing pictures with the same file names are found in it.")
        panel.directoryURL = folder
        let finish: (NSApplication.ModalResponse) -> Void = { [weak self] r in
            guard r == .OK, let url = panel.url else { return }
            self?.locate(in: url)
        }
        if let window { panel.beginSheetModal(for: window, completionHandler: finish) } else { finish(panel.runModal()) }
    }

    @discardableResult
    func locate(in folder: URL) -> Int {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        var byName: [String: String] = [:]
        for n in names { byName[n.lowercased()] = n }
        var found = 0
        for i in rows.indices where rows[i].status != .upToDate && rows[i].newLocation == nil {
            if let n = byName[rows[i].fileName.lowercased()] {
                rows[i].newLocation = folder.appendingPathComponent(n)
                found += 1
            }
        }
        note = found == 0 ? String(localized: "No missing picture was found in “\(folder.lastPathComponent)”.")
            : String(localized: "Found in “\(folder.lastPathComponent)”: \(found).")
        return found
    }

    /// Open: the picked picture's file in the program that opens it (InPage's Edit…), to change it there; Update
    /// Links then reads it again.
    func openFile() {
        guard let r = picked else { return }
        let url = r.newLocation ?? r.link.path.flatMap { $0.hasPrefix("/") ? URL(fileURLWithPath: $0) : nil }
        guard let url, FileManager.default.fileExists(atPath: url.path) else { NSSound.beep(); return }
        LinkOpener.open(url)
    }
}

struct EditLinksView: View {
    @ObservedObject var model: EditLinksModel
    var title = String(localized: "Edit Links")
    /// A line under the buttons (Locate Missing Pictures says what happens to pictures left as they are).
    var footnote = ""
    let done: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline)
            Table(model.rows, selection: $model.selection) {
                TableColumn("Picture") { r in Text(r.fileName).lineLimit(1).truncationMode(.middle) }
                    .width(min: 120, ideal: 180)
                TableColumn("Status") { r in
                    Text(r.newLocation == nil ? r.status.title : String(localized: "Located"))
                        .foregroundStyle(r.newLocation == nil && r.status != .upToDate ? .red : .primary)
                }
                .width(min: 80, ideal: 100)
                TableColumn("New Location") { r in
                    Text(r.newLocation?.path ?? "").lineLimit(1).truncationMode(.head).foregroundStyle(.secondary)
                }
                .width(min: 120, ideal: 260)
            }
            .frame(minHeight: 120)
            HStack(alignment: .firstTextBaseline) {
                Text("Source Directory:").foregroundStyle(.secondary)
                Text(model.picked?.sourceDirectory ?? "").lineLimit(1).truncationMode(.head).textSelection(.enabled)
            }
            if !model.note.isEmpty { Text(model.note).font(.callout).foregroundStyle(.secondary) }
            HStack {
                Button("Locate File…") { model.locateFile() }.disabled(model.picked == nil)
                Button("Locate Folder…") { model.locateFolder() }
                Button("Open") { model.openFile() }
                    .disabled(model.picked.map { $0.newLocation == nil && $0.status == .missing } ?? true)
                    .help("Opens the picture's file in the program that edits it; use Update Links afterwards.")
                Spacer()
                Button("Cancel") { done(false) }.keyboardShortcut(.cancelAction)
                Button("OK") { done(true) }.keyboardShortcut(.defaultAction)
            }
            if !footnote.isEmpty { Text(footnote).font(.caption).foregroundStyle(.secondary) }
        }
        .padding(20)
        .frame(minWidth: 520, minHeight: 260)
    }
}
