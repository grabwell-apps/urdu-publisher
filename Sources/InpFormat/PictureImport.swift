import Foundation

/// Putting a picture into a picture box, as InPage stores placed pictures: the data in a `PPicts<hex id>` part,
/// and on the box record 0x0500 naming it (with a `*` in front, then the source file's path), 0x0503/0x0504 the
/// natural size, 0x050A what it holds, and scale 100% with no offset.
extension MainPart {
    /// Sets one of an object's own records (replacing the one with the same code, else inserted in code order). A
    /// picture box resized with a handle (InPage's rule): its picture's scale (0x0508/0x0509) and offsets
    /// (0x0501/0x0502) follow the frame, each step by 0.1 to 3 times, the scale kept within 1% to 1,000%.
    /// Metafiles fill their frame anyway and are left alone.
    public mutating func scalePicture(_ ref: ObjectRef, by sx: Double, _ sy: Double) {
        guard ref.group < groups.count, ref.index < groups[ref.group].objects.count else { return }
        let o = placedObjects(group: ref.group)[ref.index]
        guard o.kind == 5, !o.frameOnly, o.pictureName != nil, (o.records[0x050A]?.u16 ?? 4) != 8 else { return }
        let fx = max(0.1, min(3, sx)), fy = max(0.1, min(3, sy))
        let scaleX = Double(o.records[0x0508]?.u16 ?? 1000), scaleY = Double(o.records[0x0509]?.u16 ?? 1000)
        setObjectValue(ref, 0x0508, Int(max(10, min(10000, scaleX * fx)).rounded()), bytes: 2)
        setObjectValue(ref, 0x0509, Int(max(10, min(10000, scaleY * fy)).rounded()), bytes: 2)
        setObjectValue(ref, 0x0501, Int(((o.points(0x0501) ?? 0) * fx * 2000).rounded()), bytes: 4)
        setObjectValue(ref, 0x0502, Int(((o.points(0x0502) ?? 0) * fy * 2000).rounded()), bytes: 4)
    }

    /// Takes records off an object (Cut in picture edit mode empties a picture box).
    public mutating func removeObjectRecords(_ ref: ObjectRef, _ codes: Set<UInt16>) {
        guard ref.group < groups.count, ref.index < groups[ref.group].objects.count,
              case .parsed(var recs) = groups[ref.group].objects[ref.index].records else { return }
        recs.removeAll { codes.contains($0.code) }
        groups[ref.group].objects[ref.index].records = .parsed(recs)
    }

    public mutating func setObjectRecord(_ ref: ObjectRef, _ r: Record) {
        guard ref.group < groups.count, ref.index < groups[ref.group].objects.count,
              case .parsed(var recs) = groups[ref.group].objects[ref.index].records else { return }
        if let i = recs.firstIndex(where: { $0.code == r.code }) { recs[i] = r }
        else { recs.insert(r, at: recs.firstIndex { $0.code > r.code } ?? recs.endIndex) }
        groups[ref.group].objects[ref.index].records = .parsed(recs)
    }

    /// Record 0x0500's value: a 4-byte length, then UTF-16 `*name`, a zero, and the path with a zero when known.
    static func pictureNameRecord(_ part: String, path: String?) -> Record {
        var units = Array(("*" + part).utf16) + [0]
        if let path { units += Array(path.utf16) + [0] }
        var v = [UInt8](repeating: 0, count: 4)
        v.put32(UInt32(units.count * 2), at: 0)
        for u in units { v += [UInt8(u & 0xFF), UInt8(u >> 8)] }
        return Record(code: 0x0500, value: v)
    }
}

extension InpFile {
    /// A part name no part uses yet: `PPicts` and a hex number (as InPage's).
    func newPictureName() -> String {
        let used = Set(container.parts.map(\.name))
        var n = UInt32(0x2b00000) + UInt32(container.parts.count)
        while used.contains(String(format: "PPicts%x", n)) || used.contains(String(format: "*PPicts%x", n)) { n += 1 }
        return String(format: "PPicts%x", n)
    }

    /// Puts picture data into the picture box `ref`: `natural` is its size at 100% in points; a metafile is played
    /// into the whole box. The box keeps its size; the picture starts at 100% with no offset (hypothesis for
    /// Import Picture; Place sizes the box to the picture first). Returns the new part's name.
    @discardableResult
    public mutating func putPicture(_ data: [UInt8], metafile: Bool, natural: CGSize, path: String?, into ref: ObjectRef) -> String? {
        guard ref.group < main.groups.count, ref.index < main.groups[ref.group].objects.count,
              main.groups[ref.group].objects[ref.index].kind == 5 else { return nil }
        let name = newPictureName()
        container.parts.append((name: name, data: data))
        func u(_ pt: Double) -> UInt32 { UInt32(bitPattern: Int32((pt * 2000).rounded(.down))) }
        main.setObjectRecord(ref, MainPart.pictureNameRecord(name, path: path))
        for (code, v) in [(0x0501, 0), (0x0502, 0)] as [(UInt16, UInt32)] { main.setObjectRecord(ref, Record(code: code, u32: v)) }
        main.setObjectRecord(ref, Record(code: 0x0503, u32: u(natural.width)))
        main.setObjectRecord(ref, Record(code: 0x0504, u32: u(natural.height)))
        main.setObjectValue(ref, 0x0508, 1000, bytes: MainPart.valueLength(0x0508))
        main.setObjectValue(ref, 0x0509, 1000, bytes: MainPart.valueLength(0x0509))
        main.setObjectValue(ref, 0x050A, metafile ? 8 : 4, bytes: 2)
        main.setObjectValue(ref, 0x050C, 0, bytes: 2)
        return name
    }
}
