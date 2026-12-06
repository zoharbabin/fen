@testable import FenCore
import Foundation
import Testing
import WebKit

/// Every edit reloads the preview page. `mermaid.init.js` keeps rendered diagrams in
/// `sessionStorage`, so a diagram whose source didn't change is reused, not rendered again.
@Suite("Mermaid render cache")
struct MermaidRenderCacheVerifyTest {
    private static let flow = "```mermaid\nflowchart LR\n  A --> B\n```"
    private static let sequence = "```mermaid\nsequenceDiagram\n  Alice->>Bob: Hi\n```"
    private static let pie = "```mermaid\npie\n  \"a\" : 1\n  \"b\" : 2\n```"

    private func page(_ markdown: String, prefs: Preferences) -> String {
        let rendered = MarkdownRenderer().render(markdown)
        return HTMLComposer().compose(title: nil, body: rendered.html, preferences: prefs)
    }

    /// Reloads the view with `markdown`, then waits for every diagram to finish.
    @MainActor
    private func reload(_ webView: WKWebView, markdown: String, prefs: Preferences, diagrams: Int) async throws {
        let handler = try #require(
            webView.configuration.urlSchemeHandler(forURLScheme: PreviewSchemeHandler.scheme) as? PreviewSchemeHandler
        )
        handler.html = page(markdown, prefs: prefs)
        _ = try await webView.evaluateJavaScript("window.__stale = true;")
        webView.load(URLRequest(url: PreviewSchemeHandler.previewURL))
        let ready = try await pollUntilTrue(
            webView,
            js: "!window.__stale && document.querySelectorAll('.fen-mermaid-container').length === \(diagrams)",
            timeout: .seconds(20)
        )
        try #require(ready)
    }

    @MainActor
    private func stats(_ webView: WKWebView) async throws -> (rendered: Int, cached: Int) {
        let value = try await webView.evaluateJavaScript(
            "[window.__fenMermaidStats.rendered, window.__fenMermaidStats.cached]"
        ) as? [Int] ?? []
        try #require(value.count == 2)
        return (value[0], value[1])
    }

    @Test("An unchanged diagram is reused after a reload, a new one is rendered")
    @MainActor
    func reusesUnchangedDiagrams() async throws {
        let prefs = try Preferences(defaults: #require(UserDefaults(suiteName: "mermaid.cache.\(UUID().uuidString)")))
        prefs.htmlMermaid = true
        let first = "\(Self.flow)\n\n\(Self.sequence)"
        let webView = try await renderPreviewWebView(markdown: first) { $0.htmlMermaid = true }
        _ = try await pollUntilTrue(
            webView,
            js: "document.querySelectorAll('.fen-mermaid-container').length === 2",
            timeout: .seconds(20)
        )
        let initial = try await stats(webView)
        #expect(initial.rendered == 2 && initial.cached == 0, "first load: \(initial)")
        let firstSVG = try await webView
            .evaluateJavaScript("document.querySelector('.fen-mermaid-pan').innerHTML") as? String

        try await reload(webView, markdown: first, prefs: prefs, diagrams: 2)
        let again = try await stats(webView)
        #expect(again.rendered == 0 && again.cached == 2, "unchanged reload: \(again)")
        let reusedSVG = try await webView
            .evaluateJavaScript("document.querySelector('.fen-mermaid-pan').innerHTML") as? String
        #expect(reusedSVG == firstSVG, "the reused diagram differs from the rendered one")

        try await reload(webView, markdown: "\(Self.flow)\n\n\(Self.pie)", prefs: prefs, diagrams: 2)
        let edited = try await stats(webView)
        #expect(edited.rendered == 1 && edited.cached == 1, "one diagram changed: \(edited)")
    }

    @Test("A diagram that moves keeps a unique id and its styling")
    @MainActor
    func movedDiagramGetsANewId() async throws {
        let prefs = try Preferences(defaults: #require(UserDefaults(suiteName: "mermaid.cache.\(UUID().uuidString)")))
        prefs.htmlMermaid = true
        let webView = try await renderPreviewWebView(markdown: "\(Self.flow)\n\n\(Self.sequence)") {
            $0.htmlMermaid = true
        }
        _ = try await pollUntilTrue(
            webView,
            js: "document.querySelectorAll('.fen-mermaid-container').length === 2",
            timeout: .seconds(20)
        )

        // The pie is new and goes first, so the flowchart and sequence diagram move down one index.
        try await reload(
            webView,
            markdown: "\(Self.pie)\n\n\(Self.flow)\n\n\(Self.sequence)",
            prefs: prefs,
            diagrams: 3
        )
        let moved = try await stats(webView)
        #expect(moved.cached == 2 && moved.rendered == 1, "\(moved)")
        let ids = try await webView.evaluateJavaScript(
            "Array.from(document.querySelectorAll('.fen-mermaid-pan > svg')).map(function (s) { return s.id; })"
        ) as? [String] ?? []
        #expect(Set(ids).count == 3, "diagram ids collide: \(ids)")
        // Every reused SVG's own <style> must still target its own id.
        let styled = try await webView.evaluateJavaScript("""
        Array.from(document.querySelectorAll('.fen-mermaid-pan > svg')).every(function (s) {
            var style = s.querySelector('style');
            return style && style.textContent.indexOf('#' + s.id) !== -1;
        })
        """) as? Bool
        #expect(styled == true)
    }

    @Test("A diagram with a click binding is rendered again, since its handlers can't be stored")
    @MainActor
    func clickBindingsAreNotCached() async throws {
        let prefs = try Preferences(defaults: #require(UserDefaults(suiteName: "mermaid.cache.\(UUID().uuidString)")))
        prefs.htmlMermaid = true
        let clickable = "```mermaid\nflowchart LR\n  A --> B\n  click A href \"https://example.com\"\n```"
        let webView = try await renderPreviewWebView(markdown: clickable) { $0.htmlMermaid = true }
        _ = try await pollUntilTrue(
            webView,
            js: "document.querySelectorAll('.fen-mermaid-container').length === 1",
            timeout: .seconds(20)
        )
        try await reload(webView, markdown: clickable, prefs: prefs, diagrams: 1)
        let again = try await stats(webView)
        #expect(again.rendered == 1 && again.cached == 0, "\(again)")
    }
}
