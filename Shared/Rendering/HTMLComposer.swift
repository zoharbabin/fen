import Foundation
import SwiftUI

/// Composes a full HTML document by wrapping rendered markdown HTML
/// with CSS styles, JavaScript extensions, and a document template.
public struct HTMLComposer: Sendable {
    public init() {}

    /// Compose a complete HTML document from rendered markdown body.
    ///
    /// `sourceLineCount` and `sourceLineOffset` feed `scroll-sync.js`'s anchor table, which maps
    /// scroll fractions between the source Markdown and the rendered preview to correct for
    /// uneven content density (e.g. a code block or image versus plain text). `sourceLineOffset`
    /// is the number of lines stripped as front matter before rendering (0 if none) — cmark-gfm's
    /// `data-sourcepos` is relative to the stripped text, but scroll fractions need to be relative
    /// to the raw source the editor displays, so `scroll-sync.js` adds this back before dividing.
    public func compose(
        title: String?,
        body: String,
        preferences: Preferences,
        sourceLineCount: Int = 0,
        sourceLineOffset: Int = 0,
        documentOverrides: DocumentPreviewOverrides = .none
    ) -> String {
        var styleTags: [String] = []
        var scriptTags: [String] = []

        let effectiveStyleName = Self.resolveEffectiveStyleName(
            preferences: preferences,
            documentOverrides: documentOverrides
        )
        if let css = loadStyleCSS(named: effectiveStyleName) {
            styleTags.append(inlineStyle(css))
        }

        styleTags.append(inlineStyle(fontScaleCSS(preferences: preferences)))
        styleTags.append(inlineStyle(Self.listMarkerCSS))
        styleTags.append(inlineStyle(Self.alertsCSS))
        styleTags.append(inlineStyle(Self.wikiLinkCSS))
        styleTags.append(inlineStyle(Self.focusModeCSS))
        styleTags.append(inlineStyle(Self.tableOverflowCSS))

        let highlighting = syntaxHighlightingTags(preferences: preferences)
        styleTags += highlighting.styles
        scriptTags += highlighting.scripts

        scriptTags += mathJaxTags(preferences: preferences)

        let mermaid = mermaidTags(
            preferences: preferences, effectiveStyleName: effectiveStyleName, fitToWidth: true
        )
        styleTags += mermaid.styles
        scriptTags += mermaid.scripts

        let stlViewer = stlViewerTags(preferences: preferences, body: body)
        styleTags += stlViewer.styles
        scriptTags += stlViewer.scripts

        let geoJSONMap = geoJSONMapTags(preferences: preferences, body: body)
        styleTags += geoJSONMap.styles
        scriptTags += geoJSONMap.scripts

        scriptTags += taskListTags(preferences: preferences)
        scriptTags.append(inlineScript(Self.listMarkerStartJS))
        scriptTags.append(inlineScript(Self.listMarkerWhitespaceJS))

        let copyButton = copyButtonTags(preferences: preferences)
        styleTags += copyButton.styles
        scriptTags += copyButton.scripts

        let lineNumberGutter = lineNumberGutterTags(
            preferences: preferences,
            wantsDark: Self.resolveWantsDark(preferences: preferences)
        )
        styleTags += lineNumberGutter.styles
        scriptTags += lineNumberGutter.scripts

        scriptTags += scrollSyncTags(sourceLineCount: sourceLineCount, sourceLineOffset: sourceLineOffset)

        if preferences.customCSSEnabled,
           !preferences.customCSS.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            styleTags.append(inlineStyle(Self.sanitizeCustomCSS(preferences.customCSS)))
        }

