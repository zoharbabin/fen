@testable import FenCore
import Foundation
import Testing

/// Proves the universal font-size preference scales text-bearing preview content
/// while leaving images and Mermaid diagrams at their natural size, and that each
/// rendered diagram gets its own pan/zoom controls. A string-content check on the
/// composed HTML can't see this — WebKit applies the `zoom` CSS and Mermaid's JS
/// builds the wrapper DOM only once real layout runs, so this loads real composed
/// HTML into a `WKWebView` and asserts on computed values, per the repo's e2e policy.
@Suite("Font scale and Mermaid zoom controls")
struct FontScaleAndMermaidZoomVerifyTest {
    @Test("Increasing fontSize scales body text but not images")
    @MainActor
    func fontSizeScalesTextNotImages() async throws {
        let markdown = "# Title\n\nParagraph text.\n\n![alt](https://example.com/x.png)"
        let defaultWebView = try await renderPreviewWebView(markdown: markdown) { prefs in
            prefs.fontSize = Preferences.defaultFontSize
        }
        let scaledWebView = try await renderPreviewWebView(markdown: markdown) { prefs in
            prefs.fontSize = Preferences.defaultFontSize * 2
        }

        let defaultBodyZoom = try await defaultWebView.evaluateJavaScript("getComputedStyle(document.body).zoom")
        let scaledBodyZoom = try await scaledWebView.evaluateJavaScript("getComputedStyle(document.body).zoom")
        #expect((defaultBodyZoom as? String) == "1")
        #expect((scaledBodyZoom as? String) == "2")

        let imgZoomJS = "getComputedStyle(document.querySelector('img')).zoom"
        let defaultImgZoom = try await defaultWebView.evaluateJavaScript(imgZoomJS)
        let scaledImgZoom = try await scaledWebView.evaluateJavaScript(imgZoomJS)
        // The image's own inverse zoom cancels the ancestor body zoom it inherits,
        // so the image renders at the same effective size regardless of fontSize.
        #expect((defaultImgZoom as? String) == "1")
        #expect((scaledImgZoom as? String) == "0.5")
    }

    @Test("Each rendered Mermaid diagram gets its own pan/zoom controls")
    @MainActor
    func mermaidDiagramsGetZoomControls() async throws {
        let markdown = """
        ```mermaid
        graph TD
        A --> B
        ```

        ```mermaid
        graph TD
        C --> D
        ```
        """
        let webView = try await renderPreviewWebView(markdown: markdown) { prefs in
            prefs.htmlMermaid = true
        }

        let hasTwoDiagrams = try await pollUntilTrue(
            webView,
            js: "document.querySelectorAll('.fen-mermaid-container svg').length === 2"
        )
        #expect(hasTwoDiagrams, "Expected two independently wrapped Mermaid diagrams")

        let eachHasControlsJS = """
        (function () {
            var containers = document.querySelectorAll('.fen-mermaid-container');
            if (containers.length !== 2) { return false; }
            for (var i = 0; i < containers.length; i++) {
                var c = containers[i];
                if (!c.querySelector('.fen-mermaid-zoom-in')) { return false; }
                if (!c.querySelector('.fen-mermaid-zoom-out')) { return false; }
                if (!c.querySelector('.fen-mermaid-zoom-reset')) { return false; }
                if (!c.querySelector('.fen-mermaid-viewport')) { return false; }
            }
            return true;
        })();
        """
        let eachHasControls = try await webView.evaluateJavaScript(eachHasControlsJS)
        #expect((eachHasControls as? Bool) == true, "Expected every Mermaid diagram to have its own zoom controls")
    }

