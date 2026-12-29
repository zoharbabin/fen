import AppKit
@testable import FenCore
import Foundation
import Highlightr
import Testing

/// Resizing the editor on a large note used to lay out the whole text, and rebuild the editor's
/// scroll anchors, on every frame of a drag (about 440 ms each on a 490 KB note). A large note now
/// skips that while the size changes, then re-homes the scroll position once.
@Suite("Editor resize on a large note")
struct EditorResizeDeferralVerifyTest {
    private static let largeText = (1 ... 3000).map { "Line \($0) of the document body, with enough words to wrap." }
        .joined(separator: "\n")
    private static let smallText = (1 ... 60).map { "Line \($0) of the document body." }.joined(separator: "\n")

    @MainActor
    private struct Editor {
        let window: NSWindow
        let scrollView: NSScrollView
        let textView: MarkdownNSTextView
        let coordinator: MarkdownTextView.Coordinator
    }

    @MainActor
    private func makeEditor(text: String) -> Editor {
        let font = NSFont.monospacedSystemFont(ofSize: 14, weight: .regular)
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        let textStorage = CodeAttributedString()
        textStorage.language = "markdown"
        textStorage.highlightr.setTheme(to: "xcode")
        textStorage.highlightr.theme.setCodeFont(font)
        let layoutManager = NSLayoutManager()
        textStorage.addLayoutManager(layoutManager)
        let textContainer = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        textContainer.widthTracksTextView = true
        layoutManager.addTextContainer(textContainer)
        let textView = MarkdownNSTextView(frame: .zero, textContainer: textContainer)
        textView.scrollsPastEnd = false
        textView.font = font
        textView.textContainerInset = .zero
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        let styler = EditorDirectionStyler(storage: textStorage)
        textView.string = text
        scrollView.documentView = textView

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 700, height: 400),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.contentView = scrollView
        scrollView.frame = NSRect(x: 0, y: 0, width: 700, height: 400)
        scrollView.layoutSubtreeIfNeeded()

        let parent = MarkdownTextView(
            text: .constant(text),
            font: font,
            highlightThemeName: "xcode",
            lineSpacing: 0,
            horizontalInset: 0,
            verticalInset: 0,
            isEditable: true,
            scrollsPastEnd: false,
            scrollFraction: 0.5,
            isScrollSyncEnabled: true
        )
        let coordinator = parent.makeCoordinator()
        coordinator.textView = textView
        coordinator.directionStyler = styler
        return Editor(window: window, scrollView: scrollView, textView: textView, coordinator: coordinator)
    }

    private var notification: Notification {
        Notification(name: NSView.boundsDidChangeNotification)
    }

    @MainActor
    private func drag(_ editor: Editor) {
        let (scrollView, coordinator) = (editor.scrollView, editor.coordinator)
        for step in 1 ... 12 {
            scrollView.frame = NSRect(x: 0, y: 0, width: 700 - CGFloat(step) * 25, height: 400)
            scrollView.layoutSubtreeIfNeeded()
            coordinator.scrollViewDidScroll(notification)
        }
    }

    @Test("A large note doesn't lay out its whole text on each resize step, and settles afterwards")
    @MainActor
    func largeNoteDefersLayout() async throws {
        let editor = makeEditor(text: Self.largeText)
        let (textView, coordinator, scrollView) = (editor.textView, editor.coordinator, editor.scrollView)
        coordinator.scrollViewDidScroll(notification) // first call: records the starting size
        let layoutManager = try #require(textView.layoutManager)
        let length = textView.string.utf16.count
        try #require(layoutManager.firstUnlaidCharacterIndex() == length, "setup: the first call lays everything out")

        drag(editor)
        #expect(coordinator.hasDeferredReflow, "the drag should leave one re-home pending")
        #expect(
            layoutManager.firstUnlaidCharacterIndex() < length,
            "the text was laid out in full during the drag"
        )

        let settled = try await pollUntilTrue(timeout: .seconds(5)) { !coordinator.hasDeferredReflow }
        #expect(settled, "the pending re-home never ran")
        #expect(!coordinator.isWithinReflowSettleWindow)
        #expect(layoutManager.firstUnlaidCharacterIndex() == length, "the re-home should lay the text out once")
        withExtendedLifetime(editor) {}
    }

    @Test("After a large note's resize settles, the editor is re-homed to its scroll fraction")
    @MainActor
    func largeNoteKeepsItsFraction() async throws {
        let editor = makeEditor(text: Self.largeText)
        let (textView, coordinator, scrollView) = (editor.textView, editor.coordinator, editor.scrollView)
        coordinator.applyScrollFraction(0.5, to: scrollView)
        coordinator.scrollViewDidScroll(notification)

        drag(editor)
        _ = try await pollUntilTrue(timeout: .seconds(5)) { !coordinator.hasDeferredReflow }

        let maxScroll = textView.contentHeightExcludingScrollPastEnd - scrollView.contentView.bounds.height
        let fraction = scrollView.contentView.bounds.origin.y / maxScroll
        #expect(abs(fraction - 0.5) < 0.05, "scroll fraction is \(fraction) after the resize, expected about 0.5")
        withExtendedLifetime(editor) {}
    }

    @Test("A small note is never deferred")
    @MainActor
    func smallNoteIsNotDeferred() {
        let editor = makeEditor(text: Self.smallText)
        let coordinator = editor.coordinator
        coordinator.scrollViewDidScroll(notification)
        drag(editor)
        #expect(!coordinator.hasDeferredReflow)
        withExtendedLifetime(editor) {}
    }

    /// Right-to-left text lays out far more slowly, so a much shorter note is already worth postponing.
    @Test("A right-to-left note is deferred from a much shorter length than a left-to-right one")
    @MainActor
    func rightToLeftNoteIsDeferredSooner() {
        let hebrew = String(repeating: "שלום עולם זה מסמך לבדיקה של שינוי גודל\n", count: 200)
        let english = String(repeating: "A line of an English note to resize now\n", count: 200)
        #expect(hebrew.utf16.count >= EditorDirectionStyler.heavyLength)
        #expect(hebrew.utf16.count < MarkdownTextView.Coordinator.deferredReflowMinLength)
        for (text, deferred) in [(hebrew, true), (english, false)] {
            let editor = makeEditor(text: text)
            editor.coordinator.scrollViewDidScroll(notification)
            drag(editor)
            #expect(editor.coordinator.hasDeferredReflow == deferred)
            withExtendedLifetime(editor) {}
        }
    }
}
