import CoreLocation
import MapKit
import SwiftUI
import XCTest
@testable import Maps

final class NavigationCameraFramingTests: XCTestCase {
    private let hangzhou = CLLocationCoordinate2D(latitude: 30.2741, longitude: 120.1551)
    private let mapHeight: CGFloat = 844
    private let topInset: CGFloat = 160
    private let bottomInset: CGFloat = 140

    func testManualZoomLimitsAndInvalidDistances() {
        XCTAssertEqual(NavigationCameraFraming.clampedDistance(120), 250)
        XCTAssertEqual(NavigationCameraFraming.clampedDistance(4_500), 4_000)
        XCTAssertEqual(NavigationCameraFraming.clampedDistance(1_600), 1_600)
        for value in [Double.nan, .infinity, 0, -1] {
            XCTAssertEqual(NavigationCameraFraming.clampedDistance(value), 900)
        }
    }

    func testHeadingUpPlacesArrowInLowerThirdOfVisibleMap() {
        let bounds = NavigationCameraFraming.visibleBounds(
            mapHeight: mapHeight,
            topInset: topInset,
            bottomInset: bottomInset
        )
        let targetY = NavigationCameraFraming.targetScreenY(
            orientation: .compass,
            mapHeight: mapHeight,
            topInset: topInset,
            bottomInset: bottomInset
        )
        let visibleFraction = (targetY - bounds.top) / bounds.height
        XCTAssertEqual(visibleFraction, NavigationCameraFraming.headingUpVisibleFraction, accuracy: 0.02)
        XCTAssertGreaterThan(targetY, mapHeight / 2)
        XCTAssertGreaterThan(targetY, bounds.top + bounds.height / 2)
        XCTAssertLessThan(targetY, bounds.bottom - NavigationCameraFraming.arrowClearance + 0.5)
        XCTAssertGreaterThan(targetY, bounds.top + NavigationCameraFraming.arrowClearance - 0.5)
    }

    func testNorthUpCentersArrowInVisibleMap() {
        let bounds = NavigationCameraFraming.visibleBounds(
            mapHeight: mapHeight,
            topInset: topInset,
            bottomInset: bottomInset
        )
        let targetY = NavigationCameraFraming.targetScreenY(
            orientation: .northUp,
            mapHeight: mapHeight,
            topInset: topInset,
            bottomInset: bottomInset
        )
        XCTAssertEqual(targetY, bounds.top + bounds.height / 2, accuracy: 0.5)
        XCTAssertGreaterThan(targetY, bounds.top + NavigationCameraFraming.arrowClearance - 0.5)
        XCTAssertLessThan(targetY, bounds.bottom - NavigationCameraFraming.arrowClearance + 0.5)
    }

    func testHeadingUpCameraSitsAheadOfUserAlongCourse() {
        let heading: CLLocationDirection = 90
        let camera = NavigationCameraFraming.camera(
            userWGS84: hangzhou,
            heading: heading,
            distance: 900,
            is3D: false,
            mapHeight: mapHeight,
            topInset: topInset,
            bottomInset: bottomInset,
            orientation: .compass
        )
        let userOnMap = CoordinateTransform.wgs84ToGcj02(hangzhou)
        let ahead = MapSession.coordinate(userOnMap, movedMeters: 80, bearingDegrees: heading)
        let behind = MapSession.coordinate(userOnMap, movedMeters: 80, bearingDegrees: heading + 180)
        XCTAssertLessThan(
            GeoPoint(camera.centerCoordinate).distance(to: GeoPoint(ahead)),
            GeoPoint(camera.centerCoordinate).distance(to: GeoPoint(behind))
        )
        XCTAssertGreaterThan(GeoPoint(camera.centerCoordinate).distance(to: GeoPoint(userOnMap)), 20)
        XCTAssertEqual(camera.heading, heading, accuracy: 0.1)
        XCTAssertEqual(camera.pitch, 0, accuracy: 0.1)
    }

