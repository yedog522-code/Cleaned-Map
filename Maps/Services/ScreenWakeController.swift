import Foundation
#if canImport(UIKit)
import UIKit
#endif

/// Keep the screen awake only while turn-by-turn navigation is active in the foreground.
enum ScreenWakePolicy {
    static func shouldKeepAwake(isNavigating: Bool, isBackgrounded: Bool) -> Bool {
        isNavigating && !isBackgrounded
    }
}

@MainActor
final class ScreenWakeController {
    static let shared = ScreenWakeController()

    /// Tests replace this to observe idle-timer changes without UIKit side effects.
    var applyIdleTimerDisabled: (Bool) -> Void = { disabled in
        #if canImport(UIKit)
        UIApplication.shared.isIdleTimerDisabled = disabled
        #endif
    }

    private(set) var isKeepingAwake = false

    func update(isNavigating: Bool, isBackgrounded: Bool) {
        let keepAwake = ScreenWakePolicy.shouldKeepAwake(
            isNavigating: isNavigating,
            isBackgrounded: isBackgrounded
        )
        guard keepAwake != isKeepingAwake else { return }
        isKeepingAwake = keepAwake
        applyIdleTimerDisabled(keepAwake)
    }

    func restore() {
        update(isNavigating: false, isBackgrounded: false)
    }
}
