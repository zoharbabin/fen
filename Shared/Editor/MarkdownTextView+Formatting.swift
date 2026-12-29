#if os(macOS)
    import AppKit

    /// The formatting commands from the menu and toolbar.
    @MainActor
    extension MarkdownTextView.Coordinator {
        /// Every open editor hears this notification. Only the one in the key window applies it,
        /// so Bold in one document doesn't also edit the others.
        @objc func applyFormattingNotification(_ notification: Notification) {
            guard let identifier = notification.object as? String,
                  let action = FormattingAction(identifier: identifier),
                  let textView,
                  textView.window?.isKeyWindow == true else { return }
            let selection = textView.selectedRange()
            let result = MarkdownFormatting.apply(action, to: textView.string, selection: selection)
            textView.string = result.text
            textView.setSelectedRange(result.selection)
            parent.text = result.text
            parent.onTextChange?()
        }
    }
#endif
