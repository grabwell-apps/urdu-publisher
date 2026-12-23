import AppKit
import Composer
import InpFormat
import UniformTypeIdentifiers

/// File › Collect for Output…: a new folder holding the document and a file for each of its pictures, with the
/// pictures' links pointing at those files, ready to hand to a print bureau. InPage copies the picture files the
/// links name; ours copies them when they are on this Mac and otherwise writes the picture kept inside the
/// document.
extension InpDocument {
    @IBAction func collectForOutput(_ sender: Any?) {
        guard file != nil, let window = windowForSheet else { NSSound.beep(); return }
        let panel = NSSavePanel()
        panel.title = String(localized: "Collect for Output")
        panel.message = String(localized: "Name a new folder. The document and copies of its pictures are saved in it.")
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
        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            guard let f = file else { return nil }
            var result = CollectResult(folder: folder, document: folder.appendingPathComponent(baseName + ".inp"))
            var taken: [String: Data] = [:]            // file name → contents written under it
            var newPaths: [(PictureLink, String)] = []
            for link in f.main.pictureLinks {
                guard let (name, data, copied) = Self.pictureFile(for: link, in: f) else { continue }
                var fileName = name, n = 2
                while let existing = taken[fileName.lowercased()], existing != data {
                    let ext = (name as NSString).pathExtension
                    fileName = (name as NSString).deletingPathExtension + " \(n)" + (ext.isEmpty ? "" : "." + ext)
                    n += 1
                }
                let target = folder.appendingPathComponent(fileName)
                if taken[fileName.lowercased()] == nil {
                    try data.write(to: target)
                    taken[fileName.lowercased()] = data
                    if copied { result.copied += 1 } else { result.written += 1 }
                }
                newPaths.append((link, target.path))
            }
            if !newPaths.isEmpty {
                changeMain(actionName: String(localized: "Collect for Output"), quiet: true) { main, _ in
                    for (link, path) in newPaths { main.setPicturePath(group: link.group, object: link.object, to: path) }
                }
            }
            save(to: result.document, ofType: fileType ?? UTType.inpage.identifier, for: .saveAsOperation) { error in
                if let error { Alerts.present(error, for: self.windowForSheet); return }
                NSLog("collect: %@, %d pictures copied, %d written from the document", folder.path,
                      result.copied, result.written)
                let alert = NSAlert()
                alert.messageText = String(localized: "The document and its pictures are in “\(folder.lastPathComponent)”.")
                let pictures = result.copied + result.written
                if pictures == 0 {
                    alert.informativeText = String(localized: "The document has no pictures.")
                } else if result.written == 0 {
                    alert.informativeText = String(localized: "Picture files copied: \(pictures).")
                } else {
                    alert.informativeText = String(localized: "Picture files: \(pictures). \(result.written) of them came from the copies kept in the document, because their original files aren't on this Mac.")
                }
                Alerts.run(alert, for: self.windowForSheet) { _ in }
            }
            return result
        } catch {
            Alerts.present(error, for: windowForSheet)
            return nil
        }
    }

    /// The file to put in the folder for one picture: its original when the link names a file on this Mac,
    /// otherwise the picture kept in the document under the link's file name, with the extension of what it holds.
    static func pictureFile(for link: PictureLink, in f: InpFile) -> (name: String, data: Data, copied: Bool)? {
        let original = link.path.map { $0.split(whereSeparator: { $0 == "\\" || $0 == "/" }).last.map(String.init) ?? "" }
            .flatMap { $0.isEmpty ? nil : $0 }
        if let path = link.path, path.hasPrefix("/"), let data = FileManager.default.contents(atPath: path) {
            return ((path as NSString).lastPathComponent, data, true)
        }
        guard let bytes = f.pictureData(named: link.name), !bytes.isEmpty else { return nil }
        var data = bytes, ext: String?
        if bytes.starts(with: [0xFF, 0xD8]) { ext = "jpg" }
        else if bytes.starts(with: [0x01, 0x00, 0x09, 0x00]) || bytes.starts(with: [0xD7, 0xCD, 0xC6, 0x9A]) { ext = "wmf" }
        else if let bmp = DIB.bmpFile(bytes) { data = bmp; ext = "bmp" }
        else if bytes.starts(with: [0x89, 0x50, 0x4E, 0x47]) { ext = "png" }
        let stem = original.map { ($0 as NSString).deletingPathExtension }
            ?? String(link.name.drop { $0 == "*" })
        let name: String
        if let ext {
            let kept = original.map { ($0 as NSString).pathExtension.lowercased() }
            name = kept == ext || (ext == "jpg" && kept == "jpeg") ? original! : stem + "." + ext
        } else {
            name = original ?? stem
        }
        return (name, Data(data), false)
    }
}