    func testNorthUpCameraUsesHeadingZeroAndSmallerForwardOffset() {
        let headingUp = NavigationCameraFraming.cameraOffsetMeters(
            orientation: .compass,
            mapHeight: mapHeight,
            topInset: topInset,
            bottomInset: bottomInset,
            distance: 900,
            pitch: 0
        )
        let northUp = NavigationCameraFraming.cameraOffsetMeters(
            orientation: .northUp,
            mapHeight: mapHeight,
            topInset: topInset,
            bottomInset: bottomInset,
            distance: 900,
            pitch: 0
        )
        XCTAssertLessThan(headingUp, 0, "Heading-up should move the camera forward so the puck sits lower")
        XCTAssertGreaterThan(abs(headingUp), abs(northUp))

        let camera = NavigationCameraFraming.camera(
            userWGS84: hangzhou,
            heading: 140,
            distance: 900,
            is3D: false,
            mapHeight: mapHeight,
            topInset: topInset,
            bottomInset: bottomInset,
            orientation: .northUp
        )
        XCTAssertEqual(camera.heading, 0, accuracy: 0.1)

        let userOnMap = CoordinateTransform.wgs84ToGcj02(hangzhou)
        let expected = NavigationCameraFraming.cameraCenter(
            user: userOnMap,
            heading: 0,
            distance: 900,
            pitch: 0,
            mapHeight: mapHeight,
            topInset: topInset,
            bottomInset: bottomInset,
            orientation: .northUp
        )
        XCTAssertEqual(camera.centerCoordinate.latitude, expected.latitude, accuracy: 0.0000001)
        XCTAssertEqual(camera.centerCoordinate.longitude, expected.longitude, accuracy: 0.0000001)
        let offset = NavigationCameraFraming.cameraOffsetMeters(
            orientation: .northUp,
            mapHeight: mapHeight,
            topInset: topInset,
            bottomInset: bottomInset,
            distance: 900,
            pitch: 0
        )
        let landed = MapSession.coordinate(userOnMap, movedMeters: offset, bearingDegrees: 180)
        XCTAssertEqual(camera.centerCoordinate.latitude, landed.latitude, accuracy: 0.0000001)
        XCTAssertEqual(camera.centerCoordinate.longitude, landed.longitude, accuracy: 0.0000001)
        XCTAssertGreaterThan(GeoPoint(camera.centerCoordinate).distance(to: GeoPoint(userOnMap)), 1)
    }

    func testThreeDPitchIncreasesOffsetComparedWithTwoD() {
        let twoD = abs(
            NavigationCameraFraming.cameraOffsetMeters(
                orientation: .compass,
                mapHeight: mapHeight,
                topInset: topInset,
                bottomInset: bottomInset,
                distance: 900,
                pitch: NavigationCameraFraming.twoDPitch
            )
        )
        let threeD = abs(
            NavigationCameraFraming.cameraOffsetMeters(
                orientation: .compass,
                mapHeight: mapHeight,
                topInset: topInset,
                bottomInset: bottomInset,
                distance: 900,
                pitch: NavigationCameraFraming.threeDPitch
            )
        )
        XCTAssertGreaterThan(threeD, twoD)
        XCTAssertEqual(NavigationCameraFraming.pitch(is3D: true), NavigationCameraFraming.threeDPitch)
        XCTAssertEqual(NavigationCameraFraming.pitch(is3D: false), NavigationCameraFraming.twoDPitch)
    }

    func testArrowStaysInsideVisibleMapWhenInsetsAreLarge() {
        let targetY = NavigationCameraFraming.targetScreenY(
            orientation: .compass,
            mapHeight: 700,
            topInset: 220,
            bottomInset: 260
        )
        let bounds = NavigationCameraFraming.visibleBounds(
            mapHeight: 700,
            topInset: 220,
            bottomInset: 260
        )
        XCTAssertGreaterThanOrEqual(targetY, bounds.top)
        XCTAssertLessThanOrEqual(targetY, bounds.bottom)
    }
}
