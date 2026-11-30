@testable import FenCore
import Foundation
import Testing
import WebKit

/// "Stretch to full width" (`Preferences.htmlFullWidth`). Five themes cap `body` at 854px once
/// the viewport passes 914px; the preference sets `data-fen-full-width` on `<html>` and each
/// capped theme skips its cap. Asserts on real layout in a live `WKWebView`, since the cap is a
/// CSS `@media` rule a string check can't evaluate. The font size stays at the 14px default
/// for the width checks so WebKit's `zoom` never skews `getBoundingClientRect()`.
@Suite("Preview full width")
struct PreviewFullWidthVerifyTest {
    private static let allThemes = [
        "GitHub", "GitHub2", "GitHub2 Dark", "Clearness", "Clearness Dark",
        "Solarized (Light)", "Solarized (Dark)",
    ]
    private static let cappedThemes = ["GitHub", "GitHub2", "GitHub2 Dark", "Clearness", "Clearness Dark"]
    private static let markdown = "A plain paragraph. It only needs to exist so the body has content."
    private static let viewportWidth = 1400.0
    private static let bodyWidthJS = "document.body.getBoundingClientRect().width"
    private static let bodyContentWidthJS = "parseFloat(getComputedStyle(document.body).width)"

    @MainActor
    private func bodyWidth(
        theme: String,
        fullWidth: Bool,
        fontSize: CGFloat = 14,
        customCSS: String? = nil,
        contentBox: Bool = false
    ) async throws -> Double {
        let webView = try await renderPreviewWebView(markdown: Self.markdown) { prefs in
            prefs.htmlStyleName = theme
            prefs.htmlFullWidth = fullWidth
            prefs.fontSize = fontSize
            if let customCSS {
                prefs.customCSSEnabled = true
                prefs.customCSS = customCSS
            }
        }
        webView.frame = NSRect(x: 0, y: 0, width: Self.viewportWidth, height: 800)
        _ = try await pollUntilTrue(webView, js: "window.innerWidth === \(Int(Self.viewportWidth))")
        return try await webView
            .evaluateJavaScript(contentBox ? Self.bodyContentWidthJS : Self.bodyWidthJS) as? Double ?? -1
    }

    @Test("Off: capped themes keep their column. On: every theme fills the window", arguments: allThemes)
    @MainActor
    func fillsWindowOnlyWhenEnabled(theme: String) async throws {
        let off = try await bodyWidth(theme: theme, fullWidth: false)
        let on = try await bodyWidth(theme: theme, fullWidth: true)

        // Every theme keeps at least its own side margin or padding, so "fills" means > 85%.
        #expect(on > Self.viewportWidth * 0.85, "\(theme) on: body is \(on)px of \(Self.viewportWidth)px")
        if Self.cappedThemes.contains(theme) {
            // 854px column plus at most 60px of padding.
            #expect(off <= 914, "\(theme) off: body is \(off)px, the cap is gone")
            #expect(on > off + 200, "\(theme): on (\(on)px) is not wider than off (\(off)px)")
        } else {
            #expect(abs(on - off) < 1, "\(theme) has no cap, so the toggle must not change it")
        }
    }

    @Test("Full width never overflows the viewport, at any width or font size", arguments: cappedThemes)
    @MainActor
    func fullWidthNeverOverflows(theme: String) async throws {
        for fontSize in [14, 24, 8] {
            let webView = try await renderPreviewWebView(markdown: Self.markdown) { prefs in
                prefs.htmlStyleName = theme
                prefs.htmlFullWidth = true
                prefs.fontSize = CGFloat(fontSize)
            }
            for width in stride(from: 300, through: 1600, by: 100) {
                webView.frame = NSRect(x: 0, y: 0, width: Double(width), height: 800)
                _ = try await pollUntilTrue(webView, js: "window.innerWidth === \(width)")
                let scroll = try await webView
                    .evaluateJavaScript("document.documentElement.scrollWidth") as? Double ?? -1
                let client = try await webView
                    .evaluateJavaScript("document.documentElement.clientWidth") as? Double ?? -1
                #expect(scroll <= client + 1, "\(theme) at font \(fontSize), viewport \(width): \(scroll) > \(client)")
            }
        }
    }

    @Test("With the line-number gutter on, the gap after the rail equals the gap on the right", arguments: allThemes)
    @MainActor
    func gutterGapMatchesRightGap(theme: String) async throws {
        let webView = try await renderPreviewWebView(
            markdown: Self.markdown,
            configurePreferences: { prefs in
                prefs.htmlStyleName = theme
                prefs.htmlFullWidth = true
                prefs.editorShowLineNumbers = true
            },
            sourceLineCount: 1
        )
        webView.frame = NSRect(x: 0, y: 0, width: Self.viewportWidth, height: 800)
        _ = try await pollUntilTrue(webView, js: "document.querySelector('.fen-gutter-rail') !== null")
        _ = try await pollUntilTrue(webView, js: "window.innerWidth === \(Int(Self.viewportWidth))")
        let gaps = try await webView.evaluateJavaScript("""
        (() => {
            const rail = document.querySelector('.fen-gutter-rail').getBoundingClientRect();
            const p = document.querySelector('p').getBoundingClientRect();
            return [p.left - rail.right, document.documentElement.clientWidth - p.right];
        })()
        """) as? [Double] ?? []
        try #require(gaps.count == 2)
        #expect(gaps[0] > 1, "\(theme): text touches the rail (gap \(gaps[0])px)")
        // The rail's own 1px right border sits outside its 3.5em width, and WebKit rounds
        // sub-pixels differently per build, so allow 2.5px. The bug this guards is a 30px gap.
        #expect(abs(gaps[0] - gaps[1]) < 2.5, "\(theme): left gap \(gaps[0])px, right gap \(gaps[1])px")
    }

    @Test("A user's custom CSS width still beats the theme's cap")
    @MainActor
    func customCSSStillOverridesTheCap() async throws {
        let width = try await bodyWidth(
            theme: "GitHub",
            fullWidth: false,
            customCSS: "body { width: 500px; }",
            contentBox: true
        )
        #expect(abs(width - 500) < 1, "custom CSS lost to the theme cap: body is \(width)px")
    }

    @Test("Only the live preview opts in. Export and print keep the theme width")
    func attributeOnlyInPreview() throws {
        let prefs = try Preferences(defaults: #require(UserDefaults(suiteName: "test.\(UUID().uuidString)")))
        let composer = HTMLComposer()
        func compose(_ prefs: Preferences) -> [String] {
            [
                composer.compose(title: "t", body: "<p>x</p>", preferences: prefs),
                composer.composeForExport(
                    title: "t",
                    body: "<p>x</p>",
                    preferences: prefs,
                    includeStyles: true,
                    includeHighlighting: true
                ),
                composer.composeForPrint(title: "t", body: "<p>x</p>", preferences: prefs),
            ]
        }
        #expect(compose(prefs).allSatisfy { !$0.contains("data-fen-full-width>") })

        prefs.htmlFullWidth = true
        let composed = compose(prefs)
        #expect(composed[0].contains("<html data-fen-full-width>"))
        #expect(!composed[1].contains("<html data-fen-full-width>"))
        #expect(!composed[2].contains("<html data-fen-full-width>"))
    }
}
