import AppKit
@testable import FenCore
import Foundation
import Testing
import WebKit

/// A large note takes over 100 ms to lay out again, so `live-resize.js` holds the page's layout
/// width while the native side reports a drag (`LiveResizeObserver`) and reflows once when the
/// drag stops. Asserts on real layout in a live `WKWebView`: a held page keeps its old width
/// mid-drag and gets the new one after.
@Suite("Preview live resize")
struct PreviewLiveResizeVerifyTest {
    /// Over `live-resize.js`'s element threshold: 4,000 items with an inline code span each.
    private static let largeNote = (0 ..< 4000).map { "- item \($0) with `code`" }.joined(separator: "\n")
    private static let smallNote = "# Small\n\nJust a paragraph."

    @MainActor private static func isHeld(_ webView: WKWebView) async throws -> Bool {
        try await webView.evaluateJavaScript("window.__fenLiveResize.isHeld()") as? Bool ?? false
    }

    @MainActor
    private func attach(markdown: String, fullWidth: Bool) async throws -> (WKWebView, LiveResizeObserver) {
        let webView = try await renderPreviewWebView(markdown: markdown) { prefs in
            prefs.htmlStyleName = "GitHub2"
            prefs.htmlFullWidth = fullWidth
        }
        webView.frame = NSRect(x: 0, y: 0, width: 1000, height: 800)
        // the page has laid out at 1000 and recorded it, so a hold pins the right width
        _ = try await pollUntilTrue(webView, js: "window.__fenLiveResize.settledWidth() === 1000")
        return (webView, LiveResizeObserver(webView: webView))
    }

    @Test("A large responsive page holds its width mid-drag, then reflows once at the end")
    @MainActor
    func largePageHoldsThenReleases() async throws {
        let (webView, observer) = try await attach(markdown: Self.largeNote, fullWidth: true)
        let widthBefore = try await webView
            .evaluateJavaScript("document.documentElement.getBoundingClientRect().width") as? Double ?? 0

        webView.frame = NSRect(x: 0, y: 0, width: 760, height: 800)
        _ = try await pollUntilTrue(webView, js: "window.__fenLiveResize.isHeld()")
        let heldWidth = try await webView
            .evaluateJavaScript("document.documentElement.getBoundingClientRect().width") as? Double ?? 0
        #expect(abs(heldWidth - widthBefore) < 1, "layout width moved to \(heldWidth) while held, was \(widthBefore)")

        // the drag ends: the hold lifts and the page lays out at the final width
        _ = try await pollUntilTrue(webView, js: "!window.__fenLiveResize.isHeld()")
        let finalWidth = try await webView
            .evaluateJavaScript("document.documentElement.getBoundingClientRect().width") as? Double ?? 0
        // The viewport minus a classic scrollbar, which CI's WebKit shows (15px) and overlay ones don't.
        let viewport = try await webView
            .evaluateJavaScript("document.documentElement.clientWidth") as? Double ?? 0
        #expect(abs(finalWidth - viewport) < 1, "layout width is \(finalWidth) after the drag, viewport is \(viewport)")
        #expect(viewport > 700 && viewport <= 760, "viewport is \(viewport), expected about 760")
        let pinned = try await webView.evaluateJavaScript("document.documentElement.style.width") as? String ?? "?"
        #expect(pinned.isEmpty, "the pinned width should be gone, found \(pinned)")
        withExtendedLifetime(observer) {}
    }

    @Test("A small page is never held")
    @MainActor
    func smallPageIsNotHeld() async throws {
        let (webView, observer) = try await attach(markdown: Self.smallNote, fullWidth: true)
        webView.frame = NSRect(x: 0, y: 0, width: 760, height: 800)
        _ = try await pollUntilTrue(webView, js: "window.innerWidth === 760")
        #expect(try await !Self.isHeld(webView))
        withExtendedLifetime(observer) {}
    }

    @Test("A fixed-width layout is held once, then recognised and left alone")
    @MainActor
    func fixedLayoutIsLearned() async throws {
        // Wide windows, full width off: GitHub2's 854px column doesn't follow the viewport.
        let (webView, observer) = try await attach(markdown: Self.largeNote, fullWidth: false)
        webView.frame = NSRect(x: 0, y: 0, width: 1200, height: 800)
        // first drag is held (the page doesn't know yet), then it learns at release
        _ = try await pollUntilTrue(webView, js: "window.__fenLiveResize.isHeld()")
        _ = try await pollUntilTrue(webView, js: "!window.__fenLiveResize.isHeld()")

        webView.frame = NSRect(x: 0, y: 0, width: 1100, height: 800)
        _ = try await pollUntilTrue(webView, js: "window.innerWidth === 1100")
        #expect(try await !Self.isHeld(webView), "the second drag of a fixed layout should not be held")
        withExtendedLifetime(observer) {}
    }

    @Test("A height-only change is not a drag")
    @MainActor
    func heightOnlyChangeIsIgnored() async throws {
        let (webView, observer) = try await attach(markdown: Self.largeNote, fullWidth: true)
        webView.frame = NSRect(x: 0, y: 0, width: 1000, height: 500)
        _ = try await pollUntilTrue(webView, js: "window.innerHeight === 500")
        #expect(try await !Self.isHeld(webView))
        withExtendedLifetime(observer) {}
    }
}
