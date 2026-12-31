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

/// One publisher per ActivityKit ID. While a write is suspended only the latest fix is needed.
@MainActor
final class NavigationActivityUpdates {
    typealias State = NavigationActivityAttributes.ContentState
    private let publish: @MainActor (State) async -> Void
    private var lastState: State
    private var lastPublishedAt = Date()
    private var pending: State?
    private var forcePending = false
    private var task: Task<Void, Never>?
    private var deferredUpdate: Task<Void, Never>?

    init(initial: State, publish: @escaping @MainActor (State) async -> Void) {
        lastState = initial
        self.publish = publish
    }

    func submit(_ state: State, force: Bool = false) {
        if task != nil {
            forcePending = forcePending || force
            pending = state
            return
        }
        let now = Date()
        guard force || NavigationLiveActivityThrottle.shouldPublish(
            previous: lastState, next: state, lastPublishedAt: lastPublishedAt, now: now
        ) else {
            // A final fix can arrive inside the throttle window, followed by
            // a stop or loss of signal. Retain it only if it still merits a write.
            guard NavigationLiveActivityThrottle.shouldPublish(
                previous: lastState, next: state, lastPublishedAt: nil, now: now
            ) else {
                clearDeferredUpdate()
                return
            }
            pending = state
            guard deferredUpdate == nil else { return }
            let delay = NavigationLiveActivityThrottle.minimumInterval - now.timeIntervalSince(lastPublishedAt)
            deferredUpdate = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(delay), tolerance: .milliseconds(100)) }
                catch { return }
                guard !Task.isCancelled, let self else { return }
                self.deferredUpdate = nil
                self.submitPending()
            }
            return
        }
        // An urgent instruction or arrival supersedes any delayed distance.
        clearDeferredUpdate()
        lastState = state
        lastPublishedAt = now
        task = Task { [weak self, publish] in
            guard !Task.isCancelled else { return }
            await publish(state)
            guard !Task.isCancelled, let self else { return }
            self.task = nil
            self.submitPending()
        }
    }

    private func submitPending() {
        guard let latest = pending else { return }
        let force = forcePending
        forcePending = false
        pending = nil
        submit(latest, force: force)
    }

    private func clearDeferredUpdate() {
        deferredUpdate?.cancel()
        deferredUpdate = nil
        forcePending = false
        pending = nil
    }

    func cancel() {
        task?.cancel()
        task = nil
        clearDeferredUpdate()
    }
}

/// Starts, updates, and ends the navigation Live Activity.
/// Safe when Live Activities are unsupported, disabled, or ActivityKit throws.
@MainActor
final class NavigationLiveActivityManager {
    static let shared = NavigationLiveActivityManager()

    private var updates: NavigationActivityUpdates?
    private(set) var pendingStartState: NavigationActivityAttributes.ContentState?
    private var lastStartAttempt = Date.distantPast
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
        updates?.cancel()
        updates = nil
        pendingStartState = state
        lastStartAttempt = Date()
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
                transportModeTitle: transportModeTitle
            )
            guard let self, self.operation == token else { return }
            self.pendingStartState = nil
            self.startInFlight = false
        }
        #else
        startInFlight = false
        #endif
    }

    func update(
        destinationName: String,
        transportModeTitle: String,
        state: NavigationActivityAttributes.ContentState,
        force: Bool = false
    ) {
        guard isRunning else { return }
        if let updates {
            updates.submit(state, force: force)
            return
        }
        if startInFlight {
            pendingStartState = state
            return
        }
        #if canImport(ActivityKit)
        guard #available(iOS 16.2, *),
              NavigationLiveActivityPolicy.shouldRestartFromUpdate(
                  isRunning: isRunning, hasActivity: activity != nil, startInFlight: startInFlight
              ), Date().timeIntervalSince(lastStartAttempt) >= 15 else { return }
        // Do not poll ActivityKit on every fix while disabled or after a failed request.
        lastStartAttempt = Date()
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        start(destinationName: destinationName, transportModeTitle: transportModeTitle, state: state)
        #endif
    }

    func end() {
        let token = UUID()
        operation = token
        isRunning = false
        startInFlight = false
        pendingStartState = nil
        updates?.cancel()
        updates = nil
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
        transportModeTitle: String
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
        await Self.endCapturedActivities(ids: capturedIDs, manager: self, restartToken: token)
        guard NavigationLiveActivityPolicy.shouldKeepRequestedActivity(
            requestToken: token,
            currentToken: operation,
            isRunning: isRunning
        ) else { return }
        guard let state = pendingStartState, ActivityAuthorizationInfo().areActivitiesEnabled else { return }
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
            updates = NavigationActivityUpdates(initial: state) { [requested] next in
                guard requested.activityState == .active || requested.activityState == .stale else { return }
                await requested.update(ActivityContent(state: next, staleDate: NavigationLiveActivityPolicy.staleDate()))
            }
        } catch {
            if operation == token {
                activity = nil
            }
        }
    }

    @available(iOS 16.2, *)
    private static func endCapturedActivities(
        ids: Set<String>,
        manager: NavigationLiveActivityManager?,
        restartToken: UUID? = nil
    ) async {
        guard !ids.isEmpty else { return }
        // Recheck ownership after each suspension. A newer trip owns a different ID.
        for candidate in Activity<NavigationActivityAttributes>.activities where ids.contains(candidate.id) {
            let liveIDs = Set(Activity<NavigationActivityAttributes>.activities.map(\.id))
            let eligible: Set<String>
            if let restartToken, let manager {
                eligible = NavigationLiveActivityPolicy.activityIDsEligibleToEndDuringRestart(
                    capturedIDs: ids, liveActivityIDs: liveIDs, currentActivityID: manager.activity?.id,
                    requestToken: restartToken, currentToken: manager.operation, isRunning: manager.isRunning
                )
            } else {
                eligible = NavigationLiveActivityPolicy.activityIDsEligibleToEnd(
                    capturedIDs: ids, liveActivityIDs: liveIDs, currentActivityID: manager?.activity?.id
                )
            }
            guard eligible.contains(candidate.id) else { continue }
            await candidate.end(nil, dismissalPolicy: .immediate)
        }
    }
    #endif
}
