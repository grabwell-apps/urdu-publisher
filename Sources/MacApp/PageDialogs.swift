import AppKit
import InpFormat
import SwiftUI

/// Where Insert › Page puts the new pages, relative to the page (or spread) shown.
enum PagePlacement: Int { case after, middle, before }

extension PageRules.Problem {
    var message: String {
        switch self {
        case .range(let lo, let hi): return String(localized: "Enter a number from \(lo) to \(hi).")
        case .allPages: return String(localized: "At least one page must remain.")
        case .pairs: return String(localized: "Pages of a double-sided document go in pairs: use an even number.")
        case .tooMany(let max): return String(localized: "A document can have at most \(max) pages.")
        }
    }
}

/// Insert › Page: number of pages (1, or 2 when double sided), After / Middle / Before the page shown. Middle
/// (between the two pages of a spread) is only offered for double-sided documents (InPage greys it out
/// otherwise; ours leaves it out).
struct InsertPagesDialog: View {
    let pages: Int
    let doubleSided: Bool
    let done: ((Int, PagePlacement)?) -> Void
    @State private var count: Int
    @State private var placement = PagePlacement.after

    init(pages: Int, doubleSided: Bool, done: @escaping ((Int, PagePlacement)?) -> Void) {
        self.pages = pages; self.doubleSided = doubleSided; self.done = done
        _count = State(initialValue: doubleSided ? 2 : 1)
    }

    var problem: PageRules.Problem? { PageRules.insertProblem(count: count, pages: pages, doubleSided: doubleSided) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Insert Pages").font(.headline)
            Form {
                HStack {
                    TextField("Number of pages", value: $count, format: .number).frame(width: 160)
                    Stepper("", value: $count, in: 1...max(1, PageRules.maxPages - pages), step: doubleSided ? 2 : 1)
                        .labelsHidden()
                }
                Picker("Place", selection: $placement) {
                    Text("After the page shown").tag(PagePlacement.after)
                    if doubleSided { Text("Between the pages of the spread").tag(PagePlacement.middle) }
                    Text("Before the page shown").tag(PagePlacement.before)
                }
                .pickerStyle(.radioGroup)
            }
            Text(problem?.message ?? " ").font(.callout).foregroundStyle(.red)
            HStack {
                Spacer()
                Button("Cancel") { done(nil) }.keyboardShortcut(.cancelAction)
                Button("Insert") { done((count, placement)) }.keyboardShortcut(.defaultAction).disabled(problem != nil)
            }
        }
        .padding(20)
        .frame(width: 420)
    }
}

/// Edit › Delete Page: From / To (page numbers as shown), then a confirmation. Cancel in the confirmation goes
/// back to the dialog, as in InPage.
struct DeletePagesDialog: View {
    let firstNumber: Int
    let pages: Int
    let doubleSided: Bool
    let done: (ClosedRange<Int>?) -> Void
    @State private var from: Int
    @State private var to: Int
    @State private var confirming = false

    init(current: Int, firstNumber: Int, pages: Int, doubleSided: Bool, done: @escaping (ClosedRange<Int>?) -> Void) {
        self.firstNumber = firstNumber; self.pages = pages; self.doubleSided = doubleSided; self.done = done
        let f = firstNumber + current
        _from = State(initialValue: f)
        _to = State(initialValue: doubleSided && current + 1 < pages ? f + 1 : f)
    }

    var problem: PageRules.Problem? {
        PageRules.deleteProblem(from: from, to: to, firstNumber: firstNumber, pages: pages, doubleSided: doubleSided)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Delete Pages").font(.headline)
            Form {
                field("From page", $from)
                field("To page", $to)
            }
            Text(problem?.message ?? " ").font(.callout).foregroundStyle(.red)
            HStack {
                Spacer()
                Button("Cancel") { done(nil) }.keyboardShortcut(.cancelAction)
                Button("Delete…") { confirming = true }.keyboardShortcut(.defaultAction).disabled(problem != nil)
            }
        }
        .padding(20)
        .frame(width: 360)
        .alert(from == to ? "Delete page \(from)?" : "Delete pages \(from) to \(to)?", isPresented: $confirming) {
            Button("Delete", role: .destructive) { done(from...to) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Text on these pages flows on to the pages that remain; pictures and other objects on them are removed.")
        }
    }

