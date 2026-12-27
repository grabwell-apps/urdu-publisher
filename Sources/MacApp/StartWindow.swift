import AppKit
import InpFormat
import SwiftUI

/// The start window: what the app shows when no document is open, at launch and after the last document
/// closes, as InPage shows its start screen with File, Preferences and Help. It offers New, Open, the recent
/// documents and the preferences that new documents inherit.
@MainActor enum StartWindow {
    private(set) static var window: NSWindow?

    static func show() {
        if let window {
            refresh()
            window.makeKeyAndOrderFront(nil)
            return
        }
        let w = NSWindow(contentViewController: NSHostingController(rootView: StartView()))
        w.title = AppInfo.name
        w.styleMask = [.titled, .closable, .miniaturizable]
        w.isReleasedWhenClosed = false
        if !Alerts.headless { w.setFrameAutosaveName("StartWindow") }   // a check saves no window place
        if !w.setFrameUsingName("StartWindow") { w.center() }
        window = w
        w.makeKeyAndOrderFront(nil)
    }

    static func hide() { window?.orderOut(nil) }

    /// The recent documents may have changed since the window was made.
    static func refresh() {
        window?.contentViewController = NSHostingController(rootView: StartView())
    }

    /// Shown again once no document is left open (a closing document calls this). Waits a moment, so a document
    /// that replaces another (Revert, a New Document dialog in progress) or the app quitting doesn't flash it.
    static func showIfNoDocuments() {
        DispatchQueue.main.async {
            guard NSDocumentController.shared.documents.isEmpty, NewDocumentFlow.panel == nil,
                  !TypographyDefaultsWindow.isOpen else { return }
            show()
        }
    }
}

struct StartView: View {
    /// Recent documents that still exist (a moved or deleted file would only fail to open).
    let recent = NSDocumentController.shared.recentDocumentURLs.filter { FileManager.default.fileExists(atPath: $0.path) }

    var body: some View {
        HStack(alignment: .top, spacing: 24) {
            VStack(spacing: 10) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 96, height: 96)
                Text(AppInfo.name).font(.title2.weight(.semibold))
                if let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
                    Text("Version \(v)").font(.footnote).foregroundStyle(.secondary)
                }
                Spacer().frame(height: 6)
                Button { NewDocumentFlow.start() } label: { Label("New Document…", systemImage: "doc.badge.plus").frame(maxWidth: .infinity) }
                Button { NSDocumentController.shared.openDocument(nil) } label: { Label("Open…", systemImage: "folder").frame(maxWidth: .infinity) }
                Spacer().frame(height: 6)
                Text("Preferences for new documents").font(.footnote).foregroundStyle(.secondary)
                Button { DocumentDefaultsWindow.show() } label: { Text("Document Preferences…").frame(maxWidth: .infinity) }
                Button { TypographyDefaultsWindow.show() } label: { Text("Typographic Preferences…").frame(maxWidth: .infinity) }
            }
            .controlSize(.large)
            .frame(width: 220)
            VStack(alignment: .leading, spacing: 6) {
                Text("Recent Documents").font(.headline)
                if recent.isEmpty {
                    Text("Documents you open appear here.").foregroundStyle(.secondary).font(.callout)
                    Spacer()
                } else {
                    List(recent, id: \.self) { url in
                        Button { open(url) } label: {
                            HStack {
                                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 20, height: 20)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(url.deletingPathExtension().lastPathComponent).lineLimit(1)
                                    Text(url.deletingLastPathComponent().path(percentEncoded: false))
                                        .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(url.path(percentEncoded: false))
                    }
                    .listStyle(.bordered)
                }
            }
            .frame(width: 300)
        }
        .padding(24)
        .frame(height: 340)
    }

    private func open(_ url: URL) {
        NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { _, _, error in
            if let error { Alerts.present(error) }
        }
    }
}

/// Typographic Preferences with no document open (InPage's start-screen Preferences menu): the values new
/// documents take. OK keeps them; nothing else changes.
@MainActor enum TypographyDefaultsWindow {
    private static var window: NSWindow?
    static var isOpen: Bool { window?.isVisible == true }

    static func show() {
        if let window, window.isVisible { window.makeKeyAndOrderFront(nil); return }
        let w = NSWindow(contentViewController: NSHostingController(rootView: TypographyDialog(
            start: Typography.saved ?? .defaults, forNewDocuments: true) { t in
                if let t { Typography.saved = t }
                TypographyDefaultsWindow.close()
            }))
        w.title = String(localized: "Typographic Preferences")
        w.styleMask = [.titled]
        w.center()
        window = w
        w.makeKeyAndOrderFront(nil)
    }

    static func close() {
        window?.close(); window = nil
        StartWindow.showIfNoDocuments()
    }
}
