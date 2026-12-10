@testable import FenCore
import Foundation
import Observation
import Testing

/// `MarkdownDocument.text` is observed by hand (no `String` compare on every write), so check it
/// still drives SwiftUI: a read registers, a write notifies.
@Suite("Markdown document observation")
struct MarkdownDocumentObservationTests {
    private final class Flag: @unchecked Sendable { var fired = false }

    @Test("Writing text notifies an observer that read it")
    func writeNotifies() {
        let document = MarkdownDocument(text: "before")
        let flag = Flag()
        withObservationTracking { _ = document.text } onChange: { flag.fired = true }
        document.text = "after"
        #expect(flag.fired)
        #expect(document.text == "after")
    }

    @Test("A document opened from data starts with that text and still notifies")
    func initFromTextKeepsObservation() {
        let document = MarkdownDocument(text: "start")
        #expect(document.text == "start")
        let flag = Flag()
        withObservationTracking { _ = document.text } onChange: { flag.fired = true }
        document.text += "!"
        #expect(flag.fired && document.text == "start!")
    }

    @Test("Every write to the text moves the revision, and an observer of the revision is notified")
    func revisionFollowsWrites() {
        let document = MarkdownDocument(text: "start")
        let first = document.textRevision
        let flag = Flag()
        withObservationTracking { _ = document.textRevision } onChange: { flag.fired = true }
        document.text = "start!"
        #expect(flag.fired)
        #expect(document.textRevision == first &+ 1)
        document.text = "start!" // the same text again is still a write, with no compare to say otherwise
        #expect(document.textRevision == first &+ 2)
    }
}
