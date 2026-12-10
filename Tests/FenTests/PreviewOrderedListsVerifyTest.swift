import AppKit
@testable import FenCore
import Foundation
import Testing
import WebKit

/// Ordered lists are numbered with a CSS counter (`HTMLComposer.listMarkerCSS`). WebKit finds each
/// counter by walking back through its siblings, so a note with thousands of ordered lists spent
/// minutes in layout (issue #273). `contain: style` on `ol` keeps each counter inside its list.
@Suite("Preview ordered lists")
struct PreviewOrderedListsVerifyTest {
    @Test("Numbering still comes from the counter, including a list that starts at 5")
    @MainActor
    func numberingIsStillACounter() async throws {
        let webView = try await renderPreviewWebView(markdown: "1. a\n2. b\n   1. nested\n\ntext\n\n5. five")
        let js = """
        Array.from(document.querySelectorAll('ol')).map(ol => getComputedStyle(ol).counterReset).join('|')
            + '#' + getComputedStyle(document.querySelector('ol > li')).counterIncrement
            + '#' + getComputedStyle(document.querySelector('ol > li'), '::before').content
        """
        let result = try await webView.evaluateJavaScript(js) as? String ?? ""
        #expect(result == "fen-ol 0|fen-ol 0|fen-ol 4#fen-ol 1#counter(fen-ol) \". \"", "got \(result)")
    }

    @Test("Every ordered list scopes its counter to itself")
    @MainActor
    func listsContainTheirCounter() async throws {
        let webView = try await renderPreviewWebView(markdown: "1. a\n2. b")
        let contain = try await webView.evaluateJavaScript("getComputedStyle(document.querySelector('ol')).contain")
        #expect((contain as? String)?.contains("style") == true, "contain is \(String(describing: contain))")
    }

    @Test("A note with thousands of ordered lists lays out in seconds")
    @MainActor
    func manyListsLayOutFast() async throws {
        let markdown = (0 ..< 16000).map { "## Part \($0)\n\ntext\n\n1. first\n2. second\n\n- bullet\n" }
            .joined(separator: "\n")
        let started = ContinuousClock.now
        let webView = try await renderPreviewWebView(markdown: markdown)
        webView.frame = NSRect(x: 0, y: 0, width: 1000, height: 800)
        let height = try await webView.evaluateJavaScript("document.body.offsetHeight") as? Double ?? 0
        let elapsed = ContinuousClock.now - started
        #expect(height > 0)
        #expect(elapsed < .seconds(10), "layout took \(elapsed)")
    }
}
