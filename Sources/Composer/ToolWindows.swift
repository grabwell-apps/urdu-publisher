import CoreFoundation
import Foundation

// The tool window rules of M113, matching InPage 4.1's behaviour as recorded in the feature map (PARITY B-06, J-01,
// J-06, J-08, H-11, N-04; not yet checked on Windows). No UI here: the app draws the windows and shows the messages.

/// The User Keyboard editor (B-06): a key holds four characters, plain, Shift, Option and Shift-Option. The editor
/// shows one layer at a time (plain and Shift, or Option and Shift-Option), the shifted character in the key's upper
/// half. A double-click clears the half clicked; our right-click still clears both halves of the layer shown.
public enum KeyHalves {
    /// Where a half of a key sits in the order plain, Shift, Option, Shift-Option.
    public static func index(optionLayer: Bool, upper: Bool) -> Int {
        (optionLayer ? 2 : 0) + (upper ? 1 : 0)
    }

    /// The key's characters with one half cleared (`upper` true or false) or both halves of the layer (`upper` nil).
    public static func clearing(_ chars: [String?], optionLayer: Bool, upper: Bool?) -> [String?] {
        var c = chars + Array(repeating: nil, count: max(0, 4 - chars.count))
        for half in upper.map({ [$0] }) ?? [false, true] { c[index(optionLayer: optionLayer, upper: half)] = nil }
        return c
    }
}

/// The Spell Checker's buttons (J-01). After the user works in the document, the panel pauses: Word, Change To and
/// Context are cleared, Change becomes Resume, and Suggest, Ignore, Ignore All, Change All and Add are greyed until
/// Resume goes on from the text cursor.
public enum SpellPanelButtons {
    public enum Button: CaseIterable { case change, changeAll, ignore, ignoreAll, add, suggest, options, close }

    /// Whether the first button reads Resume.
    public static func changeIsResume(paused: Bool) -> Bool { paused }

    public static func enabled(_ b: Button, paused: Bool) -> Bool {
        switch b {
        case .change, .options, .close: true
        case .changeAll, .ignore, .ignoreAll, .add, .suggest: !paused
        }
    }
}

/// Word Count (J-06): a floating window of five rows, Words, Lines, Characters, Paragraphs and Pages (the story at
/// the text cursor; Pages the document's pages). While the text is changing the rows show stars, and they are
/// counted again once the app is idle.
public enum WordCountRows {
    public static let changing = "********"
    /// How long the text must stay unchanged before counting again (our choice; InPage counts on its idle turn).
    public static let idleDelay = 0.4

    /// The five values in row order; nil counts (the text is changing) show stars, no document shows blanks.
    public static func values(_ c: TextCounts?, pages: Int?, changing: Bool) -> [String] {
        if changing { return Array(repeating: Self.changing, count: 5) }
        guard let c, let pages else { return Array(repeating: "", count: 5) }
        return [c.words, c.lines, c.characters, c.paragraphs, pages].map(String.init)
    }
}

/// The Feedback form (N-04): Submit is greyed until the name, e-mail and feedback all hold text; ours also checks
/// that the address looks like one before the message is written.
public enum FeedbackRules {
    public static func canSubmit(name: String, email: String, text: String) -> Bool {
        [name, email, text].allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    public static func validEmail(_ s: String) -> Bool {
        let t = s.trimmingCharacters(in: .whitespaces)
        guard let at = t.firstIndex(of: "@"), at != t.startIndex else { return false }
        let domain = t[t.index(after: at)...]
        return !t.contains(" ") && domain.contains(".") && !domain.hasPrefix(".") && !domain.hasSuffix(".")
    }
}

/// Auto Index's file of terms (H-11). InPage 4.1 takes only UTF-16 with its byte-order mark; ours reads any of
/// these, so a file saved by TextEdit or another Mac editor works too.
public enum IndexTermsFile {
    /// The file's text: by its byte-order mark (UTF-8, UTF-16 either way round), else UTF-16 without a mark when
    /// every other byte is mostly zero, else UTF-8, else the Windows Arabic code page (1256) older Urdu files use.
    public static func decode(_ data: Data) -> String? {
        let b = [UInt8](data)
        if b.starts(with: [0xEF, 0xBB, 0xBF]) { return String(bytes: b.dropFirst(3), encoding: .utf8) }
        if b.starts(with: [0xFF, 0xFE]) { return String(bytes: b.dropFirst(2), encoding: .utf16LittleEndian) }
        if b.starts(with: [0xFE, 0xFF]) { return String(bytes: b.dropFirst(2), encoding: .utf16BigEndian) }
        // Text has no zero bytes, except UTF-16 without its mark.
        if b.count >= 2, b.count % 2 == 0, b.contains(0) {
            let odd = stride(from: 1, to: b.count, by: 2).filter { b[$0] == 0 }.count
            let even = stride(from: 0, to: b.count, by: 2).filter { b[$0] == 0 }.count
            if odd * 2 >= b.count / 2, let s = String(bytes: b, encoding: .utf16LittleEndian) { return s }
            if even * 2 >= b.count / 2, let s = String(bytes: b, encoding: .utf16BigEndian) { return s }
        }
        if let s = String(bytes: b, encoding: .utf8) { return s }
        let arabic = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.windowsArabic.rawValue)))
        return String(bytes: b, encoding: arabic)
    }
}
