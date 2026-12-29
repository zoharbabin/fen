#if os(macOS)
    import AppKit
    @testable import FenCore
    import Highlightr
    import SwiftUI
    import Testing

    /// The editor font has no Hebrew, so the system switches font at every word. Thousands of font runs made a short
    /// Hebrew note slow to open, resize and type in.
    @MainActor
    struct EditorFallbackFontTests {
        private let font = NSFont.monospacedSystemFont(ofSize: 14, weight: .regular)
        private let line = "שלום עולם, זה טקסט בעברית עם Acme Player ועוד כמה מילים (2) כאן."

        private func storage(_ text: String) -> (CodeAttributedString, EditorDirectionStyler) {
            let storage = CodeAttributedString()
            storage.highlightr.theme.setCodeFont(font)
            storage.language = "markdown"
            let styler = EditorDirectionStyler(storage: storage)
            storage.replaceCharacters(in: NSRange(location: 0, length: 0), with: NSAttributedString(
                string: text, attributes: [.font: font]
            ).string)
            return (storage, styler)
        }

        private func font(of substring: String, in storage: NSTextStorage) -> NSFont? {
            let range = (storage.string as NSString).range(of: substring)
            return storage.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont
        }

        private func runs(in storage: NSTextStorage) -> Int {
            var count = 0
            var location = 0
            while location < storage.length {
                var range = NSRange()
                _ = storage.attribute(.font, at: location, longestEffectiveRange: &range, in: NSRange(
                    location: 0, length: storage.length
                ))
                location = NSMaxRange(range)
                count += 1
            }
            return count
        }

        @Test func rightToLeftWordsShareOneFontRun() async throws {
            let (storage, styler) = storage(String(repeating: line + "\n", count: 50))
            storage.highlightr.theme.setCodeFont(font)
            storage.language = "markdown"
            // About four runs a line: the English name, the number, and the Hebrew around them. Without joining it is
            // twenty.
            try await pollUntilTrue { runs(in: storage) <= 250 && font(of: "Acme", in: storage) == font }
            #expect(runs(in: storage) <= 250, "\(runs(in: storage)) runs")
            #expect(font(of: "Acme", in: storage) == font)
            #expect(font(of: " עולם", in: storage) == font(of: "עולם", in: storage))
            #expect(font(of: "שלום", in: storage) != font)
            _ = styler
        }

        @Test func theFallbackKeepsTheWeight() {
            let (storage, styler) = storage("מילה\n")
            let bold = NSFont.monospacedSystemFont(ofSize: 20, weight: .bold)
            storage.addAttribute(.font, value: bold, range: NSRange(location: 0, length: 4))
            _ = styler.joinFallbackFonts(
                in: NSRange(location: 0, length: storage.length), text: storage.string as NSString, storage: storage
            )
            let result = font(of: "מילה", in: storage)
            #expect(result?.pointSize == 20)
            #expect(result?.fontDescriptor.symbolicTraits.contains(.bold) == true)
        }

        /// `NSTextView.font` is the first character's font. Comparing it with the editor font restyled a note that
        /// starts in Hebrew on every view update.
        @Test func updatingTheViewLeavesANoteThatStartsInHebrewAlone() throws {
            let note = "שלום עולם\n"
            func editor(lineSpacing: CGFloat) -> MarkdownTextView {
                MarkdownTextView(
                    text: .constant(note), font: font, highlightThemeName: "xcode", lineSpacing: lineSpacing,
                    horizontalInset: 0, verticalInset: 0, isEditable: true, scrollsPastEnd: false
                )
            }
            let host = NSHostingView(rootView: editor(lineSpacing: 0))
            host.frame = NSRect(x: 0, y: 0, width: 400, height: 300)
            let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            defer { window.close() }
            host.layoutSubtreeIfNeeded()

            func find(in view: NSView) -> MarkdownNSTextView? {
                view as? MarkdownNSTextView ?? view.subviews.lazy.compactMap(find).first
            }
            let textView = try #require(find(in: host))
            let storage = try #require(textView.textStorage)
            let space = (note as NSString).range(of: " ").location
            let before = storage.attribute(.font, at: space, effectiveRange: nil) as? NSFont
            #expect(before != font)
            #expect(textView.editorFont == font)

            host.rootView = editor(lineSpacing: 3)
            host.layoutSubtreeIfNeeded()
            #expect(textView.defaultParagraphStyle?.lineSpacing == 3, "the view was not updated")
            #expect(storage.attribute(.font, at: space, effectiveRange: nil) as? NSFont == before)
        }
    }
#endif
