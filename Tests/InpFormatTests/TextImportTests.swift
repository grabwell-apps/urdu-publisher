import Foundation
import Testing
@testable import InpFormat

/// Import Text: encodings told apart from the bytes, line ends as paragraph marks, InPage's letter fixes.
@Suite struct TextImportTests {
    let urdu = "اردو کی کتاب\nدوسری سطر"
    var expected: [UInt16] { Array(urdu.replacingOccurrences(of: "\n", with: "\r").utf16) }

    @Test func utf8() {
        let r = TextImport.decode(Array(urdu.utf8))
        #expect(r.encoding == .utf8 && r.units == expected)
        #expect(TextImport.decode([0xEF, 0xBB, 0xBF] + Array(urdu.utf8)).units == expected)
    }

    @Test func utf16WithAndWithoutMark() {
        let le = Array(urdu.utf16).flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] }
        #expect(TextImport.decode([0xFF, 0xFE] + le).units == expected)
        #expect(TextImport.decode(le, fileExtension: "uni").units == expected)
        #expect(TextImport.decode(le).encoding == .utf16LE)
        let be = Array(urdu.utf16).flatMap { [UInt8($0 >> 8), UInt8($0 & 0xFF)] }
        #expect(TextImport.decode([0xFE, 0xFF] + be).units == expected)
    }

    @Test func lineEnds() {
        let r = TextImport.decode(Array("one\r\ntwo\nthree\rfour".utf8))
        #expect(String(decoding: r.units, as: UTF16.self) == "one\rtwo\rthree\rfour")
        #expect(r.encoding == .windowsLatin)
    }

    @Test func windowsArabic() {
        // "سلام" in code page 1256: س D3, ل E1, ا C7, م E3.
        let r = TextImport.decode([0xD3, 0xE1, 0xC7, 0xE3, 0x20, 0xD3, 0xE1, 0xC7, 0xE3])
        #expect(r.encoding == .windowsArabic)
        #expect(String(decoding: r.units, as: UTF16.self) == "سلام سلام")
    }

    @Test func inpagePairsAndLetterFixes() {
        var b: [UInt8] = []
        for _ in 0..<3 { b += [0x04, 0xC7, 0x20] }
        let r = TextImport.decode(b)
        #expect(r.encoding == .inpage8bit)
        #expect(r.units.contains { (0x0600...0x06FF).contains($0) })
        var u: [UInt16] = [0x0621, 0x0628, 0x20, 0x0621, 0x20, 0x06D2, 0x0628, 0x06D2, 0x0D]
        TextImport.fixHamzaAndYeh(&u)
        #expect(u == [0x0626, 0x0628, 0x20, 0x0621, 0x20, 0x06CC, 0x0628, 0x06D2, 0x0D])
    }
}
