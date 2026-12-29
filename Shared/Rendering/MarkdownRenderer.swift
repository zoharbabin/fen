import cmark_gfm
import cmark_gfm_extensions
import Foundation
import Yams

/// Renders Markdown text to HTML using cmark-gfm.
public struct MarkdownRenderer: Sendable {
    public struct Options: Sendable {
        public var tables: Bool = true
        public var strikethrough: Bool = true
        public var autolink: Bool = true
        public var taskList: Bool = true
        public var tagfilter: Bool = false
        public var hardBreaks: Bool = false
        public var smartPunctuation: Bool = false
        public var footnotes: Bool = true
        /// `==text==` -> `<mark>text</mark>`. Not a cmark-gfm extension (no such syntax
        /// extension exists there), so this is applied as a post-processing pass over the
        /// rendered HTML rather than a parser option -- see `applyHighlightMarkup`.
        public var highlight: Bool = false
        /// `> [!NOTE]` / `[!TIP]` / `[!IMPORTANT]` / `[!WARNING]` / `[!CAUTION]` -> a styled
        /// alert block. Not a cmark-gfm syntax extension (none exists there either -- see
        /// issue #29), so this is applied as a post-processing pass over the rendered HTML,
        /// following the same technique as `highlight` above -- see `applyAlertMarkup`.
        public var alerts: Bool = true
        /// `:rocket:` -> "🚀". Not a cmark-gfm extension (no such syntax extension exists
        /// there), so this is applied as a post-processing pass over the rendered HTML, same as
        /// `highlight` above -- see `applyEmojiShortcodes` in `MarkdownRenderer+Emoji.swift`.
        public var emojiShortcodes: Bool = true
        /// `[[name]]` -> a link to a document of the same workspace (issue #36), or `nil` to leave
        /// the text as written. See `applyWikiLinks` in `MarkdownRenderer+WikiLinks.swift`.
        public var wikiLinks: WikiLinkResolver?
        /// Lets raw HTML in the source pass through cmark-gfm (which otherwise strips it to an
        /// HTML comment) via `CMARK_OPT_UNSAFE`, matching GitHub's rendering of tags like
        /// `<details>`/`<sub>`/`<kbd>`. Always paired with an async DOMPurify sanitize pass --
        /// see `HTMLSanitizer` -- run by the caller between `render` and `HTMLComposer.compose`;
        /// this flag only controls whether cmark emits the raw HTML for that pass to clean, it
        /// does not sanitize by itself. See issue #118.
        public var sanitizeRawHTML: Bool = true
        public var renderTOC: Bool = false
        public var detectFrontMatter: Bool = true
        /// Emits `data-sourcepos="startLine:col-endLine:col"` on block elements, which
        /// `Shared/Resources/ScrollSync/scroll-sync.js` uses to correct for uneven density
        /// between the source Markdown and the rendered HTML. Off by default since it's
        /// only useful to the live preview, not export.
        public var sourcePositions: Bool = false
        /// Which inline math delimiters to hide from cmark and hand to MathJax as `\(...\)`
        /// (issue #250). Empty leaves the text alone. See `hideInlineMath`.
        public var inlineMath: LivePreviewEditing.MathDelimiters = []
        /// Replaces a pandoc grid table with a notice that Fen renders pipe tables only
        /// (issue #258). Off by default so exports keep the source text as written; the live
        /// preview turns it on.
        public var gridTableNotice: Bool = false
        /// Which way text runs (issue #285). A document's own `fen: {direction:}` front matter wins.
        public var textDirection: TextDirectionMode = .auto

        public init() {}

        public static func from(preferences: Preferences) -> Options {
            var opts = Options()
            opts.tables = preferences.extensionTables
            opts.strikethrough = preferences.extensionStrikethrough
            opts.autolink = preferences.extensionAutolink
            opts.taskList = preferences.htmlTaskList
            opts.hardBreaks = preferences.htmlHardWrap
            opts.smartPunctuation = preferences.extensionSmartyPants
            opts.renderTOC = preferences.htmlRendersTOC
            opts.detectFrontMatter = preferences.htmlDetectFrontMatter
            opts.footnotes = preferences.extensionFootnotes
            opts.highlight = preferences.extensionHighlight
            opts.alerts = preferences.extensionAlerts
            opts.emojiShortcodes = preferences.extensionEmoji
            opts.sanitizeRawHTML = preferences.extensionSanitizeRawHTML
            opts.textDirection = preferences.textDirection
            if preferences.htmlMathJax {
                opts.inlineMath = preferences.htmlMathJaxInlineDollar ? [.parentheses, .dollars] : .parentheses
            }
            return opts
        }
    }

