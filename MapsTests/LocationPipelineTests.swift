import CoreLocation
import MapKit
import XCTest
@testable import Maps

@MainActor
final class LocationPipelineTests: XCTestCase {
    private let hangzhou = CLLocationCoordinate2D(latitude: 30.3260, longitude: 120.1280)

    func testHeadingUsesDisplacementWithoutCourseAndTakesShortArcAcrossNorth() throws {
        var filter = DrivingHeading()
        func sample(_ i: Int, speed: Double = 10, accuracy: Double = 5, speedAccuracy: Double = 1) -> CLLocation {
            CLLocation(coordinate: MapSession.coordinate(hangzhou, movedMeters: Double(i * 10), bearingDegrees: 3),
                       altitude: 0, horizontalAccuracy: accuracy, verticalAccuracy: 5,
                       course: -1, courseAccuracy: -1, speed: speed, speedAccuracy: speedAccuracy,
                       timestamp: Date(timeIntervalSince1970: Double(i)))
        }
        XCTAssertNil(filter.update(sample(0, speed: 2), compass: 345))
        XCTAssertNil(filter.update(sample(1), compass: 345))
        XCTAssertNil(filter.update(sample(2), compass: 345))
        let angle = try XCTUnwrap(filter.update(sample(3), compass: 345))
        XCTAssertTrue(angle > 345 || angle < 4)
        XCTAssertNil(filter.update(sample(4, accuracy: 35), compass: 20))
        XCTAssertNil(filter.update(sample(5), compass: 20))
        XCTAssertNil(filter.update(sample(10), compass: 20))
        XCTAssertNil(filter.update(sample(11), compass: 20))
    }

    func testReportedSpeedAloneNeverOverridesCompass() {
        var filter = DrivingHeading()
        for i in 0...10 {
            let stationary = CLLocation(coordinate: hangzhou, altitude: 0, horizontalAccuracy: 4,
                                        verticalAccuracy: 5, course: 100, courseAccuracy: 8,
                                        speed: 10, speedAccuracy: 1,
                                        timestamp: Date(timeIntervalSince1970: Double(i)))
            XCTAssertNil(filter.update(stationary, compass: 350))
        }
    }

    func testDrivingHeadingRejectsNegativeSpeedAccuracyAndAcceptsValidAccuracy() throws {
        var rejected = DrivingHeading()
        var accepted = DrivingHeading()
        for i in 0...3 {
            let coordinate = MapSession.coordinate(hangzhou, movedMeters: Double(i * 10), bearingDegrees: 3)
            let invalid = CLLocation(
                coordinate: coordinate, altitude: 0, horizontalAccuracy: 5, verticalAccuracy: 5,
                course: 3, courseAccuracy: 8, speed: 10, speedAccuracy: -1,
                timestamp: Date(timeIntervalSince1970: Double(i))
            )
            XCTAssertNil(rejected.update(invalid, compass: 3))
            let valid = CLLocation(
                coordinate: coordinate, altitude: 0, horizontalAccuracy: 5, verticalAccuracy: 5,
                course: 3, courseAccuracy: 8, speed: 10, speedAccuracy: 1,
                timestamp: Date(timeIntervalSince1970: Double(i))
            )
            _ = accepted.update(valid, compass: 3)
        }
        XCTAssertNotNil(accepted.degrees)
        XCTAssertFalse(DrivingHeading.isReliableAccuracy(-1, maximum: 5))
        XCTAssertFalse(DrivingHeading.isReliableAccuracy(.nan, maximum: 5))
        XCTAssertTrue(DrivingHeading.isReliableAccuracy(0, maximum: 5))
        XCTAssertTrue(DrivingHeading.isReliableAccuracy(5, maximum: 5))
        XCTAssertFalse(DrivingHeading.isReliableAccuracy(5.1, maximum: 5))
    }

