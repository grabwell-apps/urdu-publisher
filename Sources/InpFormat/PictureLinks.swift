import Foundation

/// Where each placed picture came from: record 0x0500 holds the name of the part with the picture data and, when
/// the picture was placed from a file, that file's path (seen). Collect for Output points the paths at copies of
/// the files.
public struct PictureLink: Equatable {
    public var group: Int
    public var object: Int
    /// `*PPicts<id>`: the data is in the part of the same name without the star.
    public var name: String
    /// The file the picture was placed from (a Windows path in InPage's files), if recorded.
    public var path: String?
}

extension MainPart {
    public var pictureLinks: [PictureLink] {
        var out: [PictureLink] = []
        for (g, group) in groups.enumerated() {
            for (i, o) in group.objects.enumerated() where o.kind == 5 {
                guard let p = o.records.first(0x0500)?.payload else { continue }
                let units = stride(from: 0, to: p.count - 1, by: 2).map { p.u16(at: $0) }
                // Name, one or two zeros, then the path and a zero (both forms seen).
                let parts = units.split(separator: 0, omittingEmptySubsequences: true)
                guard let first = parts.first else { continue }
                let path = parts.dropFirst().first.map { String(decoding: $0, as: UTF16.self) }
                out.append(PictureLink(group: g, object: i, name: String(decoding: first, as: UTF16.self), path: path))
            }
        }
        return out
    }

    /// Replaces the path of picture object (group, object), keeping its part name; nil removes the path. Written as
    /// the name, a zero, the path and a zero (as in InPage Lite's sample).
    public mutating func setPicturePath(group: Int, object: Int, to path: String?) {
        guard groups.indices.contains(group), groups[group].objects.indices.contains(object),
              case .parsed(var recs) = groups[group].objects[object].records,
              let at = recs.firstIndex(where: { $0.code == 0x0500 }),
              let link = pictureLinks.first(where: { $0.group == group && $0.object == object }) else { return }
        var units = Array(link.name.utf16) + [0]
        if let path, !path.isEmpty { units += Array(path.utf16) + [0] }
        var payload: [UInt8] = []
        for u in units { payload += [UInt8(u & 0xFF), UInt8(u >> 8)] }
        var value: [UInt8] = [0, 0, 0, 0]
        value.put32(UInt32(payload.count), at: 0)
        recs[at].value = value + payload
        groups[group].objects[object].records = .parsed(recs)
    }
}

extension InpFile {
    /// Edit Links / Update Links: new data for a placed picture, read again from its file or from the file the
    /// user located. The box keeps its place, scale and offsets; the natural size and kind follow the new
    /// picture, and the link names `path`. The data goes back into the same part when no other object shares it,
    /// otherwise into a new part.
    public mutating func replacePicture(group: Int, object: Int, with data: [UInt8], metafile: Bool,
                                        natural: CGSize, path: String) {
        guard let link = main.pictureLinks.first(where: { $0.group == group && $0.object == object }) else { return }
        let ref = ObjectRef(group: group, index: object)
        let shared = main.pictureLinks.contains { $0.name == link.name && ($0.group, $0.object) != (group, object) }
        var part = String(link.name.drop { $0 == "*" })
        if shared || container[part] == nil { part = newPictureName() }
        container[part] = data
        func u(_ pt: Double) -> UInt32 { UInt32(bitPattern: Int32((pt * 2000).rounded(.down))) }
        main.setObjectRecord(ref, MainPart.pictureNameRecord(part, path: path))
        main.setObjectRecord(ref, Record(code: 0x0503, u32: u(natural.width)))
        main.setObjectRecord(ref, Record(code: 0x0504, u32: u(natural.height)))
        main.setObjectValue(ref, 0x050A, metafile ? 8 : 4, bytes: 2)
    }
}
