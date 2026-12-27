import Foundation
import InpFormat

/// The saving rules shared by File › Save and auto save (InPage 4.1's, as the feature map describes them: PARITY
/// A-15, A-16, T-01, M-01). No UI here: the app keeps the settings and shows the messages.
public enum SavingRules {
    /// Application Preferences › Maintain N previous versions: 0–20, 1 at first.
    public static let backupRange = 0...20
    public static let defaultBackups = 1
    /// Auto save every N minutes: 1–60, 10 at first (auto save itself starts off).
    public static let autoSaveMinutesRange = 1...60
    public static let defaultAutoSaveMinutes = 10

    /// The number of versions kept, from a stored setting (nil when never set). Values kept by earlier versions of
    /// the app, which allowed up to 99, come down to 20.
    public static func backups(stored: Int?) -> Int {
        guard let s = stored else { return defaultBackups }
        return min(max(s, backupRange.lowerBound), backupRange.upperBound)
    }

    /// The auto-save interval, from a stored setting (nil or 0 when never set). Earlier versions allowed up to 120.
    public static func autoSaveMinutes(stored: Int?) -> Int {
        guard let s = stored, s != 0 else { return defaultAutoSaveMinutes }
        return min(max(s, autoSaveMinutesRange.lowerBound), autoSaveMinutesRange.upperBound)
    }
}

/// Backup versions: before a save replaces a file, the file is copied to <name>.B01 … <name>.Bnn: the first number
/// with no file, or, when all are taken, the one changed longest ago. The copies go into the backup folder when one
/// is set (InPage's AutoSave Path), otherwise beside the document.
public enum BackupFiles {
    /// A backup that couldn't be written: the save must not go ahead.
    public struct Failure: LocalizedError {
        public let backup: URL
        public let underlying: Error
        public var errorDescription: String? {
            "Unable to save backup file \(backup.lastPathComponent). \(underlying.localizedDescription)"
        }
    }

    /// <folder>/<document name without extension>.Bnn.
    public static func url(for file: URL, number: Int, folder: URL?) -> URL {
        let dir = folder ?? file.deletingLastPathComponent()
        let stem = file.deletingPathExtension().lastPathComponent
        return dir.appendingPathComponent(stem).appendingPathExtension(String(format: "B%02d", number))
    }

    /// Where the next backup of `file` goes when `count` versions are kept (nil when none are).
    public static func nextSlot(for file: URL, keeping count: Int, folder: URL?) -> URL? {
        guard count > 0 else { return nil }
        let fm = FileManager.default
        var oldest: (URL, Date)?
        for k in 1...count {
            let b = url(for: file, number: k, folder: folder)
            guard let attrs = try? fm.attributesOfItem(atPath: b.path) else { return b }
            let date = attrs[.modificationDate] as? Date ?? .distantPast
            if oldest == nil || date < oldest!.1 { oldest = (b, date) }
        }
        return oldest?.0
    }

    /// Copies the file about to be replaced into its next slot and returns the slot; nil when nothing needed
    /// keeping (no versions kept, or no file there yet). Throws `Failure` when the copy can't be made.
    @discardableResult
    public static func keep(_ file: URL, keeping count: Int, folder: URL?) throws -> URL? {
        let fm = FileManager.default
        guard fm.fileExists(atPath: file.path), let slot = nextSlot(for: file, keeping: count, folder: folder) else {
            return nil
        }
        do {
            if let folder { try fm.createDirectory(at: folder, withIntermediateDirectories: true) }
            if fm.fileExists(atPath: slot.path) { try fm.removeItem(at: slot) }
            try fm.copyItem(at: file, to: slot)
        } catch {
            throw Failure(backup: slot, underlying: error)
        }
        // The copy keeps the original's date; the slot's date must say when it became a backup.
        try? fm.setAttributes([.modificationDate: Date()], ofItemAtPath: slot.path)
        return slot
    }
}

/// Auto save: which open documents a run saves, and that runs never overlap.
public enum AutoSavePlan {
    /// What the app knows about one open document when the timer fires.
    public struct Document {
        public var edited: Bool
        /// Saved under a name before (an untitled document has none).
        public var hasFile: Bool
        public var readOnly: Bool
        /// Its next Save asks a question first (an InPage 1 or 2 file being replaced).
        public var asksFirst: Bool
        public init(edited: Bool, hasFile: Bool, readOnly: Bool = false, asksFirst: Bool = false) {
            self.edited = edited; self.hasFile = hasFile; self.readOnly = readOnly; self.asksFirst = asksFirst
        }
    }

    public enum Decision: Equatable { case save, unchanged, untitled, readOnly, asksFirst }

