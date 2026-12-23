import Foundation

/// Format › Master Page Objects…. Each page carries a copy of every master object (record 0x0080 names it); the
/// copy's own records change it on that page.
public enum MasterObjectAction: Int, CaseIterable {
    /// The copies aren't shown on those pages (0x7E10 = 0).
    case hide
    /// Hidden copies are shown again (0x7E10 = 1).
    case show
    /// The copies lose their own changes and are shown, exactly as on the master.
    case restore
}

extension PlacedObject {
    /// A master object's copy hidden on its page (0x7E10 = 0). Objects without the record are shown.
    public var isHidden: Bool { records[0x7E10]?.u16 == 0 }
}

extension MainPart {
    /// Applies `action` to the master copies on pages [range) (0-based page indexes). Returns how many copies changed.
    @discardableResult
    public mutating func formatMasterObjects(pages range: Range<Int>, _ action: MasterObjectAction) -> Int {
        var changed = 0
        var restored = Set<[Int]>()
        for p in range where p >= 0 && p < pageCount {
            let g = firstPageGroup + p
            for i in groups[g].objects.indices.dropFirst() {
                var o = groups[g].objects[i]
                guard case .parsed(var recs) = o.records, let base = recs.first(where: { $0.code == 0x0080 })?.u32,
                      base != 0xFFFF_FFFF else { continue }
                let before = recs
                func set(_ code: UInt16, _ v: UInt16) {
                    let r = Record(code: code, u16: v)
                    if let k = recs.firstIndex(where: { $0.code == code }) { recs[k] = r } else { recs.append(r) }
                }
                switch action {
                case .hide: set(0x7E10, 0)
                case .show: set(0x7E10, 1)
                case .restore:
                    // Kept: the link to the master, the running number and a text box's frame handle.
                    recs = recs.filter { [0x0080, 0x0082, 0x0308].contains($0.code) }
                    if o.kind != 6 { set(0x7E04, 1) }
                    set(0x7E10, 1)
                    restored.insert([g, i])
                }
                if recs != before {
                    o.records = .parsed(recs)
                    groups[g].objects[i] = o
                    changed += 1
                }
            }
        }
        if !restored.isEmpty { refreshFrameSizes { g, o in restored.contains([g, o.index]) } }
        return changed
    }
}
