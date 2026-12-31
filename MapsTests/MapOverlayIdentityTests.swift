import CoreLocation
import MapKit
import SwiftUI
import XCTest
@testable import Maps

@MainActor
final class MapOverlayIdentityTests: XCTestCase {
    func testRouteOverlayKeyIgnoresDurationAndKeepsGeometryChanges() {
        var route = sampleRoute()
        let original = RouteOverlayKey(route)
        route.durationSeconds = 999
        route.name = "另一条名称"
        XCTAssertEqual(original, RouteOverlayKey(route))

        route.coordinates.append(GeoPoint(latitude: 30.2800, longitude: 120.1600))
        XCTAssertNotEqual(original, RouteOverlayKey(route))
    }

    func testRouteOverlayKeyDetectsInteriorGeometryAndTrafficStatusChanges() {
        var route = sampleRoute()
        route.coordinates = [
            GeoPoint(latitude: 30.2741, longitude: 120.1551),
            GeoPoint(latitude: 30.2760, longitude: 120.1551),
            GeoPoint(latitude: 30.2780, longitude: 120.1551)
        ]
        route.trafficSections = [
            TrafficSection(
                id: 0,
                status: .clear,
                coordinates: [
                    GeoPoint(latitude: 30.2741, longitude: 120.1551),
                    GeoPoint(latitude: 30.2760, longitude: 120.1551)
                ]
            ),
            TrafficSection(
                id: 1,
                status: .slow,
                coordinates: [
                    GeoPoint(latitude: 30.2760, longitude: 120.1551),
                    GeoPoint(latitude: 30.2780, longitude: 120.1551)
                ]
            )
        ]
        let original = RouteOverlayKey(route)

        route.coordinates[1] = GeoPoint(latitude: 30.2760, longitude: 120.1588)
        XCTAssertNotEqual(original, RouteOverlayKey(route), "Interior vertices must rebuild the stroke")

        route.coordinates[1] = GeoPoint(latitude: 30.2760, longitude: 120.1551)
        route.trafficSections[1].status = .congested
        XCTAssertNotEqual(original, RouteOverlayKey(route), "Traffic color changes must rebuild overlays")

        route.trafficSections[1].status = .slow
        route.trafficSections[0].coordinates[1] = GeoPoint(latitude: 30.2764, longitude: 120.1551)
        XCTAssertNotEqual(original, RouteOverlayKey(route), "Interior traffic geometry must rebuild overlays")
    }

    func testOverviewOverlayKeyDetectsInteriorPointsAndTrafficStatus() {
        let points = [
            GeoPoint(latitude: 30.2741, longitude: 120.1551),
            GeoPoint(latitude: 30.2760, longitude: 120.1551),
            GeoPoint(latitude: 30.2780, longitude: 120.1551)
        ]
        let traffic = [
            TrafficSection(
                id: 0,
                status: .clear,
                coordinates: [points[0], points[2]]
            )
        ]
        let original = OverviewOverlayKey(
            NavigationOverviewRoute(
                id: 0, name: "全览", points: points, trafficSections: traffic, duration: 180, distance: 800
            )
        )
        let bent = OverviewOverlayKey(
            NavigationOverviewRoute(
                id: 0,
                name: "全览",
                points: [points[0], GeoPoint(latitude: 30.2760, longitude: 120.1590), points[2]],
                trafficSections: traffic,
                duration: 180,
                distance: 800
            )
        )
        XCTAssertNotEqual(original, bent)

        let congested = OverviewOverlayKey(
            NavigationOverviewRoute(
                id: 0,
                name: "全览",
                points: points,
                trafficSections: [TrafficSection(id: 0, status: .severe, coordinates: traffic[0].coordinates)],
                duration: 999,
                distance: 1_200
            )
        )
        XCTAssertNotEqual(original, congested)
        XCTAssertEqual(
            original,
            OverviewOverlayKey(
                NavigationOverviewRoute(
                    id: 0, name: "另一条名称", points: points, trafficSections: traffic, duration: 12, distance: 40
                )
            )
        )
    }

    func testOverlayIdentityStaysEqualWhenOnlyTheCameraMoves() throws {
        let suite = "maps.overlay.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let session = MapSession(
            provider: MockMapProvider(),
            library: LibraryStore(defaults: defaults),
            settings: SettingsStore(defaults: defaults, keychainAccount: nil),
            locationService: LocationService(manager: nil)
        )
        session.searchResults = [
            Place.fromCoordinate(.init(latitude: 30.2741, longitude: 120.1551), name: "西湖")
        ]
        let before = MapOverlayIdentity(session)
        session.cameraPosition = .camera(
            MapCamera(
                centerCoordinate: .init(latitude: 30.2800, longitude: 120.1600),
                distance: 1200,
                heading: 45,
                pitch: 40
            )
        )
        session.mapCameraHeading = 45
        session.mapCameraPitch = 40
        XCTAssertEqual(before, MapOverlayIdentity(session))
    }

    func testMapRectIgnoresInvalidCoordinates() {
        let rect = MapSession.mapRect(containing: [
            CLLocationCoordinate2D(latitude: 30.27, longitude: 120.15),
            kCLLocationCoordinate2DInvalid,
            CLLocationCoordinate2D(latitude: 30.28, longitude: 120.16)
        ])
        XCTAssertFalse(rect.isNull)
        XCTAssertGreaterThan(rect.size.width, 0)
        XCTAssertGreaterThan(rect.size.height, 0)
        XCTAssertTrue(MapSession.mapRect(containing: [kCLLocationCoordinate2DInvalid]).isNull)
    }

    private func sampleRoute() -> PlannedRoute {
        PlannedRoute(
            id: "sample",
            name: "路线 1",
            distanceMeters: 800,
            durationSeconds: 180,
            coordinates: [
                GeoPoint(latitude: 30.2741, longitude: 120.1551),
                GeoPoint(latitude: 30.2780, longitude: 120.1551)
            ],
            steps: [],
            mode: .driving
        )
    }
}
