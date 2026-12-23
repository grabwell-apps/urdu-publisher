import AppKit
import Composer
import UniformTypeIdentifiers
import Vision

/// File › Recognise Text in Picture… (InPage OCR): the text in a picture of printed Urdu, put in at the text
/// cursor (or into a new document). InPage sends the picture to its own online service; ours reads it on this Mac,
/// with the Tesseract engine when it and its Urdu data are installed, otherwise with macOS's own recogniser, which
/// reads Arabic script (its letters are then changed to Urdu ones).
@MainActor enum TextRecognition {
    enum Engine: Int, CaseIterable { case automatic = 0, macOS = 1, tesseract = 2 }

    static var engine: Engine {
        get { Engine(rawValue: UserDefaults.standard.integer(forKey: "OCREngine")) ?? .automatic }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "OCREngine") }
    }
    static var language: String {
        get { let l = UserDefaults.standard.string(forKey: "OCRLanguage") ?? ""; return l.isEmpty ? "urd" : l }
        set { UserDefaults.standard.set(newValue, forKey: "OCRLanguage") }
    }
    /// Folder holding Tesseract's language data (.traineddata); empty = Tesseract's own.
    static var dataFolder: String {
        get { UserDefaults.standard.string(forKey: "OCRDataFolder") ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: "OCRDataFolder") }
    }

    /// Recognitions under way (headless checks wait for them).
    static var running = 0

    static var tesseractPath: String? {
        let custom = UserDefaults.standard.string(forKey: "OCRTesseractPath") ?? ""
        return ([custom, "/opt/homebrew/bin/tesseract", "/usr/local/bin/tesseract"].filter { !$0.isEmpty })
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// Whether Tesseract can read `language` here: the program, and the language's data in the chosen folder or
    /// next to the program.
    static var tesseractReady: Bool {
        guard let exe = tesseractPath else { return false }
        let folders = [dataFolder, URL(fileURLWithPath: exe).resolvingSymlinksInPath()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("share/tessdata").path,
                       "/opt/homebrew/share/tessdata", "/usr/local/share/tessdata"].filter { !$0.isEmpty }
        return folders.contains { FileManager.default.fileExists(atPath: ($0 as NSString).appendingPathComponent(language + ".traineddata")) }
    }

    static var useTesseract: Bool {
        switch engine {
        case .automatic: tesseractReady
        case .macOS: false
        case .tesseract: true
        }
    }

    static var engineDescription: String {
        useTesseract ? String(localized: "Tesseract (\(language))") : String(localized: "macOS text recognition (Arabic script)")
    }

    static func choose(for doc: InpDocument?) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image, .pdf]
        panel.message = String(localized: "Choose a picture of printed text. Scans of 300 dpi or more read best.")
        panel.prompt = String(localized: "Recognise")
        let run: (URL) -> Void = { url in recognise(url, into: doc) }
        if let window = doc?.windowForSheet {
            panel.beginSheetModal(for: window) { r in if r == .OK, let url = panel.url { run(url) } }
        } else if panel.runModal() == .OK, let url = panel.url {
            run(url)
        }
    }

    /// When the progress window says reading is slow, and when it gives up (seconds; self-tests may set them).
    static var slowAfter: Double { setting("DebugOCRSlowAfter") ?? 20 }
    static var timeLimit: Double { setting("DebugOCRTimeLimit") ?? 180 }
    private static func setting(_ k: String) -> Double? {
        UserDefaults.standard.object(forKey: k) != nil ? UserDefaults.standard.double(forKey: k) : nil
    }

    /// Reads the picture off the main thread with a progress window (Cancel stops it), then inserts the text.
    static func recognise(_ url: URL, into doc: InpDocument?) {
        let progress = ProgressWindow(String(localized: "Reading the text in “\(url.lastPathComponent)”…"),
                                      over: doc?.windowForSheet)
        let tesseract = useTesseract ? tesseractPath : nil
        if useTesseract && tesseract == nil {
            progress.close()
            let alert = NSAlert()
            alert.messageText = String(localized: "Tesseract isn't installed.")
            alert.informativeText = String(localized: "Install it (for example with Homebrew), or choose macOS text recognition in Settings.")
            Alerts.run(alert, for: doc?.windowForSheet) { _ in }
            return
        }
        let language = language, folder = dataFolder
        let started = Date()
        running += 1
        let task = Task.detached(priority: .userInitiated) { () -> Result<String, Error> in
            do {
                if let tesseract {
                    return .success(try await runTesseract(tesseract, url, language: language, dataFolder: folder))
                }
                return .success(try readWithVision(url))
            } catch { return .failure(error) }
        }
        progress.onCancel = { task.cancel() }
        // : after a while the window says reading is slow; past the time limit it stops with a message
        // (InPage's own delays aren't known: ours are 20 seconds and 3 minutes).
        var timedOut = false
        let slow = Task { @MainActor in
            try await Task.sleep(nanoseconds: UInt64(slowAfter * 1_000_000_000))
            progress.setText(String(localized: "Reading the text is taking longer than usual…"))
            try await Task.sleep(nanoseconds: UInt64(max(0, timeLimit - slowAfter) * 1_000_000_000))
            timedOut = true
            task.cancel()
        }
        Task { @MainActor in
            let result = await task.value
            slow.cancel()
            running -= 1
            progress.close()
            if timedOut {
                NSLog("ocr: timed out")
                let alert = NSAlert()
                alert.messageText = String(localized: "Text recognition timed out.")
                alert.informativeText = String(localized: "Try a smaller picture, or a part of the page at a time.")
                Alerts.run(alert, for: doc?.windowForSheet) { _ in }
                return
            }
            if task.isCancelled { NSLog("ocr: cancelled"); return }
            switch result {
            case .failure(let error):
                Alerts.present(error, for: doc?.windowForSheet)
            case .success(let text):
                NSLog("ocr: %d characters from %@ in %.1f s with %@", text.count, url.lastPathComponent,
                      Date().timeIntervalSince(started), tesseract == nil ? "macOS" : "Tesseract")
                guard !text.isEmpty else {
                    let alert = NSAlert()
                    alert.messageText = String(localized: "No text was found in “\(url.lastPathComponent)”.")
                    alert.informativeText = String(localized: "A sharper or larger picture may help (300 dpi or more).")
                    Alerts.run(alert, for: doc?.windowForSheet) { _ in }
                    return
                }
                TextImporter.insert(Array(text.utf16).map { $0 == 0x0A ? 0x0D : $0 }, into: doc,
                                    actionName: String(localized: "Recognise Text"))
            }
        }
    }

    nonisolated static func readWithVision(_ url: URL) throws -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["ar-SA"]
        request.usesLanguageCorrection = false
        let handler = VNImageRequestHandler(url: url)
        try handler.perform([request])
        try Task.checkCancellation()
        let lines = (request.results ?? []).compactMap { o -> (text: String, box: CGRect)? in
            guard let s = o.topCandidates(1).first?.string else { return nil }
            return (OCRText.urduLetters(s), o.boundingBox)
        }
        return OCRText.paragraphs(lines, rightToLeft: true)
    }

    nonisolated static func runTesseract(_ exe: String, _ url: URL, language: String, dataFolder: String) async throws -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        // Real paths: Tesseract's picture reader treats paths starting "/tmp" as its own temporary folder.
        // (Foundation's own symlink resolving turns "/private/tmp" back into "/tmp", so realpath is used.)
        func real(_ p: String) -> String {
            guard let r = realpath(p, nil) else { return p }
            defer { free(r) }
            return String(cString: r)
        }
        var args = [real(url.path), "stdout", "-l", language]
        if !dataFolder.isEmpty { args += ["--tessdata-dir", real(dataFolder)] }
        p.arguments = args
        let out = Pipe(), err = Pipe()
        p.standardOutput = out
        p.standardError = err
        try p.run()
        let data = try await withTaskCancellationHandler {
            await withCheckedContinuation { (c: CheckedContinuation<Data, Never>) in
                DispatchQueue.global().async {
                    let d = out.fileHandleForReading.readDataToEndOfFile()
                    p.waitUntilExit()
                    c.resume(returning: d)
                }
            }
        } onCancel: { p.terminate() }
        try Task.checkCancellation()
        guard p.terminationStatus == 0 else {
            let message = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            throw NSError(domain: "OCR", code: Int(p.terminationStatus), userInfo: [
                NSLocalizedDescriptionKey: String(localized: "Tesseract couldn't read the picture."),
                NSLocalizedRecoverySuggestionErrorKey: message.split(separator: "\n").suffix(2).joined(separator: " "),
            ])
        }
        return OCRText.paragraphs(tesseract: String(decoding: data, as: UTF8.self))
    }
}