    public struct RenderResult: @unchecked Sendable {
        public let html: String
        public let frontMatter: [String: Any]?
        public let title: String?
        /// Number of lines stripped from the front of the source before parsing (0 if there was
        /// no front matter). cmark-gfm's `data-sourcepos` line numbers are relative to the
        /// stripped text, so scroll-sync must add this back to recover the raw-source line number.
        public let frontMatterLineCount: Int
        /// Every heading in document order, independent of `Options.renderTOC` -- consumers
        /// like the document outline navigator (issue #12) need this list even when `[TOC]`
        /// rendering is off. `startLine` is only populated when `Options.sourcePositions` is on
        /// (it's read off the same `data-sourcepos` attribute scroll-sync already relies on).
        public let headings: [Heading]

        /// Document-ordered list of every block-start source line carrying `data-sourcepos`
        /// (issue #113) -- the exact same attribute `Shared/Resources/ScrollSync/scroll-sync.js`'s
        /// `computeAnchors()` walks via `document.querySelectorAll("[data-sourcepos]")`. Feeding
        /// the editor's anchor table (`computeEditorLineAnchors`) this same breakpoint set is the
        /// issue #113 fix: sampling at the preview's own block boundaries, instead of an
        /// independently-chosen line stride, makes the two panes' interpolation tables agree by
        /// construction rather than by coincidence. Empty unless `Options.sourcePositions` is on.
        /// Relative to the front-matter-stripped text, matching `Heading.startLine`'s convention --
        /// add `frontMatterLineCount` back to recover the raw-source line number.
        public let blockStartLines: [Int]

        /// frontMatter is [String: Any] which isn't Sendable, but we only
        /// produce it from controlled YAML parsing. Mark as safe.
        static let empty = RenderResult(
            html: "", frontMatter: nil, title: nil, frontMatterLineCount: 0, headings: [], blockStartLines: []
        )
    }

    /// One Markdown heading, extracted from the rendered `<h1>`-`<h6>` tags. Shared by both
    /// `[TOC]` HTML generation and the document outline navigator (issue #12) so there's one
    /// heading-extraction implementation, not two.
    public struct Heading: Sendable, Equatable {
        public let level: Int
        public let text: String
        public let slug: String
        /// 1-based source line the heading starts on, or `nil` if `Options.sourcePositions`
        /// was off for this render.
        public let startLine: Int?

        public init(level: Int, text: String, slug: String, startLine: Int? = nil) {
            self.level = level
            self.text = text
            self.slug = slug
            self.startLine = startLine
        }
    }

    public init() {
        // Register GFM extensions once
        cmark_gfm_core_extensions_ensure_registered()
    }

    /// Extracts and parses just the leading YAML front-matter block, without running a full
    /// parse/render pass. Lets a caller (e.g. `SplitEditorView`, resolving issue #27's
    /// per-document preview overrides) inspect front matter before deciding render options,
    /// without paying for cmark twice per render. Returns `nil` if there's no front-matter
    /// block or it doesn't parse as YAML.
    public func peekFrontMatter(_ markdown: String) -> [String: Any]? {
        extractFrontMatter(from: markdown).yaml
    }

