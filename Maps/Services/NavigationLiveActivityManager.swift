import Foundation

#if canImport(ActivityKit)
import ActivityKit
#endif

/// Starts, updates, and ends the navigation Live Activity.
/// Safe when Live Activities are unsupported, disabled, or ActivityKit throws.
@MainActor
final class NavigationLiveActivityManager {
    static let shared = NavigationLiveActivityManager()

    private var lastState: NavigationActivityAttributes.ContentState?
    private var lastPublishedAt: Date?
    private var isRunning = false
    private var operation = UUID()

    #if canImport(ActivityKit)
    private var activity: Activity<NavigationActivityAttributes>?
    #endif

    func start(
        destinationName: String,
        transportModeTitle: String,
        state: NavigationActivityAttributes.ContentState
    ) {
        let token = UUID()
        operation = token
        lastState = state
        lastPublishedAt = Date()
        isRunning = true

        #if canImport(ActivityKit)
        guard #available(iOS 16.2, *) else { return }
        Task { [weak self] in
            await self?.restart(
                token: token,
                destinationName: destinationName,
                transportModeTitle: transportModeTitle,
                state: state
            )
        }
        #endif
    }

    func update(
        destinationName: String,
        transportModeTitle: String,
        state: NavigationActivityAttributes.ContentState
    ) {
        guard isRunning else { return }
        let now = Date()
        guard NavigationLiveActivityThrottle.shouldPublish(
            previous: lastState,
            next: state,
            lastPublishedAt: lastPublishedAt,
            now: now
        ) else { return }
        lastState = state
        lastPublishedAt = now

        #if canImport(ActivityKit)
        guard #available(iOS 16.2, *) else { return }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let content = ActivityContent(state: state, staleDate: now.addingTimeInterval(20))
        if let activity {
            Task { await activity.update(content) }
            return
        }
        start(destinationName: destinationName, transportModeTitle: transportModeTitle, state: state)
        #endif
    }

    func end() {
        operation = UUID()
        isRunning = false
        lastState = nil
        lastPublishedAt = nil
        #if canImport(ActivityKit)
        guard #available(iOS 16.2, *) else { return }
        let current = activity
        activity = nil
        Task {
            if let current {
                await current.end(nil, dismissalPolicy: .immediate)
            }
            await Self.endAll()
        }
        #endif
    }

    func endStaleActivities() {
        guard !isRunning else { return }
        #if canImport(ActivityKit)
        guard #available(iOS 16.2, *) else { return }
        Task { await Self.endAll() }
        #endif
    }

    #if canImport(ActivityKit)
    @available(iOS 16.2, *)
    private func restart(
        token: UUID,
        destinationName: String,
        transportModeTitle: String,
        state: NavigationActivityAttributes.ContentState
    ) async {
        await Self.endAll()
        guard operation == token, isRunning else { return }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let attributes = NavigationActivityAttributes(
            destinationName: destinationName,
            transportModeTitle: transportModeTitle
        )
        let content = ActivityContent(state: state, staleDate: Date().addingTimeInterval(20))
        do {
            activity = try Activity.request(attributes: attributes, content: content, pushType: nil)
        } catch {
            activity = nil
        }
    }

    @available(iOS 16.2, *)
    private static func endAll() async {
        for activity in Activity<NavigationActivityAttributes>.activities {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }
    #endif
}
