import Foundation
import Testing
@testable import InpFormat

/// STRUCT=/dir writes one text file per sample listing every block and object of its main part (diagnostic, used to
/// work out what a new document needs).
@Suite struct StructureDump {
    static func hex(_ b: [UInt8]) -> String { b.map { String(format: "%02x", $0) }.joined(separator: " ") }

    static func describe(_ recs: RecordList) -> String {
        recs.records.map { r in
            let v = r.value.count <= 8 || ProcessInfo.processInfo.environment["STRUCT_FULL"] != nil ? hex(r.value) : "\(r.value.count)b:" + hex(Array(r.value.prefix(12))) + "…"
            return String(format: "%04x", r.code) + "=" + v
        }.joined(separator: "  ")
    }

    @Test func structure() throws {
        guard let dir = ProcessInfo.processInfo.environment["STRUCT"] else { return }
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let files = ProcessInfo.processInfo.environment["STRUCT_FILE"].map { [URL(fileURLWithPath: $0)] } ?? Samples.all
        for url in files {
            guard let f = try? InpFile(contentsOf: url) else { continue }
            let m = f.main
            var out = "head \(Self.hex(m.head))\n"
            out += "directory " + m.directory.map { "\($0.module):\($0.offset)" }.joined(separator: " ") + "\n"
            out += "document kind \(m.document.kind) flags \(m.document.flags)\n  " + Self.describe(m.document.records) + "\n"
            out += "block2 \(Self.hex(m.block2))\nblock200 \(Self.hex(m.block200))\nblock8 \(Self.hex(m.block8))\n"
            out += "settings178 \(Self.hex(m.settings))\nblock2b \(Self.hex(m.block2b))\n"
            out += "colours \(m.colours?.count ?? -1)\n"
            for (gi, g) in m.groups.enumerated() {
                out += "group \(gi) id \(Self.hex(g.id)) objects \(g.objects.count)\n"
                for o in g.objects {
                    out += String(format: "  obj kind %d id %08x flags %d", o.kind, o.id, o.flags)
                        + (o.link.map { " link " + Self.hex($0) } ?? "") + "\n    " + Self.describe(o.records) + "\n"
                }
            }
            out += "extraFlag \(m.extraFlag) extra \(m.extraObject.map { Self.describe($0.records) } ?? "-") refs " + m.references.map(Self.hex).joined(separator: ",") + "\n"
            let t = m.text
            out += "text header \(Self.hex(t.header))\n"
            for (i, s) in t.styles.enumerated() where !s.encoded.isEmpty {
                out += "style \(i) [\(s.encoded.count)] " + Self.describe(s.styleBody) + "\n"
            }
            out += "second styles \(t.secondStyles?.count ?? -1)\n"
            for fnt in t.fonts { out += "font " + Self.hex(fnt) + "\n" }
            out += "chunks \(t.chunks.count) first " + Self.hex(Array((t.chunks.first ?? []).prefix(16))) + " layout \(t.layout)\n"
            out += "runs \(t.runs.count) runsEnd \(t.runsEnd)\n"
            for r in t.runs.prefix(3) { out += "  run \(r.textLength): " + Self.describe(r.records.runBody) + "\n" }
            func lists(_ l: LineLists, _ ind: String) {
                out += "\(ind)framesEnd \(l.framesEnd) linesEnd \(l.linesEnd) frames \(l.frames.count) lines \(l.lines.count)\n"
                for fr in l.frames { out += "\(ind)  A h \(fr.height) ids \(String(format: "%08x", fr.ids)) " + Self.hex(fr.body) + "\n" }
                for ln in l.lines.prefix(2) { out += "\(ind)  B len \(ln.textLength) h \(ln.height) mark \(ln.mark) " + Self.hex(Array(ln.body.prefix(50))) + "\n" }
            }
            out += "document lists\n"; lists(t.documentLists, "  ")
            for (i, s) in t.stories.enumerated() {
                out += "story \(i) entry " + Self.hex(s.entry) + " frames " + s.frames.map(Self.hex).joined(separator: ",") + "\n"
                lists(s.lists, "  ")
            }
            out += "tail \(t.tail)\npictures \(m.pictures)\n"
            out += "parts " + f.container.parts.map { "\($0.name):\($0.data.count)" }.joined(separator: " ") + "\n"
            try out.write(toFile: dir + "/" + url.deletingPathExtension().lastPathComponent + ".txt", atomically: true, encoding: .utf8)
        }
    }
}
