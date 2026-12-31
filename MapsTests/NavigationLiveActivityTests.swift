import XCTest
@testable import Maps

@MainActor
final class NavigationLiveActivityTests: XCTestCase {
    func testRouteSwitchForcesImmediateActivityUpdateWithSameInstruction() async throws {
        let first = sampleState(instruction: "直行", distance: 200, remaining: 800, time: 180)
        var next = first
        next.remainingTimeSeconds = 188
        var published: [NavigationActivityAttributes.ContentState] = []
        let updates = NavigationActivityUpdates(initial: first) { published.append($0); return true }
        updates.submit(next, force: true)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(published, [next])
        updates.cancel()
    }

    func testCompactDistanceAndRemainingTimeFormatting() {
        XCTAssertEqual(NavigationLiveActivityFormatting.compactDistance(147), "147米")
        XCTAssertEqual(NavigationLiveActivityFormatting.compactDistance(12.4), "12米")
        XCTAssertEqual(NavigationLiveActivityFormatting.compactDistance(1500), "1.5公里")
        XCTAssertEqual(NavigationLiveActivityFormatting.compactDistance(12_400), "12公里")
        XCTAssertEqual(NavigationLiveActivityFormatting.remainingTime(90), "1分钟")
        XCTAssertEqual(NavigationLiveActivityFormatting.remainingTime(20), "不到1分钟")
        XCTAssertEqual(NavigationLiveActivityFormatting.remainingTime(3660), "1小时1分钟")
    }

    func testNonFiniteMeasurementsUseSafePlaceholdersInAppAndWidget() {
        for value in [Double.nan, .infinity, -.infinity, .greatestFiniteMagnitude] {
            XCTAssertEqual(MapsFormatters.distance(value), "—")
            XCTAssertEqual(MapsFormatters.duration(value), "—")
            XCTAssertEqual(MapsFormatters.etaClock(value), "—")
            XCTAssertEqual(NavigationLiveActivityFormatting.compactDistance(value), "—")
            XCTAssertEqual(NavigationLiveActivityFormatting.remainingTime(value), "—")
            XCTAssertEqual(NavigationLiveActivityFormatting.etaClock(value), "—")
        }
        XCTAssertEqual(MapsFormatters.etaClock(-12), "—")
    }

    func testContentStateUsesArrivalCopy() {
        let state = NavigationLiveActivityFormatting.contentState(
            instruction: "右转进入凤起路",
            symbolName: "arrow.turn.up.right",
            distanceToManeuverMeters: 80,
            remainingTimeSeconds: 240,
            remainingDistanceMeters: 900,
            hasArrived: true,
            now: Date(timeIntervalSince1970: 0)
        )
        XCTAssertEqual(state.maneuverInstruction, "到达目的地")
        XCTAssertEqual(state.maneuverSymbolName, "flag.checkered")
        XCTAssertEqual(state.distanceToManeuverMeters, 0)
        XCTAssertTrue(state.hasArrived)
    }

    func testThrottlePublishesManeuverChangesImmediately() {
        let first = sampleState(instruction: "直行", distance: 200, remaining: 800, time: 180)
        let next = sampleState(instruction: "右转进入凤起路", distance: 40, remaining: 760, time: 170)
        XCTAssertTrue(
            NavigationLiveActivityThrottle.shouldPublish(
                previous: first,
                next: next,
                lastPublishedAt: Date(),
                now: Date()
            )
        )
    }

    func testThrottleSuppressesTinyDistanceTicksInsideInterval() {
        let now = Date()
        let first = sampleState(instruction: "直行", distance: 200, remaining: 800, time: 180)
        let next = sampleState(instruction: "直行", distance: 197, remaining: 797, time: 179)
        XCTAssertFalse(
            NavigationLiveActivityThrottle.shouldPublish(
                previous: first,
                next: next,
                lastPublishedAt: now,
                now: now.addingTimeInterval(0.4)
            )
        )
    }

    func testThrottlePublishesAfterIntervalWhenDistanceMovesEnough() {
        let now = Date()
        let first = sampleState(instruction: "直行", distance: 200, remaining: 800, time: 180)
        let next = sampleState(instruction: "直行", distance: 180, remaining: 780, time: 170)
        XCTAssertTrue(
            NavigationLiveActivityThrottle.shouldPublish(
                previous: first,
                next: next,
                lastPublishedAt: now,
                now: now.addingTimeInterval(2.1)
            )
        )
    }