    func testDrivingHeadingIgnoresCourseWhenCourseAccuracyIsNegative() throws {
        var withoutCourse = DrivingHeading()
        var withCourse = DrivingHeading()
        for i in 0...3 {
            let coordinate = MapSession.coordinate(hangzhou, movedMeters: Double(i * 10), bearingDegrees: 0)
            let invalidCourse = CLLocation(
                coordinate: coordinate, altitude: 0, horizontalAccuracy: 4, verticalAccuracy: 5,
                course: 90, courseAccuracy: -1, speed: 10, speedAccuracy: 1,
                timestamp: Date(timeIntervalSince1970: Double(i))
            )
            let validCourse = CLLocation(
                coordinate: coordinate, altitude: 0, horizontalAccuracy: 4, verticalAccuracy: 5,
                course: 0, courseAccuracy: 8, speed: 10, speedAccuracy: 1,
                timestamp: Date(timeIntervalSince1970: Double(i))
            )
            _ = withoutCourse.update(invalidCourse, compass: nil)
            _ = withCourse.update(validCourse, compass: nil)
        }
        let displacementOnly = try XCTUnwrap(withoutCourse.degrees)
        XCTAssertEqual(displacementOnly, 0, accuracy: 8)
        XCTAssertEqual(try XCTUnwrap(withCourse.degrees), 0, accuracy: 8)
        XCTAssertFalse(DrivingHeading.isReliableAccuracy(-1, maximum: 25))
        XCTAssertTrue(DrivingHeading.isReliableAccuracy(25, maximum: 25))
    }

    func testJoinedAddressKeepsLatinPartsSeparated() {
        XCTAssertEqual(
            AppleMapKitProvider.joinedAddress(["Zhejiang", "Hangzhou", "冯山人巷"]),
            "Zhejiang Hangzhou 冯山人巷"
        )
        XCTAssertEqual(
            AppleMapKitProvider.joinedAddress(["浙江省", "杭州市", "上城区"]),
            "浙江省杭州市上城区"
        )
    }

    func testSelectedRouteDrawsAboveLabelsAtFullOpacity() {
        XCTAssertEqual(RouteOverlayStyle.selectedOverlayLevel, .aboveLabels)
        XCTAssertEqual(RouteOverlayStyle.selectedOpacity, 1)
        XCTAssertEqual(RouteOverlayStyle.selectedLineWidth, 7)
        XCTAssertEqual(RouteOverlayStyle.selectedBlue, 1.00)
    }

    func testCompassPaddingStaysBelowChromeAndStatusBar() {
        let statusBar: CGFloat = 62
        let banner: CGFloat = 118
        let inset = statusBar + banner
        let padding = MapCompassLayout.topPadding(mapTopInset: inset)
        XCTAssertGreaterThanOrEqual(padding, statusBar)
        XCTAssertGreaterThanOrEqual(padding, inset)
        XCTAssertEqual(padding, inset + MapCompassLayout.gapBelowChrome)
        XCTAssertEqual(MapCompassLayout.topPadding(mapTopInset: -4), MapCompassLayout.gapBelowChrome)
    }

    func testFreshAccurateFixIsAccepted() {
        let service = authorizedService()
        service.accept(fix(hangzhou, accuracy: 12, age: 1))
        XCTAssertEqual(service.coordinate?.latitude ?? 0, hangzhou.latitude, accuracy: 0.000001)
        XCTAssertEqual(service.coordinate?.longitude ?? 0, hangzhou.longitude, accuracy: 0.000001)
    }

    func testNavigationWithoutSensorManagerKeepsInjectedFixAcrossStops() {
        let service = authorizedService()
        service.accept(fix(hangzhou, accuracy: 8, age: 0))
        for walking in [false, true] {
            service.setNavigating(true, walking: walking)
            service.setNavigating(false)
            XCTAssertNil(service.headingDegrees)
            XCTAssertEqual(service.coordinate?.latitude, hangzhou.latitude)
        }
    }

    func testCoarseAndInvalidFixesAreRejected() {
        let service = authorizedService()
        service.accept(fix(hangzhou, accuracy: 12, age: 1))
        service.accept(fix(.init(latitude: 30.3300, longitude: 120.1400), accuracy: 120, age: 0))
        service.accept(fix(.init(latitude: 30.3310, longitude: 120.1410), accuracy: -1, age: 0))
        XCTAssertEqual(service.coordinate?.latitude ?? 0, hangzhou.latitude, accuracy: 0.000001)
        XCTAssertFalse(LocationService.isUsable(fix(hangzhou, accuracy: 120, age: 0)))
        XCTAssertFalse(LocationService.isUsable(fix(hangzhou, accuracy: -1, age: 0)))
    }