    private func field(_ title: LocalizedStringKey, _ value: Binding<Int>) -> some View {
        HStack {
            TextField(title, value: value, format: .number).frame(width: 160)
            Stepper("", value: value, in: firstNumber...(firstNumber + pages - 1)).labelsHidden()
        }
    }
}

/// Format › Master Page Objects…: a range of pages, and whether the master's objects on them are hidden, shown
/// again, or restored to exactly what the master has.
struct MasterObjectsDialog: View {
    let firstNumber: Int
    let pages: Int
    let done: ((ClosedRange<Int>, MasterObjectAction)?) -> Void
    @State private var from: Int
    @State private var to: Int
    @State private var action = MasterObjectAction.hide

    init(current: Int, firstNumber: Int, pages: Int, done: @escaping ((ClosedRange<Int>, MasterObjectAction)?) -> Void) {
        self.firstNumber = firstNumber; self.pages = pages; self.done = done
        _from = State(initialValue: firstNumber + current)
        _to = State(initialValue: firstNumber + current)
    }

    private var last: Int { firstNumber + pages - 1 }
    private var problem: String? {
        if !(firstNumber...last).contains(from) || !(firstNumber...last).contains(to) {
            return String(localized: "Pages are numbered from \(firstNumber) to \(last).")
        }
        if to < from { return String(localized: "The last page can't come before the first.") }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Master Page Objects").font(.headline)
            Form {
                field("From page", $from)
                field("To page", $to)
                Picker("", selection: $action) {
                    Text("Hide the master page's objects").tag(MasterObjectAction.hide)
                    Text("Show the master page's objects").tag(MasterObjectAction.show)
                    Text("Restore the objects from the master page").tag(MasterObjectAction.restore)
                }
                .pickerStyle(.radioGroup).labelsHidden()
            }
            Text(action == .restore ? "Changes made to these objects on the pages are undone." : " ")
                .font(.footnote).foregroundStyle(.secondary)
            Text(problem ?? " ").font(.callout).foregroundStyle(.red)
            HStack {
                Spacer()
                Button("Cancel") { done(nil) }.keyboardShortcut(.cancelAction)
                Button("OK") { done((from...to, action)) }.keyboardShortcut(.defaultAction).disabled(problem != nil)
            }
        }
        .padding(20)
        .frame(width: 380)
    }

    private func field(_ title: LocalizedStringKey, _ value: Binding<Int>) -> some View {
        HStack {
            TextField(title, value: value, format: .number).frame(width: 160)
            Stepper("", value: value, in: firstNumber...last).labelsHidden()
        }
    }
}

extension DocumentWindowController {
    /// Format › Master Page Objects….
    @IBAction func showMasterObjects(_ sender: Any?) {
        guard let doc = inpDocument, doc.canEditText, let main = doc.file?.main, main.pageCount > 0, let window else { NSSound.beep(); return }
        let first = main.pageSetup.firstPageNumber
        var sheet: NSWindow?
        let view = MasterObjectsDialog(current: pagesView.currentPage, firstNumber: first, pages: main.pageCount) { r in
            if let sheet { window.endSheet(sheet) }
            guard let (range, action) = r else { return }
            doc.formatMasterObjects(pages: (range.lowerBound - first)..<(range.upperBound - first + 1), action)
        }
        sheet = NSWindow(contentViewController: NSHostingController(rootView: view))
        window.beginSheet(sheet!)
    }