    /// A document is saved in place, as File › Save does, when it has unsaved changes. Untitled documents, read-only
    /// files and files whose Save asks first are left alone: a timer never brings up a panel or a question.
    public static func decide(_ d: Document) -> Decision {
        if !d.edited { return .unchanged }
        if !d.hasFile { return .untitled }
        if d.readOnly { return .readOnly }
        if d.asksFirst { return .asksFirst }
        return .save
    }

    /// One run at a time: a tick that comes while the last run's saves are still going is skipped.
    public struct Gate {
        public private(set) var running = false
        public init() {}
        /// True when a run may start (and it now counts as running).
        public mutating func begin() -> Bool {
            if running { return false }
            running = true
            return true
        }
        public mutating func end() { running = false }
    }
}

/// The state of a linked picture's file, for Edit Links and the check before printing and Save as PDF.
public enum PictureLinkState: Equatable {
    /// The file is where the link says and holds the same picture.
    case upToDate
    /// The file is there but has changed since it was placed.
    case modified
    /// No file at that place on this Mac (pictures placed on Windows always start here).
    case missing
    /// The file is there but isn't a picture the app can read any more.
    case unreadable
}

public enum PictureLinkCheck {
    /// The links that name a file (pasted pictures have none, and nothing to check).
    public static func linkedPictures(_ f: InpFile) -> [PictureLink] {
        f.main.pictureLinks.filter { $0.path?.isEmpty == false }
    }

    public static func state(_ link: PictureLink, in f: InpFile) -> PictureLinkState {
        guard let path = link.path, path.hasPrefix("/"), let data = FileManager.default.contents(atPath: path) else {
            return .missing
        }
        let stored = f.pictureData(named: link.name)
        // The very bytes kept in the document, or their .bmp file form (as Collect for Output writes a bare
        // bitmap), are the same picture.
        if let stored, data.elementsEqual(stored) || DIB.bmpFile(stored).map({ data.elementsEqual($0) }) == true {
            return .upToDate
        }
        guard let p = PictureFiles.prepare(data) else { return .unreadable }
        return p.bytes == stored ? .upToDate : .modified
    }

    /// Before Print and Save as PDF: the linked pictures whose files are missing or changed (InPage's Locate
    /// Missing Pictures lists these). Empty means printing goes straight on.
    public static func needingAttention(_ f: InpFile) -> [PictureLink] {
        linkedPictures(f).filter { state($0, in: f) != .upToDate }
    }
}

/// File › Collect for Output: the picture files to write into the folder and the collected copy of the document,
/// whose links point at them. The open document itself is left as it was (InPage saves a copy; its window keeps
/// the original file and name).
public enum OutputCollection {
    public struct PictureFile: Equatable {
        public var name: String
        public var data: Data
        /// Copied from the file the link names (false: written from the picture kept in the document).
        public var copied: Bool
    }

    public struct Plan {
        public var files: [PictureFile]
        public var copy: InpFile
        public var copied: Int { files.filter(\.copied).count }
        public var written: Int { files.filter { !$0.copied }.count }
    }

    /// Each linked or pasted picture gets a file in `folder`: its original when the link names a file on this Mac,
    /// otherwise the picture kept in the document under the link's file name, with the extension of what it holds.
    /// The same name holding different pictures becomes "name 2", "name 3"…
    public static func plan(_ f: InpFile, folder: URL) -> Plan {
        var copy = f
        var files: [PictureFile] = []
        var taken: [String: Data] = [:]            // file name (lower case) → contents written under it
        for link in f.main.pictureLinks {
            guard let picture = pictureFile(for: link, in: f) else { continue }
            var fileName = picture.name, n = 2
            while let existing = taken[fileName.lowercased()], existing != picture.data {
                let ext = (picture.name as NSString).pathExtension
                fileName = (picture.name as NSString).deletingPathExtension + " \(n)" + (ext.isEmpty ? "" : "." + ext)
                n += 1
            }
            if taken[fileName.lowercased()] == nil {
                taken[fileName.lowercased()] = picture.data
                files.append(PictureFile(name: fileName, data: picture.data, copied: picture.copied))
            }
            copy.main.setPicturePath(group: link.group, object: link.object,
                                     to: folder.appendingPathComponent(fileName).path)
        }
        return Plan(files: files, copy: copy)
    }

    /// The file to put in the folder for one picture.
    public static func pictureFile(for link: PictureLink, in f: InpFile) -> PictureFile? {
        let original = link.path.map { $0.split(whereSeparator: { $0 == "\\" || $0 == "/" }).last.map(String.init) ?? "" }
            .flatMap { $0.isEmpty ? nil : $0 }
        if let path = link.path, path.hasPrefix("/"), let data = FileManager.default.contents(atPath: path) {
            return PictureFile(name: (path as NSString).lastPathComponent, data: data, copied: true)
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
        return PictureFile(name: name, data: Data(data), copied: false)
    }
}