    func testForegroundDiscardsAnExpiredFixAndIgnoresIdleBackgroundUpdates() {
        let service = authorizedService()
        let original = fix(hangzhou, accuracy: 8, age: 0)
        service.accept(original)
        service.setBackgrounded(true)
        service.accept(fix(.init(latitude: 30.4, longitude: 120.2), accuracy: 8, age: 0))
        XCTAssertEqual(service.location, original)
        service.setBackgrounded(false, now: original.timestamp.addingTimeInterval(30))
        XCTAssertNil(service.coordinate)
        XCTAssertNil(service.distanceLocation)
    }

    func testBatchPublishesOnlyTheNewestUsableFixEvenWhenLastSampleIsBad() {
        let service = authorizedService()
        var updates = 0
        service.onUpdate = { updates += 1 }
        let moved = CLLocationCoordinate2D(latitude: 30.3272, longitude: 120.1280)
        let best = fix(moved, accuracy: 8, age: 2)
        service.accept([
            fix(hangzhou, accuracy: 10, age: 3), best,
            fix(hangzhou, accuracy: 45, age: 1), fix(hangzhou, accuracy: 150, age: 0)
        ])
        XCTAssertEqual(service.location, best)
        XCTAssertEqual(updates, 1)
        service.accept([fix(hangzhou, accuracy: 4, age: 5), fix(hangzhou, accuracy: -1, age: 0)])
        XCTAssertEqual(service.location, best)
        XCTAssertEqual(updates, 1)
    }