    /// Format › Document…: page size, orientation, margins, column guides and facing pages of this
    /// document; the text is composed again. One undo step.
    @IBAction func showDocumentSetup(_ sender: Any?) {
        guard let doc = inpDocument, doc.canEditText, let main = doc.file?.main, let window else { NSSound.beep(); return }
        let p = main.pageSetup
        var s = NewDocumentSettings()
        s.width = p.width; s.height = p.height
        s.marginLeft = p.marginLeft; s.marginRight = p.marginRight; s.marginTop = p.marginTop; s.marginBottom = p.marginBottom
        s.columns = p.columns; s.gutter = p.gutter; s.rightToLeft = p.rightToLeft
        s.doubleSided = p.doubleSided; s.facingPages = p.facingPages; s.pages = max(1, main.pageCount)
        var sheet: NSWindow?
        let view = NewDocumentDialog(start: s, existing: true) { [weak self] r in
            if let sheet { window.endSheet(sheet) }
            guard let self, let r else { return }
            doc.changePageSetup(r)
            self.pagesView.needsLayout = true
            self.updateLabels()
        }
        sheet = NSWindow(contentViewController: NSHostingController(rootView: view))
        window.beginSheet(sheet!)
    }

    /// Insert › Page… (InPage Alt+Ins): new pages after, between or before the page or spread shown.
    @IBAction func showInsertPages(_ sender: Any?) {
        guard let doc = inpDocument, doc.canEditText, let main = doc.file?.main, let window else { NSSound.beep(); return }
        var sheet: NSWindow?
        let view = InsertPagesDialog(pages: main.pageCount, doubleSided: main.pageSetup.doubleSided) { [weak self] r in
            if let sheet { window.endSheet(sheet) }
            guard let self, let (count, placement) = r else { return }
            let index = self.insertIndex(placement)
            doc.insertPages(count, at: index)
            self.pagesView.scroll(toPage: index)
            self.updateLabels()
        }
        sheet = NSWindow(contentViewController: NSHostingController(rootView: view))
        window.beginSheet(sheet!)
    }

    /// The page index new pages go before. In facing pages the page shown is the whole spread.
    func insertIndex(_ placement: PagePlacement) -> Int {
        let cur = pagesView.currentPage
        let row = pagesView.rows.first { $0.contains(cur) } ?? [cur]
        switch placement {
        case .after: return row.last! + 1
        case .before: return row.first!
        case .middle: return row.count == 2 ? row[1] : row.last! + 1
        }
    }

    /// Edit › Delete Page… (InPage Alt+Del).
    @IBAction func showDeletePages(_ sender: Any?) {
        guard let doc = inpDocument, doc.canEditText, let main = doc.file?.main, let window else { NSSound.beep(); return }
        let cur = pagesView.rows.first { $0.contains(pagesView.currentPage) }?.first ?? pagesView.currentPage
        let first = main.pageSetup.firstPageNumber
        var sheet: NSWindow?
        let view = DeletePagesDialog(current: cur, firstNumber: first, pages: main.pageCount,
                                     doubleSided: main.pageSetup.doubleSided) { [weak self] r in
            if let sheet { window.endSheet(sheet) }
            guard let self, let r else { return }
            doc.deletePages((r.lowerBound - first)..<(r.upperBound - first + 1))
            self.pagesView.scroll(toPage: min(r.lowerBound - first, (doc.file?.main.pageCount ?? 1) - 1))
            self.updateLabels()
        }
        sheet = NSWindow(contentViewController: NSHostingController(rootView: view))
        window.beginSheet(sheet!)
    }
}

extension PagesView {
    /// Insert › Page Number: the page-number character (U+0002). It shows "#" on a master page and each page's own
    /// number on the pages, in the document's page-number style.
    @IBAction func insertPageNumber(_ sender: Any?) {
        guard let doc = document, doc.canEditText else { NSSound.beep(); return }
        edit(selection, with: [0x0002], action: String(localized: "Insert Page Number"))
    }
}