/// A small window with a spinner, a label and Cancel, over a document while background work runs.
@MainActor final class ProgressWindow: NSObject {
    let panel: NSPanel
    var onCancel: (() -> Void)?

    init(_ label: String, over window: NSWindow?) {
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 380, height: 92), styleMask: [.titled],
                        backing: .buffered, defer: false)
        super.init()
        let spinner = NSProgressIndicator(frame: NSRect(x: 20, y: 46, width: 24, height: 24))
        spinner.style = .spinning
        let text = NSTextField(wrappingLabelWithString: label)
        text.frame = NSRect(x: 56, y: 40, width: 304, height: 36)
        let cancel = NSButton(title: String(localized: "Cancel"), target: self, action: #selector(cancelled))
        cancel.keyEquivalent = "\u{1b}"
        cancel.frame = NSRect(x: 280, y: 8, width: 88, height: 28)
        for v in [spinner, text, cancel] as [NSView] { panel.contentView?.addSubview(v) }
        if let window {
            panel.setFrameOrigin(NSPoint(x: window.frame.midX - 190, y: window.frame.midY - 46))
            window.addChildWindow(panel, ordered: .above)
        } else {
            panel.center()
        }
        panel.orderFront(nil)
        spinner.startAnimation(nil)
    }

    @objc func cancelled() { onCancel?(); close() }

    func setText(_ s: String) {
        NSLog("progress: %@", s)
        (panel.contentView?.subviews.first { ($0 as? NSTextField)?.isEditable == false && !($0 is NSButton) } as? NSTextField)?.stringValue = s
    }

    func close() {
        panel.parent?.removeChildWindow(panel)
        panel.close()
    }
}
