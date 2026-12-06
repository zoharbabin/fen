@testable import FenCore
import Foundation
import Testing

@Suite("Word count")
struct WordCountTests {
    @Test("Matches the Character-based split it replaced", arguments: [
        "",
        "   ",
        "one",
        "one two  three\tfour\nfive\r\nsix\n\n\nseven",
        "tabs\tand\u{00A0}nbsp\u{2003}em-space words",
        "# Heading\n\n- item one\n- item two\n\n`code span` and **bold**",
        "日本語 の テキスト\u{3000}です",
        "emoji 👩‍👩‍👧 family 🇮🇱 flag e\u{301}clair",
        "trailing space ",
        " leading space",
    ])
    func matchesSplit(text: String) {
        let expected = text.split { $0.isWhitespace || $0.isNewline }.count
        #expect(WordCount.count(in: text) == expected)
    }

    @Test("A large note counts in well under the time the Character split took")
    func largeNoteIsFast() {
        let text = String(
            repeating: "Paragraph of **markdown** text with `code` and a [link](https://example.com).\n\n",
            count: 20000
        )
        let start = ContinuousClock.now
        let count = WordCount.count(in: text)
        let elapsed = ContinuousClock.now - start
        #expect(count == 20000 * 9)
        #expect(elapsed < .milliseconds(100), "took \(elapsed)")
    }
}