    @Test("Mermaid zoom-in button scales only its own diagram")
    @MainActor
    func mermaidZoomInIsScopedPerDiagram() async throws {
        let markdown = """
        ```mermaid
        graph TD
        A --> B
        ```

        ```mermaid
        graph TD
        C --> D
        ```
        """
        let webView = try await renderPreviewWebView(markdown: markdown) { prefs in
            prefs.htmlMermaid = true
        }

        let ready = try await pollUntilTrue(
            webView,
            js: "document.querySelectorAll('.fen-mermaid-container svg').length === 2"
        )
        #expect(ready)

        _ = try await webView.evaluateJavaScript("""
        document.querySelectorAll('.fen-mermaid-zoom-in')[0].click();
        """)

        let scaleJS = "parseFloat(document.querySelectorAll('.fen-mermaid-pan')[%d].style.transform.split('scale(')[1])"
        let firstScale = try await webView.evaluateJavaScript(String(format: scaleJS, 0)) as? Double ?? 0
        let secondScale = try await webView.evaluateJavaScript(String(format: scaleJS, 1)) as? Double ?? 0

        // Both start fit to width (same scale for identical diagrams). Only the clicked one grows.
        #expect(
            firstScale > secondScale * 1.2,
            "Expected only the clicked diagram to zoom, got \(firstScale) vs \(secondScale)"
        )
    }

    /// Wide enough that fit-to-width stays under the 3x enlargement cap in a test-sized window.
    private let wideDiagram = """
    ```mermaid
    graph LR
    A[A long first label] --> B[A long second label] --> C[A long third label] --> D[A long fourth label]
    ```
    """

    /// Rendered diagram width implied by the pan transform. The preview isn't on screen in
    /// tests, so CSS transitions never advance and `getBoundingClientRect` lags the style.
    private let diagramWidthJS = """
    (function () {
        var svg = document.querySelector('.fen-mermaid-pan svg');
        var pan = document.querySelector('.fen-mermaid-pan');
        return svg.viewBox.baseVal.width * parseFloat(pan.style.transform.split('scale(')[1]);
    })()
    """
    private let viewportWidthJS = "document.querySelector('.fen-mermaid-viewport').getBoundingClientRect().width"

    @Test("Mermaid diagrams load fit to the viewport width and refit on resize")
    @MainActor
    func mermaidFitsWidthAndRefitsOnResize() async throws {
        let webView = try await renderPreviewWebView(markdown: wideDiagram) { prefs in
            prefs.htmlMermaid = true
        }
        let fitJS = "Math.abs(\(diagramWidthJS) - \(viewportWidthJS)) < 2"
        #expect(try await pollUntilTrue(webView, js: "!!document.querySelector('.fen-mermaid-container svg')"))
        #expect(try await pollUntilTrue(webView, js: fitJS), "Expected the diagram to fill the viewport width on load")

        let before = try await webView.evaluateJavaScript(viewportWidthJS) as? Double ?? 0
        webView.frame.size.width -= 200
        let narrower = try await pollUntilTrue(webView, js: "\(viewportWidthJS) < \(before) - 100")
        #expect(narrower)
        #expect(try await pollUntilTrue(webView, js: fitJS), "Expected the diagram to refit after the window shrank")
    }

    @Test("Mermaid zoom-in keeps working past the old 4x cap, and the fit button restores full width")
    @MainActor
    func mermaidZoomRangeAndFitButton() async throws {
        let webView = try await renderPreviewWebView(markdown: wideDiagram) { prefs in
            prefs.htmlMermaid = true
        }
        let fitJS = "Math.abs(\(diagramWidthJS) - \(viewportWidthJS)) < 2"
        #expect(try await pollUntilTrue(webView, js: "!!document.querySelector('.fen-mermaid-container svg')"))
        #expect(try await pollUntilTrue(webView, js: fitJS))

        // Four steps is 2.4x: past the viewport, and past the old fixed 4x cap once fit is above 1.7x.
        _ = try await webView.evaluateJavaScript(
            "for (var i = 0; i < 4; i++) { document.querySelector('.fen-mermaid-zoom-in').click(); }"
        )
        let zoomed = try await pollUntilTrue(webView, js: "\(diagramWidthJS) > \(viewportWidthJS) * 2.3")
        #expect(zoomed, "Expected zoom-in to keep scaling beyond the fitted width")

        _ = try await webView.evaluateJavaScript("document.querySelector('.fen-mermaid-zoom-reset').click();")
        #expect(try await pollUntilTrue(webView, js: fitJS), "Expected the fit button to restore full viewport width")
    }

    @Test("A tall diagram opens inside the window height, and zoom has no upper limit")
    @MainActor
    func mermaidTallDiagramFitsHeightAndZoomIsUnbounded() async throws {
        let nodes = (0 ..< 12).map { "N\($0)[Step \($0)]" }.joined(separator: " --> ")
        let webView = try await renderPreviewWebView(markdown: "```mermaid\ngraph TD\n\(nodes)\n```") { prefs in
            prefs.htmlMermaid = true
        }
        #expect(try await pollUntilTrue(webView, js: "!!document.querySelector('.fen-mermaid-container svg')"))

        let sizeJS = """
        (function () {
            var box = document.querySelector('.fen-mermaid-pan svg').viewBox.baseVal;
            var scale = parseFloat(document.querySelector('.fen-mermaid-pan').style.transform.split('scale(')[1]);
            return [box.width * scale, box.height * scale];
        })()
        """
        let fitted = try await webView.evaluateJavaScript(sizeJS) as? [Double] ?? []
        let windowHeight = try await webView.evaluateJavaScript("window.innerHeight") as? Double ?? 0
        let viewportWidth = try await webView.evaluateJavaScript(viewportWidthJS) as? Double ?? 0
        #expect(fitted.count == 2)
        #expect(fitted[1] <= windowHeight * 0.8 + 1, "Opened taller than the window: \(fitted[1]) vs \(windowHeight)")
        #expect(fitted[0] <= viewportWidth + 1, "Opened wider than the viewport")
        #expect(fitted[1] > windowHeight * 0.8 - 2, "A tall diagram should fill the window height")

        _ = try await webView.evaluateJavaScript(
            "for (var i = 0; i < 25; i++) { document.querySelector('.fen-mermaid-zoom-in').click(); }"
        )
        let zoomed = try await webView.evaluateJavaScript(sizeJS) as? [Double] ?? []
        #expect(zoomed[0] > fitted[0] * 100, "Zoom-in stopped growing: \(zoomed[0]) from \(fitted[0])")

        _ = try await webView.evaluateJavaScript(
            "for (var i = 0; i < 80; i++) { document.querySelector('.fen-mermaid-zoom-out').click(); }"
        )
        let shrunk = try await webView.evaluateJavaScript(sizeJS) as? [Double] ?? []
        #expect(max(shrunk[0], shrunk[1]) >= 63, "The diagram shrank out of sight: \(shrunk)")
    }

    @Test("A plain scroll over a diagram scrolls the page. Cmd or Ctrl plus scroll zooms")
    @MainActor
    func mermaidWheelZoomNeedsAModifier() async throws {
        let webView = try await renderPreviewWebView(markdown: wideDiagram) { prefs in
            prefs.htmlMermaid = true
        }
        #expect(try await pollUntilTrue(webView, js: "!!document.querySelector('.fen-mermaid-container svg')"))

        let scaleJS = "parseFloat(document.querySelector('.fen-mermaid-pan').style.transform.split('scale(')[1])"
        let wheelJS = """
        (function (extra) {
            var event = new WheelEvent('wheel', Object.assign({ deltaY: 100, bubbles: true, cancelable: true }, extra));
            document.querySelector('.fen-mermaid-viewport').dispatchEvent(event);
            return event.defaultPrevented;
        })
        """
        let start = try await webView.evaluateJavaScript(scaleJS) as? Double ?? 0

        let plainPrevented = try await webView.evaluateJavaScript("\(wheelJS)({})") as? Bool
        #expect(plainPrevented == false, "A plain scroll must reach the page")
        #expect(try await webView.evaluateJavaScript(scaleJS) as? Double == start, "A plain scroll must not zoom")

        let zoomPrevented = try await webView.evaluateJavaScript("\(wheelJS)({ ctrlKey: true })") as? Bool
        #expect(zoomPrevented == true)
        let zoomed = try await webView.evaluateJavaScript(scaleJS) as? Double ?? 0
        // One 100px flick is clamped to 50px: about one 1.25x step out, never a collapse.
        #expect(zoomed < start && zoomed > start / 1.3, "Expected one gentle step out, got \(zoomed) from \(start)")
    }

    @Test("Zooming in grows the viewport instead of clipping the diagram")
    @MainActor
    func mermaidZoomGrowsViewportHeight() async throws {
        let markdown = """
        ```mermaid
        graph TD
        A --> B
        B --> C
        C --> D
        D --> E
        ```
        """
        let webView = try await renderPreviewWebView(markdown: markdown) { prefs in
            prefs.htmlMermaid = true
        }

        let ready = try await pollUntilTrue(
            webView,
            js: "document.querySelectorAll('.fen-mermaid-container svg').length === 1"
        )
        #expect(ready)

        let heightJS = "document.querySelector('.fen-mermaid-viewport').getBoundingClientRect().height"
        // Zoom out first so the viewport is below its 80%-of-window cap and growth is visible.
        _ = try await webView.evaluateJavaScript("""
        for (var i = 0; i < 6; i++) { document.querySelector('.fen-mermaid-zoom-out').click(); }
        """)
        let naturalHeight = try await webView.evaluateJavaScript(heightJS) as? Double ?? 0

        _ = try await webView.evaluateJavaScript("""
        for (var i = 0; i < 4; i++) { document.querySelector('.fen-mermaid-zoom-in').click(); }
        """)

        let zoomedHeight = try await webView.evaluateJavaScript(heightJS) as? Double ?? 0
        #expect(
            zoomedHeight > naturalHeight,
            "Expected viewport to grow past its natural height (\(naturalHeight)) when zoomed in, got \(zoomedHeight)"
        )
    }
}
