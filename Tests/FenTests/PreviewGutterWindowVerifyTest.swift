@testable import FenCore
import Foundation
import Testing
import WebKit

/// The preview's line-number gutter keeps a div only for the numbers near the viewport, so a
/// note with thousands of blocks doesn't carry thousands of absolutely positioned divs through
/// every layout change. The window follows the scroll position.
@Suite("Preview gutter window")
struct PreviewGutterWindowVerifyTest {
    private static let blocks = 3000
    private static let markdown = (0 ..< blocks).map { "Paragraph \($0) of the note." }.joined(separator: "\n\n")

    private static let divCountJS = "document.querySelectorAll('.fen-gutter-line').length"
    private static let divTextsJS = "Array.from(document.querySelectorAll('.fen-gutter-line')).map(function (e) { return parseInt(e.textContent, 10); })"

    @MainActor
    private func gutterPage(fullWidth: Bool = true) async throws -> WKWebView {
        var options = MarkdownRenderer.Options()
        options.sourcePositions = true
        let webView = try await renderPreviewWebView(
            markdown: Self.markdown,
            options: options,
            configurePreferences: { prefs in
                prefs.editorShowLineNumbers = true
                prefs.htmlFullWidth = fullWidth
            },
            sourceLineCount: Self.blocks * 2
        )
        webView.frame = NSRect(x: 0, y: 0, width: 1000, height: 800)
        _ = try await pollUntilTrue(webView, js: "\(Self.divCountJS) > 0")
        return webView
    }

    @Test("A large note gets a bounded number of gutter divs, not one per block")
    @MainActor
    func divCountIsBounded() async throws {
        let webView = try await gutterPage()
        let anchors = try await webView
            .evaluateJavaScript("window.__fenScrollSync.lineNumberAnchors().length") as? Int ?? 0
        let divs = try await webView.evaluateJavaScript(Self.divCountJS) as? Int ?? 0
        #expect(anchors >= Self.blocks, "\(anchors) anchors")
        #expect(divs > 0 && divs < 400, "\(divs) gutter divs for \(anchors) blocks")
    }

    @Test("The window follows the scroll position")
    @MainActor
    func windowFollowsScroll() async throws {
        let webView = try await gutterPage()
        let lastLine = try await webView.evaluateJavaScript(
            "(function () { var a = window.__fenScrollSync.lineNumberAnchors(); return a[a.length - 1].line; })()"
        ) as? Int ?? 0

        _ = try await webView.evaluateJavaScript("window.scrollTo(0, document.documentElement.scrollHeight);")
        let reachedEnd = try await pollUntilTrue(
            webView, js: "\(Self.divTextsJS).indexOf(\(lastLine)) !== -1"
        )
        #expect(reachedEnd, "the last block's number never appeared after scrolling to the end")
        let divs = try await webView.evaluateJavaScript(Self.divCountJS) as? Int ?? 0
        #expect(divs < 400, "\(divs) gutter divs after scrolling")
        let stillHasFirst = try await webView
            .evaluateJavaScript("\(Self.divTextsJS).indexOf(1) !== -1") as? Bool ?? true
        #expect(!stillHasFirst, "the first block's number should have left the window")
    }

    @Test("A very large note builds its anchors and gutter in seconds, not minutes")
    @MainActor
    func hugeNoteBuildsQuickly() async throws {
        var options = MarkdownRenderer.Options()
        options.sourcePositions = true
        let huge = (0 ..< 25000).map { "Paragraph \($0) of the note with *some* `inline` markup." }
            .joined(separator: "\n\n")
        let webView = try await renderPreviewWebView(
            markdown: huge, options: options,
            configurePreferences: { $0.editorShowLineNumbers = true }, sourceLineCount: 50000
        )
        let start = ContinuousClock.now
        _ = try await pollUntilTrue(webView, js: "\(Self.divCountJS) > 0", timeout: .seconds(20))
        let elapsed = ContinuousClock.now - start
        #expect(elapsed < .seconds(10), "first gutter paint took \(elapsed)")
    }

    @Test("A short note still gets every number")
    @MainActor
    func shortNoteGetsAll() async throws {
        var options = MarkdownRenderer.Options()
        options.sourcePositions = true
        let short = (0 ..< 12).map { "Paragraph \($0)." }.joined(separator: "\n\n")
        let webView = try await renderPreviewWebView(
            markdown: short, options: options,
            configurePreferences: { $0.editorShowLineNumbers = true }, sourceLineCount: 24
        )
        _ = try await pollUntilTrue(webView, js: "\(Self.divCountJS) === 12")
    }
}
