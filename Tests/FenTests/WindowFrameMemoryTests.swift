import CoreGraphics
@testable import FenCore
import Foundation
import Testing

@Suite("Window frame memory")
struct WindowFrameMemoryTests {
    private let main = CGRect(x: 0, y: 25, width: 1440, height: 875)
    private let side = CGRect(x: 1440, y: 0, width: 1920, height: 1080)

    @Test("A frame survives encode and decode")
    func roundTrip() {
        let frame = CGRect(x: 120, y: 80, width: 900, height: 640)
        #expect(WindowFrameMemory.decode(WindowFrameMemory.encode(frame)) == frame)
    }

    @Test("Garbage, a missing value and a too-small frame decode to nil", arguments: [
        nil, "", "1 2 3", "a b c d", "0 0 100 100", "0 0 600 399",
    ] as [String?])
    func decodeRejects(text: String?) {
        #expect(WindowFrameMemory.decode(text) == nil)
    }

    @Test("A frame that fits on a screen is kept as it is")
    func fitsIsKept() {
        let frame = CGRect(x: 100, y: 100, width: 1000, height: 700)
        #expect(WindowFrameMemory.placed(frame, on: [main]) == frame)
    }

    @Test("A frame on a monitor that is gone moves to the screen that is left")
    func unpluggedMonitor() throws {
        let frame = CGRect(x: 2000, y: 200, width: 1000, height: 700)
        let placed = try #require(WindowFrameMemory.placed(frame, on: [main]))
        #expect(main.contains(placed), "\(placed) is not inside \(main)")
        #expect(placed.size == frame.size)
    }

    @Test("A frame that hangs off the screen edge is pulled back in")
    func hangingOffTheEdge() throws {
        let frame = CGRect(x: 1200, y: 600, width: 1000, height: 700)
        let placed = try #require(WindowFrameMemory.placed(frame, on: [main]))
        #expect(main.contains(placed))
    }

    @Test("A frame bigger than the screen shrinks to it, but never below the minimum")
    func tooBig() throws {
        let placed = try #require(WindowFrameMemory.placed(CGRect(x: 0, y: 0, width: 5000, height: 4000), on: [main]))
        #expect(placed.width == main.width && placed.height == main.height)
        let small = CGRect(x: 0, y: 25, width: 300, height: 200)
        #expect(WindowFrameMemory.placed(small, on: [main])?.size == WindowFrameMemory.minimumSize)
    }

    @Test("With two screens, the frame stays on the one it overlaps most")
    func picksTheOverlappingScreen() throws {
        let frame = CGRect(x: 1700, y: 100, width: 1000, height: 700)
        let placed = try #require(WindowFrameMemory.placed(frame, on: [main, side]))
        #expect(placed == frame)
    }

    @Test("Each further window opens one cascade step lower and to the right")
    func cascades() throws {
        let frame = CGRect(x: 100, y: 100, width: 1000, height: 700)
        let first = try #require(WindowFrameMemory.placed(frame, cascade: 0, on: [main]))
        let third = try #require(WindowFrameMemory.placed(frame, cascade: 2, on: [main]))
        #expect(third.minX - first.minX == WindowFrameMemory.cascadeStep * 2)
        #expect(third.minY - first.minY == WindowFrameMemory.cascadeStep * 2)
    }

    @Test("A cascade that would run off the screen is held inside it")
    func cascadeStaysOnScreen() throws {
        let frame = CGRect(x: 400, y: 200, width: 1000, height: 700)
        let placed = try #require(WindowFrameMemory.placed(frame, cascade: 30, on: [main]))
        #expect(main.contains(placed))
    }

    @Test("No screens means no placement")
    func noScreens() {
        #expect(WindowFrameMemory.placed(CGRect(x: 0, y: 0, width: 800, height: 600), on: []) == nil)
    }
}

@Suite("Remembered layout and frame")
struct RememberedWindowStateTests {
    private static func isolated() throws -> (Preferences, UserDefaults) {
        let defaults = try #require(UserDefaults(suiteName: "test.\(UUID().uuidString)"))
        return (Preferences(defaults: defaults), defaults)
    }

    @Test("The layout and the frame default to Split and none")
    func defaults() throws {
        let (prefs, _) = try Self.isolated()
        #expect(prefs.lastViewMode == "Split")
        #expect(prefs.lastWindowFrame == nil)
    }

    @Test("The layout and the frame are still there for the next launch")
    func persist() throws {
        let (prefs, defaults) = try Self.isolated()
        prefs.lastViewMode = SplitEditorView.ViewMode.previewOnly.rawValue
        prefs.lastWindowFrame = WindowFrameMemory.encode(CGRect(x: 10, y: 20, width: 900, height: 600))

        let next = Preferences(defaults: defaults)
        #expect(next.lastViewMode == "Preview")
        #expect(WindowFrameMemory.decode(next.lastWindowFrame) == CGRect(x: 10, y: 20, width: 900, height: 600))
    }

    @Test("A new window opens in the remembered layout, and an unknown value falls back to Split")
    func rememberedViewMode() {
        let previous = Preferences.shared.lastViewMode
        defer { Preferences.shared.lastViewMode = previous }
        for mode in SplitEditorView.ViewMode.allCases {
            Preferences.shared.lastViewMode = mode.rawValue
            #expect(SplitEditorView.ViewMode.remembered == mode)
        }
        Preferences.shared.lastViewMode = "Sideways"
        #expect(SplitEditorView.ViewMode.remembered == .split)
    }

    @Test("Neither setting makes the preview re-render")
    func noRenderRevision() throws {
        let (prefs, _) = try Self.isolated()
        let base = prefs.renderRevision
        prefs.lastViewMode = "Editor"
        prefs.lastWindowFrame = "0 0 800 600"
        #expect(prefs.renderRevision == base)
    }
}
