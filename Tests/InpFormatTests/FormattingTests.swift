import Foundation
import Testing
@testable import Composer
@testable import InpFormat

/// Character and paragraph formatting: only the selected runs change, the text and line lists stay in step, and
/// the file reads back the same.
@Suite struct FormattingTests {
    static func calibration(_ main: MainPart) -> Calibration {
        let r = FormatResolver(main)
        return Calibration.learn(main: main, measurer: TextMeasurer(main, r))
    }

    static func check(_ file: InpFile) throws {
        let textBytes = file.main.text.chunks.reduce(0) { $0 + $1.count }
        #expect(file.main.text.runs.reduce(0) { $0 + Int($1.textLength) } == textBytes)
        // Every run still starts with its head: 01 00 and the length of the records after it.
        for run in file.main.text.runs {
            let b = run.records.encoded
            #expect(b.count >= 6 && b.u16(at: 0) == 1 && Int(b.u32(at: 2)) == b.count - 6)
        }
        for (i, s) in file.main.text.styles.enumerated() where !s.encoded.isEmpty {
            let b = s.encoded
            #expect(s.styleHead?.slot == UInt16(i) && Int(b.u32(at: 8)) == b.count - 12)
        }
        #expect(file.main.text.documentLists.lines.reduce(0) { $0 + Int($1.textLength) } == textBytes)
        let back = try InpFile(bytes: try file.bytes())
        #expect(back.main == file.main)
    }

    static func format(_ main: MainPart, at i: Int) -> TextRun? {
        FormatResolver(main).runs.first { $0.range.contains(i) }
    }

    @Test(arguments: ["two-page-native.inp", "UMA-Vision-native.inp", "AboutFaiz-native-saved.inp"])
    func characterChangeTouchesOnlyTheSelection(_ name: String) throws {
        guard let url = Samples.named(name) else { return }
        var file = try ComposerTests.load(url)
        let units = file.main.textUnits
        let calib = Self.calibration(file.main)
        guard let para = units.firstIndex(of: 0x0D) else { return }
        let range = para + 3..<para + 12
        let before = FormatResolver(file.main).runs
        var change = CharChange()
        change.bold = true
        change.size = 20
        change.spacingPercent = -5
        change.urduFont = "Test Nastaliq"
        try Formatter.apply(change, to: range, in: &file.main, calibration: calib)
        #expect(file.main.textUnits == units)
        let after = FormatResolver(file.main)
        for i in [range.lowerBound, range.upperBound - 1] {
            guard let c = Self.format(file.main, at: i)?.char else { Issue.record("no run"); continue }
            // UMA has runs kept as raw bytes; those are left alone.
            if file.main.text.runs.isEmpty { continue }
            #expect(c.weight == 700 || name.hasPrefix("UMA"))
            #expect(c.size == 20 || name.hasPrefix("UMA"))
            #expect(abs(c.spacing + 1) < 0.001 || name.hasPrefix("UMA"))
            #expect(after.fontNames[c.urduFont] == "Test Nastaliq" || name.hasPrefix("UMA"))
        }
        // Outside the range nothing changed.
        for i in [range.lowerBound - 1, range.upperBound] {
            let old = before.first { $0.range.contains(i) }?.char
            #expect(Self.format(file.main, at: i)?.char == old)
        }
        try Self.check(file)
    }

    @Test func paragraphChangeCoversWholeParagraphs() throws {
        guard let url = Samples.named("two-page-native.inp") else { return }
        var file = try ComposerTests.load(url)
        let units = file.main.textUnits
        let calib = Self.calibration(file.main)
        let marks = units.indices.filter { units[$0] == 0x0D }
        let caret = marks[0] + 10                   // inside the second paragraph
        let oldAlignment = Self.format(file.main, at: marks[0])?.para.alignment
        var change = ParaChange()
        change.alignment = 2
        change.spaceAfter = 6
        change.keepWithNext = true
        try Formatter.apply(change, to: caret..<caret, in: &file.main, calibration: calib)
        let p = Formatter.paragraphRange(units, caret..<caret)
        #expect(p == marks[0] + 1..<marks[1] + 1)
        for run in FormatResolver(file.main).runs where run.range.overlaps(p) {
            #expect(run.para.alignment == 2)
            #expect(run.para.spaceAfter == 6)
            #expect(run.para.keepWithNext)
        }
        // The paragraph before keeps its own alignment.
        #expect(Self.format(file.main, at: marks[0])?.para.alignment == oldAlignment)
        try Self.check(file)
    }

