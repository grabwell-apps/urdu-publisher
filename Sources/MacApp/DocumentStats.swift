import AppKit
import InpFormat
import UniformTypeIdentifiers

/// The Statistics page's history: when the document was last printed, who saved it last, how many times it was
/// saved and for how long it was open. InPage's file has no place for these (the bytes after the Summary fields are
/// zero in every sample), so they are kept beside the file, in an extended attribute InPage never sees.
struct DocumentStats: Codable, Equatable {
    var printed: Date?
    var lastSavedBy: String?
    var revision = 0
    var editingSeconds: Double = 0

    static var attributeName: String { (Bundle.main.bundleIdentifier ?? "UrduPublisher") + ".stats" }

    static func read(_ url: URL) -> DocumentStats {
        let name = attributeName
        let size = getxattr(url.path, name, nil, 0, 0, 0)
        guard size > 0 else { return DocumentStats() }
        var data = Data(count: size)
        let got = data.withUnsafeMutableBytes { getxattr(url.path, name, $0.baseAddress, size, 0, 0) }
        guard got == size, let s = try? JSONDecoder().decode(DocumentStats.self, from: data) else { return DocumentStats() }
        return s
    }

    func write(_ url: URL) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        _ = data.withUnsafeBytes { setxattr(url.path, Self.attributeName, $0.baseAddress, data.count, 0, 0) }
    }
}

extension InpDocument {
    private static let dateFormat: DateFormatter = {
        let f = DateFormatter(); f.dateStyle = .long; f.timeStyle = .short; return f
    }()

    /// General: what kind of file, where, how big, and its dates.
    var generalFacts: [(String, String)] {
        let type = fileType == UTType.inpageTemplate.identifier ? String(localized: "InPage Template")
            : fileType == UTType.inpageQPS.identifier ? String(localized: "InPage Document (.qps)") : String(localized: "InPage Document")
        guard let url = fileURL,
              let v = try? url.resourceValues(forKeys: [.fileSizeKey, .creationDateKey, .contentModificationDateKey,
                                                        .contentAccessDateKey]) else {
            return [(String(localized: "Type:"), type), (String(localized: "Location:"), String(localized: "Not saved yet"))]
        }
        func date(_ d: Date?) -> String { d.map { Self.dateFormat.string(from: $0) } ?? "—" }
        let size = v.fileSize.map { ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file)
            + " (" + String(localized: "\($0) bytes") + ")" } ?? "—"
        return [(String(localized: "Type:"), type),
                (String(localized: "Location:"), url.deletingLastPathComponent().path),
                (String(localized: "Size:"), size),
                (String(localized: "Created:"), date(v.creationDate)),
                (String(localized: "Modified:"), date(v.contentModificationDate)),
                (String(localized: "Accessed:"), date(v.contentAccessDate))]
    }

    /// Statistics: history kept beside the file, and counts from the document.
    var statisticsFacts: [(String, String)] {
        let s = stats
        let total = Int(s.editingSeconds + Date().timeIntervalSince(statsSince))
        let time = String(format: "%d:%02d", total / 3600, (total / 60) % 60)
        let units = file?.main.textUnits ?? []
        return [(String(localized: "Printed:"), s.printed.map { Self.dateFormat.string(from: $0) } ?? String(localized: "Never")),
                (String(localized: "Last Saved By:"), s.lastSavedBy ?? "—"),
                (String(localized: "Revision No:"), "\(s.revision)"),
                (String(localized: "Total Editing Time:"), String(localized: "\(time) (hours:minutes)")),
                (String(localized: "Pages:"), "\(file?.main.pageCount ?? 0)"),
                (String(localized: "Paragraphs:"), "\(units.filter { $0 == 0x0D }.count)")]
    }

    /// After a save to `url`: one more revision, saved by this user, and the time open since the last save.
    func recordSave(to url: URL) {
        stats.revision += 1
        stats.lastSavedBy = NSFullUserName()
        stats.editingSeconds += Date().timeIntervalSince(statsSince)
        statsSince = Date()
        stats.write(url)
    }

    /// After printing or exporting to PDF.
    func recordPrinted() {
        stats.printed = Date()
        if let fileURL, FileManager.default.fileExists(atPath: fileURL.path) { stats.write(fileURL) }
    }
}
