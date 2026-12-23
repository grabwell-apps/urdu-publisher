import AppKit
import InpFormat

/// What the user is told when a file can't be opened. InPage has separate messages for a file it can't find, can't
/// read, that isn't an InPage document, that another language edition made, and that is corrupted; ours keep those
/// cases apart, in our own words.
@MainActor enum OpenErrors {
    /// The error shown for a file our reader refused.
    nonisolated static func error(for e: InpError, name: String) -> NSError {
        // The system shows "The document “name” could not be opened." followed by the reason; the title is used
        // where an error is shown as it is.
        let title: String, reason: String, suggestion: String
        var code = NSFileReadUnknownError
        switch e {
        case .notCompoundFile:
            title = String(localized: "“\(name)” isn't an InPage document.")
            reason = String(localized: "It isn't an InPage document.")
            suggestion = String(localized: "It may belong to another program, or be another kind of file with an InPage extension.")
        case .noMainPart, .otherEdition:
            // InPage gives one message for both: the file wasn't made by its Urdu edition.
            title = String(localized: "“\(name)” wasn't made with the Urdu edition of InPage.")
            reason = String(localized: "It wasn't made with the Urdu edition of InPage.")
            suggestion = String(localized: "It may come from another language edition of InPage, or from another program. Such files can't be opened.")
        case .damagedContainer, .truncated, .malformed:
            code = NSFileReadCorruptFileError
            title = String(localized: "“\(name)” is damaged and can't be opened.")
            reason = String(localized: "The file is damaged.")
            suggestion = String(localized: "Part of the file is missing or unreadable. If you have a backup copy, try opening that instead. (\(e.description))")
        case .unsupported:
            title = String(localized: "“\(name)” uses something this version of \(AppInfo.name) can't open yet.")
            reason = String(localized: "It uses something this version of \(AppInfo.name) can't open yet.")
            suggestion = e.description
        }
        return NSError(domain: NSCocoaErrorDomain, code: code,
                       userInfo: [NSLocalizedDescriptionKey: title, NSLocalizedFailureReasonErrorKey: reason,
                                  NSLocalizedRecoverySuggestionErrorKey: suggestion,
                                  NSDebugDescriptionErrorKey: e.description])
    }

