@testable import FenCore
import Foundation
import Testing

@Suite("String byte search")
struct StringByteSearchTests {
    @Test("Finds a needle anywhere and agrees with contains for plain text", arguments: [
        ("a < b", "<", true), ("no markup", "<", false), ("", "<", false), ("<", "<", true),
        ("[[wiki]]", "[[", true), ("[ [", "[[", false), ("x[", "[[", false), ("abc[[", "[[", true),
        ("[[abc", "[[", true), ("é — [[ link", "[[", true), ("é — [ link", "[[", false),
    ])
    func matchesContains(haystack: String, needle: String, expected: Bool) {
        #expect(haystack.containsASCII(needle) == expected)
        #expect(haystack.containsASCII(needle) == haystack.contains(needle))
    }

    @Test("A needle that overlaps itself is still found")
    func overlappingNeedle() {
        #expect("[[[".containsASCII("[["))
        #expect("a[[[b".containsASCII("[[["))
        #expect(!"a[[b".containsASCII("[[["))
    }

    @Test("A raw HTML opener followed by a combining mark still counts as raw HTML")
    @MainActor
    func combiningMarkAfterAngle() {
        let text = "text <\u{0301}script>alert(1)</script>"
        #expect(HTMLSanitizer.mayContainRawHTML(text), "the sanitizer must run, because cmark treats this `<` as HTML")
    }

    @Test("A 5 MB note is searched in milliseconds")
    func largeNote() {
        let text = String(repeating: "Some **bold** text and `code`, with é — words.\n", count: 100_000)
        let started = ContinuousClock.now
        var found = 0
        for _ in 0 ..< 20 where text.containsASCII("<") || text.containsASCII("[[") {
            found += 1
        }
        let elapsed = ContinuousClock.now - started
        #expect(found == 0)
        #expect(elapsed < .seconds(1), "40 searches took \(elapsed)")
    }
}
