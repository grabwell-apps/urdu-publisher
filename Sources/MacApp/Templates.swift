import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// The templates File › New offers: InPage looks in a Templates folder inside its install folder; ours is in the
/// app's folder in Application Support (or the folder set with `-TemplatesFolder` for checks).
enum TemplateLibrary {
    struct Template: Identifiable, Hashable {
        let url: URL
        var name: String { url.deletingPathExtension().lastPathComponent }
        var id: URL { url }
    }

    /// One tab of the chooser: the templates directly in the folder ("General"), or those in one folder inside
    /// it (and the folders inside that).
    struct Group: Identifiable {
        let name: String
        let templates: [Template]
        var id: String { name }
    }

    static func folder(create: Bool = false) -> URL {
        let url: URL
        if let path = UserDefaults.standard.string(forKey: "TemplatesFolder") {
            url = URL(fileURLWithPath: path, isDirectory: true)
        } else {
            let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            url = support.appendingPathComponent(AppInfo.name, isDirectory: true)
                .appendingPathComponent("Templates", isDirectory: true)
        }
        if create { try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
        return url
    }

    static func isTemplate(_ url: URL) -> Bool { url.pathExtension.lowercased() == "int" }

    /// The chooser's tabs: "General" first when the folder itself holds templates, then each folder inside it
    /// that holds any, by name. Empty when there are no templates (File › New then goes straight to the New
    /// Document dialog, as InPage does).
    static func groups() -> [Group] {
        let fm = FileManager.default, root = folder()
        guard let items = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey],
                                                      options: [.skipsHiddenFiles]) else { return [] }
        func sorted(_ t: [Template]) -> [Template] { t.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending } }
        var out: [Group] = []
        let top = items.filter(isTemplate).map(Template.init)
        if !top.isEmpty { out.append(Group(name: String(localized: "General"), templates: sorted(top))) }
        let folders = items.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        for f in folders {
            var found: [Template] = []
            if let e = fm.enumerator(at: f, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
                for case let u as URL in e where isTemplate(u) { found.append(Template(url: u)) }
            }
            if !found.isEmpty { out.append(Group(name: f.lastPathComponent, templates: sorted(found))) }
        }
        return out
    }
}

/// File › New with templates present: a tab per group, each listing Blank and the group's templates. Blank goes
/// on to the New Document dialog; a template opens as an untitled copy.
struct TemplateChooser: View {
    let groups: [TemplateLibrary.Group]
    /// nil = Cancel; .some(nil) = Blank; .some(url) = that template.
    let done: (URL??) -> Void
    @State private var tab: String
    @State private var picked: URL?
    @State private var blank = true

    init(groups: [TemplateLibrary.Group], done: @escaping (URL??) -> Void) {
        self.groups = groups; self.done = done
        _tab = State(initialValue: groups.first?.name ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("New Document").font(.headline)
            TabView(selection: $tab) {
                ForEach(groups) { g in
                    list(g).tabItem { Text(g.name) }.tag(g.name)
                }
            }
            .frame(width: 460, height: 300)
            HStack {
                Button("Show Templates Folder") {
                    NSWorkspace.shared.activateFileViewerSelecting([TemplateLibrary.folder(create: true)])
                }
                Spacer()
                Button("Cancel") { done(nil) }.keyboardShortcut(.cancelAction)
                Button("OK") { done(.some(blank ? nil : picked)) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!blank && picked == nil)
            }
        }
        .padding(20)
        .onChange(of: tab) { _, _ in blank = true; picked = nil }
    }

    private func list(_ g: TemplateLibrary.Group) -> some View {
        List {
            row(icon: "doc", name: String(localized: "Blank"), selected: blank) {
                blank = true; picked = nil
            } open: { done(.some(nil)) }
            ForEach(g.templates) { t in
                row(icon: "doc.richtext", name: t.name, selected: !blank && picked == t.url) {
                    blank = false; picked = t.url
                } open: { done(.some(t.url)) }
                .help(t.url.path(percentEncoded: false))
            }
        }
        .listStyle(.bordered)
        .padding(8)
    }

    private func row(icon: String, name: String, selected: Bool, select: @escaping () -> Void,
                     open: @escaping () -> Void) -> some View {
        HStack {
            Image(systemName: icon).foregroundStyle(.secondary).frame(width: 20)
            Text(name).lineLimit(1)
            Spacer()
        }
        .padding(.vertical, 3).padding(.horizontal, 6)
        .background(selected ? Color.accentColor.opacity(0.25) : .clear, in: RoundedRectangle(cornerRadius: 5))
        .contentShape(Rectangle())
        .onTapGesture(count: 2, perform: open)
        .onTapGesture(perform: select)
    }
}
