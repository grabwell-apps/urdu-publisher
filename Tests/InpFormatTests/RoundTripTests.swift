import Foundation
import Testing
@testable import InpFormat

/// The sample files are InPage documents, not ours, and are never shipped: tests read them from TestSamples/ at the
/// package's top (ignored by git). Without them the sample tests are skipped.
enum Samples {
    static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("TestSamples").resolvingSymlinksInPath()

    static var all: [URL] {
        let fm = FileManager.default
        let dirs = [root, root.appendingPathComponent("khusrau"), root.appendingPathComponent("inpage41")]
        return dirs.flatMap { d in
            ((try? fm.contentsOfDirectory(at: d, includingPropertiesForKeys: nil)) ?? [])
                .filter { $0.pathExtension.lowercased() == "inp" }
        }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    static func named(_ name: String) -> URL? { all.first { $0.lastPathComponent == name } }

    /// Whether the sample folder is there (a copy without it skips the tests that need it).
    static var present: Bool { FileManager.default.fileExists(atPath: root.path) }
}

@Suite struct RoundTripTests {
    /// All 16 samples when the folder is there (a copy without them, such as the public one, skips this).
    @Test func samplesArePresent() {
        guard Samples.present else { return }
        #expect(Samples.all.count >= 16)
    }

    @Test(arguments: Samples.all)
    func mainPartRewritesByteForByte(_ url: URL) throws {
        let c = try CompoundFile(bytes: [UInt8](try Data(contentsOf: url)))
        let name = c["InPage100"] != nil ? "InPage100" : "InPage300"
        let original = c[name]!
        let main = try MainPart(bytes: original)
        #expect(main.bytes() == original, "\(url.lastPathComponent)")
    }

    @Test(arguments: Samples.all)
    func containerRebuildsAndReadsBack(_ url: URL) throws {
        let c = try CompoundFile(bytes: [UInt8](try Data(contentsOf: url)))
        let back = try CompoundFile(bytes: try c.bytes())
        #expect(back.parts.count == c.parts.count)
        let a = Dictionary(uniqueKeysWithValues: c.parts.map { ($0.name, $0.data) })
        let b = Dictionary(uniqueKeysWithValues: back.parts.map { ($0.name, $0.data) })
        #expect(a == b, "\(url.lastPathComponent)")
        #expect(back.rootModified == c.rootModified)
    }

    /// Full-edition files (odd format versions from 11) carry a section table after the colour list; it is read,
    /// written back, and left out when the file is given a version without one.
    @Test func fullEditionSectionTable() throws {
        let full = try Samples.all.compactMap { url -> MainPart? in
            let c = try CompoundFile(bytes: [UInt8](try Data(contentsOf: url)))
            guard let part = c["InPage300"] else { return nil }
            let m = try MainPart(bytes: part)
            return m.version & 1 == 1 && m.version >= 11 ? m : nil
        }
        guard Samples.present else { return }
        #expect(full.count >= 2)
        for m in full {
            #expect(m.sectionTable?.count == 1800 && m.sectionValues?.count == 6)
            #expect(m.sectionTable.map { Array($0[0..<6]) } == [1, 0, 1, 0, 0, 0])  // section 1 from page 1
            var even = m
            even.version = 20
            #expect(even.bytes().count == m.bytes().count - 1806)
            #expect(try MainPart(bytes: even.bytes()).sectionTable == nil)
        }
    }

    @Test func documentInfoAuthorField() throws {
        var info = DocumentInfo()
        info[field: 1] = "someone"
        #expect(info.bytes.count == 1316)
        #expect(info[field: 1] == "someone")
        #expect(info.bytes[256] == UInt8(ascii: "s"))
    }
}
