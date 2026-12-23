import Foundation

/// File › Open in Recovery Mode: opens a damaged file as far as possible. InPage names the command but no
/// source says how it works; ours tries, in turn:
/// 1. the file as it is;
/// 2. the document rebuilt from what can be read: sectors past the end of the file read as zeros, broken sector
///    chains end where they break, a picture list that can't be read is dropped, and bytes left over are ignored;
/// 3. the text alone: runs of Urdu and English characters found in the bytes, for a new document.
/// The damaged file itself is never written.
public enum Recovery {
    public enum Outcome {
        /// Nothing needed repairing.
        case intact(InpFile)
        /// The document's structure was read, with the repairs listed.
        case repaired(InpFile, notes: [String])
        /// Only text could be saved: UTF-16, paragraphs ending in 0x0D.
        case textOnly([UInt16], notes: [String])
        /// Nothing usable was found, or the file isn't one to recover (made by another edition).
        case failed(InpError)
    }

    public static func recover(_ b: [UInt8]) -> Outcome {
        if let f = try? InpFile(bytes: b) { return .intact(f) }
        var notes: [String] = []
        var container: CompoundFile?
        var main: [UInt8]?
        var mainName = "InPage300"
        if b.count > 32 && Array(b[0..<32]) == InpFile.oldHeader {
            main = Array(b[32...])
            mainName = ""
        } else if CompoundFile.isCompoundFile(b) {
            do {
                let c = try CompoundFile(salvaging: b, notes: &notes)
                container = c
                if let name = ["InPage100", "InPage300"].first(where: { c[$0] != nil }) {
                    main = c[name]
                    mainName = name
                } else {
                    notes.append("the file has no InPage main part")
                }
            } catch {
                notes.append("the file's list of parts can't be read")
            }
        } else {
            notes.append("the file doesn't start like an InPage document")
        }
        if let main {
            do {
                let m = try MainPart(salvaging: main, notes: &notes)
                var c = container ?? CompoundFile(parts: [])
                if mainName.isEmpty { c = CompoundFile(parts: []) }
                return .repaired(InpFile(container: c, main: m, openedMainName: mainName), notes: unique(notes))
            } catch InpError.otherEdition {
                return .failed(.otherEdition)
            } catch {
                notes.append("the document's layout can't be read, so only its text is kept")
            }
        }
        var text = salvageText(main ?? b)
        if text.isEmpty, main != nil { text = salvageText(b) }
        guard !text.isEmpty else { return .failed(.malformed("no text could be found")) }
        return .textOnly(text, notes: unique(notes))
    }

    /// Each repair mentioned once, in the order first met.
    static func unique(_ notes: [String]) -> [String] {
        var seen = Set<String>()
        return notes.filter { seen.insert($0).inserted }
    }

    /// Characters kept when salvaging: Latin letters and punctuation, Arabic-script letters, marks, digits and
    /// presentation forms, the joiners and common punctuation, tab and the paragraph mark.
    static func usable(_ u: UInt16) -> Bool {
        switch u {
        case 0x09, 0x0D, 0x20...0x7E, 0xA0...0xFF, 0x0600...0x06FF, 0x0750...0x077F, 0x08A0...0x08FF,
             0x200C...0x200F, 0x2010...0x2027, 0x2030...0x205E, 0xFB50...0xFDFF, 0xFE70...0xFEFC: return true
        default: return false
        }
    }

    static func isArabicLetter(_ u: UInt16) -> Bool {
        (0x0621...0x064A).contains(u) || (0x066E...0x06D3).contains(u) || (0xFB50...0xFDFF).contains(u)
            || (0xFE70...0xFEFC).contains(u)
    }

    /// Text found in damaged bytes. A run of usable UTF-16 characters counts as text when it holds at least three
    /// Arabic-script letters, or is at least 40 characters long with at least five spaces (English text). Runs a
    /// few bytes apart (InPage's text is stored in chunks) join up; others are separate paragraphs.
    public static func salvageText(_ b: [UInt8]) -> [UInt16] {
        struct Run { var start: Int, units: [UInt16] }
        var runs: [Run] = []
        for parity in 0..<2 {
            var i = parity, cur: [UInt16] = [], start = parity
            func close() {
                let letters = cur.filter(isArabicLetter).count, spaces = cur.filter { $0 == 0x20 }.count
                if letters >= 3 || (cur.count >= 40 && spaces >= 5) { runs.append(Run(start: start, units: cur)) }
                cur = []
            }
            while i + 1 < b.count {
                let u = UInt16(b[i]) | UInt16(b[i + 1]) << 8
                if usable(u) {
                    if cur.isEmpty { start = i }
                    cur.append(u)
                } else if !cur.isEmpty {
                    close()
                }
                i += 2
            }
            if !cur.isEmpty { close() }
        }
        // Where runs of the two alignments overlap, the longer one wins.
        runs.sort { $0.start < $1.start }
        var kept: [Run] = []
        for r in runs {
            if let last = kept.last, r.start < last.start + 2 * last.units.count {
                if r.units.count > last.units.count { kept[kept.count - 1] = r }
                continue
            }
            kept.append(r)
        }
        var out: [UInt16] = []
        var end = 0
        for r in kept {
            var units = r.units
            while let f = units.first, f == 0x20 || f == 0x0D { units.removeFirst() }
            if units.isEmpty { continue }
            if !out.isEmpty && r.start - end > 8 && out.last != 0x0D { out.append(0x0D) }
            out += units
            end = r.start + 2 * r.units.count
        }
        while let l = out.last, l == 0x20 || l == 0x0D { out.removeLast() }
        if !out.isEmpty { out.append(0x0D) }
        return out
    }
}