    /// Render markdown text to HTML with the given options.
    public func render(_ markdown: String, options: Options = Options()) -> RenderResult {
        var text = markdown
        var frontMatter: [String: Any]?
        var title: String?
        var frontMatterLineCount = 0

        // Extract YAML front matter
        if options.detectFrontMatter {
            let extracted = extractFrontMatter(from: text)
            text = extracted.stripped
            frontMatter = extracted.yaml
            title = extracted.yaml?["title"] as? String
            frontMatterLineCount = extracted.lineCount
        }

        let hidden = hideInlineMath(in: text, delimiters: options.inlineMath)
        text = hidden.text

        // Parse markdown to AST
        // CMARK_OPT_UNSAFE lets raw HTML in the source through -- cmark-gfm otherwise strips it
        // to an HTML comment. Always paired with the caller running `HTMLSanitizer` (vendored
        // DOMPurify) on the returned `html` before it reaches a WKWebView or an export -- see
        // issue #118 and the `sanitizeRawHTML` doc comment on `Options`.
        let cmarkOptions: Int32 = (options.footnotes ? CMARK_OPT_FOOTNOTES : 0)
            | (options.hardBreaks ? CMARK_OPT_HARDBREAKS : 0)
            | (options.smartPunctuation ? CMARK_OPT_SMART : 0)
            | (options.sourcePositions ? CMARK_OPT_SOURCEPOS : 0)
            | (options.sanitizeRawHTML ? CMARK_OPT_UNSAFE : 0)

        guard let parser = cmark_parser_new(cmarkOptions) else {
            return .empty
        }
        defer { cmark_parser_free(parser) }

        attachSyntaxExtensions(to: parser, options: options)

        // Feed text to parser
        cmark_parser_feed(parser, text, text.utf8.count)
        guard let doc = cmark_parser_finish(parser) else {
            return .empty
        }
        defer { cmark_node_free(doc) }

        // Render to HTML
        guard let htmlPtr = cmark_render_html(doc, cmarkOptions, cmark_parser_get_syntax_extensions(parser)) else {
            return .empty
        }
        var html = applyGridTableNotice(to: String(cString: htmlPtr), enabled: options.gridTableNotice)
        free(htmlPtr)

        if options.highlight {
            html = applyHighlightMarkup(to: html)
        }

        if options.alerts {
            html = applyAlertMarkup(to: html)
        }

        if options.emojiShortcodes {
            html = applyEmojiShortcodes(to: html)
        }

        if let resolver = options.wikiLinks {
            html = applyWikiLinks(to: html, resolver: resolver)
        }

        html = restoreInlineMath(in: html, formulas: hidden.formulas)

        // Heading extraction always runs so RenderResult.headings is populated regardless of
        // renderTOC (the document outline navigator, issue #12, needs it even with [TOC] off);
        // only the HTML itself is rewritten with ids/TOC markup when renderTOC is on, to keep
        // that output unchanged for consumers who never opt into it.
        let extracted = extractHeadingsAndAssignIDs(from: html)
        if options.renderTOC {
            html = extracted.html
            html = replaceTOCMarker(in: html, with: extracted.toc)
        }

        html = applyTextDirection(to: html, frontMatter: frontMatter, options: options)

        return RenderResult(
            html: html,
            frontMatter: frontMatter,
            title: title,
            frontMatterLineCount: frontMatterLineCount,
            headings: extracted.headings,
            blockStartLines: options.sourcePositions ? extractBlockStartLines(from: html) : []
        )
    }

    /// Right-to-left layout (issue #285): a document's `fen: {direction:}` wins over your setting.
    private func applyTextDirection(to html: String, frontMatter: [String: Any]?, options: Options) -> String {
        let direction = DocumentPreviewOverrides.textDirection(frontMatter: frontMatter) ?? options.textDirection
        return HTMLDirection.annotate(html, mode: direction)
    }

