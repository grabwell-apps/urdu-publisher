import AppKit
import Composer
import InpFormat
import UniformTypeIdentifiers

/// File › Collect for Output…: a new folder holding a copy of the document and a file for each of its pictures,
/// with the copy's picture links pointing at those files, ready to hand to a print bureau. As in InPage, it saves a
/// copy: the window keeps the original document, its name and its unsaved changes. InPage copies the picture files
/// the links name; ours copies them when they are on this Mac and otherwise writes the picture kept inside the
/// document (Composer's OutputCollection).
extension InpDocument {
    @IBAction func collectForOutput(_ sender: Any?) {
        guard file != nil, let window = windowForSheet else { NSSound.beep(); return }
        let panel = NSSavePanel()
        panel.title = String(localized: "Collect for Output")
        panel.message = String(localized: "Name a new folder. A copy of the document and copies of its pictures are saved in it.")
        panel.prompt = String(localized: "Collect")
        panel.canCreateDirectories = true
        panel.nameFieldLabel = String(localized: "Folder:")
        panel.nameFieldStringValue = String(localized: "\(baseName) Folder")
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            self.collect(into: url)
        }
    }

    var baseName: String { (displayName as NSString).deletingPathExtension }

    /// What Collect for Output did, for the log and the closing notice.
    struct CollectResult { var copied = 0; var written = 0; var folder: URL; var document: URL }

    @discardableResult
    func collect(into folder: URL) -> CollectResult? {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        if fm.fileExists(atPath: folder.path, isDirectory: &isDir),
           !isDir.boolValue || !((try? fm.contentsOfDirectory(atPath: folder.path))?.isEmpty ?? true) {
            let alert = NSAlert()
            alert.messageText = String(localized: "“\(folder.lastPathComponent)” already exists.")
            alert.informativeText = String(localized: "Collect for Output needs a new or empty folder. Choose another name.")
            Alerts.run(alert, for: windowForSheet) { _ in }
            return nil
        }
        guard let f = file else { return nil }
        let ext = fileType == UTType.inpageTemplate.identifier ? "int" : fileType == UTType.inpageQPS.identifier ? "qps" : "inp"
        let document = folder.appendingPathComponent(baseName).appendingPathExtension(ext)
        let plan = OutputCollection.plan(f, folder: folder)
        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            for p in plan.files { try p.data.write(to: folder.appendingPathComponent(p.name)) }
            try Data(plan.copy.bytes()).write(to: document)
        } catch {
            Alerts.present(error, for: windowForSheet)
            return nil
        }
        let result = CollectResult(copied: plan.copied, written: plan.written, folder: folder, document: document)
        NSLog("collect: %@, %d pictures copied, %d written from the document; window keeps %@", folder.path,
              result.copied, result.written, fileURL?.path ?? displayName)
        let alert = NSAlert()
        alert.messageText = String(localized: "A copy of the document and its pictures are in “\(folder.lastPathComponent)”.")
        let pictures = result.copied + result.written
        var info: String
        if pictures == 0 {
            info = String(localized: "The document has no pictures.")
        } else if result.written == 0 {
            info = String(localized: "Picture files copied: \(pictures).")
        } else {
            info = String(localized: "Picture files: \(pictures). \(result.written) of them came from the copies kept in the document, because their original files aren't on this Mac.")
        }
        info += " " + String(localized: "This window still shows the original document.")
        alert.informativeText = info
        Alerts.run(alert, for: windowForSheet) { _ in }
        return result
    }
}