    func testExpiredForegroundFixCannotStartPlanningAndFreshBatchResumesIt() async throws {
        let service = authorizedService()
        let cached = fix(hangzhou, accuracy: 8, age: 45)
        service.accept([cached], now: cached.timestamp)
        XCTAssertNotNil(service.coordinate)
        XCTAssertNil(service.freshCoordinate)
        let provider = MockMapProvider()
        let suite = "maps.expired.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let session = MapSession(
            provider: provider, library: LibraryStore(defaults: defaults),
            settings: SettingsStore(defaults: defaults, keychainAccount: nil), locationService: service
        )
        session.startDirections(to: .fromCoordinate(hangzhou))
        XCTAssertNil(service.location)
        XCTAssertFalse(session.isPlanningRoute)
        XCTAssertTrue(session.routeError?.contains("定位") == true)
        let moved = CLLocationCoordinate2D(latitude: 30.3272, longitude: 120.1280)
        service.accept([fix(moved, accuracy: 8, age: 1), fix(hangzhou, accuracy: 100, age: 0)])
        try await waitFor { session.selectedRoute != nil }
        XCTAssertEqual(provider.routeModes, [.driving])
        XCTAssertEqual(session.selectedRoute?.coordinates.first, GeoPoint(moved))
    }

    func testLateHeadingsCannotOverwriteNewerSamplesOrCrossSessions() {
        let service = authorizedService()
        service.setNavigating(true)
        let sampleTime = Date()
        service.acceptHeading(85, timestamp: sampleTime)
        service.acceptHeading(10, timestamp: sampleTime.addingTimeInterval(-1))
        XCTAssertEqual(service.headingDegrees, 85)
        service.setBackgrounded(true)
        service.setBackgrounded(false, now: sampleTime.addingTimeInterval(1))
        service.acceptHeading(15, timestamp: sampleTime)
        XCTAssertNil(service.headingDegrees)
        service.acceptHeading(90, timestamp: sampleTime.addingTimeInterval(2))
        XCTAssertEqual(service.headingDegrees, 90)
        service.setNavigating(false)
        service.setNavigating(true)
        service.acceptHeading(20, timestamp: sampleTime.addingTimeInterval(-2))
        XCTAssertNil(service.headingDegrees)
    }

    func testStaleCachedFixIsRejected() {
        let service = authorizedService()
        let stale = fix(hangzhou, accuracy: 10, age: 45)
        XCTAssertFalse(LocationService.isUsable(stale))
        service.accept(stale)
        XCTAssertNil(service.coordinate)
    }

    func testMuchWorseFixDoesNotReplaceRecentAccurateFix() {
        let service = authorizedService()
        service.accept(fix(hangzhou, accuracy: 8, age: 1))
        service.accept(fix(.init(latitude: 30.3290, longitude: 120.1330), accuracy: 40, age: 0))
        XCTAssertEqual(service.coordinate?.latitude ?? 0, hangzhou.latitude, accuracy: 0.000001)
    }

    func testChinaDirectionsPreferCurrentLocationSentinel() {
        XCTAssertTrue(MapKitDirectionsOrigin.prefersCurrentLocationItem(for: hangzhou))
        XCTAssertFalse(
            MapKitDirectionsOrigin.prefersCurrentLocationItem(
                for: CLLocationCoordinate2D(latitude: 37.3349, longitude: -122.0090)
            )
        )
        let item = MKMapItem.forCurrentLocation()
        XCTAssertTrue(item.isCurrentLocation)
        XCTAssertFalse(
            MapKitDirectionsOrigin.currentLocationItemHasCoordinate(item),
            "forCurrentLocation must not be read as a route coordinate"
        )
    }

    func testHangzhouDatumShiftIsLargeEnoughToMissTheRoute() {
        let gcj = CoordinateTransform.wgs84ToGcj02(hangzhou)
        let shift = GeoPoint(hangzhou).distance(to: GeoPoint(gcj))
        XCTAssertGreaterThan(shift, 400)
        let recovered = CoordinateTransform.gcj02ToWgs84(gcj)
        XCTAssertEqual(recovered.latitude, hangzhou.latitude, accuracy: 0.00002)
        XCTAssertEqual(recovered.longitude, hangzhou.longitude, accuracy: 0.00002)
    }

    func testAMapRequestConvertsStoredWGSBackToTheOriginalGCJOnce() {
        let gcj = CLLocationCoordinate2D(latitude: 30.274100, longitude: 120.155100)
        let storedWGS = CoordinateTransform.gcj02ToWgs84(gcj)
        let requestGCJ = CoordinateTransform.wgs84ToGcj02(storedWGS)
        XCTAssertEqual(requestGCJ.latitude, gcj.latitude, accuracy: 0.00002)
        XCTAssertEqual(requestGCJ.longitude, gcj.longitude, accuracy: 0.00002)

        let doubleConverted = CoordinateTransform.wgs84ToGcj02(gcj)
        XCTAssertGreaterThan(GeoPoint(gcj).distance(to: GeoPoint(doubleConverted)), 100)
    }

    func testMovedFixReplansDirectionsFromTheNewOrigin() async throws {
        let provider = MockMapProvider()
        let suite = "maps.location.pipeline.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        let location = authorizedService()
        location.accept(fix(hangzhou, accuracy: 8, age: 0))
        let session = MapSession(
            provider: provider,
            library: LibraryStore(defaults: defaults),
            settings: SettingsStore(defaults: defaults, keychainAccount: nil),
            locationService: location
        )
        session.startDirections(to: .fromCoordinate(.init(latitude: 30.2741, longitude: 120.1551), name: "终点"))
        try await waitFor { !session.isPlanningRoute && session.selectedRoute != nil }
        XCTAssertEqual(provider.routeModes.count, 1)

        let moved = CLLocationCoordinate2D(latitude: 30.3272, longitude: 120.1280)
        XCTAssertGreaterThan(GeoPoint(hangzhou).distance(to: GeoPoint(moved)), 45)
        location.accept(fix(moved, accuracy: 8, age: 0))
        try await waitFor { !session.isPlanningRoute && provider.routeModes.count == 2 }
        XCTAssertEqual(session.selectedRoute?.coordinates.first?.latitude ?? 0, moved.latitude, accuracy: 0.000001)
    }

    private func authorizedService() -> LocationService {
        let service = LocationService(manager: nil)
        service.authorization = .authorizedWhenInUse
        return service
    }

    private func fix(_ coordinate: CLLocationCoordinate2D, accuracy: CLLocationAccuracy, age: TimeInterval) -> CLLocation {
        CLLocation(
            coordinate: coordinate,
            altitude: 0,
            horizontalAccuracy: accuracy,
            verticalAccuracy: 8,
            timestamp: Date().addingTimeInterval(-age)
        )
    }

    private func waitFor(_ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async throws {
        for _ in 0..<150 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("Timed out waiting for state", file: file, line: line)
    }
}