    /// A file asked for by name (Finder, the Dock, Open Recent) that isn't there any more: as InPage does, offer a
    /// new document of the same name instead.
    static func offerNewDocument(for url: URL) {
        let alert = NSAlert()
        alert.messageText = String(localized: "“\(url.lastPathComponent)” can't be found.")
        alert.informativeText = String(localized: "It may have been moved, renamed or deleted. You can create a new document with the same name and place instead; it's written there when you save it.")
        alert.addButton(withTitle: String(localized: "Create New Document"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        Alerts.run(alert, for: nil) { response in
            if response == .alertFirstButtonReturn {
                NewDocumentFlow.start(target: url)
            } else {
                StartWindow.showIfNoDocuments()
            }
        }
    }
}

/// Alerts and errors go through here. For headless checks, `-DebugAlertsTo /folder` saves each alert's picture
/// there (alert-1.png, …), logs its text and answers it with button `-DebugAlertAnswer n` (1 = first, the
/// default), so nothing appears on screen.
@MainActor enum Alerts {
    static var debugFolder: String? { UserDefaults.standard.string(forKey: "DebugAlertsTo") }
    /// Snapshot runs never show alerts either: they are logged and answered as above, without pictures.
    static var headless: Bool { debugFolder != nil || UserDefaults.standard.string(forKey: "SnapshotTo") != nil }
    private static var count = 0

    static func run(_ alert: NSAlert, for window: NSWindow?, then done: @escaping (NSApplication.ModalResponse) -> Void) {
        if headless {
            count += 1
            alert.layout()
            if let folder = debugFolder, let v = alert.window.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
                v.cacheDisplay(in: v.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?
                    .write(to: URL(fileURLWithPath: folder).appendingPathComponent("alert-\(count).png"))
            }
            NSLog("alert %d: %@ | %@ | buttons: %@", count, alert.messageText, alert.informativeText,
                  alert.buttons.map(\.title).joined(separator: ", "))
            let n = max(1, UserDefaults.standard.integer(forKey: "DebugAlertAnswer"))
            // -DebugAlertsSync YES answers at once, so a debug step can see the result in its next step.
            if UserDefaults.standard.bool(forKey: "DebugAlertsSync") { done(NSApplication.ModalResponse(rawValue: 999 + n)) }
            else { DispatchQueue.main.async { done(NSApplication.ModalResponse(rawValue: 999 + n)) } }
            return
        }
        if let window {
            alert.beginSheetModal(for: window, completionHandler: done)
        } else {
            done(alert.runModal())
        }
    }

    /// Shows an error, unless the user cancelled (that needs no message).
    static func present(_ error: Error, for window: NSWindow? = nil) {
        let ns = error as NSError
        if ns.domain == NSCocoaErrorDomain && ns.code == NSUserCancelledError { return }
        if headless {
            run(NSAlert(error: error), for: nil) { _ in }
        } else if let window {
            NSApp.presentError(error, modalFor: window, delegate: nil, didPresent: nil, contextInfo: nil)
        } else {
            NSApp.presentError(error)
        }
    }
}

/// What the user is told when a save fails. InPage has messages for a full disk (and offers to save on another
/// drive), a file it can't create, disk errors and internal errors; ours name the cause and offer Save As to put
/// the document somewhere else.
enum SaveErrors {
    static func error(for error: Error, name: String, document: NSDocument) -> Error {
        let ns = error as NSError
        guard ns.domain == NSCocoaErrorDomain || ns.domain == NSPOSIXErrorDomain else { return error }
        // Only failures to write a file (Cocoa codes 512–667): other errors keep their own message.
        if ns.domain == NSCocoaErrorDomain && !(512...667).contains(ns.code) {
            return error
        }
        let posix = (ns.userInfo[NSUnderlyingErrorKey] as? NSError).flatMap { $0.domain == NSPOSIXErrorDomain ? $0.code : nil }
            ?? (ns.domain == NSPOSIXErrorDomain ? ns.code : nil)
        let title: String, suggestion: String
        switch (ns.domain == NSCocoaErrorDomain ? ns.code : -1, posix) {
        case (NSFileWriteOutOfSpaceError, _), (_, Int(ENOSPC)), (_, Int(EDQUOT)):
            title = String(localized: "“\(name)” couldn't be saved because the disk is full.")
            suggestion = String(localized: "Make room on the disk, or save the document on another disk.")
        case (NSFileWriteVolumeReadOnlyError, _), (_, Int(EROFS)):
            title = String(localized: "“\(name)” couldn't be saved because the disk can't be written to.")
            suggestion = String(localized: "Save the document on another disk or in another folder.")
        case (NSFileWriteNoPermissionError, _), (_, Int(EACCES)), (_, Int(EPERM)):
            title = String(localized: "“\(name)” couldn't be saved because the file can't be created there.")
            suggestion = String(localized: "You may not have permission to write in that folder. Save the document in another folder.")
        case (NSFileWriteUnknownError, _) where ns.userInfo[NSDebugDescriptionErrorKey] == nil && posix == nil:
            return error        // our own "can't be saved" message for a document we can't write out
        default:
            title = String(localized: "“\(name)” couldn't be saved because of a disk error.")
            suggestion = String(localized: "Try again, or save the document somewhere else. (\(ns.localizedDescription))")
        }
        return NSError(domain: NSCocoaErrorDomain, code: ns.code, userInfo: [
            NSLocalizedDescriptionKey: title, NSLocalizedRecoverySuggestionErrorKey: suggestion,
            NSUnderlyingErrorKey: error,
            NSLocalizedRecoveryOptionsErrorKey: [String(localized: "Save Elsewhere…"), String(localized: "OK")],
            NSRecoveryAttempterErrorKey: SaveElsewhere(document),
        ])
    }
}

/// The "Save Elsewhere…" choice of a failed save: opens Save As.
final class SaveElsewhere: NSObject {
    weak var document: NSDocument?
    init(_ document: NSDocument) { self.document = document }

    override func attemptRecovery(fromError error: Error, optionIndex: Int, delegate: Any?,
                                  didRecoverSelector: Selector?, contextInfo: UnsafeMutableRawPointer?) {
        _ = attemptRecovery(fromError: error, optionIndex: optionIndex)
    }

    override func attemptRecovery(fromError error: Error, optionIndex: Int) -> Bool {
        if optionIndex == 0, let document {
            DispatchQueue.main.async { document.saveAs(nil) }
        }
        return false
    }
}
