@testable import FenCore
import Foundation
import Testing

@Suite("Text stamp")
struct TextStampTests {
    @Test("With an edit count, the stamp follows the count and the length, not the characters")
    func countedStorage() {
        let text = "some text"
        #expect(TextStamp(text: text, generation: 3) == TextStamp(text: text, generation: 3))
        #expect(TextStamp(text: text, generation: 3) != TextStamp(text: text, generation: 4))
        #expect(TextStamp(text: text, generation: 3) != TextStamp(text: text + "!", generation: 3))
    }

    @Test("Without an edit count, the stamp falls back to the text")
    func uncountedStorage() {
        #expect(TextStamp(text: "abc", generation: nil) == TextStamp(text: "abc", generation: nil))
        #expect(TextStamp(text: "abc", generation: nil) != TextStamp(text: "abd", generation: nil))
    }
}
