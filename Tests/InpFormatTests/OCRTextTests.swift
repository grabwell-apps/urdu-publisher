import CoreGraphics
import Foundation
import Testing
@testable import Composer

/// Recognise Text in Picture: Arabic letter forms to Urdu, lines into paragraphs in reading order.
@Suite struct OCRTextTests {
    @Test func urduLetters() {
        #expect(OCRText.urduLetters("كتاب علي ٣") == "کتاب علی ۳")
        #expect(OCRText.urduLetters("مدرسه") == "مدرسہ")
    }

    @Test func readingOrderAndParagraphs() {
        // Two rows of a right-to-left page (y up): the right piece of each row comes first; a wide blank starts
        // a new paragraph.
        let lines: [(text: String, box: CGRect)] = [
            ("دوسرا", CGRect(x: 0.1, y: 0.80, width: 0.35, height: 0.04)),
            ("پہلا", CGRect(x: 0.5, y: 0.80, width: 0.40, height: 0.04)),
            ("تیسرا", CGRect(x: 0.1, y: 0.75, width: 0.80, height: 0.04)),
            ("نیا", CGRect(x: 0.1, y: 0.60, width: 0.80, height: 0.04)),
        ]
        #expect(OCRText.paragraphs(lines, rightToLeft: true) == "پہلا دوسرا تیسرا\nنیا")
    }

    @Test func tesseractParagraphs() {
        #expect(OCRText.paragraphs(tesseract: "ایک\nدو\n\nتین\n\u{000C}") == "ایک دو\nتین")
    }
}
