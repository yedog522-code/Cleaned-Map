import CoreLocation
import XCTest
#if canImport(UIKit)
import UIKit
#endif
@testable import Maps

@MainActor
final class ScreenWakeTests: XCTestCase {
    private var applied: [Bool] = []

    override func setUp() {
        super.setUp()
        applied = []
        ScreenWakeController.shared.applyIdleTimerDisabled = { [weak self] disabled in
            self?.applied.append(disabled)
        }
        ScreenWakeController.shared.restore()
        applied = []
    }

    override func tearDown() {
        ScreenWakeController.shared.restore()
        ScreenWakeController.shared.applyIdleTimerDisabled = { disabled in
            #if canImport(UIKit)
            UIApplication.shared.isIdleTimerDisabled = disabled
            #endif
        }
        super.tearDown()
    }

    func testKeepAwakeOnlyDuringForegroundNavigation() {
        XCTAssertFalse(ScreenWakePolicy.shouldKeepAwake(isNavigating: false, isBackgrounded: false))
        XCTAssertFalse(ScreenWakePolicy.shouldKeepAwake(isNavigating: false, isBackgrounded: true))
        XCTAssertFalse(ScreenWakePolicy.shouldKeepAwake(isNavigating: true, isBackgrounded: true))
        XCTAssertTrue(ScreenWakePolicy.shouldKeepAwake(isNavigating: true, isBackgrounded: false))
    }

    func testControllerAppliesAndRestoresIdleTimer() {
        ScreenWakeController.shared.update(isNavigating: true, isBackgrounded: false)
        XCTAssertTrue(ScreenWakeController.shared.isKeepingAwake)
        ScreenWakeController.shared.update(isNavigating: true, isBackgrounded: true)
        XCTAssertFalse(ScreenWakeController.shared.isKeepingAwake)
        ScreenWakeController.shared.update(isNavigating: true, isBackgrounded: false)
        XCTAssertTrue(ScreenWakeController.shared.isKeepingAwake)
        ScreenWakeController.shared.update(isNavigating: false, isBackgrounded: false)
        XCTAssertFalse(ScreenWakeController.shared.isKeepingAwake)
        XCTAssertEqual(applied, [true, false, true, false])
    }

    func testBrowsingSearchAndRoutePreviewDoNotKeepTheScreenAwake() async throws {
        let session = makeSession()
        XCTAssertFalse(ScreenWakeController.shared.isKeepingAwake)

        session.openSearch()
        session.refreshScreenWake()
        XCTAssertFalse(ScreenWakeController.shared.isKeepingAwake)

        session.startDirections(to: .fromCoordinate(.init(latitude: 30.2821, longitude: 120.1551), name: "终点"))
        try await waitFor { !session.isPlanningRoute }
        XCTAssertEqual(session.panel, .directions)
        XCTAssertFalse(ScreenWakeController.shared.isKeepingAwake)
    }

    func testActiveNavigationKeepsAwakeUntilEndBackgroundAndResume() async throws {
        let session = makeSession()
        session.startDirections(to: .fromCoordinate(.init(latitude: 30.2821, longitude: 120.1551), name: "终点"))
        try await waitFor { !session.isPlanningRoute && session.selectedRoute != nil }
        session.startNavigation()
        XCTAssertEqual(session.panel, .navigation)
        XCTAssertTrue(ScreenWakeController.shared.isKeepingAwake)

        session.setBackgrounded(true)
        XCTAssertFalse(ScreenWakeController.shared.isKeepingAwake)

        session.setBackgrounded(false)
        XCTAssertEqual(session.panel, .navigation)
        XCTAssertTrue(ScreenWakeController.shared.isKeepingAwake)

        session.endNavigation()
        XCTAssertEqual(session.panel, .directions)
        XCTAssertFalse(ScreenWakeController.shared.isKeepingAwake)
    }

    func testCancelNavigationRestoresIdleTimer() async throws {
        let session = makeSession()
        session.startDirections(to: .fromCoordinate(.init(latitude: 30.2821, longitude: 120.1551), name: "终点"))
        try await waitFor { !session.isPlanningRoute && session.selectedRoute != nil }
        session.startNavigation()
        XCTAssertTrue(ScreenWakeController.shared.isKeepingAwake)
        session.collapseHome()
        XCTAssertEqual(session.panel, .home)
        XCTAssertFalse(ScreenWakeController.shared.isKeepingAwake)
    }

    private func makeSession() -> MapSession {
        let suite = "maps.wake.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let provider = MockMapProvider()
        provider.routeHandler = { mode in
            [
                PlannedRoute(
                    id: "wake-route",
                    name: mode.title,
                    distanceMeters: 900,
                    durationSeconds: 180,
                    coordinates: [
                        GeoPoint(latitude: 30.2741, longitude: 120.1551),
                        GeoPoint(latitude: 30.2821, longitude: 120.1551)
                    ],
                    steps: [
                        RouteStep(
                            id: "wake-step",
                            instruction: "Go",
                            distanceMeters: 900,
                            point: GeoPoint(latitude: 30.2821, longitude: 120.1551),
                            symbolName: "arrow.up"
                        )
                    ],
                    mode: mode
                )
            ]
        }
        let location = LocationService(manager: nil)
        location.authorization = .authorizedWhenInUse
        let session = MapSession(
            provider: provider,
            library: LibraryStore(defaults: defaults),
            settings: SettingsStore(defaults: defaults, keychainAccount: nil),
            locationService: location
        )
        location.accept(
            CLLocation(
                coordinate: CLLocationCoordinate2D(latitude: 30.2741, longitude: 120.1551),
                altitude: 0,
                horizontalAccuracy: 8,
                verticalAccuracy: 8,
                timestamp: Date()
            )
        )
        return session
    }

    private func waitFor(_ condition: () -> Bool) async throws {
        for _ in 0..<150 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("Timed out waiting for state")
    }
}
