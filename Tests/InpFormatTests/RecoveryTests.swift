import Foundation
import Testing
@testable import InpFormat

/// Open in Recovery Mode: what can be saved from damaged files.
@Suite struct RecoveryTests {
    private func sampleBytes() -> [UInt8]? {
        guard let url = Samples.named("two-page-native.inp"), let d = try? Data(contentsOf: url) else { return nil }
        return [UInt8](d)
    }

    /// The longest stretch of `a` also found in `b` is at least `n` long (checked on a few windows of `a`).
    private func shares(_ a: [UInt16], _ b: [UInt16], _ n: Int) -> Bool {
        guard a.count >= n else { return false }
        let hay = String(decoding: b, as: UTF16.self)
        for start in stride(from: 0, to: a.count - n, by: max(1, (a.count - n) / 8)) {
            let piece = String(decoding: a[start..<start + n], as: UTF16.self)
            if hay.contains(piece) { return true }
        }
        return false
    }

    @Test func intactFileNeedsNothing() throws {
        let b = try NewDocument.make(NewDocumentSettings()).bytes()
        guard case .intact = Recovery.recover(b) else { Issue.record("expected intact"); return }
    }

    @Test func leftoverBytesAreIgnored() throws {
        guard let b = sampleBytes() else { return }
        let f = try InpFile(bytes: b)
        var c = f.container
        c["InPage300"] = f.main.bytes() + [1, 2, 3, 4, 5, 6, 7]
        guard case .repaired(let r, let notes) = Recovery.recover(try c.bytes()) else {
            Issue.record("expected a repaired document"); return
        }
        #expect(r.main.textUnits == f.main.textUnits)
        #expect(notes.contains { $0.contains("ignored") })
    }

    @Test func truncatedFileKeepsItsText() throws {
        guard let b = sampleBytes() else { return }
        let text = try InpFile(bytes: b).main.textUnits
        let cut = Array(b[0..<(b.count * 6 / 10)])
        #expect((try? InpFile(bytes: cut)) == nil)
        switch Recovery.recover(cut) {
        case .repaired(let f, _):
            #expect(shares(text, f.main.textUnits, 30))
        case .textOnly(let t, _):
            #expect(shares(text, t, 30))
        default:
            Issue.record("nothing recovered")
        }
    }

    @Test func textIsFoundAmongNoise() {
        let urdu = Array("یہ ایک آزمائشی جملہ ہے۔".utf16), english = Array("This sentence is long enough to count as English text here.".utf16)
        var b: [UInt8] = (0..<301).map { UInt8(($0 * 37) % 251) }
        for u in urdu + [0x0D] + english { b += [UInt8(u & 0xFF), UInt8(u >> 8)] }
        b += (0..<99).map { UInt8(($0 * 13) % 7) }
        guard case .textOnly(let t, _) = Recovery.recover(b) else { Issue.record("expected text"); return }
        let s = String(decoding: t, as: UTF16.self)
        #expect(s.contains(String(decoding: urdu, as: UTF16.self)))
        #expect(s.contains(String(decoding: english, as: UTF16.self)))
    }

    @Test func otherEditionStaysRefused() throws {
        var f = NewDocument.make(NewDocumentSettings())
        f.main.arabicMarker = Array("InPage Hindi Document ".utf8)
        guard case .failed(.otherEdition) = Recovery.recover(try f.bytes()) else {
            Issue.record("expected a refusal"); return
        }
    }
}
