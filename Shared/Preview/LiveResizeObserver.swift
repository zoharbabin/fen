import Foundation

#if os(macOS)
    import AppKit
    import WebKit

    /// Tells the preview page when its width is changing, so a large note can hold its layout
    /// during a window or split-divider drag instead of reflowing on every frame. The page does
    /// the holding (`live-resize.js`): it can't see a drag coming itself, because WebKit lays out
    /// before it sends the `resize` event. This sees each frame change as it happens and calls
    /// `hold()` right behind the size update, ahead of the page's next layout. Window drags and
    /// divider drags both change the web view's frame, so one observer covers both.
    @MainActor
    final class LiveResizeObserver {
        /// The call sent to the page. A no-op until `live-resize.js` has loaded.
        static let holdScript = "window.__fenLiveResize && window.__fenLiveResize.hold();"

        private weak var webView: WKWebView?
        private var lastWidth: CGFloat
        private nonisolated(unsafe) var token: NSObjectProtocol?

        init(webView: WKWebView) {
            self.webView = webView
            lastWidth = webView.frame.width
            webView.postsFrameChangedNotifications = true
            token = NotificationCenter.default.addObserver(
                forName: NSView.frameDidChangeNotification,
                object: webView,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.frameChanged() }
            }
        }

        deinit {
            if let token {
                NotificationCenter.default.removeObserver(token)
            }
        }

        private func frameChanged() {
            guard let webView, webView.frame.width != lastWidth else { return }
            lastWidth = webView.frame.width
            webView.evaluateJavaScript(Self.holdScript)
        }
    }
#endif