    func testETAMinuteFlipsRespectThrottleButArrivalIsImmediate() {
        let now = Date()
        let first = sampleState(instruction: "直行", distance: 30, remaining: 40, time: 10)
        var next = first
        next.etaText = "09:15"
        next.etaText = next.etaText == first.etaText ? "09:16" : next.etaText
        XCTAssertFalse(NavigationLiveActivityThrottle.shouldPublish(
            previous: first, next: next, lastPublishedAt: now, now: now.addingTimeInterval(0.2)
        ))
        XCTAssertTrue(NavigationLiveActivityThrottle.shouldPublish(
            previous: first, next: next, lastPublishedAt: now, now: now.addingTimeInterval(2)
        ))
        next.hasArrived = true
        XCTAssertTrue(NavigationLiveActivityThrottle.shouldPublish(
            previous: first, next: next, lastPublishedAt: now, now: now
        ))
    }

    func testNewInstructionDuringStartReplacesPendingRequestAndEndDropsIt() {
        let manager = NavigationLiveActivityManager()
        let first = sampleState(instruction: "直行", distance: 200, remaining: 800, time: 180)
        let next = sampleState(instruction: "右转", distance: 40, remaining: 760, time: 170)
        manager.start(destinationName: "目的地", transportModeTitle: "驾车", state: first)
        manager.update(destinationName: "目的地", transportModeTitle: "驾车", state: next)
        XCTAssertEqual(manager.pendingStartState, next)
        manager.end()
        XCTAssertNil(manager.pendingStartState)
    }

    func testSuspendedPublicationCoalescesPendingFixesAndHonorsCancellation() async throws {
        for cancel in [false, true] {
            let first = sampleState(instruction: "直行", distance: 200, remaining: 800, time: 180)
            var sent: [String] = []
            var suspended: CheckedContinuation<Void, Never>?
            var finished = false
            let updates = NavigationActivityUpdates(initial: first) { state in
                sent.append(state.maneuverInstruction)
                if sent.count == 1 {
                    await withCheckedContinuation { suspended = $0 }
                    finished = true
                }
                return true
            }
            updates.submit(sampleState(instruction: "左转", distance: 80, remaining: 200, time: 60))
            for _ in 0..<100 where suspended == nil { try await Task.sleep(for: .milliseconds(5)) }
            let release = try XCTUnwrap(suspended)
            updates.submit(sampleState(instruction: "右转", distance: 40, remaining: 160, time: 50))
            updates.submit(sampleState(instruction: "直行", distance: 20, remaining: 120, time: 40))
            await Task.yield()
            XCTAssertEqual(sent, ["左转"])
            if cancel { updates.cancel() }
            release.resume()
            for _ in 0..<100 where !finished || (!cancel && sent.count < 2) {
                try await Task.sleep(for: .milliseconds(5))
            }
            XCTAssertTrue(finished)
            XCTAssertEqual(sent, cancel ? ["左转"] : ["左转", "直行"])
        }
    }

    func testFinalSignificantFixSurvivesThrottleWithoutAnotherGPSUpdate() async throws {
        let initial = sampleState(instruction: "直行", distance: 200, remaining: 800, time: 180)
        let older = sampleState(instruction: "直行", distance: 160, remaining: 760, time: 170)
        let latest = sampleState(instruction: "直行", distance: 130, remaining: 730, time: 160)
        let turn = sampleState(instruction: "右转", distance: 20, remaining: 620, time: 120)
        var sent: [NavigationActivityUpdates.State] = []
        var urgent: [NavigationActivityUpdates.State] = []
        let updates = NavigationActivityUpdates(initial: initial) { sent.append($0); return true }
        let turning = NavigationActivityUpdates(initial: initial) { urgent.append($0); return true }
        let stopped = NavigationActivityUpdates(initial: initial) { _ in XCTFail("Published after end"); return false }
        let reverted = NavigationActivityUpdates(initial: initial) { _ in XCTFail("Published obsolete GPS jump"); return false }
        for publisher in [updates, turning, stopped, reverted] {
            publisher.submit(older)
            publisher.submit(latest)
        }
        stopped.cancel()
        reverted.submit(initial)
        turning.submit(turn)
        for _ in 0..<100 where urgent.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertEqual(urgent, [turn])
        XCTAssertTrue(sent.isEmpty)
        try await Task.sleep(for: .seconds(NavigationLiveActivityThrottle.minimumInterval + 0.4))
        XCTAssertEqual(sent, [latest])
        XCTAssertEqual(urgent, [turn])
        withExtendedLifetime([updates, turning, stopped, reverted]) {}
    }

