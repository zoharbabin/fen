import AppKit
@testable import FenCore
import Foundation
import Testing
import WebKit

/// Issue #285, laid out in a real `WKWebView`: the sides, column order and alignment you see.
@Suite("Right-to-left layout in the preview")
struct TextDirectionVerifyTest {
    private static let document = """
    ## Quick start

    Acme Player הוא רכיב וידאו לאתרי תוכן.

    An English paragraph in a Hebrew document.

    - פריט ראשון ברשימה
    - English item (API).

    > ציטוט בעברית.

    > [!NOTE]
    > הערה חשובה מאוד.

    | שם המוצר | Price |
    |---|---|
    | נגן וידאו | $5.00 |

    ```swift
    let x = 1 // הערה
    ```

    18.12.26
    """

    /// Geometry helpers: `text(el)` is the box of the element's own text, which shows where it really sits.
    private static let helpers = """
    function text(el) { var r = document.createRange(); r.selectNodeContents(el); return r.getBoundingClientRect(); }
    function box(el) { return el.getBoundingClientRect(); }
    function find(selector, needle) {
        return Array.from(document.querySelectorAll(selector)).find(e => e.textContent.includes(needle));
    }
    function hugsRight(el) { return Math.abs(box(el).right - text(el).right) < 3; }
    function hugsLeft(el) { return Math.abs(text(el).left - box(el).left) < 3; }
    """

    @MainActor
    private func check(_ webView: WKWebView, _ expression: String, _ comment: Comment) async throws {
        let value = try await webView.evaluateJavaScript("(function () { \(Self.helpers) return \(expression); })()")
        #expect((value as? Bool) == true, comment)
    }

    @Test(arguments: ["GitHub", "GitHub2", "Solarized (Light)", "Clearness"])
    @MainActor
    func eachBlockSitsOnItsOwnSide(_ theme: String) async throws {
        let webView = try await renderPreviewWebView(markdown: Self.document) { $0.htmlStyleName = theme }

        try await check(webView, "hugsRight(find('p', 'Acme Player'))", "Hebrew after an English name aligns right")
        try await check(webView, "hugsLeft(find('p', 'An English paragraph'))", "English stays left")
        try await check(webView, "hugsRight(find('p', '18.12.26'))", "a date follows the document")
        try await check(webView, "hugsRight(find('h2', 'Quick start'))", "a heading follows the document")

        // Bullets: both items end at the same right edge, inside the list, leaving room for the marker.
        try await check(
            webView,
            """
            (function () {
                var items = document.querySelectorAll('ul > li');
                var first = text(items[0]), second = text(items[1]), list = box(items[0]);
                return getComputedStyle(items[0]).direction === 'rtl'
                    && getComputedStyle(items[1]).direction === 'rtl'
                    && Math.abs(first.right - second.right) < 3
                    && Math.abs(list.right - first.right - parseFloat(getComputedStyle(items[0]).paddingRight)) < 3;
            })()
            """,
            "both list items sit on the right, bullet first"
        )
        try await check(
            webView,
            """
            (function () {
                var quote = find('blockquote', 'ציטוט'), style = getComputedStyle(quote);
                // Clearness marks a quote with a large quote glyph instead of a bar.
                return parseFloat(style.borderLeftWidth) === 0
                    && (\(theme == "Clearness") || parseFloat(style.borderRightWidth) > 0);
            })()
            """,
            "the quote bar is on the right"
        )
        try await check(
            webView,
            """
            (function () {
                var alert = document.querySelector('.markdown-alert'), style = getComputedStyle(alert);
                return parseFloat(style.borderLeftWidth) === 0
                    && (\(theme == "Clearness") || parseFloat(style.borderRightWidth) === 4);
            })()
            """,
            "the alert bar is on the right"
        )
        try await check(
            webView,
            """
            (function () {
                var cells = document.querySelectorAll('th'), table = document.querySelector('table');
                return box(cells[0]).left > box(cells[1]).left
                    && Math.abs(box(table).right - box(find('p', 'Acme Player')).right) < 3;
            })()
            """,
            "columns run right to left and the table sits on the right"
        )
        try await check(
            webView,
            "getComputedStyle(document.querySelector('pre code')).direction === 'ltr' "
                + "&& text(document.querySelector('pre code')).left - box(document.querySelector('pre')).left < 60",
            "code stays left to right"
        )
    }

    @Test("A task checkbox sits to the right of its text")
    @MainActor
    func taskCheckboxOnTheRight() async throws {
        let webView = try await renderPreviewWebView(
            markdown: "- [ ] משימה ראשונה בעברית\n- [x] English task\n- [ ] משימה שלישית בעברית"
        )
        try await check(
            webView,
            """
            Array.from(document.querySelectorAll('li')).every(function (li) {
                var check = box(li.querySelector('input'));
                var range = document.createRange(); range.setStartAfter(li.querySelector('input'));
                range.setEnd(li, li.childNodes.length);
                return check.left >= range.getBoundingClientRect().right - 1;
            })
            """,
            "every checkbox is right of its text"
        )
    }

    @Test("A Mermaid diagram keeps drawing left to right")
    @MainActor
    func mermaidStaysLeftToRight() async throws {
        let webView = try await renderPreviewWebView(
            markdown: "> תרשים בעברית\n>\n> ```mermaid\n> graph LR; A-->B;\n> ```",
            configurePreferences: { $0.htmlMermaid = true }
        )
        let drawn = try await pollUntilTrue(
            webView,
            js: "!!document.querySelector('blockquote svg') "
                + "&& getComputedStyle(document.querySelector('blockquote svg')).direction === 'ltr'",
            timeout: .seconds(15)
        )
        #expect(drawn)
    }

    @Test("Export keeps the direction after sanitizing raw HTML")
    @MainActor
    func exportKeepsDirection() async throws {
        let preferences = try Preferences(defaults: #require(UserDefaults(suiteName: "direction.\(UUID().uuidString)")))
        let markdown = "<sub>שלום</sub>\n\n- פריט בעברית כאן\n- English item\n- עוד פריט"
        let html = await DocumentHTMLExporter().export(
            markdown: markdown, documentURL: nil, preferences: preferences, mode: .selfContained
        ).html
        #expect(html.contains("<ul dir=\"rtl\">"))
        #expect(html.contains("<span dir=\"ltr\">English item</span>"))
        #expect(html.contains("<p dir=\"rtl\"><sub>שלום</sub></p>"))
    }
}
