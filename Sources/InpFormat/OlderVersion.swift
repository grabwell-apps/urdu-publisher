import Foundation

/// Save a Copy for InPage 3: a main part that InPage 3.x opens. Every InPage 3 sample is main version 3 with
/// text version 0x30002 and no Lite mark (seen), so the copy takes that form:
/// - the version becomes 3 and Lite's mark (0x20 in header byte 3) is cleared;
/// - the text version becomes 0x30002, which has no character style table and no extra paragraph slots;
/// - text that names a character style gets that style's values as its own (its own values stay first, as InPage
///   works them out) and then names "None"; text in one of the 2 extra paragraph styles moves to Normal.
/// What InPage 3 does with records it doesn't know isn't known; none are removed.
public struct OlderVersionReport: Equatable {
    public var wasLite = false
    public var oldVersion: UInt8 = 0
    public var oldTextVersion: UInt32 = 0
    /// Runs that took a character style's values.
    public var runsFlattened = 0
    /// Character styles dropped (apart from "None").
    public var characterStyles = 0
    /// Runs moved from an extra paragraph style to Normal.
    public var runsToNormal = 0
    /// Runs kept as they were because their records couldn't be read.
    public var runsUnread = 0
}

extension MainPart {
    public static let inPage3TextVersion: UInt32 = 0x30002

    /// Whether the part is already in the form InPage 3 opens.
    public var isInPage3Form: Bool {
        version == 3 && !isLite && text.version == Self.inPage3TextVersion
    }

    /// The copy for InPage 3 (see above). Only Unicode (InPage 3 and later) parts can be turned back.
    public func forInPage3() -> (part: MainPart, report: OlderVersionReport) {
        var m = self
        var report = OlderVersionReport(wasLite: isLite, oldVersion: version, oldTextVersion: text.version)
        guard isUnicodeText else { return (m, report) }
        m.version = 3
        m.head[3] &= ~0x20

        // Character styles: each one's values, from "None" through its bases to itself.
        let table = text.secondStyles ?? []
        func resolved(_ i: Int, _ depth: Int) -> [UInt16: Record] {
            guard i >= 0, i < table.count, depth < 16 else { return [:] }
            let own = table[i].styleBody.records
            var out: [UInt16: Record] = [:]
            if i != 0, let base = own.first(where: { $0.code == 0x0004 })?.u32, Int(base) != i {
                out = resolved(Int(base), depth + 1)
            }
            for r in own where r.code != 0x0004 { out[r.code] = r }
            return out
        }
        var defaults: [UInt16: Record] = [:]
        for r in noneCharStyleRecords() { defaults[r.code] = r }
        report.characterStyles = charStyleList.filter { $0.slot != 0 }.count
        let extraCount = text.extraStyles?.count ?? 0

        for k in m.text.runs.indices {
            let run = m.text.runs[k]
            guard case .parsed(var recs) = run.records else {
                if run.records.isRaw { report.runsUnread += 1 }
                continue
            }
            var changed = false
            let cs = MainPart.charStyleReference(run.records)
            if cs != 0 {
                // A character style replaces the paragraph style's character values, so every character value
                // it doesn't hold takes "None"'s.
                var values = defaults
                for (code, r) in resolved(cs, 0) { values[code] = r }
                let own = Set(recs.map(\.code))
                for code in values.keys.sorted() where MainPart.characterCodes.contains(code) && !own.contains(code) {
                    recs.append(values[code]!)
                }
                if let i = recs.firstIndex(where: { $0.code == 0x0004 }) { recs[i] = Record(code: 0x0004, u32: 0) }
                report.runsFlattened += 1
                changed = true
            }
            if extraCount > 0, let i = recs.firstIndex(where: { $0.code == 0x0080 }), let v = recs[i].u32,
               v != 0xFFFF_FFFF, v >= 100 {
                recs[i] = Record(code: 0x0080, u32: 0)
                report.runsToNormal += 1
                changed = true
            }
            if changed { m.text.runs[k].records = .parsed(recs) }
        }
        m.text.secondStyles = nil
        m.text.extraStyles = nil
        if m.text.version > Self.inPage3TextVersion { m.text.header.put32(Self.inPage3TextVersion, at: 0) }
        return (m, report)
    }
}
