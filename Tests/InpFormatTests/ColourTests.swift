import Foundation
import Testing
@testable import Composer
@testable import InpFormat

/// The document's colour list: reading every entry back unchanged, and InPage's rules for adding, changing,
/// removing and importing colours.
@Suite struct ColourTests {
    @Test func entriesReadAndWriteUnchanged() throws {
        for url in Samples.all {
            let m = try ComposerTests.load(url).main
            guard let raw = m.colours, raw.allSatisfy({ $0.count == DocColour.entrySize }) else { continue }
            for (i, e) in raw.enumerated() {
                let c = DocColour(entry: e)
                // Bytes past the name's ending zero may hold leftovers; everything else must come back.
                var a = e, b = c.entry
                let end = 6 + 2 * min(31, c.name.utf16.count + 1)
                for k in end..<70 { a[k] = 0; b[k] = 0 }
                #expect(a == b, "\(url.lastPathComponent) colour \(i)")
            }
        }
    }

    @Test func conversionMatchesTheStoredBasicColours() {
        var red = DocColour(name: "x", red: 255, green: 0, blue: 0)
        #expect([red.cyan, red.magenta, red.yellow, red.black] == [0, 255, 255, 0])
        let gray = DocColour(name: "x", red: 128, green: 128, blue: 128)
        #expect([gray.cyan, gray.magenta, gray.yellow] == [0, 0, 0] && gray.black == 127)
        red.black = 0; red.cyan = 255; red.magenta = 0; red.yellow = 255
        red.setRGBFromCMYK()
        #expect([red.red, red.green, red.blue] == [0, 255, 0])
    }

    @Test func addModifyRemoveFollowInPagesRules() throws {
        guard let url = Samples.named("two-page-native.inp") else { return }
        var file = try ComposerTests.load(url)
        let count = file.main.colours!.count
        #expect(throws: ColourError.nameUsed("red")) { try file.main.addColour(DocColour(name: "red")) }
        #expect(throws: ColourError.nameEmpty) { try file.main.addColour(DocColour(name: "   ")) }
        let slot = try file.main.addColour(DocColour(name: "A very long colour name that goes on", red: 10, green: 20, blue: 30))
        #expect(slot == count && file.main.documentColours[slot].name == "A very long colour name ")
        #expect(throws: ColourError.fixed("White")) { try file.main.modifyColour(1, to: DocColour(name: "x")) }
        #expect(throws: ColourError.fixed("Black")) { try file.main.removeColour(2) }
        var teal = DocColour(name: "ignored", mode: 1)
        teal.cyan = 255; teal.black = 0; teal.setRGBFromCMYK()
        try file.main.modifyColour(slot, to: teal)
        let changed = file.main.documentColours[slot]
        #expect(changed.name == "A very long colour name " && changed.mode == 1 && changed.red == 0 && changed.green == 255)
        // Black (2) is the text colour here: used. The new colour isn't: removing empties its name, keeps the slot.
        let used = file.main.colourUsage()
        #expect(used.contains(2) && !used.contains(slot))
        try file.main.removeColour(slot)
        #expect(file.main.colours!.count == count + 1 && file.main.documentColours[slot].isRemoved)
        // A removed colour's name can be used again, and the list survives a save.
        try file.main.addColour(DocColour(name: "A very long colour name "))
        let back = try InpFile(bytes: try file.bytes())
        #expect(back.main.colours == file.main.colours)
    }

    @Test func usedColoursCantBeRemoved() throws {
        guard let url = Samples.named("two-page-master-red.inp") else { return }
        var m = try ComposerTests.load(url).main
        let red = m.documentColours.firstIndex { $0.name == "Red" }!
        #expect(m.colourUsage().contains(red))
        #expect(throws: ColourError.inUse("Red")) { try m.removeColour(red) }
    }

    @Test func importAddsMissingColoursByName() throws {
        guard let small = Samples.named("AboutFaiz-native-saved.inp"), let big = Samples.named("lite-sample-1.inp") else { return }
        var m = try ComposerTests.load(small).main
        let other = try ComposerTests.load(big).main
        let before = m.colours!.count
        let added = try m.importColours(from: other)
        #expect(before == 10 && added.count == 91 && m.colours!.count == 101)
        #expect(added.first == "90% Black" && !added.contains("Red"))
        #expect(try m.importColours(from: other).isEmpty)
    }
}

extension ColourTests {
    /// The new-document colour list is the one InPage 3 gave the two-page samples.
    @Test func newDocumentColoursMatchInPage3() throws {
        guard let url = Samples.named("two-page-native.inp") else { return }
        let m = try InpFile(contentsOf: url).main
        let ours = DocColour.newDocumentEntries, theirs = m.colours ?? []
        #expect(ours.count == theirs.count)
        // Units after a name's ending zero hold leftovers in InPage's files; ours are zero.
        let a = ours.map { DocColour(entry: $0) }, b = theirs.map { DocColour(entry: $0) }
        #expect(a.map(\.name) == b.map(\.name))
        #expect(zip(a, b).allSatisfy { $0.kept == $1.kept && $0.mode == $1.mode && $0.red == $1.red && $0.green == $1.green
            && $0.blue == $1.blue && $0.isNone == $1.isNone && $0.cyan == $1.cyan && $0.magenta == $1.magenta
            && $0.yellow == $1.yellow && $0.black == $1.black })
    }
}
