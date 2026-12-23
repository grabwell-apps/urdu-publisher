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
        let dirs = [root, root.appendingPathComponent("khusrau")]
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
    /// All 11 samples when the folder is there (a copy without them, such as the public one, skips this).
    @Test func samplesArePresent() {
        guard Samples.present else { return }
        #expect(Samples.all.count >= 11)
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

    @Test func documentInfoAuthorField() throws {
        var info = DocumentInfo()
        info[field: 1] = "someone"
        #expect(info.bytes.count == 1316)
        #expect(info[field: 1] == "someone")
        #expect(info.bytes[256] == UInt8(ascii: "s"))
    }
}
