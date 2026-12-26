import XCTest
@testable import Maps

final class NavigationLiveActivityTests: XCTestCase {
    func testCompactDistanceAndRemainingTimeFormatting() {
        XCTAssertEqual(NavigationLiveActivityFormatting.compactDistance(147), "147米")
        XCTAssertEqual(NavigationLiveActivityFormatting.compactDistance(12.4), "12米")
        XCTAssertEqual(NavigationLiveActivityFormatting.compactDistance(1500), "1.5公里")
        XCTAssertEqual(NavigationLiveActivityFormatting.compactDistance(12_400), "12公里")
        XCTAssertEqual(NavigationLiveActivityFormatting.remainingTime(90), "1分钟")
        XCTAssertEqual(NavigationLiveActivityFormatting.remainingTime(20), "不到1分钟")
        XCTAssertEqual(NavigationLiveActivityFormatting.remainingTime(3660), "1小时1分钟")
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