    /// Document-ordered `data-sourcepos` start lines (issue #113) -- every block-level element
    /// cmark-gfm annotated, deduplicated to one entry per distinct line since several nested
    /// elements (a loose list's `<li>` and its inner `<p>`, a table row and its cells) commonly
    /// share the same start line. Mirrors `scroll-sync.js`'s `computeAnchors()`, which walks
    /// `document.querySelectorAll("[data-sourcepos]")` in the same document order -- this is a
    /// regex pass over the same rendered HTML string that becomes that DOM, so the two lists
    /// agree by construction, not by coincidence.
    private func extractBlockStartLines(from html: String) -> [Int] {
        guard let regex = try? NSRegularExpression(pattern: #"data-sourcepos="(\d+):"#) else { return [] }
        let nsHTML = html as NSString
        let matches = regex.matches(in: html, range: NSRange(location: 0, length: nsHTML.length))

        var result: [Int] = []
        for match in matches {
            guard let line = Int(nsHTML.substring(with: match.range(at: 1))) else { continue }
            if result.last != line {
                result.append(line)
            }
        }
        return result
    }

    /// Attaches each enabled GFM syntax extension (table/strikethrough/autolink/tasklist/
    /// tagfilter) to `parser`.
    private func attachSyntaxExtensions(to parser: UnsafeMutablePointer<cmark_parser>, options: Options) {
        if options.tables, let ext = cmark_find_syntax_extension("table") {
            cmark_parser_attach_syntax_extension(parser, ext)
        }
        if options.strikethrough, let ext = cmark_find_syntax_extension("strikethrough") {
            cmark_parser_attach_syntax_extension(parser, ext)
        }
        if options.autolink, let ext = cmark_find_syntax_extension("autolink") {
            cmark_parser_attach_syntax_extension(parser, ext)
        }
        if options.taskList, let ext = cmark_find_syntax_extension("tasklist") {
            cmark_parser_attach_syntax_extension(parser, ext)
        }
        if options.tagfilter, let ext = cmark_find_syntax_extension("tagfilter") {
            cmark_parser_attach_syntax_extension(parser, ext)
        }
    }

    // MARK: - Front Matter

    private struct FrontMatterResult {
        let stripped: String
        let yaml: [String: Any]?
        let lineCount: Int
    }

    private func extractFrontMatter(from text: String) -> FrontMatterResult {
        guard text.hasPrefix("---") else { return FrontMatterResult(stripped: text, yaml: nil, lineCount: 0) }

        let lines = text.components(separatedBy: "\n")
        guard lines.count > 2 else { return FrontMatterResult(stripped: text, yaml: nil, lineCount: 0) }

        var endIndex: Int?
        for i in 1 ..< lines.count where lines[i].trimmingCharacters(in: .whitespacesAndNewlines) == "---" {
            endIndex = i
            break
        }

        guard let end = endIndex else { return FrontMatterResult(stripped: text, yaml: nil, lineCount: 0) }

        let yamlContent = lines[1 ..< end].joined(separator: "\n")
        let remaining = lines[(end + 1)...].joined(separator: "\n")

        let yaml = try? Yams.load(yaml: yamlContent) as? [String: Any]
        return FrontMatterResult(stripped: remaining, yaml: yaml, lineCount: end + 1)
    }

    // MARK: - Highlight Extension (==text== -> <mark>, issue #52)

    /// Wraps `==text==` spans in `<mark>`, skipping any span inside a `<pre>`/`<code>` block or
    /// inside any HTML tag itself (e.g. a `==` pair inside a link's `href` query string) --
    /// cmark has already rendered code spans/fences and tags to HTML by this point, so scanning
    /// for them (rather than the original Markdown backticks/fences) is what keeps literal
    /// `==...==` inside code, or inside tag markup, untouched.
    private func applyHighlightMarkup(to html: String) -> String {
        let pattern = #"<pre[^>]*>.*?</pre>|<code[^>]*>.*?</code>|<[^>]*>|==([^=\n]+?)=="#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]) else {
            return html
        }

        let nsHTML = html as NSString
        let matches = regex.matches(in: html, range: NSRange(location: 0, length: nsHTML.length))
        guard !matches.isEmpty else { return html }

        var result = ""
        var cursor = 0
        for match in matches {
            result += nsHTML.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
            let highlightRange = match.range(at: 1)
            if highlightRange.location != NSNotFound {
                result += "<mark>\(nsHTML.substring(with: highlightRange))</mark>"
            } else {
                result += nsHTML.substring(with: match.range)
            }
            cursor = match.range.location + match.range.length
        }
        result += nsHTML.substring(with: NSRange(location: cursor, length: nsHTML.length - cursor))
        return result
    }

    // Alerts extension (> [!NOTE] etc. -> styled alert block, issue #29) lives in
    // MarkdownRenderer+Alerts.swift, split out to keep this file under swiftlint's
    // file/type length limits -- see that file for `applyAlertMarkup`.

    // Heading extraction & TOC generation extension (issue #12/#21) lives in
    // MarkdownRenderer+TOC.swift, split out to keep this file under swiftlint's
    // file/type length limits -- see that file for `extractHeadingsAndAssignIDs`.
}
