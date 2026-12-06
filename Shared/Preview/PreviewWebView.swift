import SwiftUI
import WebKit

#if os(macOS)

    /// WKWebView-based preview for macOS.
    struct PreviewWebView: NSViewRepresentable {
        let html: String
        let baseURL: URL?
        var fontSize: CGFloat = Preferences.defaultFontSize
        var scrollFraction: CGFloat
        /// The editor's active Focus Mode range in raw source line bounds, or `nil` when focus
        /// mode/dimming is off (issue #127 rule 3.4) -- diffed against `Coordinator.lastFocusLineRange`
        /// to drive `focusRangeAssignmentJS` without a page reload.
        var focusLineRange: FocusLineRange?
        var onScrollChange: ((CGFloat) -> Void)?
        var onOpenInternalLink: ((URL) -> Void)?
        var onHoverLink: ((String?) -> Void)?
        /// The window's Find (issue #255). The preview registers as its target; `find.js` paints the matches.
        var find: FindState?

        func finding(_ state: FindState) -> Self {
            var copy = self
            copy.find = state
            return copy
        }

        func makeCoordinator() -> Coordinator {
            Coordinator(self)
        }

        func makeNSView(context: Context) -> WKWebView {
            let config = WKWebViewConfiguration()
            config.preferences.isElementFullscreenEnabled = false
            config.setURLSchemeHandler(context.coordinator.schemeHandler, forURLScheme: PreviewSchemeHandler.scheme)

            let webView = WKWebView(frame: .zero, configuration: config)
            webView.navigationDelegate = context.coordinator
            context.coordinator.webView = webView
            #if DEBUG
                // Lets Safari's Develop menu attach to this WKWebView for live DOM/JS
                // inspection -- debug builds only, so a Release build never exposes it.
                webView.isInspectable = true
            #endif

            // Allow scrolling observation via JS
            let script = WKUserScript(
                source: scrollObserverJS,
                injectionTime: .atDocumentEnd,
                forMainFrameOnly: true
            )
            webView.configuration.userContentController.addUserScript(script)
            webView.configuration.userContentController.add(
                context.coordinator,
                name: "scrollHandler"
            )

            let hoverScript = WKUserScript(
                source: linkHoverObserverJS,
                injectionTime: .atDocumentEnd,
                forMainFrameOnly: true
            )
            webView.configuration.userContentController.addUserScript(hoverScript)
            webView.configuration.userContentController.add(
                context.coordinator,
                name: "linkHoverHandler"
            )

            webView.configuration.userContentController.addUserScript(PreviewFindDriver.userScript())
            webView.configuration.userContentController.add(
                context.coordinator,
                name: PreviewFindDriver.messageName
            )
            context.coordinator.findDriver.webView = webView
            find?.preview = context.coordinator.findDriver
            context.coordinator.liveResize = LiveResizeObserver(webView: webView)

            context.coordinator.load(html: html, baseURL: baseURL, into: webView)
            context.coordinator.lastHTML = html
            context.coordinator.lastFontSize = fontSize
            return webView
        }

        func updateNSView(_ webView: WKWebView, context: Context) {
            context.coordinator.parent = self
            // Only reload if HTML changed
            if context.coordinator.lastHTML != html {
                context.coordinator.lastHTML = html
                // Save scroll position, reload, restore. A rapid string of renders (e.g.
                // holding Cmd+ to zoom) can start a second one of these round trips before
                // this evaluateJavaScript call returns, so the generation token lets the
                // reload below check it's still the most recently requested one before
                // acting on a possibly-stale read.
                let generation = context.coordinator.beginReload()
                webView.evaluateJavaScript(currentSourceFractionJS) { result, _ in
                    guard context.coordinator.isCurrentReload(generation) else { return }
                    context.coordinator.savedScrollFraction = (result as? CGFloat) ?? scrollFraction
                    context.coordinator.lastFontSize = fontSize
                    context.coordinator.load(html: html, baseURL: baseURL, into: webView)
                }
            } else {
                if context.coordinator.lastFontSize != fontSize {
                    context.coordinator.applyFontSize(fontSize, to: webView)
                }
                context.coordinator.applyScrollFraction(scrollFraction, to: webView)
                if context.coordinator.lastFocusLineRange != focusLineRange {
                    context.coordinator.lastFocusLineRange = focusLineRange
                    webView.evaluateJavaScript(focusRangeAssignmentJS(range: focusLineRange))
                }
            }
        }

        class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
            var parent: PreviewWebView
            weak var webView: WKWebView?
            var lastHTML: String = ""
            var lastFontSize: CGFloat = Preferences.defaultFontSize
            var savedScrollFraction: CGFloat = 0
            /// Diffed against `parent.focusLineRange` in `updateNSView` to drive
            /// `focusRangeAssignmentJS` only when the active range actually changes (issue #127
            /// rule 3.4), and re-applied in `didFinish` after every reload.
            var lastFocusLineRange: FocusLineRange?
            let schemeHandler = PreviewSchemeHandler()
            let findDriver = PreviewFindDriver()
            /// Keeps the web view's `LiveResizeObserver` alive for as long as the view is.
            var liveResize: LiveResizeObserver?
            private let scrollGuard = ExternalScrollGuard()
            private var reloadGeneration = 0

            /// Applies a font-size change live, without a page reload -- see
            /// `fontScaleAssignmentJS`'s doc comment for why this avoids the "jump to top and
            /// back" flash a full reload causes. Guarded like `applyScrollFraction`: unguarded,
            /// the scrollTop write inside the script fires a real DOM scroll event that would
            /// stomp ScrollSync's state.
            @MainActor func applyFontSize(_ fontSize: CGFloat, to webView: WKWebView) {
                lastFontSize = fontSize
                let (scale, inverseScale) = HTMLComposer.fontScaleRatios(fontSize: fontSize)
                let token = scrollGuard.beginExternalScroll()
                webView.evaluateJavaScript(
                    fontScaleAssignmentJS(
                        scale: scale,
                        inverseScale: inverseScale,
                        fallbackFraction: savedScrollFraction,
                        suppressScrollEvent: true
                    )
                ) { [weak self] result, _ in
                    self?.savedScrollFraction = (result as? CGFloat) ?? self?.savedScrollFraction ?? 0
                    self?.scrollGuard.endExternalScroll(token: token)
                }
            }

            /// Call before starting a save-scroll/reload round trip; returns a token that
            /// `isCurrentReload` can check once the async scroll-read comes back, so a
            /// superseded reload (one a newer render request already replaced) never
            /// overwrites `lastHTML`/scroll state with its stale, captured values.
            func beginReload() -> Int {
                reloadGeneration += 1
                return reloadGeneration
            }

            func isCurrentReload(_ generation: Int) -> Bool {
                generation == reloadGeneration
            }

            init(_ parent: PreviewWebView) {
                self.parent = parent
            }

            func load(html: String, baseURL: URL?, into webView: WKWebView) {
                scrollGuard.reset()
                schemeHandler.html = html
                schemeHandler.baseDirectory = baseURL?.deletingLastPathComponent()
                webView.load(URLRequest(url: PreviewSchemeHandler.previewURL))
            }

            func webView(_ webView: WKWebView, didFinish _: WKNavigation!) {
                // A reload wipes the page's highlights, so a search that is open runs again.
                defer { parent.find?.previewReloaded() }
                if scrollGuard.hasScrolledSinceLoad {
                    // ScrollSync already applied a fraction while this page was still loading
                    // (e.g. slow remote images delayed didFinish past that update). Re-apply it
                    // now that layout has settled instead of overwriting it with the stale
                    // load-time snapshot below, which would visibly snap the page back.
                    scrollGuard.clearLastApplied()
                    applyScrollFraction(parent.scrollFraction, to: webView)
                    lastFocusLineRange = parent.focusLineRange
                    webView.evaluateJavaScript(focusRangeAssignmentJS(range: parent.focusLineRange))
                    return
                }
                // Restore scroll position after load. Guarded like applyScrollFraction:
                // unguarded, this fires a real DOM scroll event that would stomp ScrollSync's state.
                let fraction = savedScrollFraction
                scrollGuard.recordPendingScroll(fraction, countsAsSinceLoad: false)
                let token = scrollGuard.beginExternalScroll()
                webView.evaluateJavaScript(scrollAssignmentJS(fraction: fraction)) { [weak self] _, _ in
                    self?.scrollGuard.endExternalScroll(token: token)
                }
                lastFocusLineRange = parent.focusLineRange
                webView.evaluateJavaScript(focusRangeAssignmentJS(range: parent.focusLineRange))
            }

            @MainActor func applyScrollFraction(_ fraction: CGFloat, to webView: WKWebView) {
                guard scrollGuard.shouldApply(fraction) else { return }
                scrollGuard.recordPendingScroll(fraction)
                let token = scrollGuard.beginExternalScroll()
                webView.evaluateJavaScript(scrollAssignmentJS(fraction: fraction)) { [weak self] _, _ in
                    self?.scrollGuard.endExternalScroll(token: token)
                }
            }

            @MainActor
            func webView(
                _: WKWebView,
                decidePolicyFor navigationAction: WKNavigationAction,
                preferences: WKWebpagePreferences
            ) async -> (WKNavigationActionPolicy, WKWebpagePreferences) {
                guard navigationAction.navigationType == .linkActivated,
                      let url = navigationAction.request.url else {
                    return (.allow, preferences)
                }
                if PreviewSchemeHandler.shouldOpenExternally(url) {
                    NSWorkspace.shared.open(url)
                    return (.cancel, preferences)
                }
                if let target = schemeHandler.internalLinkTarget(for: url) {
                    parent.onOpenInternalLink?(target)
                    return (.cancel, preferences)
                }
                return (.allow, preferences)
            }

            func userContentController(
                _: WKUserContentController,
                didReceive message: WKScriptMessage
            ) {
                if message.name == PreviewFindDriver.messageName {
                    parent.find?.previewChanged()
                    return
                }
                if message.name == "linkHoverHandler", let href = message.body as? String {
                    parent.onHoverLink?(href.isEmpty ? nil : href)
                    return
                }
                guard !scrollGuard.isApplyingExternalScroll, let fraction = message.body as? Double else { return }
                scrollGuard.recordIncomingScroll(CGFloat(fraction))
                parent.onScrollChange?(CGFloat(fraction))
            }
        }
    }

