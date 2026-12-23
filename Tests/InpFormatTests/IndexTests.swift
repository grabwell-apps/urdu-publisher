import Foundation
import Testing
@testable import Composer
@testable import InpFormat

/// Index entries and the generated table of contents.
@Suite struct IndexTests {
    @Test func fieldsAreReadAndHidden() {
        let u = Array("ab{ XE \"Lahore:Old city\" }cd { XE \"Karachi\" } { XE bad }".utf16)
        let m = IndexEntries.markers(in: u)
        #expect(m.map(\.main) == ["Lahore", "Karachi"] && m.map(\.sub) == ["Old city", ""])
        #expect(m[0].range == 2..<26)
        let masked = IndexEntries.masked(u)
        #expect(masked[2..<26].allSatisfy { $0 == 0x200B } && masked[0] == 0x61 && masked[26] == 0x63)
        #expect(IndexEntries.text(main: "a:b", sub: "") == Array("{ XE \"ab\" }".utf16))
        #expect(IndexEntries.marker(around: 5, in: u)?.main == "Lahore" && IndexEntries.marker(around: 2, in: u) == nil)
    }

    /// Marking takes no room: every line keeps its break, those after the field moved along by its length.
    @Test func markingMovesNoLine() throws {
        guard var (main, cal) = try TableTests.setUp("two-page-native.inp") else { return }
        let before = main.storedStories.flatMap { $0.frames.flatMap(\.lines) }
        let u = main.textUnits
        // After the first space past position 60.
        let at = (60..<u.count).first { u[$0] == 0x20 }!
        let r = try IndexEntries.mark(main: "test", sub: "", after: at, in: &main, calibration: cal)
        let after = main.storedStories.flatMap { $0.frames.flatMap(\.lines) }
        #expect(before.count == after.count)
        #expect(zip(before, after).allSatisfy { b, a in
            a.textStart == (b.textStart > at ? b.textStart + r.count : b.textStart)
        })
    }

    @Test func markAllAndGenerate() throws {
        guard let url = Samples.named("two-page-native.inp") else { return }
        var f = try ComposerTests.load(url)
        let cal = FormattingTests.calibration(f.main)
        let word = "اشاعت"
        let count = f.main.textUnits.count
        let n = try IndexEntries.markAll(main: word, sub: "", in: &f.main, calibration: cal)
        #expect(n > 1)
        let fields = IndexEntries.markers(in: f.main.textUnits)
        #expect(fields.count == n && f.main.textUnits.count == count + n * IndexEntries.text(main: word, sub: "").count)
        // A second Mark All adds nothing.
        #expect(try IndexEntries.markAll(main: word, sub: "", in: &f.main, calibration: cal) == 0)
        try IndexEntries.mark(main: word, sub: "ذیلی", after: 10, in: &f.main, calibration: cal)
        try IndexEntries.mark(main: "Alpha", sub: "", after: 20, in: &f.main, calibration: cal)
        let r = PageRenderer(file: try InpFile(bytes: try f.bytes()))
        let entries = GeneratedList.indexEntries(r)
        // Urdu alphabetical order (Urdu entries before Latin ones), each main entry before its sub entries.
        #expect(entries.map(\.text) == [word, word, "Alpha"] && entries.map(\.sub) == [nil, "ذیلی", nil])
        #expect(entries[1].pages == ["1", "2"] || entries[1].pages == ["1"])
        let text = String(decoding: GeneratedList.text(entries, kind: .index), as: UTF16.self)
        #expect(text.hasPrefix(word + "\t1") && text.contains("\r\tذیلی\t1\rAlpha\t1\r"))
        if entries[0].pages.count == 2 { #expect(text.hasPrefix(word + "\t1\u{060C} 2\r")) }
        let clip = try #require(try GeneratedList.clip(entries, kind: .index, from: f.main))
        #expect(clip.units == GeneratedList.text(entries, kind: .index))
        // Pasted, the index is found as one, and a second one replaces it.
        try Formatter.paste(clip, over: 0..<0, in: &f.main, calibration: cal)
        #expect(GeneratedList.existing(.index, in: f.main) == 0..<clip.units.count)
    }

    @Test func tableOfContents() throws {
        guard let url = Samples.named("two-page-native.inp") else { return }
        var f = try ComposerTests.load(url)
        let cal = FormattingTests.calibration(f.main)
        var c = ParaChange()
        c.contentsEntry = true
        // The first paragraph with text.
        let u = f.main.textUnits
        let a = (0..<u.count).first { u[$0] > 0x20 }!
        var b = a
        while u[b] != 0x0D { b += 1 }
        var a0 = a
        while a0 > 0 && u[a0 - 1] != 0x0D { a0 -= 1 }
        try Formatter.apply(c, to: a0..<(b + 1), in: &f.main, calibration: cal)
        let r = PageRenderer(file: try InpFile(bytes: try f.bytes()))
        let entries = GeneratedList.contentsEntries(r, main: f.main)
        #expect(entries.count == 1 && entries[0].pages == ["1"])
        let clip = try #require(try GeneratedList.clip(entries, kind: .contents, from: f.main))
        // The line takes a "TOC <style>" style, carried with the clip by name.
        let style = try #require(f.main.styleList.first { $0.slot == r.runs[0].style })
        #expect(clip.styles.contains { $0.name == "TOC " + style.name })
        try Formatter.paste(clip, over: 0..<0, in: &f.main, calibration: cal)
        let first = FormatResolver(f.main).runs[0]
        #expect(first.para.generated == 2 && !first.para.contentsEntry)
        #expect(f.main.styleList.contains { $0.name == "TOC " + style.name })
        #expect(ContentsCheck.scan(f.main).generated == 1)
    }
}
