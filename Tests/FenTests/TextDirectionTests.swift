@testable import FenCore
import Foundation
import Testing

/// Issue #285: which way each block of a document runs.
struct TextDirectionTests {
    private func render(_ markdown: String, _ configure: (inout MarkdownRenderer.Options) -> Void = { _ in
    }) -> String {
        var options = MarkdownRenderer.Options()
        configure(&options)
        return MarkdownRenderer().render(markdown, options: options).html
    }

    @Test(arguments: [
        "שלום עולם.",
        "Acme Player הוא רכיב וידאו לאתרי תוכן.",
        "Globex ש\"ח",
        "`npm install` הריצו בטרמינל.",
        "https://example.com/a/very/long/path פתחו את הקישור.",
        "يدعم Visual Studio Code اللغة العربية بشكل كامل.",
        "این برنامه می\u{200C}تواند متن فارسی را نمایش دهد.",
        "یہ ایک اردو جملہ ہے۔",
        "דאָס איז אַ ייִדישער זאַץ.",
        "**Acme Player** – נגן קטן לדוגמה בלבד.",
    ])
    func rightToLeftText(_ markdown: String) {
        #expect(render(markdown).hasPrefix("<p dir=\"rtl\">"), "\(render(markdown))")
    }

    @Test(arguments: [
        "The Hebrew word שלום means hello.",
        "See the תקנון section for details.",
        "Plain English with a number, 42, and an emoji 🎉.",
        "Ελληνικά, русский, 日本語 and हिन्दी all read left to right.",
    ])
    func leftToRightText(_ markdown: String) {
        #expect(!render(markdown).contains("dir="), "\(render(markdown))")
    }