    func testFailedPublishDoesNotSuppressRetryOfTheSamePayload() async throws {
        let initial = sampleState(instruction: "直行", distance: 200, remaining: 800, time: 180)
        let next = sampleState(instruction: "右转", distance: 40, remaining: 760, time: 170)
        var attempts = 0
        let updates = NavigationActivityUpdates(initial: initial) { _ in
            attempts += 1
            return attempts > 1
        }
        updates.submit(next, force: true)
        for _ in 0..<100 where attempts < 1 { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertEqual(attempts, 1)
        updates.submit(next, force: true)
        for _ in 0..<100 where attempts < 2 { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertEqual(attempts, 2)
        updates.cancel()
    }

    func testIdenticalPayloadRetriesWhenLiveActivityNeverStarted() {
        let state = sampleState(instruction: "直行", distance: 200, remaining: 800, time: 180)
        XCTAssertFalse(
            NavigationLiveActivityPublishPolicy.shouldSend(
                cached: state, next: state, force: false, hasLivePublisher: true, startInFlight: false
            )
        )
        XCTAssertFalse(
            NavigationLiveActivityPublishPolicy.shouldSend(
                cached: state, next: state, force: false, hasLivePublisher: false, startInFlight: true
            )
        )
        XCTAssertTrue(
            NavigationLiveActivityPublishPolicy.shouldSend(
                cached: state, next: state, force: false, hasLivePublisher: false, startInFlight: false
            )
        )
        XCTAssertTrue(
            NavigationLiveActivityPublishPolicy.shouldSend(
                cached: state, next: state, force: true, hasLivePublisher: true, startInFlight: false
            )
        )
    }

    func testFirstStateAlwaysPublishes() {
        let next = sampleState(instruction: "出发", distance: 10, remaining: 900, time: 240)
        XCTAssertTrue(
            NavigationLiveActivityThrottle.shouldPublish(
                previous: nil,
                next: next,
                lastPublishedAt: nil
            )
        )
    }

    func testStaleDateUsesFiveMinuteWindow() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        XCTAssertEqual(NavigationLiveActivityPolicy.staleInterval, 300)
        XCTAssertEqual(
            NavigationLiveActivityPolicy.staleDate(from: now).timeIntervalSince(now),
            300,
            accuracy: 0.001
        )
    }

    func testRaceGuardDropsActivityWhenNavigationEndedOrTokenChanged() {
        let token = UUID()
        XCTAssertTrue(
            NavigationLiveActivityPolicy.shouldKeepRequestedActivity(
                requestToken: token,
                currentToken: token,
                isRunning: true
            )
        )
        XCTAssertFalse(
            NavigationLiveActivityPolicy.shouldKeepRequestedActivity(
                requestToken: token,
                currentToken: token,
                isRunning: false
            )
        )
        XCTAssertFalse(
            NavigationLiveActivityPolicy.shouldKeepRequestedActivity(
                requestToken: token,
                currentToken: UUID(),
                isRunning: true
            )
        )
    }

    func testUpdateDoesNotRestartWhenNavigationEndedOrStartIsInFlight() {
        XCTAssertFalse(
            NavigationLiveActivityPolicy.shouldRestartFromUpdate(
                isRunning: false,
                hasActivity: false,
                startInFlight: false
            )
        )
        XCTAssertFalse(
            NavigationLiveActivityPolicy.shouldRestartFromUpdate(
                isRunning: true,
                hasActivity: false,
                startInFlight: true
            )
        )
        XCTAssertFalse(
            NavigationLiveActivityPolicy.shouldRestartFromUpdate(
                isRunning: true,
                hasActivity: true,
                startInFlight: false
            )
        )
        XCTAssertTrue(
            NavigationLiveActivityPolicy.shouldRestartFromUpdate(
                isRunning: true,
                hasActivity: false,
                startInFlight: false
            )
        )
    }

    func testEndDuringStartLeavesManagerStopped() {
        let manager = NavigationLiveActivityManager()
        let state = sampleState(instruction: "出发", distance: 20, remaining: 800, time: 180)
        manager.start(destinationName: "Target", transportModeTitle: "驾车", state: state)
        XCTAssertTrue(manager.isRunning)
        manager.end()
        XCTAssertFalse(manager.isRunning)
        XCTAssertFalse(manager.startInFlight)
        manager.update(destinationName: "Target", transportModeTitle: "驾车", state: state)
        XCTAssertFalse(manager.isRunning)
    }

    func testStaleEndTaskDoesNotTerminateRestartedActivity() {
        let endToken = UUID()
        let restartToken = UUID()
        let eligible = NavigationLiveActivityPolicy.activityIDsEligibleToEnd(
            capturedIDs: ["old-activity"],
            liveActivityIDs: ["old-activity", "new-activity"],
            currentActivityID: "new-activity"
        )
        XCTAssertEqual(eligible, ["old-activity"])
        XCTAssertFalse(eligible.contains("new-activity"))
        XCTAssertFalse(
            NavigationLiveActivityPolicy.shouldSweepRemainingActivities(
                endToken: endToken,
                currentToken: restartToken,
                isRunning: true
            )
        )
        XCTAssertTrue(
            NavigationLiveActivityPolicy.shouldSweepRemainingActivities(
                endToken: endToken,
                currentToken: endToken,
                isRunning: false
            )
        )
    }

    func testQuickEndThenRestartKeepsNewSessionRunning() {
        let manager = NavigationLiveActivityManager()
        let state = sampleState(instruction: "出发", distance: 20, remaining: 800, time: 180)
        manager.start(destinationName: "Target", transportModeTitle: "驾车", state: state)
        manager.end()
        manager.start(destinationName: "Target", transportModeTitle: "驾车", state: state)
        XCTAssertTrue(manager.isRunning)
        manager.update(destinationName: "Target", transportModeTitle: "驾车", state: state)
        XCTAssertTrue(manager.isRunning)
        manager.end()
        XCTAssertFalse(manager.isRunning)
    }

    func testStaleRestartCleanupDoesNotEndNewerSessionActivity() {
        let staleToken = UUID()
        let currentToken = UUID()
        XCTAssertEqual(
            NavigationLiveActivityPolicy.activityIDsEligibleToEndDuringRestart(
                capturedIDs: ["old-activity"],
                liveActivityIDs: ["old-activity", "new-activity"],
                currentActivityID: "new-activity",
                requestToken: staleToken,
                currentToken: currentToken,
                isRunning: true
            ),
            []
        )
        XCTAssertEqual(
            NavigationLiveActivityPolicy.activityIDsEligibleToEndDuringRestart(
                capturedIDs: ["old-activity"],
                liveActivityIDs: ["old-activity"],
                currentActivityID: nil,
                requestToken: currentToken,
                currentToken: currentToken,
                isRunning: true
            ),
            ["old-activity"]
        )
        XCTAssertEqual(
            NavigationLiveActivityPolicy.activityIDsEligibleToEnd(
                capturedIDs: ["old-activity"],
                liveActivityIDs: ["old-activity", "new-activity"],
                currentActivityID: "new-activity"
            ),
            ["old-activity"]
        )
    }

    private func sampleState(
        instruction: String,
        distance: Double,
        remaining: Double,
        time: Double
    ) -> NavigationActivityAttributes.ContentState {
        NavigationLiveActivityFormatting.contentState(
            instruction: instruction,
            symbolName: "arrow.up",
            distanceToManeuverMeters: distance,
            remainingTimeSeconds: time,
            remainingDistanceMeters: remaining,
            hasArrived: false,
            now: Date(timeIntervalSince1970: 1_700_000_000)
        )
    }
}
