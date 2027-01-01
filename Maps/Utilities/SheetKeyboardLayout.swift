import CoreGraphics
import Foundation

/// Keyboard overlap math for the custom map sheet.
///
/// SwiftUI may already lift a container above the keyboard through the bottom
/// safe area. The sheet must pad and shrink only by the overlap that remains
/// after that automatic avoidance, otherwise the card floats and its content
/// is clipped.
enum SheetKeyboardLayout {
    static let minimumAvailableHeight: CGFloat = 160

    /// Distance from the window bottom to the top of a docked keyboard.
    static func overlap(keyboardMinY: CGFloat, windowMaxY: CGFloat) -> CGFloat {
        guard keyboardMinY < windowMaxY - 1 else { return 0 }
        return max(0, windowMaxY - keyboardMinY)
    }

    /// How far the container still extends into the keyboard.
    /// Zero when the container already ends at or above the keyboard.
    /// If the container has not been measured yet, fall back to the full overlap.
    static func remainingOverlap(
        keyboardMinY: CGFloat,
        containerMaxY: CGFloat,
        fallbackOverlap: CGFloat = 0
    ) -> CGFloat {
        guard containerMaxY > 1 else { return max(0, fallbackOverlap) }
        return max(0, containerMaxY - keyboardMinY)
    }

    static func availableHeight(containerHeight: CGFloat, remainingOverlap: CGFloat) -> CGFloat {
        max(containerHeight - remainingOverlap, minimumAvailableHeight)
    }

    static func detentHeights(in total: CGFloat, liquidGlass: Bool) -> (collapsed: CGFloat, medium: CGFloat, large: CGFloat) {
        let collapsed: CGFloat = liquidGlass ? 98 : 118
        return (
            collapsed: collapsed,
            medium: min(total * 0.48, 430),
            large: total * (liquidGlass ? 0.90 : 0.92)
        )
    }
}
