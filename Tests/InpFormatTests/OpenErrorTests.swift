import Foundation
import Testing
@testable import InpFormat

/// What the reader says about files it can't open: each kind of failure has its own error.
@Suite struct OpenErrorTests {
    private func newFileBytes() throws -> [UInt8] { try NewDocument.make(NewDocumentSettings()).bytes() }

    private func error(_ bytes: [UInt8]) -> InpError? {
        do { _ = try InpFile(bytes: bytes); return nil } catch let e as InpError { return e } catch { return nil }
    }

    @Test func notAnInPageFile() {
        #expect(error(Array("Just some text, not a document.".utf8)) == .notCompoundFile)
        #expect(error([]) == .notCompoundFile)
    }

    @Test func compoundFileWithoutMainPart() throws {
        let c = CompoundFile(parts: [(name: "Something", data: [1, 2, 3, 4])])
        #expect(error(try c.bytes()) == .noMainPart)
    }

    /// Another language edition writes another marker; InPage's Urdu edition refuses the file.
    @Test func otherEditionMarker() throws {
        var f = NewDocument.make(NewDocumentSettings())
        f.main.arabicMarker = Array("InPage Hindi Document ".utf8)
        #expect(f.main.arabicMarker.count == 22)
        #expect(error(try f.bytes()) == .otherEdition)
    }

    @Test func damagedMainPart() throws {
        let f = NewDocument.make(NewDocumentSettings())
        var c = f.container
        let main = f.main.bytes()
        c["InPage300"] = Array(main[0..<(main.count / 2)])
        if c["DocumentInfo"] == nil { c["DocumentInfo"] = DocumentInfo().bytes }
        let e = error(try c.bytes())
        switch e {
        case .truncated, .malformed: break
        default: Issue.record("expected a damaged-file error, got \(String(describing: e))")
        }
    }

    @Test func goodFileOpens() throws {
        #expect(error(try newFileBytes()) == nil)
    }
}
