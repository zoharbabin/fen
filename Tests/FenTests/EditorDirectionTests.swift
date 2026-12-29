#if os(macOS)
    import AppKit
    @testable import FenCore
    import Foundation
    import Highlightr
    import Testing

    /// An editor built as `makeNSView` builds it, so layout, highlighting and Live Preview are the real ones.
    @MainActor
    private final class Editor: NSObject, @preconcurrency HighlightDelegate {
        /// Shared, because each one loads highlight.js and the random-edit test builds hundreds of editors.
        private static let highlightr = Highlightr()!
        let storage = CodeAttributedString(highlightr: Editor.highlightr)
        let layoutManager = DecorationLayoutManager()
        let view: MarkdownNSTextView
        let styler: EditorDirectionStyler
        private(set) var highlights = 0

        init(_ text: String = "", mode: TextDirectionMode = .auto) {
            storage.language = "markdown"
            styler = EditorDirectionStyler(storage: storage, mode: mode)
            storage.addLayoutManager(layoutManager)
            let container = NSTextContainer(size: NSSize(width: 600, height: CGFloat.greatestFiniteMagnitude))
            layoutManager.addTextContainer(container)
            view = MarkdownNSTextView(frame: NSRect(x: 0, y: 0, width: 600, height: 400), textContainer: container)
            view.isRichText = true
            view.font = .monospacedSystemFont(ofSize: 14, weight: .regular)
            super.init()
            storage.highlightDelegate = self
            view.setCurrentText(text)
        }

        func didHighlight(_: NSRange, success: Bool) {
            if success { highlights += 1 }
        }

        private func lineRange(_ number: Int) -> NSRange {
            let text = storage.string as NSString
            var location = 0
            for _ in 0 ..< number {
                location = NSMaxRange(text.lineRange(for: NSRange(location: location, length: 0)))
            }
            return text.lineRange(for: NSRange(location: location, length: 0))
        }

        /// The base direction of each line, as "R", "L" or "-" for none.
        var directions: String {
            (0 ..< (storage.string as NSString).components(separatedBy: "\n").count).compactMap { number in
                let range = lineRange(number)
                guard range.length > 0 else { return nil }
                let style = storage.attribute(.paragraphStyle, at: range.location, effectiveRange: nil)
                    as? NSParagraphStyle
                return switch style?.baseWritingDirection {
                case .rightToLeft: "R"
                case .leftToRight: "L"
                default: "-"
                }
            }.joined()
        }

        /// The embeddings on a line: each embedded piece of text and its direction.
        func embeddings(line number: Int) -> [String] {
            var result: [String] = []
            storage.enumerateAttribute(.writingDirection, in: lineRange(number)) { value, range, _ in
                guard let value = (value as? [Int])?.first, value < NSWritingDirectionFormatType.override.rawValue
                else { return }
                let direction = value == NSWritingDirection.rightToLeft.rawValue ? "rtl" : "ltr"
                result.append("\(direction):\((storage.string as NSString).substring(with: range))")
            }
            return result
        }

        /// Every direction attribute, position by position.
        var styled: [String] {
            (0 ..< storage.length).map { location in
                let style = storage.attribute(.paragraphStyle, at: location, effectiveRange: nil)
                    as? NSParagraphStyle
                let embedding = storage.attribute(.writingDirection, at: location, effectiveRange: nil) as? [Int]
                return "\(style?.baseWritingDirection.rawValue ?? -1) \(embedding ?? [])"
            }
        }

        /// Where a line's glyphs sit across the 600-point column.
        func usedRect(line number: Int) -> CGRect {
            layoutManager.ensureLayout(for: view.textContainer!)
            let glyph = layoutManager.glyphIndexForCharacter(at: lineRange(number).location)
            return layoutManager.lineFragmentUsedRect(forGlyphAt: glyph, effectiveRange: nil)
        }

        func x(of substring: String) -> CGFloat {
            layoutManager.ensureLayout(for: view.textContainer!)
            let range = (storage.string as NSString).range(of: substring)
            let glyphs = layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            return layoutManager.boundingRect(forGlyphRange: glyphs, in: view.textContainer!).midX
        }

        func type(_ text: String, at location: Int? = nil) {
            if let location { view.setSelectedRange(NSRange(location: location, length: 0)) }
            view.insertText(text, replacementRange: view.selectedRange())
        }
    }

    @MainActor
    struct EditorDirectionTests {
        private let hebrew = "שלום עולם, זה טקסט בעברית."

        private func press(_ key: String, at location: Int, in editor: Editor) -> Int {
            editor.view.setSelectedRange(NSRange(location: location, length: 0))
            let event = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: 0
            )!
            editor.view.keyDown(with: event)
            return editor.view.selectedRange().location
        }

        @Test func eachBlockGetsItsOwnDirection() {
            let editor = Editor("""
            # כותרת ראשית

            \(hebrew)

            This paragraph is in English.

            ```swift
            let name = "\(hebrew)"
            ```

            $$
            x = 1
            $$
            """)
            #expect(editor.directions == "RRRRLLLLLRLLL")
        }

        @Test func textThatIsNotRightToLeftIsLeftAlone() {
            let editor = Editor("# Title\n\nPlain text.\n\n- item\n")
            #expect(editor.directions == "-----")
            #expect(!editor.styler.isActive)
        }

        @Test func aParagraphIsJudgedAsAWhole() {
            // The second line alone is English. The paragraph is mostly Hebrew.
            let editor = Editor("\(hebrew)\nfull stack developer\n\(hebrew)\n")
            #expect(editor.directions == "RRR")
        }

        @Test func aListHasOneSideAndEachItemItsOwnWordOrder() {
            let editor = Editor("- פריט ראשון ברשימה\n- Install the app.\n- [x] פריט שלישי ברשימה\n")
            #expect(editor.directions == "RRR")
            #expect(editor.embeddings(line: 1) == ["ltr:Install the app."])
            #expect(editor.embeddings(line: 0).isEmpty)
            #expect(editor.embeddings(line: 2).isEmpty)
        }

        @Test func aHeadingFollowsTheNoteAndKeepsItsWordOrder() {
            let editor = Editor("## API reference\n\n\(hebrew)\n\n\(hebrew)\n")
            #expect(editor.directions.hasPrefix("RR"))
            #expect(editor.embeddings(line: 0) == ["ltr:API reference"])
        }

        @Test func aTableHasOneSideAndEachCellItsOwnWordOrder() {
            let editor = Editor("| שם | Acme Player. |\n|----|----|\n| ערך | שלום |\n")
            #expect(editor.directions == "RRR")
            #expect(editor.embeddings(line: 0).contains("ltr:Acme Player."))
        }

        /// The first cell is the rightmost one, whatever the cells hold.
        @Test func aRightToLeftTableKeepsItsCellsInOrder() {
            let editor = Editor("| שם | גרסה | הערה |\n|---|---|---|\n| Acme Player | 2.0 | מוכן לשחרור |\n")
            _ = editor.usedRect(line: 2)
            #expect(editor.x(of: "Acme Player") > editor.x(of: "2.0"))
            #expect(editor.x(of: "2.0") > editor.x(of: "מוכן"))
        }

        @Test func codeAddressesAndTagsAreNotWords() {
            let line = "ראו `one two three four five` כאן https://example.com/a/b/c ו [קישור](https://x.y) <span>עוד</span>"
            #expect(Editor(line).directions == "R")
        }

        @Test func overridesWin() {
            #expect(Editor("\(hebrew)\n", mode: .leftToRight).directions == "L")
            #expect(Editor("Hello there.\n", mode: .rightToLeft).directions == "R")
            #expect(Editor("---\nfen:\n  direction: rtl\n---\nHello there.\n").directions == "LLLLR")
            #expect(Editor("&rlm;Acme Player release notes here\n").directions == "R")
            #expect(Editor("\u{200E}\(hebrew)\n").directions == "L")
        }

        @Test func frontMatterAndMarksCountAsYouTypeThem() {
            let editor = Editor("---\nfen:\n  direction: rtl\n---\nHello there.\n")
            // Break the closing line, then put it back.
            editor.view.insertText("", replacementRange: NSRange(location: 28, length: 1))
            #expect(!editor.directions.contains("R"))
            editor.type("-", at: 28)
            #expect(editor.directions == "LLLLR")

            let marked = Editor()
            "&rlm;".forEach { marked.type(String($0)) }
            marked.type("Hello")
            #expect(marked.directions == "R")
        }

        @Test func changingTheSettingRestylesTheNote() {
            let editor = Editor("Hello there.\n\n\(hebrew)\n")
            #expect(editor.directions == "LLR")
            editor.styler.mode = .rightToLeft
            #expect(editor.directions == "RRR")
            editor.styler.mode = .auto
            #expect(editor.directions == "LLR")
        }

        @Test func typingTurnsTheParagraphAndKeepsTheCaret() {
            let editor = Editor("Title\n\n")
            editor.type("ש", at: 7)
            editor.type("ל")
            #expect(editor.view.selectedRange().location == 9)
            #expect(editor.directions == "LLR")
            editor.type("\n\nHi")
            #expect(editor.directions == "LLRRL")
            #expect(editor.view.selectedRange().location == 13)
        }

        /// Adding words above the caret must not move it: the attribute pass covers more than the edit.
        @Test func editingInsideABlockDoesNotMoveTheCaret() {
            let editor = Editor("one\ntwo\nthree\n")
            editor.type(" \(hebrew)", at: 3)
            #expect(editor.view.selectedRange().location == 4 + (hebrew as NSString).length)
            #expect(editor.directions == "RRR")
        }

        @Test func aNewFenceTurnsTheLinesBelowLeftToRight() {
            let editor = Editor("\(hebrew)\n\n\(hebrew)\n")
            editor.type("```\n", at: 0)
            #expect(editor.directions == "LLLL")
            editor.view.insertText("", replacementRange: NSRange(location: 0, length: 4))
            #expect(editor.directions == "RRR")
        }

        @Test func theHighlighterDoesNotWipeTheDirection() async throws {
            let editor = Editor("# כותרת\n\n- Install the app.\n- \(hebrew)\n- \(hebrew)\n")
            try await pollUntilTrue { editor.highlights > 0 }
            #expect(editor.directions == "RRRRR")
            #expect(editor.embeddings(line: 2) == ["ltr:Install the app."])
        }

        @Test func linesAreDrawnOnTheirSide() {
            let editor = Editor("\(hebrew)\n\nEnglish text.\n\n- פריט ראשון\n")
            #expect(editor.usedRect(line: 0).maxX > 590)
            #expect(editor.usedRect(line: 2).minX < 10)
            #expect(editor.usedRect(line: 4).maxX > 590)
            // The dash is on the right of its item's text.
            #expect(editor.x(of: "- ") > editor.x(of: "פריט"))
        }

        @Test func vimKeysFollowTheScreen() {
            let editor = Editor("\(hebrew)\nEnglish\n")
            editor.view.isVimEnabled = { true }
            _ = editor.usedRect(line: 0)
            #expect(press("h", at: 2, in: editor) == 3)
            #expect(press("l", at: 2, in: editor) == 1)
            let english = (editor.storage.string as NSString).range(of: "English").location
            #expect(press("h", at: english + 2, in: editor) == english + 1)
            #expect(press("l", at: english + 2, in: editor) == english + 3)
        }

        @Test func livePreviewKeepsTheDirection() {
            let text = "\(hebrew)\n\n- \(hebrew)\n- Install the app.\n\nEnglish.\n"
            let editor = Editor(text)
            let parent = MarkdownTextView(
                text: .constant(text), font: .monospacedSystemFont(ofSize: 14, weight: .regular),
                highlightThemeName: "xcode", lineSpacing: 0, horizontalInset: 0, verticalInset: 0,
                isEditable: true, scrollsPastEnd: false, isLivePreviewEnabled: true, documentURL: nil
            )
            let coordinator = parent.makeCoordinator()
            coordinator.textView = editor.view
            coordinator.applyLivePreviewStylingIfNeeded(in: editor.view, fullDocument: true)
            #expect(editor.directions == "RRRRRL")
            // The setting changes while Live Preview holds a stashed style. Restoring it must not undo the change.
            editor.styler.mode = .leftToRight
            coordinator.applyLivePreviewStylingIfNeeded(in: editor.view, fullDocument: true)
            #expect(editor.directions == "LLLLLL")
        }

        /// Whatever you edit, the lines kept edit by edit must match a fresh read of the note.
        @Test func editByEditMatchesAFreshRead() {
            let pieces = [
                "שלום ", "word ", "\n", "\n\n", "```\n", "$$\n", "- ", "1. ", "# ", "> ", "| ", "---\n", "    ",
                "`", "&rlm;",
            ]
            var random = SeededGenerator(seed: 285)
            var text = NSMutableString(string: "")
            var index = SourceDirectionIndex()
            for step in 0 ..< 1500 {
                let location = Int.random(in: 0 ... text.length, using: &random)
                let removed = min(Int.random(in: 0 ... 6, using: &random), text.length - location)
                let added = Int.random(in: 0 ..< 3, using: &random) == 0
                    ? "" : pieces.randomElement(using: &random)!
                text.replaceCharacters(in: NSRange(location: location, length: removed), with: added)
                let length = (added as NSString).length
                _ = index.update(
                    text, editedRange: NSRange(location: location, length: length), changeInLength: length - removed
                )
                var fresh = SourceDirectionIndex()
                fresh.rebuild(text)
                guard index.lines == fresh.lines, index.starts == fresh.starts, index.document == fresh.document else {
                    Issue.record("step \(step) differs for \(String(reflecting: text as String))")
                    return
                }
                if text.length > 600 { text = NSMutableString(string: "")
                    index = SourceDirectionIndex()
                }
            }
        }

        // MARK: - Found in review

        /// A line restyled because of an edit elsewhere must move on screen, not only change its attributes.
        @Test func linesFarFromAnEditAreLaidOutAgain() {
            let editor = Editor("one\ntwo\nthree\n")
            _ = editor.usedRect(line: 2)
            editor.type(" \(hebrew) \(hebrew)", at: 13)
            #expect(editor.directions == "RRR")
            #expect(editor.usedRect(line: 0).maxX > 590)

            let note = Editor("## API\n\nsome text\n")
            _ = note.usedRect(line: 2)
            note.type("\n\n\(hebrew) \(hebrew) \(hebrew)", at: 17)
            #expect(note.usedRect(line: 0).maxX > 590)
        }

        @Test func aBlockSplitOffByAnEditIsJudgedAgain() {
            for marker in ["# ", "> ", "| "] {
                let editor = Editor("\(hebrew) \(hebrew)\ntitle\nhello world\n")
                editor.type(marker, at: (editor.storage.string as NSString).range(of: "title").location)
                #expect(editor.directions.hasSuffix("L"), "after typing \(marker)")
            }
        }

        @Test func fencesEndWhereThePreviewEndsThem() {
            #expect(Editor("- ```bash\n  ls\n  ```\n\n\(hebrew)\n").directions.hasSuffix("R"))
            #expect(Editor("1. ```\n   ls\n   ```\n\n\(hebrew)\n").directions.hasSuffix("R"))
            #expect(Editor("> ```\n> code\n\n\(hebrew)\n").directions.hasSuffix("R"))
            #expect(Editor("```\n> ```\n```\n\n\(hebrew)\n").directions.hasSuffix("R"))
            #expect(Editor("\(hebrew)\n\n    ```\n\n\(hebrew)\n").directions.hasSuffix("R"))
        }

        @Test func aLineThatStartsWithInlineMathIsStillText() {
            #expect(Editor("$$E=mc^2$$ \(hebrew)\n\(hebrew)\n").directions == "RR")
            #expect(Editor("\(hebrew)\n\n$$E=mc^2$$\n").directions.hasSuffix("L"))
        }

        @Test func frontMatterIsReadAgainWhenLinesMoveToOrFromTheTop() {
            let moved = Editor("x\n\n---\ntitle: \(hebrew)\n---\nbody \(hebrew)\n")
            moved.view.insertText("", replacementRange: NSRange(location: 0, length: 3))
            #expect(moved.directions == "LLLR")
            let pushed = Editor("---\ntitle: \(hebrew)\n---\nbody \(hebrew)\n")
            pushed.type("\n", at: 0)
            #expect(pushed.directions == "RRRRR")
            #expect(Editor("---\na: 1\n  ---\n\n\(hebrew)\n").directions.hasSuffix("R"))
        }

        @Test func aLateOverrideInLongFrontMatterCounts() {
            let filler = "key: \(String(repeating: "x", count: 100))\n"
            let front = "---\n" + (0 ..< 50).map { "k\($0)\(filler)" }.joined()
            let editor = Editor(front + "---\nHello\n\(hebrew)\n")
            editor.type("fen:\n  direction: rtl\n", at: (front as NSString).length)
            #expect(editor.directions.hasSuffix("RR"))
        }

        /// Each keystroke once rewrote every row's embeddings, and each unclosed `](` was searched to the end.
        @Test func bigTablesAndOddLinesStayFast() {
            let editor = Editor(String(repeating: "| \(hebrew) | Acme Player | 2.0 |\n", count: 4000))
            _ = editor.usedRect(line: 3999)
            let clock = ContinuousClock()
            let typing = clock.measure { editor.type("ש", at: 2) }
            #expect(typing < .seconds(0.4), "one keystroke in a table took \(typing)")
            let odd = String(repeating: "](", count: 20000) + String(repeating: "<a ", count: 20000)
            let reading = clock.measure { _ = SourceDirectionIndex.words(in: odd) }
            #expect(reading < .seconds(1), "one odd line took \(reading)")
        }

        /// The same for what the text view holds: after any edit, every paragraph has the direction and the
        /// embeddings a freshly opened note has.
        @Test func editByEditStylesLikeAFreshRead() {
            let pieces = [
                "שלום ", "word ", "\n", "\n\n", "```\n", "$$", "- ", "1. ", "# ", "> ", "| ", "---\n", "    ",
            ]
            for seed in UInt64(1) ... 4 {
                var random = SeededGenerator(seed: seed)
                let editor = Editor("שלום\n")
                for step in 0 ..< 900 {
                    let length = editor.storage.length
                    let location = Int.random(in: 0 ... length, using: &random)
                    let removed = min(Int.random(in: 0 ... 6, using: &random), length - location)
                    let added = Int.random(in: 0 ..< 3, using: &random) == 0
                        ? "" : pieces.randomElement(using: &random)!
                    editor.view.insertText(added, replacementRange: NSRange(location: location, length: removed))
                    let fresh = Editor(editor.storage.string)
                    // A note that lost its last right-to-left letter keeps explicit directions. A fresh one has none.
                    guard !fresh.styler.isActive || editor.styled == fresh.styled else {
                        Issue.record("step \(step) differs for \(String(reflecting: editor.storage.string))")
                        return
                    }
                    if editor.storage.length > 200 { editor.view.insertText("שלום\n", replacementRange: NSRange(
                        location: 0, length: editor.storage.length
                    )) }
                }
            }
        }

        /// Left on "natural", 4000 right-to-left lines take `NSLayoutManager` about 30 seconds to lay out.
        @Test func aLongRightToLeftNoteLaysOutInLinearTime() {
            let note = String(repeating: "\(hebrew) Acme Player 2.0 (API)!\n", count: 4000)
            let clock = ContinuousClock()
            var editor: Editor?
            let load = clock.measure {
                let made = Editor(note)
                _ = made.usedRect(line: 3999)
                editor = made
            }
            let typing = clock.measure {
                editor!.type("ש", at: 40)
                _ = editor!.usedRect(line: 2)
            }
            #expect(load < .seconds(6), "load and layout took \(load)")
            // Loose on purpose: a CI machine is about four times slower, and the quadratic path takes far longer.
            #expect(typing < .seconds(3), "one keystroke took \(typing)")
        }

        /// A long right-to-left note switches to lazy layout. Asking it for glyphs while the highlighter is still
        /// editing raises an exception, which ends the test run.
        @Test func aLongRightToLeftNoteLaysOutLazilyAndSurvivesEdits() async throws {
            let editor = Editor(String(repeating: "\(hebrew) Acme Player 2.0\n\n", count: 400))
            #expect(try await pollUntilTrue { editor.layoutManager.allowsNonContiguousLayout })
            try #require(try await pollUntilTrue { editor.highlights > 0 })
            let loaded = editor.highlights
            editor.type("**\(hebrew)** ", at: editor.storage.length / 2)
            #expect(try await pollUntilTrue { editor.highlights > loaded })
            // One editing session with many changes, as Replace All makes.
            editor.storage.beginEditing()
            for _ in 0 ..< 20 {
                editor.storage.replaceCharacters(in: NSRange(location: 0, length: 0), with: "# \(hebrew)\n")
            }
            editor.storage.endEditing()
            editor.type("---\nfen:\n  direction: ltr\n---\n", at: 0)
            #expect(editor.directions.allSatisfy { $0 == "L" })
            editor.view.insertText("", replacementRange: NSRange(location: 0, length: editor.storage.length))
            #expect(editor.storage.length == 0)
        }

        @Test func shortAndLeftToRightNotesKeepFullLayout() async {
            let english = Editor(String(repeating: "Plain English line.\n", count: 600))
            let short = Editor("\(hebrew)\n")
            // The switch happens on the next turn of the main queue, so let one pass.
            await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
            #expect(!english.layoutManager.allowsNonContiguousLayout)
            #expect(!short.layoutManager.allowsNonContiguousLayout)
        }
    }
#endif
