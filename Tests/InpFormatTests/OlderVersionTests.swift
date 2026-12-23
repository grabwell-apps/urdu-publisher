import Foundation
import Testing
@testable import InpFormat

/// Save a Copy for InPage 3.
@Suite struct OlderVersionTests {
    @Test(arguments: Samples.all)
    func copiesReadBack(_ url: URL) throws {
        guard let f = try? InpFile(contentsOf: url), f.main.isUnicodeText else { return }
        var copy = f
        let (part, report) = f.main.forInPage3()
        copy.main = part
        let back = try InpFile(bytes: try copy.bytes())
        #expect(back.main.isInPage3Form)
        #expect(back.main.textUnits == f.main.textUnits)
        #expect(back.main.text.runs.count == f.main.text.runs.count)
        print("older: \(url.lastPathComponent) version \(report.oldVersion) text \(String(report.oldTextVersion, radix: 16)) lite \(report.wasLite)")
    }

    @Test func characterStylesBecomeOwnFormatting() throws {
        guard let url = Samples.named("two-page-native.inp") else { return }
        var main = try InpFile(contentsOf: url).main
        let slot = try main.setCharStyle(slot: nil, name: "Big", key: nil, base: 0,
                                         set: [Record(code: 0x7F00, u32: 48000), Record(code: 0x7F04, u16: 1)])
        // Name the style on the first run, which sets its own size.
        guard case .parsed(var recs) = main.text.runs[0].records else { return }
        recs.removeAll { $0.code == 0x0004 || $0.code == 0x7F04 }
        recs.append(Record(code: 0x0004, u32: UInt32(slot)))
        let ownSize = recs.first { $0.code == 0x7F00 }
        main.text.runs[0].records = .parsed(recs)
        #expect(main.text.version >= 0x30004)

        let (part, report) = main.forInPage3()
        #expect(report.runsFlattened == 1 && report.characterStyles == 1)
        #expect(part.text.secondStyles == nil && part.text.version == 0x30002)
        let out = part.text.runs[0].records
        #expect(MainPart.charStyleReference(out) == 0)
        #expect(out.first(0x7F04)?.u16 == 1)                       // from the style
        #expect(out.first(0x7F00) == (ownSize ?? Record(code: 0x7F00, u32: 48000)))   // the run's own size stays
    }
}