#else

    /// WKWebView-based preview for iOS.
    struct PreviewWebView: UIViewRepresentable {
        let html: String
        let baseURL: URL?
        var fontSize: CGFloat = Preferences.defaultFontSize
        var scrollFraction: CGFloat
        /// The editor's active Focus Mode range in raw source line bounds, or `nil` when focus
        /// mode/dimming is off (issue #127 rule 3.4) -- diffed against `Coordinator.lastFocusLineRange`
        /// to drive `focusRangeAssignmentJS` without a page reload.
        var focusLineRange: FocusLineRange?
        var onScrollChange: ((CGFloat) -> Void)?
        var onOpenInternalLink: ((URL) -> Void)?

        func makeCoordinator() -> Coordinator {
            Coordinator(self)
        }

        func makeUIView(context: Context) -> WKWebView {
            let config = WKWebViewConfiguration()
            config.setURLSchemeHandler(context.coordinator.schemeHandler, forURLScheme: PreviewSchemeHandler.scheme)

            let webView = WKWebView(frame: .zero, configuration: config)
            webView.isFindInteractionEnabled = true // the system find bar, with Cmd+F on a keyboard (issue #255)
            webView.navigationDelegate = context.coordinator
            webView.scrollView.delegate = context.coordinator
            context.coordinator.webView = webView

            context.coordinator.load(html: html, baseURL: baseURL, into: webView)
            context.coordinator.lastHTML = html
            context.coordinator.lastFontSize = fontSize
            return webView
        }

        func updateUIView(_ webView: WKWebView, context: Context) {
            context.coordinator.parent = self
            if context.coordinator.lastHTML != html {
                context.coordinator.lastHTML = html
                // See the macOS Coordinator's beginReload() doc comment: this guards the
                // same save-scroll/reload race against a rapid string of renders.
                let generation = context.coordinator.beginReload()
                webView.evaluateJavaScript(currentSourceFractionJS) { result, _ in
                    guard context.coordinator.isCurrentReload(generation) else { return }
                    context.coordinator.savedScrollFraction = (result as? CGFloat) ?? scrollFraction
                    context.coordinator.lastFontSize = fontSize
                    context.coordinator.load(html: html, baseURL: baseURL, into: webView)
                }
            } else {
                if context.coordinator.lastFontSize != fontSize {
                    context.coordinator.applyFontSize(fontSize, to: webView)
                }
                context.coordinator.applyScrollFraction(scrollFraction, to: webView.scrollView)
                if context.coordinator.lastFocusLineRange != focusLineRange {
                    context.coordinator.lastFocusLineRange = focusLineRange
                    webView.evaluateJavaScript(focusRangeAssignmentJS(range: focusLineRange))
                }
            }
        }

        class Coordinator: NSObject, WKNavigationDelegate, UIScrollViewDelegate {
            var parent: PreviewWebView
            weak var webView: WKWebView?
            var lastHTML: String = ""
            var lastFontSize: CGFloat = Preferences.defaultFontSize
            var savedScrollFraction: CGFloat = 0
            /// Diffed against `parent.focusLineRange` in `updateUIView` to drive
            /// `focusRangeAssignmentJS` only when the active range actually changes (issue #127
            /// rule 3.4), and re-applied in `didFinish` after every reload.
            var lastFocusLineRange: FocusLineRange?
            let schemeHandler = PreviewSchemeHandler()
            private let scrollGuard = ExternalScrollGuard()
            private var reloadGeneration = 0

            func beginReload() -> Int {
                reloadGeneration += 1
                return reloadGeneration
            }

            func isCurrentReload(_ generation: Int) -> Bool {
                generation == reloadGeneration
            }

            init(_ parent: PreviewWebView) {
                self.parent = parent
            }

            /// Applies a font-size change live, without a page reload -- see the macOS
            /// Coordinator's `applyFontSize` doc comment. No `__fenExpectedScrollTop` guard
            /// needed here: iOS reads scroll position from `UIScrollViewDelegate` callbacks
            /// gated by `isApplyingExternalScroll`, not a DOM 'scroll' listener.
            @MainActor func applyFontSize(_ fontSize: CGFloat, to webView: WKWebView) {
                lastFontSize = fontSize
                let (scale, inverseScale) = HTMLComposer.fontScaleRatios(fontSize: fontSize)
                let token = scrollGuard.beginExternalScroll()
                webView.evaluateJavaScript(
                    fontScaleAssignmentJS(
                        scale: scale,
                        inverseScale: inverseScale,
                        fallbackFraction: savedScrollFraction,
                        suppressScrollEvent: false
                    )
                ) { [weak self] result, _ in
                    self?.savedScrollFraction = (result as? CGFloat) ?? self?.savedScrollFraction ?? 0
                    self?.scrollGuard.endExternalScroll(token: token)
                }
            }

            func load(html: String, baseURL: URL?, into webView: WKWebView) {
                scrollGuard.reset()
                schemeHandler.html = html
                schemeHandler.baseDirectory = baseURL?.deletingLastPathComponent()
                webView.load(URLRequest(url: PreviewSchemeHandler.previewURL))
            }

            func webView(_ webView: WKWebView, didFinish _: WKNavigation!) {
                if scrollGuard.hasScrolledSinceLoad {
                    // ScrollSync already applied a fraction while this page was still loading
                    // (e.g. slow remote images delayed didFinish past that update). Re-apply it
                    // now that layout has settled instead of overwriting it with the stale
                    // load-time snapshot below, which would visibly snap the page back.
                    scrollGuard.clearLastApplied()
                    applyScrollFraction(parent.scrollFraction, to: webView.scrollView)
                    lastFocusLineRange = parent.focusLineRange
                    webView.evaluateJavaScript(focusRangeAssignmentJS(range: parent.focusLineRange))
                    return
                }
                // Restore scroll position after load. Guarded like applyScrollFraction:
                // unguarded, this fires a real DOM scroll event that would stomp ScrollSync's state.
                let fraction = savedScrollFraction
                scrollGuard.recordPendingScroll(fraction, countsAsSinceLoad: false)
                let token = scrollGuard.beginExternalScroll()
                webView.evaluateJavaScript(scrollToSourceFractionJS(fraction)) { [weak self] _, _ in
                    self?.scrollGuard.endExternalScroll(token: token)
                }
                lastFocusLineRange = parent.focusLineRange
                webView.evaluateJavaScript(focusRangeAssignmentJS(range: parent.focusLineRange))
            }

            func webView(
                _: WKWebView,
                decidePolicyFor navigationAction: WKNavigationAction,
                decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
            ) {
                guard navigationAction.navigationType == .linkActivated,
                      let url = navigationAction.request.url else {
                    decisionHandler(.allow)
                    return
                }
                if PreviewSchemeHandler.shouldOpenExternally(url) {
                    UIApplication.shared.open(url)
                    decisionHandler(.cancel)
                    return
                }
                if let target = schemeHandler.internalLinkTarget(for: url) {
                    parent.onOpenInternalLink?(target)
                    decisionHandler(.cancel)
                    return
                }
                decisionHandler(.allow)
            }

            func scrollViewDidScroll(_ scrollView: UIScrollView) {
                guard !scrollGuard.isApplyingExternalScroll else { return }
                let contentHeight = scrollView.contentSize.height
                let visibleHeight = scrollView.bounds.height
                guard contentHeight > visibleHeight else { return }
                let renderedFraction = max(0, min(1, scrollView.contentOffset.y / (contentHeight - visibleHeight)))
                scrollGuard.recordIncomingScroll(renderedFraction)
                let js = scrollSyncCallJS("sourceFractionForRendered", renderedFraction)
                webView?.evaluateJavaScript(js) { [weak self] result, _ in
                    self?.parent.onScrollChange?((result as? CGFloat) ?? renderedFraction)
                }
            }

            func applyScrollFraction(_ fraction: CGFloat, to scrollView: UIScrollView) {
                guard scrollGuard.shouldApply(fraction) else { return }
                scrollGuard.recordPendingScroll(fraction)
                let js = scrollSyncCallJS("renderedFractionForSource", fraction)
                webView?.evaluateJavaScript(js) { [weak self] result, _ in
                    self?.scrollToRenderedFraction((result as? CGFloat) ?? fraction, in: scrollView)
                }
            }

            private func scrollToRenderedFraction(_ fraction: CGFloat, in scrollView: UIScrollView) {
                let contentHeight = scrollView.contentSize.height
                let visibleHeight = scrollView.bounds.height
                guard contentHeight > visibleHeight else { return }
                let token = scrollGuard.beginExternalScroll()
                let targetY = fraction * (contentHeight - visibleHeight)
                scrollView.setContentOffset(CGPoint(x: scrollView.contentOffset.x, y: targetY), animated: false)
                scrollGuard.endExternalScroll(token: token)
            }
        }
    }

#endif
