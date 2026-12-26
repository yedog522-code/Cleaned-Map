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

    /// IDs an older cleanup task may terminate. Never includes the activity owned by a newer session.
    static func activityIDsEligibleToEnd(
        capturedIDs: Set<String>,
        liveActivityIDs: Set<String>,
        currentActivityID: String?
    ) -> Set<String> {
        var eligible = capturedIDs.intersection(liveActivityIDs)
        if let currentActivityID {
            eligible.remove(currentActivityID)
        }
        return eligible
    }

    /// A stale `restart()` may end previously captured IDs only while it still owns the session.
    static func activityIDsEligibleToEndDuringRestart(
        capturedIDs: Set<String>,
        liveActivityIDs: Set<String>,
        currentActivityID: String?,
        requestToken: UUID,
        currentToken: UUID,
        isRunning: Bool
    ) -> Set<String> {
        guard shouldKeepRequestedActivity(
            requestToken: requestToken,
            currentToken: currentToken,
            isRunning: isRunning
        ) else { return [] }
        return activityIDsEligibleToEnd(
            capturedIDs: capturedIDs,
            liveActivityIDs: liveActivityIDs,
            currentActivityID: currentActivityID
        )
    }

    /// Stale-activity cleanup is only safe while this manager is still stopped on the same token.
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
            await Self.endCapturedActivities(
                ids: capturedIDs,
                manager: self
            )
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
            if let self {
                guard NavigationLiveActivityPolicy.shouldSweepRemainingActivities(
                    endToken: token,
                    currentToken: self.operation,
                    isRunning: self.isRunning
                ) else { return }
            }
            await Self.endCapturedActivities(
                ids: capturedIDs,
                manager: self
            )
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
        var capturedIDs = Set(Activity<NavigationActivityAttributes>.activities.map(\.id))
        if let currentID = activity?.id {
            capturedIDs.insert(currentID)
        }
        guard NavigationLiveActivityPolicy.shouldKeepRequestedActivity(
            requestToken: token,
            currentToken: operation,
            isRunning: isRunning
        ) else { return }
        activity = nil
        await Self.endCapturedActivitiesDuringRestart(
            ids: capturedIDs,
            token: token,
            manager: self
        )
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
    private static func endCapturedActivities(
        ids: Set<String>,
        manager: NavigationLiveActivityManager?
    ) async {
        // If the manager was released, still end the IDs captured by that instance.
        // A newer session would have created a different activity ID.
        await endEligibleActivities(
            capturedIDs: ids,
            currentActivityID: { manager?.activity?.id },
            shouldContinue: { true }
        )
    }

    @available(iOS 16.2, *)
    private static func endCapturedActivitiesDuringRestart(
        ids: Set<String>,
        token: UUID,
        manager: NavigationLiveActivityManager
    ) async {
        await endEligibleActivities(
            capturedIDs: ids,
            currentActivityID: { manager.activity?.id },
            shouldContinue: {
                NavigationLiveActivityPolicy.shouldKeepRequestedActivity(
                    requestToken: token,
                    currentToken: manager.operation,
                    isRunning: manager.isRunning
                )
            },
            eligibleIDs: { liveIDs, currentActivityID in
                NavigationLiveActivityPolicy.activityIDsEligibleToEndDuringRestart(
                    capturedIDs: ids,
                    liveActivityIDs: liveIDs,
                    currentActivityID: currentActivityID,
                    requestToken: token,
                    currentToken: manager.operation,
                    isRunning: manager.isRunning
                )
            }
        )
    }

    @available(iOS 16.2, *)
    private static func endEligibleActivities(
        capturedIDs: Set<String>,
        currentActivityID: () -> String?,
        shouldContinue: () -> Bool,
        eligibleIDs: ((Set<String>, String?) -> Set<String>)? = nil
    ) async {
        guard shouldContinue() else { return }
        let live = Activity<NavigationActivityAttributes>.activities
        let liveIDs = Set(live.map(\.id))
        let eligible = eligibleIDs?(liveIDs, currentActivityID())
            ?? NavigationLiveActivityPolicy.activityIDsEligibleToEnd(
                capturedIDs: capturedIDs,
                liveActivityIDs: liveIDs,
                currentActivityID: currentActivityID()
            )
        for candidate in live where eligible.contains(candidate.id) {
            guard shouldContinue() else { return }
            let stillEligible = eligibleIDs?(
                Set(Activity<NavigationActivityAttributes>.activities.map(\.id)),
                currentActivityID()
            ) ?? NavigationLiveActivityPolicy.activityIDsEligibleToEnd(
                capturedIDs: capturedIDs,
                liveActivityIDs: Set(Activity<NavigationActivityAttributes>.activities.map(\.id)),
                currentActivityID: currentActivityID()
            )
            guard stillEligible.contains(candidate.id) else { continue }
            await candidate.end(nil, dismissalPolicy: .immediate)
        }
    }
    #endif
}