        return htmlDocument(
            title: title,
            body: body,
            styleTags: styleTags,
            scriptTags: scriptTags,
            includeViewportMeta: true,
            htmlAttributes: preferences.htmlFullWidth ? " data-fen-full-width" : ""
        )
    }

    /// Scales all text-bearing content by the ratio of the user's font size to the default,
    /// using WebKit's `zoom` (this preview only ever runs inside `WKWebView`) rather than
    /// rewriting every theme's hardcoded px values. `zoom` cascades to descendants, so images
    /// and Mermaid's rendered SVGs get an inverse `zoom` to cancel it out and stay at their
    /// natural size, per the requirement that only text should scale.
    ///
    /// The ratios live in CSS custom properties rather than literal `zoom:` values so
    /// `PreviewWebView` can change them later with a plain `style.setProperty` call -- no
    /// recompose, no reload. `ScrollSyncJS.swift`'s `fontScaleAssignmentJS` sets an inline
    /// style on `documentElement`, which overrides this `:root` rule's value without
    /// touching the page's HTML or navigating, so a zoom step never resets scroll to 0.
    private func fontScaleCSS(preferences: Preferences) -> String {
        let (scale, inverseScale) = Self.fontScaleRatios(fontSize: preferences.fontSize)
        return """
        :root { --fen-font-scale: \(scale); --fen-font-inverse-scale: \(inverseScale); }
        body { zoom: var(--fen-font-scale); }
        img, svg { zoom: var(--fen-font-inverse-scale); }
        """
    }

    /// The single source of truth for the text/inverse-image scale ratios, shared between the
    /// value baked into composed HTML and the value `PreviewWebView` writes live on a zoom step,
    /// so the two can never drift apart.
    static func fontScaleRatios(fontSize: CGFloat) -> (scale: CGFloat, inverseScale: CGFloat) {
        (fontSize / Preferences.defaultFontSize, Preferences.defaultFontSize / fontSize)
    }

    /// Replaces every theme's native `list-style: outside` markers with a CSS-counter/bullet
    /// `::before` plus a hanging indent (`padding-left` + negative `text-indent`). WebKit's
    /// `zoom` (used by `fontScaleCSS` above) breaks the layout link between a native outside
    /// marker and its list item's wrapped lines, so wrapped lines drift right of the first
    /// line at any non-1 zoom factor. A hanging indent never depends on that marker/line-box
    /// relationship, so it stays aligned regardless of zoom. Applied once here rather than
    /// duplicated across all seven theme files.
    ///
    /// `li > p:first-child { display: contents }` fixes a related bug: cmark-gfm wraps a "loose"
    /// list item's content in `<p>` (any list with a blank line between items, or multi-block
    /// item content). A block-level `<p>` can't share a line box with the inline-level `::before`
    /// marker, so WebKit pushes the marker onto its own anonymous block above the text.
    /// `display: contents` removes the paragraph's own box entirely (unlike `display: inline`,
    /// which keeps its margins and doubles the gap between items when a second block follows),
    /// so its text becomes a direct child of `li` and shares its line box with the marker --
    /// matching the fix every theme already applies to task-list checkboxes
    /// (`li > input[type="checkbox"] + p`), generalized to non-checkbox loose items. Later
    /// paragraphs in a multi-paragraph item aren't `:first-child` and stay block, keeping normal
    /// paragraph spacing.
    ///
    /// `li > :not(:first-child) { text-indent: 0 }` undoes an inheritance side effect: `text-indent`
    /// is an inherited property, so `ol > li`/`ul > li`'s hanging `-1.8em` (needed on the marker's
    /// own line) would otherwise leak into a nested blockquote/code-block/second paragraph and
    /// shift its first line left by that same amount. Only the first child shares the marker's
    /// line box and needs the hang; every later child starts its own line box and should render
    /// at zero indent like it would outside a list.
    ///
    /// The `display: contents` rule above surfaces a further side effect that only CSS can't fix:
    /// cmark-gfm emits a whitespace-only text node between `<li>` and a loose item's first `<p>`
    /// (`<li>\n<p>text</p>...`). While that `<p>` was a block box, this whitespace sat at a
    /// block boundary and collapsed away invisibly. Once `display: contents` removes the `<p>`'s
    /// box, that whitespace becomes ordinary inline content sharing the marker's line box, so it
    /// renders as a real leading space before the item's text. `listMarkerWhitespaceJS` below
    /// strips it after load, the same "CSS can't select a text node, so a small script does it"
    /// reasoning as `listMarkerStartJS`.
    private static let listMarkerCSS = """
    ol, ul { list-style: none; padding-left: 0; margin-left: 0; }
    ol { counter-reset: fen-ol; contain: style; }
    ol > li { counter-increment: fen-ol; padding-left: 1.8em; text-indent: -1.8em; }
    ol > li::before { content: counter(fen-ol) '. '; display: inline-block; width: 1.8em; text-indent: 0; }
    ul > li { padding-left: 1.8em; text-indent: -1.8em; }
    ul > li::before { content: '•'; display: inline-block; width: 1.8em; text-indent: 0; }
    li:has(> input[type="checkbox"]) { padding-left: 1.5em; text-indent: 0; }
    li:has(> input[type="checkbox"])::before { content: none; }
    li > p:first-child { display: contents; }
    li > :not(:first-child) { text-indent: 0; }
    """

    /// WebKit in this app doesn't resolve `attr(start type(<integer>))` inside `calc()`
    /// (confirmed via `CSS.supports`), so a Markdown ordered list's custom start number
    /// (`<ol start="5">`, from e.g. `5. five`) can't be picked up in pure CSS. Read it from
    /// the DOM instead and set the counter's starting value as an inline style, which wins
    /// over the stylesheet rule above by specificity.
    private static let listMarkerStartJS = """
    document.querySelectorAll('ol[start]').forEach(function (ol) {
        var start = parseInt(ol.getAttribute('start'), 10);
        if (!isNaN(start)) { ol.style.counterReset = 'fen-ol ' + (start - 1); }
    });
    """

    /// See the `display: contents` doc comment on `listMarkerCSS` above: removes the
    /// whitespace-only text node cmark-gfm emits between `<li>` and a loose item's first `<p>`,
    /// which `display: contents` turns into a visible leading space before the marker's text.
    private static let listMarkerWhitespaceJS = """
    document.querySelectorAll('li > p:first-child').forEach(function (p) {
        var prev = p.previousSibling;
        if (prev && prev.nodeType === Node.TEXT_NODE && /^\\s*$/.test(prev.textContent)) {
            prev.remove();
        }
    });
    """

    /// Visual treatment for the 5 GFM alert types (issue #29's `MarkdownRenderer.applyAlertMarkup`
    /// emits `markdown-alert markdown-alert-<type>` on the blockquote). Applied once here rather
    /// than duplicated across all 7 theme files, the same reasoning `listMarkerCSS` above already
    /// uses. A `.markdown-alert` class selector out-specifies a theme's plain `blockquote` rule,
    /// so this always wins the border-color/background cascade regardless of style-tag order.
    /// Colors are semi-transparent so they read correctly over both light and dark theme
    /// backgrounds without needing a per-theme variant.
    private static let alertsCSS = """
    blockquote.markdown-alert { border-left-width: 4px; border-radius: 3px; }
    blockquote.markdown-alert-note { border-left-color: #0969da; background-color: rgba(9, 105, 218, 0.1); }
    blockquote.markdown-alert-tip { border-left-color: #1a7f37; background-color: rgba(26, 127, 55, 0.1); }
    blockquote.markdown-alert-important {
        border-left-color: #8250df; background-color: rgba(130, 80, 223, 0.1);
    }
    blockquote.markdown-alert-warning { border-left-color: #9a6700; background-color: rgba(154, 103, 0, 0.1); }
    blockquote.markdown-alert-caution { border-left-color: #cf222e; background-color: rgba(207, 34, 46, 0.1); }
    div.fen-notice {
        border-left: 4px solid #9a6700; border-radius: 3px; background-color: rgba(154, 103, 0, 0.1);
        padding: 0.5em 1em; margin: 1em 0;
    }
    div.fen-notice p.fen-notice-title { font-weight: bold; margin: 0 0 0.5em; color: #9a6700; }
    div.fen-notice pre { margin: 0; overflow-x: auto; white-space: pre; }
    p.markdown-alert-title { font-weight: bold; margin-top: 0; }
    .markdown-alert-note p.markdown-alert-title { color: #0969da; }
    .markdown-alert-tip p.markdown-alert-title { color: #1a7f37; }
    .markdown-alert-important p.markdown-alert-title { color: #8250df; }
    .markdown-alert-warning p.markdown-alert-title { color: #9a6700; }
    .markdown-alert-caution p.markdown-alert-title { color: #cf222e; }
    """

    /// A `[[name]]` with no document (issue #36) reads as plain, muted text with a dotted underline.
    private static let wikiLinkCSS = """
    span.wikilink-unresolved { opacity: 0.6; border-bottom: 1px dotted currentColor; cursor: help; }
    """

    /// Focus mode's preview-pane sync (issue #127 rule 3.1): dims a rendered block that falls
    /// outside the editor's active Focus Mode range. Unconditionally included in every composed
    /// document, like `listMarkerCSS` -- toggling Focus Mode on/off never triggers a recompose
    /// (rule 2.4), only a `.fen-focus-dim` class toggle `scroll-sync.js`'s `setFocusRange` drives.
    static let focusModeCSS = """
    .fen-focus-dim { opacity: 0.35; transition: opacity 120ms; }
    """

    /// Scopes a table wider than the viewport to its own horizontal scrollbar, the same way
    /// `pre { overflow: auto }` already scopes an overlong code line -- without this, no theme
    /// constrains `table`'s width, so an oversized table stretches `body` itself and the whole
    /// *document* becomes horizontally scrollable. That's a problem beyond the table looking
    /// wrong: the line-number gutter's `.fen-gutter-line` divs (`position: absolute`, anchored to
    /// the document's initial containing block per `lineNumberGutterTags`'s doc comment) scroll
    /// away with the rest of the document's content instead of staying pinned under the
    /// viewport-fixed `.fen-gutter-rail`, which is the actual bug report this fixes. `width:
    /// max-content` keeps the table at its natural (possibly overflowing) width instead of
    /// shrinking its columns to fit; `max-width: 100%` is what actually triggers `overflow-x` once
    /// that natural width exceeds the container.
    static let tableOverflowCSS = """
    table { display: block; width: max-content; max-width: 100%; overflow-x: auto; }
    """

    private func syntaxHighlightingTags(
        preferences: Preferences,
        appearanceOverride: PreviewAppearanceMode? = nil
    ) -> (styles: [String], scripts: [String]) {
        guard preferences.htmlSyntaxHighlighting else { return ([], []) }

        var styles: [String] = []
        var scripts: [String] = []
        let effectiveHighlightThemeName = Self.resolveEffectiveHighlightThemeName(
            preferences: preferences,
            appearanceOverride: appearanceOverride
        )
        if let themeCSS = loadHighlightThemeCSS(named: effectiveHighlightThemeName) {
            styles.append(inlineStyle(themeCSS))
        }
        if preferences.htmlLineNumbers, let lineNumCSS = loadHighlightLineNumbersCSS() {
            styles.append(inlineStyle(lineNumCSS))
        }
        if let highlightJS = loadHighlightCoreJS() {
            scripts.append(inlineScript(highlightJS))
        }
        if preferences.htmlLineNumbers {
            scripts.append(inlineScript("window.__fenLineNumbers = true;"))
        }
        if let initJS = loadHighlightInitJS() {
            scripts.append(inlineScript(initJS))
        }
        return (styles, scripts)
    }

    private func mathJaxTags(preferences: Preferences) -> [String] {
        guard preferences.htmlMathJax else { return [] }

        // Inline formulas reach the page as `\(...\)`, MathJax's default, so no config object
        // is needed. `$` is never a MathJax delimiter: `MarkdownRenderer.hideInlineMath` decides
        // which `$` pairs are math (issue #250).
        var scripts: [String] = []
        if let mathJaxJS = loadExtensionFile(named: "mathjax-tex-svg", ext: "js") {
            scripts.append(inlineScript(mathJaxJS))
        }
        return scripts
    }

    /// `fitToWidth` makes `mermaid-zoom.js` scale each diagram to the preview's width. Only the live
    /// preview wants that. Export, print and editor snapshots keep a diagram at its natural size.
    private func mermaidTags(
        preferences: Preferences,
        effectiveStyleName: String,
        fitToWidth: Bool = false
    ) -> (styles: [String], scripts: [String]) {
        guard preferences.htmlMermaid else { return ([], []) }

        let mermaidTheme = effectiveStyleName.contains("Dark") ? "dark" : "default"
        let themeScript = inlineScript(
            "window.__fenMermaidTheme = \"\(mermaidTheme)\"; window.__fenMermaidFit = \(fitToWidth);"
        )

        let styles = [loadExtensionFile(named: "mermaid-zoom", ext: "css")]
            .compactMap(\.self)
            .map { inlineStyle($0) }

        let scripts = [themeScript] + [
            loadExtensionFile(named: "mermaid.min", ext: "js"),
            loadExtensionFile(named: "mermaid-zoom", ext: "js"),
            loadExtensionFile(named: "mermaid.init", ext: "js"),
        ]
        .compactMap(\.self)
        .map { inlineScript($0) }

        return (styles, scripts)
    }

    private func taskListTags(preferences: Preferences) -> [String] {
        guard preferences.htmlTaskList,
              let taskJS = loadExtensionFile(named: "tasklist", ext: "js") else { return [] }
        return [inlineScript(taskJS)]
    }

    private func copyButtonTags(preferences: Preferences) -> (styles: [String], scripts: [String]) {
        guard preferences.htmlCopyButton else { return ([], []) }

        let styles = [loadExtensionFile(named: "copy-button", ext: "css")]
            .compactMap(\.self)
            .map { inlineStyle($0) }
        let scripts = [loadExtensionFile(named: "copy-button", ext: "js")]
            .compactMap(\.self)
            .map { inlineScript($0) }
        return (styles, scripts)
    }

    private func scrollSyncTags(sourceLineCount: Int, sourceLineOffset: Int) -> [String] {
        guard let scrollSyncJS = loadResourceFile(name: "scroll-sync", ext: "js", subdirectory: "ScrollSync")
        else { return [] }
        var tags = [
            inlineScript(
                "window.__fenTotalSourceLines = \(sourceLineCount); " +
                    "window.__fenSourceLineOffset = \(sourceLineOffset);"
            ),
            inlineScript(scrollSyncJS),
        ]
        if let liveResizeJS = loadResourceFile(name: "live-resize", ext: "js", subdirectory: "ScrollSync") {
            tags.append(inlineScript(liveResizeJS))
        }
        return tags
    }

    private func htmlDocument(
        title: String?,
        body: String,
        styleTags: [String],
        scriptTags: [String],
        includeViewportMeta: Bool,
        htmlAttributes: String = ""
    ) -> String {
        let titleTag = title.map { "<title>\($0)</title>" } ?? ""
        let styleBlock = styleTags.joined(separator: "\n")
        let scriptBlock = scriptTags.joined(separator: "\n")
        let viewportMeta = includeViewportMeta
            ? "<meta name=\"viewport\" content=\"width=device-width, initial-scale=1.0, user-scalable=yes\">"
            : ""

        return """
        <!DOCTYPE html>
        <html\(htmlAttributes)>
        <head>
        <meta charset="utf-8">
        \(viewportMeta)
        \(titleTag)
        \(styleBlock)
        </head>
        <body>
        \(body)
        \(scriptBlock)
        </body>
        </html>
        """
    }

    /// Compose HTML suitable for export (optionally without styles/scripts). `documentOverrides`
    /// (issue #85) lets a document's own `fen:` front matter substitute its theme for
    /// `preferences.htmlStyleName`, mirroring `compose`'s own `documentOverrides` parameter.
    public func composeForExport(
        title: String?,
        body: String,
        preferences: Preferences,
        includeStyles: Bool,
        includeHighlighting: Bool,
        appearanceOverride: PreviewAppearanceMode? = nil,
        documentOverrides: DocumentPreviewOverrides = .none
    ) -> String {
        let (styleTags, scriptTags) = exportStyleAndScriptTags(
            preferences: preferences,
            body: body,
            includeStyles: includeStyles,
            includeHighlighting: includeHighlighting,
            appearanceOverride: appearanceOverride,
            documentOverrides: documentOverrides
        )
        return htmlDocument(
            title: title, body: body, styleTags: styleTags, scriptTags: scriptTags, includeViewportMeta: false
        )
    }

    /// Compose HTML for paginated PDF export (issue #30) or printing (issue #32) -- the same
    /// style/script assembly `composeForExport` uses (always with styles and syntax
    /// highlighting, since a PDF/printout has no live preference toggle to react to), plus
    /// `print.css`'s break-avoidance rules so content never gets sliced across a page boundary.
    /// Page margins come from `NSPrintInfo`/`UIPrintPageRenderer` (the platform print pipeline),
    /// not CSS, so the two never double up. Uses `preferences.printStyleName` in place of
    /// `htmlStyleName` when set (issue #82), so a document can be previewed in one theme family
    /// but printed/exported in another; likewise `preferences.printAppearanceMode` in place of
    /// `previewAppearanceMode` when set (issue #98), so print/export can use a different
    /// light/dark polarity than the live preview -- e.g. a dark on-screen preview with a light
    /// printout -- without the user having to flip Appearance back and forth.
    /// `documentOverrides` (issue #85) takes precedence over both when its `styleName` is set.
    public func composeForPrint(
        title: String?,
        body: String,
        preferences: Preferences,
        documentOverrides: DocumentPreviewOverrides = .none
    ) -> String {
        var (styleTags, scriptTags) = exportStyleAndScriptTags(
            preferences: preferences,
            body: body,
            includeStyles: true,
            includeHighlighting: true,
            styleNameOverride: preferences.printStyleName,
            appearanceOverride: preferences.printAppearanceMode,
            documentOverrides: documentOverrides
        )
        if let printCSS = loadExtensionFile(named: "print", ext: "css") {
            styleTags.append(inlineStyle(printCSS))
        }
        return htmlDocument(
            title: title, body: body, styleTags: styleTags, scriptTags: scriptTags, includeViewportMeta: false
        )
    }

    /// Shared style/script-tag assembly for `composeForExport` and `composeForPrint` (rule 5.1)
    /// -- the theme stylesheet, optional syntax highlighting, Mermaid/MathJax rendering (issue
    /// #84), and optional user custom CSS every non-live-preview HTML document needs. Resolves
    /// the theme through the same `resolveEffectiveStyleName` `compose` uses (issue #98).
    /// `styleNameOverride`/`appearanceOverride` let `composeForPrint` substitute `printStyleName`/
    /// `printAppearanceMode` for `htmlStyleName`/`previewAppearanceMode` (issues #82, #98);
    /// `composeForExport` never passes either, since HTML export has no separate theme or
    /// appearance setting. `documentOverrides.styleName` (issue #85), when set, still wins over
    /// both style overrides.
    private func exportStyleAndScriptTags(
        preferences: Preferences,
        body: String,
        includeStyles: Bool,
        includeHighlighting: Bool,
        styleNameOverride: String? = nil,
        appearanceOverride: PreviewAppearanceMode? = nil,
        documentOverrides: DocumentPreviewOverrides = .none
    ) -> (styleTags: [String], scriptTags: [String]) {
        var styleTags: [String] = []
        var scriptTags: [String] = []

        let effectiveStyleName = Self.resolveEffectiveStyleName(
            preferences: preferences,
            familyOverride: styleNameOverride,
            appearanceOverride: appearanceOverride,
            documentOverrides: documentOverrides
        )
        if includeStyles, let css = loadStyleCSS(named: effectiveStyleName) {
            styleTags.append(inlineStyle(css))
        }

        if includeHighlighting, preferences.htmlSyntaxHighlighting {
            let effectiveHighlightThemeName = Self.resolveEffectiveHighlightThemeName(
                preferences: preferences,
                appearanceOverride: appearanceOverride
            )
            if let themeCSS = loadHighlightThemeCSS(named: effectiveHighlightThemeName) {
                styleTags.append(inlineStyle(themeCSS))
            }
            if let highlightJS = loadHighlightCoreJS() {
                scriptTags.append(inlineScript(highlightJS))
            }
            if let initJS = loadHighlightInitJS() {
                scriptTags.append(inlineScript(initJS))
            }
        }

        scriptTags += mathJaxTags(preferences: preferences)

        let mermaid = mermaidTags(preferences: preferences, effectiveStyleName: effectiveStyleName)
        styleTags += mermaid.styles
        scriptTags += mermaid.scripts

        let stlViewer = stlViewerTags(preferences: preferences, body: body)
        styleTags += stlViewer.styles
        scriptTags += stlViewer.scripts

        let geoJSONMap = geoJSONMapTags(preferences: preferences, body: body)
        styleTags += geoJSONMap.styles
        scriptTags += geoJSONMap.scripts

        scriptTags += renderCompletionTags(preferences: preferences, body: body)

        if preferences.customCSSEnabled,
           !preferences.customCSS.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            styleTags.append(inlineStyle(Self.sanitizeCustomCSS(preferences.customCSS)))
        }

        return (styleTags, scriptTags)
    }

    /// A signal `PDFRenderer` waits on (issue #84) before rasterizing exported/printed HTML to
    /// PDF, so Mermaid's, MathJax's, the STL viewer's (issue #120), and the GeoJSON/TopoJSON
    /// map's (issue #121) async post-load rendering can't race the capture and be caught
    /// half-drawn or blank. Returns no script at all when none are enabled --
    /// `window.__fenRenderComplete` stays `undefined`, which `PDFRenderer`'s wait treats as
    /// already-complete, so a document using none of them (or raw HTML fed directly into
    /// `PDFRenderer` by a test, which never sees this script) never waits on a signal nobody
    /// will ever set. Harmless when the composed HTML is opened directly in a browser (HTML
    /// export) -- the flag is set and never read by anything there.
    private func renderCompletionTags(preferences: Preferences, body: String) -> [String] {
        let geoJSONMapLoaded = preferences.htmlGeoJSONMaps &&
            (body.contains(#"class="language-geojson""#) || body.contains(#"class="language-topojson""#))
        guard preferences.htmlMermaid || preferences.htmlMathJax || preferences.htmlSTLViewer || geoJSONMapLoaded
        else { return [] }

        let mermaidPromise = preferences.htmlMermaid
            ? "(window.__fenMermaidReadyPromise || Promise.resolve())"
            : "Promise.resolve()"
        let mathJaxPromise = preferences.htmlMathJax
            ? "((window.MathJax && window.MathJax.startup && window.MathJax.startup.promise) || Promise.resolve())"
            : "Promise.resolve()"
        let stlPromise = preferences.htmlSTLViewer
            ? "(window.__fenSTLReadyPromise || Promise.resolve())"
            : "Promise.resolve()"
        let geoJSONPromise = geoJSONMapLoaded
            ? "(window.__fenGeoJSONReadyPromise || Promise.resolve())"
            : "Promise.resolve()"

        let script = """
        window.__fenRenderComplete = false;
        Promise.all([\(mermaidPromise), \(mathJaxPromise), \(stlPromise), \(geoJSONPromise)])
            .then(function () { window.__fenRenderComplete = true; })
            .catch(function () { window.__fenRenderComplete = true; });
        """
        return [inlineScript(script)]
    }

    // MARK: - Resource Loading

    func loadStyleCSS(named name: String) -> String? {
        loadResourceFile(name: name, ext: "css", subdirectory: "Styles")
    }

    private func loadHighlightThemeCSS(named name: String) -> String? {
        loadResourceFile(name: name, ext: "css", subdirectory: "Highlight/themes")
    }

    private func loadHighlightCoreJS() -> String? {
        loadResourceFile(name: "highlight.min", ext: "js", subdirectory: "Highlight")
    }

    private func loadHighlightInitJS() -> String? {
        loadResourceFile(name: "highlight.init", ext: "js", subdirectory: "Highlight")
    }

    private func loadHighlightLineNumbersCSS() -> String? {
        loadResourceFile(name: "line-numbers", ext: "css", subdirectory: "Highlight")
    }

    func loadExtensionFile(named name: String, ext: String) -> String? {
        loadResourceFile(name: name, ext: ext, subdirectory: "Extensions")
    }

    private func loadResourceFile(name: String, ext: String, subdirectory: String) -> String? {
        guard let url = coreBundle.url(forResource: name, withExtension: ext, subdirectory: subdirectory) else {
            return nil
        }
        return try? String(contentsOf: url, encoding: .utf8)
    }

    // MARK: - HTML Helpers

    func inlineStyle(_ css: String) -> String {
        "<style>\n\(css)\n</style>"
    }

    func inlineScript(_ js: String) -> String {
        "<script>\n\(js)\n</script>"
    }
}
