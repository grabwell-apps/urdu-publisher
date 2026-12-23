import AppKit

/// Settings › Command Log (InPage: Application Preferences › Log File, Generate and Path). When on, every menu
/// command used, from the menu or by its key, adds a line to a text file: the time, the Mac user, the front document
/// and the command's menu path. Meant for shared Macs, as InPage's is for shared and server use.
@MainActor enum CommandLog {
    private static var d: UserDefaults { .standard }
    private static var observer: NSObjectProtocol?

    static var isOn: Bool {
        get { d.bool(forKey: "CommandLog") }
        set { d.set(newValue, forKey: "CommandLog"); start() }
    }

    static var defaultFile: URL {
        FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Logs").appendingPathComponent(AppInfo.name)
            .appendingPathComponent("Commands.log")
    }

    static var file: URL {
        get { d.string(forKey: "CommandLogFile").flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) } ?? defaultFile }
        set { d.set(newValue.path, forKey: "CommandLogFile") }
    }

    /// Starts or stops listening, as the setting says. Called at launch and when the setting changes.
    static func start() {
        if let observer { NotificationCenter.default.removeObserver(observer); self.observer = nil }
        guard isOn else { return }
        observer = NotificationCenter.default.addObserver(forName: NSMenu.didSendActionNotification, object: nil,
                                                          queue: .main) { note in
            let item = note.userInfo?["MenuItem"] as? NSMenuItem
            MainActor.assumeIsolated { if let item { record(item) } }
        }
    }

    static func path(of item: NSMenuItem) -> String {
        var parts = [item.title]
        var menu = item.menu
        while let m = menu, let parent = m.supermenu {
            if let owner = parent.items.first(where: { $0.submenu === m }) { parts.insert(owner.title, at: 0) }
            menu = parent
        }
        return parts.joined(separator: " › ")
    }

    static let stamp: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f
    }()

    static func record(_ item: NSMenuItem) {
        let dc = NSDocumentController.shared
        let front = dc.currentDocument ?? (NSApp.mainWindow?.windowController?.document as? NSDocument)
            ?? (dc.documents.count == 1 ? dc.documents.first : nil)
        let doc = front?.displayName ?? "-"
        let line = [stamp.string(from: Date()), NSUserName(), doc, path(of: item)].joined(separator: "\t") + "\n"
        append(line)
    }

    static func append(_ line: String) {
        let url = file
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if !FileManager.default.fileExists(atPath: url.path) {
                try Data("time\tuser\tdocument\tcommand\n".utf8).write(to: url)
            }
            let h = try FileHandle(forWritingTo: url)
            defer { try? h.close() }
            try h.seekToEnd()
            try h.write(contentsOf: Data(line.utf8))
        } catch {
            NSLog("command log: %@", error.localizedDescription)
        }
    }
}
