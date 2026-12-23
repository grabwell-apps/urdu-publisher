import Testing
@testable import Composer

/// Find and Replace.
@Suite struct TextSearchTests {
    let text = Array("Urdu اردو، urdu! اردوزبان".utf16)
    var all: Range<Int> { 0..<text.count }

    @Test func caseAndWords() {
        let u = Array("urdu".utf16)
        #expect(TextSearch.all(u, in: text, within: all).count == 2)
        #expect(TextSearch.all(u, in: text, within: all, options: .init(matchCase: true)).count == 1)
        let urdu = Array("اردو".utf16)
        #expect(TextSearch.all(urdu, in: text, within: all).count == 2)
        // "اردوزبان" is one word, so a whole-word search finds only the first.
        #expect(TextSearch.all(urdu, in: text, within: all, options: .init(wholeWord: true)).count == 1)
    }

    @Test func backwardsAndContext() {
        let urdu = Array("اردو".utf16)
        let last = TextSearch.find(urdu, in: text, within: all, from: text.count, backwards: true)
        #expect(last?.lowerBound == 17)
        let r = TextSearch.find(urdu, in: text, within: all, from: 0)!
        #expect(TextSearch.context(of: r, in: text, within: all).hasPrefix("Urdu اردو"))
    }
}
