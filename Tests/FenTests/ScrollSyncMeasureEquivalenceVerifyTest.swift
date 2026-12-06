@testable import FenCore
import Foundation
import Testing
import WebKit

/// `scroll-sync.js` measures every block with one shared `Range` and skips table cells, to keep a
/// rebuild cheap on a large note. This checks that its anchor table and gutter positions still
/// equal a plain reference: every `data-sourcepos` element, a new `Range` each, the original
/// algorithm. A real `WKWebView` is needed because the positions come from layout.
@Suite("Scroll sync measuring equivalence")
struct ScrollSyncMeasureEquivalenceVerifyTest {
    private static let repoRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private static let tableHeavy = (0 ..< 40).map { section in
        "## Section \(section)\n\n| a | b | c |\n|---|---|---|\n" +
            (0 ..< 6).map { "| \($0) | `x` word | [l](#a) tail |" }.joined(separator: "\n") +
            "\n\n1. one\n2. two\n\n> quote\n\n---\n\nText `code`.\n"
    }.joined(separator: "\n")

    /// The original measuring code, kept here as the oracle.
    private static let referenceJS = """
    (function () {
        function top(el) {
            var r = document.createRange(); r.selectNodeContents(el);
            var rect = r.getBoundingClientRect();
            if (rect.top === 0 && rect.left === 0 && rect.width === 0 && rect.height === 0) { rect = el.getBoundingClientRect(); }
            return rect.top + window.scrollY;
        }
        function start(el) { return parseInt(el.getAttribute('data-sourcepos').split(':')[0], 10); }
        var maxScroll = document.documentElement.scrollHeight - document.documentElement.clientHeight;
        var total = window.__fenTotalSourceLines; var off = window.__fenSourceLineOffset || 0;
        var raw = [];
        document.querySelectorAll('[data-sourcepos]').forEach(function (el) {
            var s = start(el); if (isNaN(s)) return;
            raw.push({ source: Math.max(0, Math.min(1, (s - 1 + off) / total)), rendered: Math.max(0, Math.min(1, top(el) / maxScroll)) });
        });
        var f = [{ source: 0, rendered: 0 }];
        raw.forEach(function (c) { var p = f[f.length - 1]; if (c.source <= p.source || c.rendered <= p.rendered) return; f.push(c); });
        f.push({ source: 1, rendered: 1 });
        var lines = [];
        document.querySelectorAll('[data-sourcepos]:not(td):not(th)').forEach(function (el) {
            if (el.querySelector('[data-sourcepos]:not(td):not(th)')) return;
            var s = start(el); if (isNaN(s)) return;
            lines.push({ line: s + off, top: top(el) });
        });
        return JSON.stringify({ anchors: f, lines: lines });
    })();
    """

    private func documents() throws -> [(name: String, text: String)] {
        try ["assets/demo.md", "docs/ARCHITECTURE.md", "README.md"].map { path in
            try (path, String(contentsOf: Self.repoRoot.appendingPathComponent(path), encoding: .utf8))
        } + [("generated table-heavy note", Self.tableHeavy)]
    }

    @Test("Anchor table and gutter positions equal the reference, for real documents")
    @MainActor
    func matchesReference() async throws {
        for document in try documents() {
            var options = MarkdownRenderer.Options()
            options.sourcePositions = true
            let lineCount = document.text.components(separatedBy: "\n").count
            let webView = try await renderPreviewWebView(
                markdown: document.text,
                options: options,
                configurePreferences: { prefs in prefs.editorShowLineNumbers = true },
                sourceLineCount: lineCount
            )
            let actual = try await webView.evaluateJavaScript("""
            JSON.stringify({ anchors: window.__fenScrollSync.anchorTable(), lines: window.__fenScrollSync.lineNumberAnchors() })
            """) as? String ?? ""
            let expected = try await webView.evaluateJavaScript(Self.referenceJS) as? String ?? ""
            #expect(
                !actual.isEmpty && actual == expected,
                "\(document.name): measuring changed the anchor table or gutter"
            )
            #expect(actual.count > 200, "\(document.name): nothing was measured")
        }
    }
}
