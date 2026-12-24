import CoreLocation
import MapKit
import SwiftUI
import XCTest
@testable import Maps

@MainActor
final class NavigationControlsTests: XCTestCase {
    private let hangzhou = CLLocationCoordinate2D(latitude: 30.2741, longitude: 120.1551)
    private let destination = CLLocationCoordinate2D(latitude: 30.2821, longitude: 120.1551)

    func testDrivingNavigationStartsHeadingUp() async throws {
        let session = try await navigatingSession(mode: .driving)
        XCTAssertEqual(session.panel, .navigation)
        XCTAssertEqual(session.followMode, .heading)
        XCTAssertEqual(session.navigationMapOrientation, .compass)
        XCTAssertTrue(session.cameraPosition.followsUserLocation)
        XCTAssertTrue(session.cameraPosition.followsUserHeading)
    }

    func testWalkingNavigationStartsHeadingUp() async throws {
        let session = try await navigatingSession(mode: .walking)
        XCTAssertEqual(session.followMode, .heading)
        XCTAssertTrue(session.cameraPosition.followsUserHeading)
    }

    func testNavigationHeadingChoicesSwitchCameraFollow() async throws {
        let session = try await navigatingSession(mode: .driving)
        session.setNavigationMapOrientation(.northUp)
        XCTAssertEqual(session.navigationMapOrientation, .northUp)
        XCTAssertEqual(session.followMode, .follow)
        XCTAssertTrue(session.cameraPosition.followsUserLocation)
        XCTAssertFalse(session.cameraPosition.followsUserHeading)

        session.setNavigationMapOrientation(.compass)
        XCTAssertEqual(session.navigationMapOrientation, .compass)
        XCTAssertEqual(session.followMode, .heading)
        XCTAssertTrue(session.cameraPosition.followsUserHeading)
    }

    func testReturnToCurrentLocationRestoresNavigationFollowAfterPan() async throws {
        let session = try await navigatingSession(mode: .driving)
        session.userDidPanMap()
        XCTAssertEqual(session.followMode, .none)

        session.returnToCurrentLocation()
        XCTAssertEqual(session.followMode, .heading)
        XCTAssertTrue(session.cameraPosition.followsUserHeading)

        session.setNavigationMapOrientation(.northUp)
        session.userDidPanMap()
        session.returnToCurrentLocation()
        XCTAssertEqual(session.followMode, .follow)
        XCTAssertTrue(session.cameraPosition.followsUserLocation)
        XCTAssertFalse(session.cameraPosition.followsUserHeading)
    }

    func testNorthUpResetsStoredCameraHeading() async throws {
        let session = try await navigatingSession(mode: .driving)
        session.updateMapCamera(
            MapCamera(
                centerCoordinate: hangzhou,
                distance: 800,
                heading: 295,
                pitch: 0
            )
        )
        session.setNavigationMapOrientation(.northUp)
        XCTAssertEqual(session.followMode, .follow)
        try await waitFor {
            guard let heading = session.cameraPosition.camera?.heading else { return false }
            return heading < 1 || heading > 359
        }
        let heading = try XCTUnwrap(session.cameraPosition.camera?.heading)
        XCTAssertTrue(heading < 1 || heading > 359)
    }

    func testCourseTurnsNavigationMapWhenCompassHeadingIsUnavailable() async throws {
        let session = try await navigatingSession(mode: .driving)
        XCTAssertNil(session.locationService.headingDegrees)
        session.locationService.accept(
            CLLocation(
                coordinate: hangzhou,
                altitude: 0,
                horizontalAccuracy: 8,
                verticalAccuracy: 8,
                course: 90,
                speed: 12,
                timestamp: Date()
            )
        )
        XCTAssertEqual(session.locationService.courseDegrees ?? -1, 90, accuracy: 0.1)
        let heading = try XCTUnwrap(session.cameraPosition.camera?.heading)
        XCTAssertEqual(heading, 90, accuracy: 0.1)
    }

    func testHeadingArrowPrefersCompassThenCourse() {
        XCTAssertEqual(
            NavigationHeadingArrow.preferredHeading(compass: 40, course: 120),
            40
        )
        XCTAssertEqual(
            NavigationHeadingArrow.preferredHeading(compass: nil, course: 120),
            120
        )
        XCTAssertNil(NavigationHeadingArrow.preferredHeading(compass: nil, course: -1))
        XCTAssertEqual(
            NavigationHeadingArrow.rotationDegrees(userHeading: 90, mapHeading: 30),
            60,
            accuracy: 0.001
        )
        XCTAssertEqual(
            NavigationHeadingArrow.rotationDegrees(userHeading: 10, mapHeading: 40),
            330,
            accuracy: 0.001
        )
        XCTAssertEqual(
            NavigationHeadingArrow.rotationDegrees(userHeading: nil, mapHeading: 40),
            0,
            accuracy: 0.001
        )
    }

    func testNavigationMenuTitlesMatchRequestedChoices() {
        XCTAssertEqual(NavigationMapOrientation.northUp.title, "始终朝北")
        XCTAssertEqual(NavigationMapOrientation.compass.title, "始终和指南针方向相同")
    }

    private func navigatingSession(mode: TransportMode) async throws -> MapSession {
        let provider = MockMapProvider()
        provider.routeHandler = { routeMode in
            [
                PlannedRoute(
                    id: "nav-controls",
                    name: routeMode.title,
                    distanceMeters: 900,
                    durationSeconds: 240,
                    coordinates: [GeoPoint(self.hangzhou), GeoPoint(self.destination)],
                    steps: [
                        RouteStep(
                            id: "s0",
                            instruction: "出发",
                            distanceMeters: 0,
                            point: GeoPoint(self.hangzhou),
                            symbolName: "arrow.up"
                        ),
                        RouteStep(
                            id: "s1",
                            instruction: "到达目的地",
                            distanceMeters: 900,
                            point: GeoPoint(self.destination),
                            symbolName: "flag.checkered"
                        )
                    ],
                    mode: routeMode
                )
            ]
        }
        let session = makeSession(provider: provider)
        session.transportMode = mode
        session.startDirections(to: .fromCoordinate(destination, name: "终点"))
        try await waitFor { !session.isPlanningRoute && session.selectedRoute != nil }
        session.startNavigation()
        return session
    }

    private func makeSession(provider: MockMapProvider) -> MapSession {
        let suite = "maps.nav.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else {
            XCTFail("Unable to create isolated defaults")
            return MapSession(provider: provider)
        }
        addTeardownBlock { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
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
                coordinate: hangzhou,
                altitude: 0,
                horizontalAccuracy: 8,
                verticalAccuracy: 8,
                timestamp: Date()
            )
        )
        return session
    }

    private func waitFor(_ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async throws {
        for _ in 0..<150 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("Timed out waiting for state", file: file, line: line)
    }
}