    @Test func runsSplitAndMergeBack() throws {
        guard let url = Samples.named("two-page-native.inp") else { return }
        var file = try ComposerTests.load(url)
        let original = file.main.text.runs
        let units = file.main.textUnits
        guard let para = units.firstIndex(of: 0x0D) else { return }
        let range = para + 3..<para + 12
        let old = Self.format(file.main, at: range.lowerBound)!.char
        var size = CharChange(); size.size = old.size + 7
        try file.main.setRunRecords(range, set: size.records(&file.main))
        #expect(file.main.text.runs.count > original.count)
        // Setting the old size back joins the runs again, when the runs there carried their own size record.
        size.size = old.size
        try file.main.setRunRecords(range, set: size.records(&file.main))
        let ownSize = original.allSatisfy { r in r.records.records.contains { $0.code == 0x7F00 } }
        if ownSize { #expect(file.main.text.runs == original) }
        print("RUNS \(original.count) -> \(file.main.text.runs.count), own size records: \(ownSize)")
    }
}

/// FMT_FILE=/path.inp prints the formatting runs of a saved file (diagnostic, off by default).
@Suite struct FormatDump {
    @Test func dumpRuns() throws {
        guard let path = ProcessInfo.processInfo.environment["FMT_FILE"] else { return }
        let f = try InpFile(bytes: [UInt8](try Data(contentsOf: URL(fileURLWithPath: path))))
        var pos = 0
        for r in f.main.text.runs {
            let n = Int(r.textLength) / 2
            let recs = r.records.records.map { String(format: "%04X=%@", $0.code, $0.value.map { String(format: "%02x", $0) }.joined()) }
            print("RUN \(pos)..<\(pos + n) \(recs.joined(separator: " "))")
            pos += n
        }
    }
}

extension FormatDump {
    /// EQ_RUNS=1 counts neighbouring runs with identical records in each sample (diagnostic).
    @Test func equalNeighbours() throws {
        guard ProcessInfo.processInfo.environment["EQ_RUNS"] != nil else { return }
        for url in Samples.all {
            let f = try ComposerTests.load(url)
            let r = f.main.text.runs
            let n = zip(r, r.dropFirst()).filter { $0.records == $1.records }.count
            print("EQ \(url.lastPathComponent): \(n) of \(max(0, r.count - 1)) neighbours equal")
        }
    }
}

extension FormatDump {
    /// STYLES=1 lists every non-empty style slot of each sample: name, base, record codes (diagnostic).
    @Test func dumpStyles() throws {
        guard ProcessInfo.processInfo.environment["STYLES"] != nil else { return }
        for url in Samples.all {
            let f = try ComposerTests.load(url)
            let r = FormatResolver(f.main)
            let used = Set(f.main.text.runs.compactMap { $0.records.records.first { $0.code == 0x0080 }?.u32 })
            print("STY \(url.lastPathComponent): text version \(String(f.main.text.version, radix: 16)), second table \(f.main.text.secondStyles?.count ?? -1), used \(used.sorted())")
            for (i, s) in f.main.text.styles.enumerated() where !s.records.isEmpty || s.isRaw {
                let codes = s.records.map { rec -> String in
                    rec.code == 0x7FE6 ? "7FE6" : String(format: "%04X=%@", rec.code, rec.value.prefix(8).map { String(format: "%02x", $0) }.joined())
                }
                print("STY   [\(i)] \(r.styleName(i) ?? "-") raw=\(s.isRaw) \(codes.joined(separator: " "))")
            }
        }
    }
}

extension FormatDump {
    /// STYLE_HEX=file:slot prints a style slot's bytes (diagnostic).
    @Test func styleHex() throws {
        guard let spec = ProcessInfo.processInfo.environment["STYLE_HEX"] else { return }
        let parts = spec.split(separator: ":")
        guard let url = Samples.named(String(parts[0])), let slot = Int(parts[1]) else { return }
        let f = try ComposerTests.load(url)
        let b = f.main.text.styles[slot].encoded
        for row in stride(from: 0, to: b.count, by: 32) {
            print("HEX " + b[row..<min(b.count, row + 32)].map { String(format: "%02x", $0) }.joined(separator: " "))
        }
    }
}

extension FormatDump {
    /// HEADS=1 checks the head of every run and style slot: a run starts 01 00 + a 4-byte length of the bytes after
    /// it; a style slot starts 01 00, key, slot, 01 00, then a 4-byte length of the bytes after it (diagnostic).
    @Test func checkHeads() throws {
        guard ProcessInfo.processInfo.environment["HEADS"] != nil else { return }
        for url in Samples.all {
            let f = try ComposerTests.load(url)
            var runOK = 0, runBad = 0, styleOK = 0, styleBad: [String] = []
            for run in f.main.text.runs {
                let b = run.records.encoded
                if b.count >= 6 && b.u16(at: 0) == 1 && Int(b.u32(at: 2)) == b.count - 6 { runOK += 1 } else { runBad += 1 }
            }
            for (i, s) in f.main.text.styles.enumerated() {
                let b = s.encoded
                guard !b.isEmpty else { continue }
                if b.count >= 12 && b.u16(at: 0) == 1 && Int(b.u16(at: 4)) == i && b.u16(at: 6) == 1
                    && Int(b.u32(at: 8)) == b.count - 12 { styleOK += 1 }
                else { styleBad.append("\(i):" + b.prefix(12).map { String(format: "%02x", $0) }.joined() + " n=\(b.count)") }
            }
            print("HEADS \(url.lastPathComponent): runs \(runOK) ok \(runBad) other; styles \(styleOK) ok \(styleBad)")
        }
    }
}

extension FormatDump {
    /// OBJ7E=1 lists the 0x7E05/06/07/0D/0E/15 values on every object of each sample, and any 0x7F9A/9B/98/99/9F/93
    /// records in runs and styles (diagnostic).
    @Test func border7E() throws {
        guard ProcessInfo.processInfo.environment["OBJ7E"] != nil else { return }
        let codes: Set<UInt16> = [0x7E05, 0x7E06, 0x7E07, 0x7E0D, 0x7E0E, 0x7E15]
        let para: Set<UInt16> = [0x7F93, 0x7F98, 0x7F99, 0x7F9A, 0x7F9B, 0x7F9F]
        for url in Samples.all {
            let f = try ComposerTests.load(url)
            for g in f.main.groups { for o in g.objects {
                let hits = o.records.records.filter { codes.contains($0.code) }
                if !hits.isEmpty { print("O7E \(url.lastPathComponent) kind \(o.kind): " + hits.map { String(format: "%04X=%@", $0.code, $0.value.map { String(format: "%02x", $0) }.joined()) }.joined(separator: " ")) }
            } }
            var n = 0
            for r in f.main.text.runs { for rec in r.records.records where para.contains(rec.code) {
                n += 1; if n < 6 { print("P7F \(url.lastPathComponent) run " + String(format: "%04X=%@", rec.code, rec.value.map { String(format: "%02x", $0) }.joined())) }
            } }
            if ProcessInfo.processInfo.environment["OBJ7E"] == "shapes" {
                for g in f.main.groups { for o in g.objects where o.kind == 4 {
                    print("SHAPE \(url.lastPathComponent): " + o.records.records.map { String(format: "%04X=%@", $0.code, $0.value.map { String(format: "%02x", $0) }.joined()) }.joined(separator: " "))
                } }
                continue
            }
            for (i, s) in f.main.text.styles.enumerated() { for rec in s.styleBody.records where para.contains(rec.code) && rec.code != 0x7F93 {
                print("S7F \(url.lastPathComponent) style \(i) " + String(format: "%04X=%@", rec.code, rec.value.map { String(format: "%02x", $0) }.joined()))
            } }
        }
    }
}

extension FormatDump {
    /// CTRL=1 counts control characters in each sample's text (diagnostic).
    @Test func controlCharacters() throws {
        guard ProcessInfo.processInfo.environment["CTRL"] != nil else { return }
        for url in Samples.all {
            let u = try ComposerTests.load(url).main.textUnits
            var c: [UInt16: Int] = [:]
            for x in u where x < 0x20 { c[x, default: 0] += 1 }
            print("CTRL \(url.lastPathComponent): " + c.sorted { $0.key < $1.key }.map { String(format: "%02X×%d", $0.key, $0.value) }.joined(separator: " "))
        }
    }
}

extension FormatDump {
    /// COLOURS=1 lists each sample's colour list (diagnostic).
    @Test func colourNames() throws {
        guard ProcessInfo.processInfo.environment["COLOURS"] != nil else { return }
        for url in Samples.all {
            let m = try ComposerTests.load(url).main
            print("COLOURS \(url.lastPathComponent): " + m.colourList.enumerated().map { "\($0.offset)=\($0.element.name)" }.joined(separator: " "))
            // COLOURS=2 also prints each entry's bytes outside the name (0–5 and 70–77).
            if ProcessInfo.processInfo.environment["COLOURS"] == "2" {
                for (i, e) in (m.colours ?? []).enumerated() {
                    let hex = { (r: Range<Int>) in r.filter { $0 < e.count }.map { String(format: "%02x", e[$0]) }.joined(separator: " ") }
                    print("  \(i) [\(e.count)] \(hex(0..<6)) | \(hex(70..<78)) \(m.colourList[i].name)")
                }
            }
        }
    }
}
