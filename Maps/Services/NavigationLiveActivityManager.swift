import Foundation

#if canImport(ActivityKit)
import ActivityKit
#endif

/// Policy helpers for Live Activity lifetime. Kept free of ActivityKit so unit tests can cover races.
enum NavigationLiveActivityPolicy {
    static let staleInterval: TimeInterval = 300

    static func staleDate(from now: Date = Date()) -> Date {
        now.addingTimeInterval(staleInterval)
    }

    static func shouldKeepRequestedActivity(
        requestToken: UUID,
        currentToken: UUID,
        isRunning: Bool
    ) -> Bool {
        isRunning && requestToken == currentToken
    }

    static func shouldRestartFromUpdate(
        isRunning: Bool,
        hasActivity: Bool,
        startInFlight: Bool
    ) -> Bool {
        isRunning && !hasActivity && !startInFlight
    }

    /// IDs an older `end()` may terminate. Never includes the activity owned by a newer session.
    static func activityIDsEligibleToEnd(
        capturedIDs: Set<String>,
        liveActivityIDs: Set<String>,
        currentActivityID: String?,
        endToken: UUID,
        currentToken: UUID,
        isRunning: Bool
    ) -> Set<String> {
        var eligible = capturedIDs.intersection(liveActivityIDs)
        // Never terminate the activity owned by the current session, even if an older
        // end() captured a stale snapshot that raced with a restart.
        if let currentActivityID {
            eligible.remove(currentActivityID)
        }
        if isRunning, currentToken != endToken, let currentActivityID {
            eligible.remove(currentActivityID)
        }
        return eligible
    }

    /// Unscoped cleanup is only safe while this end() is still the current stopped session.
    static func shouldSweepRemainingActivities(
        endToken: UUID,
        currentToken: UUID,
        isRunning: Bool
    ) -> Bool {
        !isRunning && endToken == currentToken
    }
}

/// Starts, updates, and ends the navigation Live Activity.
/// Safe when Live Activities are unsupported, disabled, or ActivityKit throws.
@MainActor
final class NavigationLiveActivityManager {
    static let shared = NavigationLiveActivityManager()

    private var lastState: NavigationActivityAttributes.ContentState?
    private var lastPublishedAt: Date?
    private(set) var isRunning = false
    private(set) var startInFlight = false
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
        startInFlight = true

        #if canImport(ActivityKit)
        guard #available(iOS 16.2, *) else {
            startInFlight = false
            return
        }
        Task { [weak self] in
            await self?.restart(
                token: token,
                destinationName: destinationName,
                transportModeTitle: transportModeTitle,
                state: state
            )
            guard let self, self.operation == token else { return }
            self.startInFlight = false
        }
        #else
        startInFlight = false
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
        let content = ActivityContent(
            state: state,
            staleDate: NavigationLiveActivityPolicy.staleDate(from: now)
        )
        if let activity {
            Task { await activity.update(content) }
            return
        }
        guard NavigationLiveActivityPolicy.shouldRestartFromUpdate(
            isRunning: isRunning,
            hasActivity: activity != nil,
            startInFlight: startInFlight
        ) else { return }
        start(destinationName: destinationName, transportModeTitle: transportModeTitle, state: state)
        #endif
    }

    func end() {
        let token = UUID()
        operation = token
        isRunning = false
        startInFlight = false
        lastState = nil
        lastPublishedAt = nil
        #if canImport(ActivityKit)
        guard #available(iOS 16.2, *) else { return }
        var capturedIDs = Set(Activity<NavigationActivityAttributes>.activities.map(\.id))
        if let currentID = activity?.id {
            capturedIDs.insert(currentID)
        }
        activity = nil
        Task { [weak self] in
            await self?.endCapturedActivities(ids: capturedIDs, token: token)
        }
        #endif
    }

    func endStaleActivities() {
        guard !isRunning else { return }
        #if canImport(ActivityKit)
        guard #available(iOS 16.2, *) else { return }
        let token = operation
        let capturedIDs = Set(Activity<NavigationActivityAttributes>.activities.map(\.id))
        Task { [weak self] in
            guard let self else { return }
            guard NavigationLiveActivityPolicy.shouldSweepRemainingActivities(
                endToken: token,
                currentToken: self.operation,
                isRunning: self.isRunning
            ) else { return }
            await self.endCapturedActivities(ids: capturedIDs, token: token)
        }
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
        guard NavigationLiveActivityPolicy.shouldKeepRequestedActivity(
            requestToken: token,
            currentToken: operation,
            isRunning: isRunning
        ) else { return }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let attributes = NavigationActivityAttributes(
            destinationName: destinationName,
            transportModeTitle: transportModeTitle
        )
        let content = ActivityContent(
            state: state,
            staleDate: NavigationLiveActivityPolicy.staleDate()
        )
        do {
            let requested = try Activity.request(attributes: attributes, content: content, pushType: nil)
            guard NavigationLiveActivityPolicy.shouldKeepRequestedActivity(
                requestToken: token,
                currentToken: operation,
                isRunning: isRunning
            ) else {
                await requested.end(nil, dismissalPolicy: .immediate)
                return
            }
            activity = requested
        } catch {
            if operation == token {
                activity = nil
            }
        }
    }

    @available(iOS 16.2, *)
    private func endCapturedActivities(ids: Set<String>, token: UUID) async {
        // Only end the IDs captured when this end() began. A later start() may already
        // own a new Live Activity that must not be swept by this stale task.
        await endEligibleActivities(capturedIDs: ids, token: token)
    }

    @available(iOS 16.2, *)
    private func endEligibleActivities(capturedIDs: Set<String>, token: UUID) async {
        let live = Activity<NavigationActivityAttributes>.activities
        let eligible = NavigationLiveActivityPolicy.activityIDsEligibleToEnd(
            capturedIDs: capturedIDs,
            liveActivityIDs: Set(live.map(\.id)),
            currentActivityID: activity?.id,
            endToken: token,
            currentToken: operation,
            isRunning: isRunning
        )
        for candidate in live where eligible.contains(candidate.id) {
            let stillEligible = NavigationLiveActivityPolicy.activityIDsEligibleToEnd(
                capturedIDs: capturedIDs,
                liveActivityIDs: Set(Activity<NavigationActivityAttributes>.activities.map(\.id)),
                currentActivityID: activity?.id,
                endToken: token,
                currentToken: operation,
                isRunning: isRunning
            )
            guard stillEligible.contains(candidate.id) else { continue }
            await candidate.end(nil, dismissalPolicy: .immediate)
        }
    }

    @available(iOS 16.2, *)
    private static func endAll(excluding excludedID: String? = nil) async {
        for activity in Activity<NavigationActivityAttributes>.activities {
            if let excludedID, activity.id == excludedID { continue }
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }
    #endif
}
