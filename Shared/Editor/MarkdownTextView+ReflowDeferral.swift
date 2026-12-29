#if os(macOS)
    import AppKit

    /// Resizing the editor on a large note. `scrollViewDidScroll` reads
    /// `contentHeightExcludingScrollPastEnd`, which lays out the whole text, then rebuilds the
    /// editor's anchor table. A note of about 500 KB takes over 400 ms for that, on every frame
    /// of a window or divider drag, and a right-to-left note takes half that at 30 KB. Instead, a large note skips both
    /// while the size is changing
    /// and does them once, after the frames stop (`flushDeferredReflow`).
    @MainActor
    extension MarkdownTextView.Coordinator {
        /// Below this many UTF-16 units a full layout is cheap enough to run on every frame.
        static var deferredReflowMinLength: Int {
            60000
        }

        /// The note length from which a resize is postponed. Right-to-left text lays out far more slowly, so
        /// its threshold is much lower.
        var deferredReflowThreshold: Int {
            directionStyler?.isHeavy == true ? EditorDirectionStyler.heavyLength : Self.deferredReflowMinLength
        }

        /// Returns `true` when this notification belongs to a resize of a large note and was
        /// postponed, so the caller must return without touching the layout.
        func deferLargeNoteReflow(in textView: MarkdownNSTextView, visibleHeight: CGFloat) -> Bool {
            guard (textView.textStorage?.length ?? 0) >= deferredReflowThreshold else { return false }
            let width = textView.bounds.width
            let resized = (lastObservedScrollWidth.map { $0 != width } ?? false)
                || (lastObservedScrollVisibleHeight.map { $0 != visibleHeight } ?? false)
            guard resized || hasDeferredReflow else { return false }
            lastObservedScrollWidth = width
            lastObservedScrollVisibleHeight = visibleHeight
            hasDeferredReflow = true
            armReflowSettleWindow()
            return true
        }

        /// Runs the postponed work once the resize has settled. The settle window is still
        /// open for this one call, so `scrollViewDidScroll` re-homes to the last known fraction
        /// exactly as it does for a small note on every frame.
        func flushDeferredReflow() {
            guard hasDeferredReflow else { return }
            hasDeferredReflow = false
            isWithinReflowSettleWindow = true
            scrollViewDidScroll(Notification(name: NSView.boundsDidChangeNotification))
            isWithinReflowSettleWindow = false
        }
    }
#endif
