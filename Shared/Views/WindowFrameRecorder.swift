#if os(macOS)
    import AppKit
    import SwiftUI

    /// Converts between AppKit's window space (origin at the bottom left of the primary screen) and
    /// `WindowFrameMemory`'s (origin at the top left, y down).
    @MainActor
    enum WindowFrameSpace {
        private static var primaryHeight: CGFloat {
            NSScreen.screens.first?.frame.height ?? 0
        }

        static func topLeft(_ frame: CGRect) -> CGRect {
            CGRect(x: frame.minX, y: primaryHeight - frame.maxY, width: frame.width, height: frame.height)
        }

        static var visibleScreens: [CGRect] {
            NSScreen.screens.map { topLeft($0.visibleFrame) }
        }
    }

    @MainActor
    public extension WindowFrameMemory {
        /// The frame a new document window should open at, or `nil` to let the system choose (nothing
        /// is saved yet). Later windows open a little lower and to the right of the ones still open.
        /// The document being opened is already in the controller's list, so it doesn't count.
        static func openingFrame(preferences: Preferences = .shared) -> CGRect? {
            guard let saved = decode(preferences.lastWindowFrame) else { return nil }
            let openWindows = NSDocumentController.shared.documents.filter { !$0.windowControllers.isEmpty }.count
            return placed(saved, cascade: max(openWindows - 1, 0), on: WindowFrameSpace.visibleScreens)
        }
    }

    /// Saves the frame of the document window it sits in, so the next new window opens there.
    ///
    /// Only a frame the user changed is saved. A window that opens at the remembered frame, or is
    /// cascaded from it, would otherwise save its own placement and walk the saved frame across the
    /// screen with every window. Moves and resizes in the first second are the window being set up,
    /// so they only update the baseline. A later change from it, debounced so a drag saves once,
    /// is the one that counts. The check uses the time a notification arrives, not a timer, because
    /// the main thread can be busy for seconds at launch and a timer would run late.
    public struct WindowFrameRecorder: NSViewRepresentable {
        public init() {}

        public func makeNSView(context _: Context) -> RecorderView {
            RecorderView()
        }

        public func updateNSView(_: RecorderView, context _: Context) {}

        public final class RecorderView: NSView {
            /// How long after a window appears its moves and resizes still count as setup.
            private static let settleDelay: Duration = .seconds(1)
            /// Quiet time after the last move or resize before the frame is saved.
            private static let debounce: Duration = .milliseconds(300)

            private var observers: [NSObjectProtocol] = []
            private var openedAt = ContinuousClock.now
            private var pendingSave: Task<Void, Never>?
            private var knownFrame: CGRect?

            override public func viewDidMoveToWindow() {
                super.viewDidMoveToWindow()
                stopObserving()
                guard let window else { return }
                openedAt = .now
                knownFrame = window.frame
                let center = NotificationCenter.default
                for name in [NSWindow.didMoveNotification, NSWindow.didResizeNotification] {
                    observers.append(center.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                        MainActor.assumeIsolated { self?.frameDidChange() }
                    })
                }
                for (name, source) in [
                    (NSWindow.willCloseNotification, window),
                    (NSApplication.willTerminateNotification, nil),
                ] {
                    observers.append(center.addObserver(forName: name, object: source, queue: .main) { [weak self] _ in
                        MainActor.assumeIsolated { self?.saveIfChanged() }
                    })
                }
            }

            private func stopObserving() {
                observers.forEach(NotificationCenter.default.removeObserver)
                observers = []
                pendingSave?.cancel()
            }

            private func frameDidChange() {
                if ContinuousClock.now - openedAt < Self.settleDelay {
                    knownFrame = window?.frame
                    return
                }
                pendingSave?.cancel()
                pendingSave = Task { [weak self] in
                    try? await Task.sleep(for: Self.debounce)
                    guard !Task.isCancelled else { return }
                    self?.saveIfChanged()
                }
            }

            private func saveIfChanged() {
                guard let window, window.frame != knownFrame,
                      window.isVisible, !window.isMiniaturized, !window.styleMask.contains(.fullScreen) else { return }
                knownFrame = window.frame
                Preferences.shared.lastWindowFrame = WindowFrameMemory.encode(WindowFrameSpace.topLeft(window.frame))
            }
        }
    }
#endif
