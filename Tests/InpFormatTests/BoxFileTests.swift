import Foundation
import Testing
@testable import Composer
@testable import InpFormat

/// Save as Box File: words and characters to box, and boxes that sit inside the page picture.
@Suite struct BoxFileTests {
    @Test func pieces() {
        let u = Array("اردو  کی\u{0640}کتاب".utf16)
        #expect(BoxFile.pieces(u, 0..<u.count, characters: false).count == 3)
        let chars = BoxFile.pieces(Array("کِتاب".utf16), 0..<5, characters: true)
        #expect(chars.map(\.count) == [2, 1, 1, 1])        // the kasra stays with its letter
    }

    @Test func boxesOnSample() throws {
        guard let url = Samples.named("two-page-native.inp") else { return }
        let r = PageRenderer(file: try ComposerTests.load(url))
        let pic = try #require(BoxFile.picture(r, page: 0))
        let words = BoxFile.lines(r, page: 0, picture: pic, characters: false)
        let chars = BoxFile.lines(r, page: 0, picture: pic, characters: true)
        #expect(words.count > 300 && chars.count > 2 * words.count)
        for line in words {
            let f = line.split(separator: " ").suffix(5).compactMap { Int($0) }
            #expect(f.count == 5)
            #expect(f[0] >= 0 && f[0] < f[2] && f[2] <= pic.width && f[1] >= 0 && f[1] < f[3] && f[3] <= pic.height)
        }
    }
}