    @Test func aDocumentWithoutRightToLeftTextIsUnchanged() throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let demo = try String(contentsOf: repoRoot.appendingPathComponent("assets/demo.md"), encoding: .utf8)
        let automatic = render(demo) { $0.renderTOC = true }
        let off = render(demo) {
            $0.renderTOC = true
            $0.textDirection = .leftToRight
        }
        #expect(automatic == off)
        #expect(!automatic.contains("dir=\""))
    }

    @Test func eachBlockFollowsItsOwnText() {
        let html = render("פסקה בעברית.\n\nAn English paragraph.\n\nעוד פסקה.")
        #expect(html.contains("<p dir=\"rtl\">פסקה"))
        #expect(html.contains("<p>An English paragraph.</p>"))
    }

    @Test func aWrappedParagraphIsJudgedAsOneBlock() {
        let html = render("זה משפט ארוך בעברית שנמשך\nto a second line in English\nוחוזר שוב לעברית בסוף המשפט.")
        #expect(html.components(separatedBy: "dir=\"rtl\"").count == 2, "\(html)")
    }

    @Test func blocksWithNoLettersFollowTheDocument() {
        let html = render("18.12.26\n\nשלום עולם, זה מסמך בעברית.")
        #expect(html.contains("<p dir=\"rtl\">18.12.26</p>"), "\(html)")
    }

    @Test func aListHasOneSideAndEachItemItsOwnOrder() {
        let html = render("- פריט ראשון\n- English item (API).\n- פריט שלישי")
        #expect(html.contains("<ul dir=\"rtl\">"))
        #expect(html.contains("<li><span dir=\"ltr\">English item (API).</span></li>"), "\(html)")
        #expect(html.contains("<li>פריט ראשון</li>"))
    }

    @Test func aNestedListFollowsTheOuterOne() {
        let html = render("- פריט בעברית עם הסבר ארוך\n  - nested English item\n- עוד פריט בעברית כאן")
        #expect(html.components(separatedBy: "<ul dir=\"rtl\">").count == 2, "\(html)")
        #expect(html.contains("<span dir=\"ltr\">nested English item</span>"))
        #expect(!html.contains("<ul dir=\"ltr\">"))
    }

    @Test func aLooseTaskItemKeepsItsCheckboxOutsideTheSpan() {
        let html = render("- [ ] משימה ראשונה בעברית\n\n- [x] English task\n\n- [ ] משימה שלישית בעברית")
        #expect(html.contains("<p><span dir=\"ltr\">English task</span></p>"), "\(html)")
        let tight = render("- [ ] משימה בעברית כאן\n- [x] English task\n- [ ] עוד משימה בעברית")
        #expect(tight.contains("/> <span dir=\"ltr\">") || tight.contains("/><span dir=\"ltr\">"), "\(tight)")
    }

    @Test func aTableHasOneColumnOrderAndEachCellItsOwnOrder() {
        let html = render("| שם המוצר | Price |\n|---|---|\n| נגן וידאו | $5.00 USD |")
        #expect(html.contains("<table dir=\"rtl\">"), "\(html)")
        #expect(html.contains("<th><span dir=\"ltr\">Price</span></th>"))
    }

    @Test func aHeadingAlignsWithTheDocumentAndKeepsItsOwnOrder() {
        let html = render("## Quick start (beta)\n\nהמסמך הזה כתוב בעברית ברובו המוחלט.")
        #expect(html.contains("<h2 dir=\"rtl\"><span dir=\"ltr\">Quick start (beta)</span></h2>"), "\(html)")
    }

    @Test func codeStaysLeftToRight() {
        let html = render("הריצו `git status` לפני הכל.\n\n```swift\nlet שם = 1\n```")
        #expect(html.contains("<code dir=\"ltr\">git status</code>"), "\(html)")
        // At the top level `pre` already inherits the page's left-to-right, so it needs no attribute.
        #expect(!html.contains("<pre lang=\"swift\" dir"), "\(html)")
        let quoted = render("> ציטוט בעברית\n>\n> ```\n> code\n> ```")
        #expect(quoted.contains("<pre dir=\"ltr\">"), "\(quoted)")
    }

    @Test func codeAndMathDoNotCount() {
        let html = render("ראו `one two three four five six` בבקשה.")
        #expect(html.hasPrefix("<p dir=\"rtl\">"), "\(html)")
        let math = render("נוסחה: \\\\(alpha beta gamma delta epsilon\\\\) כאן.") { $0.inlineMath = .parentheses }
        #expect(math.hasPrefix("<p dir=\"rtl\">"), "\(math)")
    }

    @Test func alertTitlesAreNotCounted() {
        let html = render("> [!WARNING]\n> אזהרה")
        #expect(html.contains("<blockquote dir=\"rtl\""), "\(html)")
        #expect(html.contains("<p class=\"markdown-alert-title\">Warning</p>"))
    }

    @Test func aDirectionMarkOverridesOneBlock() {
        #expect(render("&rlm;Acme Player Pro Max מגיע").hasPrefix("<p dir=\"rtl\">"))
        #expect(!render("&lrm;שלום עולם").contains("dir=\"rtl\""))
        let heading = render("## &rlm;Acme Player Pro\n\nAn English paragraph.")
        #expect(heading.contains("<h2 dir=\"rtl\""), "\(heading)")
    }

    @Test func youCanForceADirection() {
        let forcedRight = render("An English paragraph.\n\n```\ncode\n```") { $0.textDirection = .rightToLeft }
        #expect(forcedRight.contains("<p dir=\"rtl\">"))
        #expect(forcedRight.contains("<pre><code>code"), "\(forcedRight)")
        let forcedLeft = render("שלום עולם.") { $0.textDirection = .leftToRight }
        #expect(forcedLeft == "<p>שלום עולם.</p>\n")
    }

    @Test func frontMatterWinsOverTheSetting() {
        let markdown = "---\nfen:\n  direction: rtl\n---\nAn English paragraph."
        #expect(render(markdown) { $0.textDirection = .leftToRight }.contains("<p dir=\"rtl\">"))
        let unknown = "---\nfen:\n  direction: sideways\n---\nשלום."
        #expect(render(unknown).contains("<p dir=\"rtl\">"))
        #expect(render(markdown) { $0.detectFrontMatter = false }.contains("<p>An English paragraph."))
    }

    @Test func yourOwnDirAttributeIsLeftAlone() {
        let html = render("<div dir=\"ltr\">\n\nשלום עולם.\n\n</div>\n\nעוד שלום.")
        #expect(html.contains("<div dir=\"ltr\">\n<p>שלום עולם.</p>"), "\(html)")
        #expect(html.contains("<p dir=\"rtl\">עוד"))
    }

    @Test func thePreferenceReachesTheRenderer() throws {
        let preferences = try Preferences(defaults: #require(UserDefaults(suiteName: "direction.\(UUID().uuidString)")))
        #expect(preferences.textDirection == .auto)
        preferences.textDirection = .rightToLeft
        #expect(MarkdownRenderer.Options.from(preferences: preferences).textDirection == .rightToLeft)
    }

    @Test(arguments: [
        "<div><p>שלום</div></p></span></ul>",
        "<ul><li>שלום",
        "<p title=\"a > b\">שלום</p>",
        "<!-- <p> --> שלום <!-- unterminated",
        "<script>שלום</p>",
        "<p>שלום <a href=",
        "שלום & בלי ישות &",
    ])
    func brokenHTMLDoesNotCrashOrLoseText(_ markdown: String) {
        let html = render(markdown)
        let stripped = html.replacingOccurrences(of: #" dir="(rtl|ltr)""#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"<span dir="(rtl|ltr)">|</span>"#, with: "", options: .regularExpression)
        let original = render(markdown) { $0.textDirection = .leftToRight }
            .replacingOccurrences(of: "</span>", with: "")
        #expect(stripped == original, "\(html)")
    }

    @Test func aLoneDollarPairStaysInItsOwnBlock() {
        let list = render("- English $$ cheap\n- עברית עברית עברית\n- $$ only here\n- עברית עברית עברית")
        #expect(list.contains("<li><span dir=\"ltr\">English $$ cheap</span></li>"), "\(list)")
        #expect(list.contains("<li><span dir=\"ltr\">$$ only here</span></li>"), "\(list)")
        #expect(render("a $$ b\n\nשלום עולם.\n\nc $$ d").contains("<p dir=\"rtl\">שלום"))
    }

    @Test(arguments: ["kbd", "code", "samp", "pre", "svg"])
    func anUnclosedElementDoesNotStopThePass(_ name: String) {
        let html = render("- [ ] See <\(name)> key\n\nשלום עולם, זה מסמך בעברית.")
        #expect(html.contains("<p dir=\"rtl\">שלום"), "\(html)")
    }

    @Test func theSpaceAfterACheckboxStaysOutsideTheSpan() {
        let html = render("- [ ] English task\n- [ ] עברית עברית עברית עברית")
        #expect(html.contains("/> <span dir=\"ltr\">English task</span></li>"), "\(html)")
    }

    @Test(arguments: [
        "- <label><input type=\"checkbox\"> English option</label>\n- עברית עברית עברית עברית",
        "- <a href=\"#x\">English<div>card</div></a>\n- עברית עברית עברית עברית עברית",
        "- <b>English<div>card</div>more</b>\n- עברית עברית עברית עברית עברית",
    ])
    func aSpanNeverCutsAnInlineElement(_ markdown: String) {
        let html = render(markdown)
        for match in html.matches(of: #/<span dir="ltr">(.*?)</span>/#.dotMatchesNewlines()) {
            for tag in ["label", "a", "b"] {
                let opened = match.1.components(separatedBy: "<\(tag)>").count + match.1
                    .components(separatedBy: "<\(tag) ").count
                let closed = match.1.components(separatedBy: "</\(tag)>").count
                #expect(opened - 1 == closed, "\(html)")
            }
        }
    }

    @Test func aBlockEndsAnOpenParagraph() {
        let html = render("<p align=\"center\">\n\n- פריט בעברית\n\n## כותרת\n\n| א | ב |\n|---|---|\n| 1 | 2 |")
        #expect(html.contains("<ul dir=\"rtl\">"), "\(html)")
        #expect(html.contains("<h2 dir=\"rtl\">"))
        #expect(html.contains("<table dir=\"rtl\">"))
    }

    @Test func unclosedListItemsAreSeparate() {
        let html = render("<ul>\n<li>עברית עברית עברית\n<li>English item\n<li>עברית עברית\n</ul>")
        #expect(html.contains("<span dir=\"ltr\">English item</span>"), "\(html)")
    }

    @Test func textAfterACodeBlockInAnItemKeepsItsOrder() {
        let html = render("- ```\n  x\n  ```\n  English trailing text (x).\n- עברית עברית עברית עברית עברית עברית")
        #expect(html.contains("<span dir=\"ltr\">English trailing text (x).</span>"), "\(html)")
    }

    @Test(arguments: ["<!-->", "<!--->"])
    func aShortCommentIsAWholeComment(_ comment: String) {
        #expect(render("\(comment) x\n\nשלום עולם.").contains("<p dir=\"rtl\">שלום"))
    }

    /// Hostile input must not make the pass quadratic: each of these repeats something that never closes.
    @Test(arguments: [
        "\\(",
        "$$",
        "</p>",
        "<div>",
        "&",
        "<a b=\"",
        "<!--",
        "<li>",
        "<ul>",
        "<p><ul>",
        "<kbd>",
        "<pre>",
        "<svg>",
        "</b>",
    ])
    func unclosedRepetitionStaysLinear(_ unit: String) {
        let html = "שלום " + String(repeating: unit + " ", count: 40000)
        let elapsed = ContinuousClock().measure { _ = HTMLDirection.annotate(html, mode: .auto) }
        #expect(elapsed < .seconds(2), "\(unit): \(elapsed)")
    }

    /// The pass must stay small next to the Markdown parse, on either script.
    @Test(arguments: [
        "Some **bold** and *italic* text with `code`, a [link](http://x.y) and enough words to fill a line.",
        "טקסט עם **הדגשה** ו*נטוי* וגם `code`, [קישור](http://x.y) ומספיק מילים כדי למלא שורה שלמה.",
    ])
    func aLargeDocumentStaysFast(_ line: String) {
        let block = "## Title\n\n\(line)\n\n- one\n- two\n\n| a | b |\n|---|---|\n| 1 | 2 |\n\n"
        let html = render(String(repeating: block, count: 4000)) { $0.textDirection = .leftToRight }
        let elapsed = ContinuousClock().measure { _ = HTMLDirection.annotate(html, mode: .auto) }
        print("direction pass: \(html.utf8.count) bytes in \(elapsed)")
        #expect(elapsed < .seconds(3), "\(elapsed)")
    }
}
