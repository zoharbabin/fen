import AppKit
@testable import FenCore
import Foundation
import Highlightr
import Testing

/// `MarkdownNSTextView.currentText` hands every caller between two edits the same Swift string, so
/// the editor's "did the text change" checks are identity checks. On a 5 MB note a real `==`
/// against a copy of the text takes about 200 ms, and the editor ran dozens of them while the note
/// opened.
@Suite("Editor current text")
struct EditorCurrentTextTests {
    @MainActor
    private func makeTextView(text: String) -> (MarkdownNSTextView, CodeAttributedString) {
        let storage = CodeAttributedString()
        storage.language = nil // no highlighting: these tests only watch the characters
        let layoutManager = NSLayoutManager()
        storage.addLayoutManager(layoutManager)
        let container = NSTextContainer(size: NSSize(width: 400, height: CGFloat.greatestFiniteMagnitude))
        layoutManager.addTextContainer(container)
        let textView = MarkdownNSTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 300), textContainer: container)
        textView.setCurrentText(text)
        return (textView, storage)
    }

    @Test("The text follows every edit, so a cached string is never stale")
    @MainActor
    func followsEdits() {
        let (textView, storage) = makeTextView(text: "one")
        #expect(textView.currentText == "one")
        storage.replaceCharacters(in: NSRange(location: 3, length: 0), with: " two")
        #expect(textView.currentText == "one two")
        storage.replaceCharacters(in: NSRange(location: 0, length: 3), with: "1")
        #expect(textView.currentText == "1 two")
        textView.string = "replaced"
        #expect(textView.currentText == "replaced")
    }

    @Test("Only an edit that changes the characters moves the generation")
    @MainActor
    func generationCountsCharacterEdits() {
        let (textView, storage) = makeTextView(text: "some text")
        let before = storage.editGeneration
        storage.addAttribute(.foregroundColor, value: NSColor.red, range: NSRange(location: 0, length: 4))
        #expect(storage.editGeneration == before, "an attribute change is not a text change")
        storage.replaceCharacters(in: NSRange(location: 0, length: 0), with: "x")
        #expect(storage.editGeneration != before)
        #expect(textView.currentText == "xsome text")
    }

    @Test("Reading a multi-megabyte text twice compares by identity, not by content")
    @MainActor
    func repeatedReadsAreCheap() {
        let line = "Some **bold** text and `code` with a [link](https://example.com), and é words. "
        let text = String(repeating: line + "\n", count: 40000)
        let (textView, _) = makeTextView(text: text)
        #expect(textView.currentText.utf16.count > 3_000_000)
        let started = ContinuousClock.now
        var equal = 0
        for _ in 0 ..< 100 where textView.currentText == textView.currentText {
            equal += 1
        }
        let elapsed = ContinuousClock.now - started
        #expect(equal == 100)
        // A content compare costs 200 ms or more each. An identity check costs microseconds.
        #expect(elapsed < .seconds(1), "100 reads took \(elapsed)")
    }
}
