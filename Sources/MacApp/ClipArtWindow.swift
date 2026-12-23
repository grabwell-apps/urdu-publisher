import AppKit
import Composer
import SwiftUI

/// Insert › Clip Art…: our own Islamic clip art. Pick a design and a colour; Place puts it into the picked
/// picture box, or else it is placed with a click as Place… does. The designs are metafiles (vector pictures).
@MainActor final class ClipArtModel: ObservableObject {
    @Published var category: ClipArt.Category = .stars
    @Published var selected: String?
    @Published var colour = 0
    weak var target: PagesView?

    var items: [ClipArt.Item] { ClipArt.items.filter { $0.category == category } }

    /// Writes the design as a .wmf file and hands it to the page view (no link is kept).
    func place(_ id: String? = nil) {
        guard let item = ClipArt.items.first(where: { $0.id == (id ?? selected) }), let target else { NSSound.beep(); return }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Clip Art", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(item.id + ".wmf")
        do {
            try Data(ClipArt.placeableMetafile(item, rgb: ClipArt.colours[colour].rgb)).write(to: url)
        } catch { NSSound.beep(); return }
        target.takeScannedPicture(url, actionName: String(localized: "Clip Art"))
        target.window?.makeKeyAndOrderFront(nil)
    }
}

struct ClipArtView: View {
    @ObservedObject var model: ClipArtModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("", selection: $model.category) {
                ForEach(ClipArt.Category.allCases, id: \.self) { Text(LocalizedStringKey($0.rawValue)).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden()
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 12)], spacing: 12) {
                    ForEach(model.items) { item in
                        VStack(spacing: 4) {
                            Canvas { ctx, size in
                                ctx.withCGContext { cg in
                                    let c = ClipArt.colours[model.colour].rgb
                                    ClipArt.draw(item, in: cg, rect: CGRect(origin: .zero, size: size).insetBy(dx: 8, dy: 8),
                                                 colour: CGColor(red: Double(c.0) / 255, green: Double(c.1) / 255, blue: Double(c.2) / 255, alpha: 1))
                                }
                            }
                            .frame(height: 96)
                            .background(RoundedRectangle(cornerRadius: 6).fill(Color.white))
                            .overlay(RoundedRectangle(cornerRadius: 6)
                                .stroke(model.selected == item.id ? Color.accentColor : Color.secondary.opacity(0.3),
                                        lineWidth: model.selected == item.id ? 2.5 : 1))
                            Text(LocalizedStringKey(item.name)).font(.caption).lineLimit(1)
                        }
                        .contentShape(Rectangle())
                        .onTapGesture(count: 2) { model.selected = item.id; model.place(item.id) }
                        .onTapGesture { model.selected = item.id }
                    }
                }
                .padding(4)
            }
            HStack {
                Picker("Colour", selection: $model.colour) {
                    ForEach(ClipArt.colours.indices, id: \.self) { Text(LocalizedStringKey(ClipArt.colours[$0].name)).tag($0) }
                }
                .fixedSize()
                Spacer()
                Text("Double-click, or Place, then click on a page.").font(.callout).foregroundStyle(.secondary)
                Button("Place") { model.place() }.keyboardShortcut(.defaultAction).disabled(model.selected == nil)
            }
        }
        .padding(14)
        .frame(minWidth: 460, minHeight: 360)
    }
}

final class ClipArtWindowController: NSWindowController {
    static var shared: ClipArtWindowController?
    let model = ClipArtModel()

    init() {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 620, height: 460),
                         styleMask: [.titled, .closable, .resizable, .miniaturizable, .utilityWindow], backing: .buffered, defer: true)
        w.title = String(localized: "Clip Art")
        w.contentMinSize = NSSize(width: 460, height: 360)
        w.isReleasedWhenClosed = false
        super.init(window: w)
        w.contentViewController = NSHostingController(rootView: ClipArtView(model: model))
        w.setContentSize(NSSize(width: 620, height: 460))
        w.center()
    }

    required init?(coder: NSCoder) { nil }
}

extension PagesView {
    /// Insert › Clip Art…: the clip art window, placing into this document.
    @objc func showClipArt(_ sender: Any?) {
        guard document?.canEditText == true else { NSSound.beep(); return }
        let w = ClipArtWindowController.shared ?? ClipArtWindowController()
        ClipArtWindowController.shared = w
        w.model.target = self
        w.showWindow(nil)
    }
}
