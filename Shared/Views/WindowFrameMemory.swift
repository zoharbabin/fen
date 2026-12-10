import CoreGraphics
import Foundation

/// Where a new document window opens: the frame you last left, kept on a screen that is
/// connected now. All frames here use one coordinate space, global with the origin at the top
/// left of the primary screen and y growing down. That is the space SwiftUI's window placement and
/// the accessibility API use, and it is not AppKit's (`WindowFrameRecorder` converts).
public enum WindowFrameMemory {
    /// The smallest a document window can be (`FenApp` sets the same minimum on its content).
    public static let minimumSize = CGSize(width: 600, height: 400)

    /// How far each further window opens from the one before it, so they don't stack exactly.
    static let cascadeStep: CGFloat = 22

    public static func encode(_ frame: CGRect) -> String {
        [frame.minX, frame.minY, frame.width, frame.height].map { String(Int($0.rounded())) }.joined(separator: " ")
    }

    public static func decode(_ text: String?) -> CGRect? {
        guard let text else { return nil }
        let numbers = text.split(separator: " ").compactMap { Double($0) }
        guard numbers.count == 4, numbers[2] >= minimumSize.width, numbers[3] >= minimumSize.height else { return nil }
        return CGRect(x: numbers[0], y: numbers[1], width: numbers[2], height: numbers[3])
    }

    /// `frame`, moved `cascade` steps down and right, then shrunk and shifted until it lies inside the
    /// screen it overlaps most. A frame that overlaps no screen (a monitor was unplugged) goes to the
    /// first one. `screens` are the screens' visible areas, which exclude the menu bar and Dock.
    public static func placed(_ frame: CGRect, cascade: Int = 0, on screens: [CGRect]) -> CGRect? {
        guard let first = screens.first else { return nil }
        let offset = CGFloat(cascade) * cascadeStep
        let moved = frame.offsetBy(dx: offset, dy: offset)
        let screen = screens.max { overlap(moved, $0) < overlap(moved, $1) }.flatMap {
            overlap(moved, $0) > 0 ? $0 : nil
        } ?? first
        let width = min(max(moved.width, minimumSize.width), max(screen.width, minimumSize.width))
        let height = min(max(moved.height, minimumSize.height), max(screen.height, minimumSize.height))
        let x = min(max(moved.minX, screen.minX), max(screen.maxX - width, screen.minX))
        let y = min(max(moved.minY, screen.minY), max(screen.maxY - height, screen.minY))
        return CGRect(x: x, y: y, width: width, height: height)
    }

    private static func overlap(_ frame: CGRect, _ screen: CGRect) -> CGFloat {
        let shared = frame.intersection(screen)
        return shared.isNull ? 0 : shared.width * shared.height
    }
}
