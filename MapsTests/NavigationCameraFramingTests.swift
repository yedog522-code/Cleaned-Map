import CoreLocation
import MapKit
import QuartzCore
import SwiftUI
import XCTest
@testable import Maps

final class NavigationCameraFramingTests: XCTestCase {
    private let hangzhou = CLLocationCoordinate2D(latitude: 30.2741, longitude: 120.1551)
    private let mapHeight: CGFloat = 844
    private let topInset: CGFloat = 160
    private let bottomInset: CGFloat = 140

    private func zoomFix(_ kmh: Double, at seconds: Double = 0, accuracy: Double = 8) -> CLLocation {
        CLLocation(coordinate: hangzhou, altitude: 0, horizontalAccuracy: accuracy, verticalAccuracy: 8,
                   course: 0, courseAccuracy: 8, speed: kmh / 3.6, speedAccuracy: 1,
                   timestamp: Date(timeIntervalSince1970: seconds))
    }

    private func progress(_ meters: Double, step: Int = 0) -> NavigationProgress {
        NavigationProgress(stepIndex: step, distanceToManeuverMeters: meters, remainingDistanceMeters: meters + 800,
                           remainingDurationSeconds: 100, hasArrived: false)
    }

    func testDrivingReturnPrioritizesPhysicalTurnAndCapsEveryDelay() {
        var progress = NavigationProgress(stepIndex: 1, distanceToManeuverMeters: 1_000,
                                          remainingDistanceMeters: 3_000, remainingDurationSeconds: 150,
                                          hasArrived: false)
        func policy(_ speed: Double) -> NavigationReturnTiming {
            NavigationReturnTiming.policy(mode: .driving, speed: speed, progress: progress)
        }
        XCTAssertEqual(policy(12).wait, 25)
        XCTAssertEqual(policy(30).wait, 40)
        XCTAssertEqual(policy(30).animation, 1.4)
        progress.distanceToManeuverMeters = 380
        XCTAssertEqual(policy(30).wait, 8)
        XCTAssertEqual(policy(12).wait, 25)
        progress.distanceToAnnouncedTurnMeters = 12
        XCTAssertEqual(policy(12).wait, 8)
        XCTAssertEqual(policy(12).animation, 0.7)
        for speed in [-1, 0, 10, 20, 50, .nan] {
            XCTAssertLessThan(policy(speed).wait + policy(speed).animation, 60)
        }
    }

    func testAutoZoomCruiseAndApproachByDistanceAndTime() {
        for (kmh, meters, expected): (Double, Double, Double) in [
            (0, 1500, 700), (5, 1500, 550), (20, 1500, 700), (40, 1500, 900), (60, 1500, 1200),
            (80, 1500, 1800), (100, 1500, 2200), (120, 1500, 2800),
            (80, 500, 1000), (60, 200, 600), (60, 50, 400),
            (108, 150, 400), (108, 360, 600)
        ] {
            var policy = NavigationAutoZoom()
            let target = policy.target(mode: .driving, fix: zoomFix(kmh), progress: progress(meters), current: 3500)
            XCTAssertEqual(target ?? 0, expected, accuracy: 0.1)
        }
    }

    func testAutoZoomRejectsNegativeSpeedAccuracyAndAcceptsValidAccuracy() {
        var rejected = NavigationAutoZoom()
        var accepted = NavigationAutoZoom()
        let far = progress(2000)
        let invalid = CLLocation(
            coordinate: hangzhou, altitude: 0, horizontalAccuracy: 8, verticalAccuracy: 8,
            course: 0, courseAccuracy: 8, speed: 100 / 3.6, speedAccuracy: -1,
            timestamp: Date(timeIntervalSince1970: 0)
        )
        XCTAssertNil(rejected.target(mode: .driving, fix: invalid, progress: far, current: 900))
        XCTAssertEqual(accepted.target(mode: .driving, fix: zoomFix(100), progress: far, current: 900), 2200)
        let stillInvalid = CLLocation(
            coordinate: hangzhou, altitude: 0, horizontalAccuracy: 8, verticalAccuracy: 8,
            course: 0, courseAccuracy: 8, speed: 80 / 3.6, speedAccuracy: -1,
            timestamp: Date(timeIntervalSince1970: 1)
        )
        XCTAssertNil(accepted.target(mode: .driving, fix: stillInvalid, progress: far, current: 2200))
        XCTAssertFalse(DrivingHeading.isReliableAccuracy(-1, maximum: 10))
        XCTAssertTrue(DrivingHeading.isReliableAccuracy(10, maximum: 10))
        XCTAssertFalse(DrivingHeading.isReliableAccuracy(10.1, maximum: 10))
    }

    func testAutoZoomIgnoresSmallSpeedChangesStopsAndPoorFixes() {
        var policy = NavigationAutoZoom()
        let far = progress(2000)
        XCTAssertEqual(policy.target(mode: .driving, fix: zoomFix(100), progress: far, current: 900), 2200)
        for fix in [zoomFix(102, at: 1), zoomFix(0, at: 2), zoomFix(-4, at: 3),
                    zoomFix(20, at: 4, accuracy: 60), zoomFix(10, at: 0)] {
            XCTAssertNil(policy.target(mode: .driving, fix: fix, progress: far, current: 2200))
        }
        var offRoute = progress(15)
        offRoute.isOffRoute = true
        XCTAssertNil(policy.target(mode: .driving, fix: zoomFix(60, at: 5), progress: offRoute, current: 2200))
        let smoothed = policy.target(mode: .driving, fix: zoomFix(30, at: 2), progress: far, current: 2200)
        XCTAssertGreaterThan(smoothed ?? 0, 1200)
        XCTAssertLessThan(smoothed ?? 2200, 2100)
    }

    func testAutoZoomHoldsThroughConsecutiveManeuversThenReleases() {
        var policy = NavigationAutoZoom()
        XCTAssertEqual(policy.target(mode: .driving, fix: zoomFix(50), progress: progress(40), current: 900), 400)
        for t in [1.0, 5.0] {
            XCTAssertNil(policy.target(mode: .driving, fix: zoomFix(50, at: t), progress: progress(100, step: 1), current: 400))
        }
        for t in [6.0, 8.0] {
            XCTAssertNil(policy.target(mode: .driving, fix: zoomFix(50, at: t), progress: progress(2000, step: 2), current: 400))
        }
        XCTAssertEqual(policy.target(mode: .driving, fix: zoomFix(50, at: 9), progress: progress(1900, step: 2), current: 400), 1050)
    }

    func testAutoZoomWalkingArrivalAndTransit() {
        var policy = NavigationAutoZoom()
        XCTAssertNil(policy.target(mode: .transit, fix: zoomFix(30), progress: progress(20), current: 900))
        XCTAssertEqual(policy.target(mode: .walking, fix: zoomFix(4), progress: progress(500), current: 900), 600)
        XCTAssertEqual(policy.target(mode: .walking, fix: zoomFix(4, at: 1), progress: progress(15), current: 600), 250)
        var arrived = progress(0)
        arrived.hasArrived = true
        var driving = NavigationAutoZoom()
        XCTAssertEqual(driving.target(mode: .driving, fix: zoomFix(0), progress: arrived, current: 900), 350)
    }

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

    func testArrowPerspectiveIsFlatAtZeroPitchAndDeepensWithPitch() {
        let size = CGSize(width: 34, height: 34)
        let center = CGPoint(x: 17, y: 17)
        let top = CGPoint(x: 17, y: 0)
        let bottom = CGPoint(x: 17, y: 34)
        let left = CGPoint(x: 0, y: 17)
        let right = CGPoint(x: 34, y: 17)

        // Pitch 0: pure in-plane rotation, no foreshortening or perspective.
        for point in [top, bottom, left, right] {
            let projected = NavigationArrowPerspective.project(point, in: size, headingDegrees: 0, pitchDegrees: 0)
            XCTAssertEqual(projected.x, point.x, accuracy: 0.0001)
            XCTAssertEqual(projected.y, point.y, accuracy: 0.0001)
        }
        let rotatedAtZero = NavigationArrowPerspective.project(top, in: size, headingDegrees: 90, pitchDegrees: 0)
        XCTAssertEqual(rotatedAtZero.x, 34, accuracy: 0.0001)
        XCTAssertEqual(rotatedAtZero.y, 17, accuracy: 0.0001)

        // The circular base becomes an ellipse: horizontal radius stays 17
        // while the vertical extent shrinks and near-edge perspective grows.
        let flatLeft = NavigationArrowPerspective.project(left, in: size, headingDegrees: 0, pitchDegrees: 55)
        let flatRight = NavigationArrowPerspective.project(right, in: size, headingDegrees: 0, pitchDegrees: 55)
        XCTAssertEqual(flatLeft.x, 0, accuracy: 0.001)
        XCTAssertEqual(flatRight.x, 34, accuracy: 0.001)

        var previousVerticalExtent = 34.0
        var previousAsymmetry = 1.0
        for pitch in [20.0, 55.0, 75.0] {
            let pTop = NavigationArrowPerspective.project(top, in: size, headingDegrees: 0, pitchDegrees: pitch)
            let pBottom = NavigationArrowPerspective.project(bottom, in: size, headingDegrees: 0, pitchDegrees: pitch)
            let topExtent = center.y - pTop.y
            let bottomExtent = pBottom.y - center.y
            let verticalExtent = topExtent + bottomExtent
            XCTAssertLessThan(verticalExtent, previousVerticalExtent)
            XCTAssertGreaterThan(verticalExtent, 0)
            XCTAssertGreaterThan(bottomExtent, topExtent, "Near edge should appear larger than far edge")
            let asymmetry = bottomExtent / topExtent
            XCTAssertGreaterThan(asymmetry, previousAsymmetry)
            previousVerticalExtent = verticalExtent
            previousAsymmetry = asymmetry
        }
    }

    func testArrowHeadingRotatesInGroundPlaneBeforePerspective() {
        let size = CGSize(width: 34, height: 34)
        let center = CGPoint(x: 17, y: 17)
        let nose = CGPoint(x: 17, y: 0)
        let pitch = NavigationCameraFraming.threeDPitch

        // Heading 90 points east in the ground plane. Because that direction
        // lies on the tilt axis it keeps its full length after pitching.
        let east = NavigationArrowPerspective.project(nose, in: size, headingDegrees: 90, pitchDegrees: pitch)
        XCTAssertEqual(east.x, center.x + 17, accuracy: 0.001)
        XCTAssertEqual(east.y, center.y, accuracy: 0.001)

        // Heading 0 points north: foreshortened by cos(pitch) and far-side perspective.
        let north = NavigationArrowPerspective.project(nose, in: size, headingDegrees: 0, pitchDegrees: pitch)
        let northLength = center.y - north.y
        let radians = pitch * .pi / 180
        let expected = 17 * cos(radians) * (200 / (200 + 17 * sin(radians)))
        XCTAssertEqual(northLength, expected, accuracy: 0.01)
        XCTAssertLessThan(northLength, 17 * cos(radians))

        // Rotating after perspective would have shortened the east nose to ~9.75pt.
        XCTAssertEqual(east.x - center.x, 17, accuracy: 0.001)
        XCTAssertGreaterThan(east.x - center.x, northLength + 5)
    }

    func testArrowTransformMatchesGroundPlaneProjection() {
        let size = CGSize(width: 34, height: 34)
        let points = [
            CGPoint(x: 17, y: 0),
            CGPoint(x: 34, y: 17),
            CGPoint(x: 0, y: 34),
            CGPoint(x: 8, y: 6)
        ]
        for heading in [0.0, 45.0, 137.0, 270.0] {
            for pitch in [0.0, 25.0, 55.0, 75.0] {
                let transform = NavigationArrowPerspective.transform(
                    size: size,
                    headingDegrees: heading,
                    pitchDegrees: pitch
                )
                for point in points {
                    let matrixPoint = apply(transform, to: point)
                    let analytic = NavigationArrowPerspective.project(
                        point,
                        in: size,
                        headingDegrees: heading,
                        pitchDegrees: pitch
                    )
                    XCTAssertEqual(matrixPoint.x, analytic.x, accuracy: 0.001)
                    XCTAssertEqual(matrixPoint.y, analytic.y, accuracy: 0.001)
                }
            }
        }

        let flat = NavigationArrowPerspective.transform(size: size, headingDegrees: 45, pitchDegrees: 0)
        XCTAssertEqual(flat.m14, 0, accuracy: 0.000001)
        XCTAssertEqual(flat.m24, 0, accuracy: 0.000001)
        XCTAssertEqual(flat.m44, 1, accuracy: 0.000001)
        XCTAssertEqual(NavigationArrowPerspective.clampedPitch(0), 0)
        XCTAssertEqual(NavigationArrowPerspective.clampedPitch(-10), 0)
        XCTAssertEqual(NavigationArrowPerspective.clampedPitch(.nan), 0)
        XCTAssertEqual(NavigationArrowPerspective.clampedPitch(200), NavigationArrowPerspective.maximumPitch)
    }

    @MainActor
    func testRenderedPuckKeepsItsAnchorAcrossHeadingsAndPitch() throws {
        // Render the actual symbol and ring. The near half of the projected
        // circle is larger, so the midpoint of the ink is not the ground anchor.
        let size = CGSize(width: 34, height: 34)
        let padding: CGFloat = 20
        for pitch in [0.0, NavigationCameraFraming.threeDPitch] {
            // The 2 pt centered stroke extends 1 pt beyond the 34 pt circle.
            let top = NavigationArrowPerspective.project(
                CGPoint(x: 17, y: -1), in: size, headingDegrees: 0, pitchDegrees: pitch
            )
            let bottom = NavigationArrowPerspective.project(
                CGPoint(x: 17, y: 35), in: size, headingDegrees: 0, pitchDegrees: pitch
            )
            for heading in [0.0, 45.0, 137.0] {
                let renderer = ImageRenderer(content:
                    NavigationArrowPuck(headingDegrees: heading, pitchDegrees: pitch).padding(padding)
                )
                renderer.scale = 4
                let image = try XCTUnwrap(renderer.cgImage)
                let bounds = try opaqueBounds(of: image, scale: renderer.scale)
                XCTAssertEqual(bounds.midX, padding + 17, accuracy: 0.6)
                XCTAssertEqual(bounds.minY, padding + top.y, accuracy: 0.6)
                XCTAssertEqual(bounds.maxY, padding + bottom.y, accuracy: 0.6)
            }
        }
    }

    private func opaqueBounds(of image: CGImage, scale: CGFloat) throws -> CGRect {
        let width = image.width, height = image.height
        let context = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        ))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let pixels = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
        defer { withExtendedLifetime(context) {} }
        var left = width, right = 0, top = height, bottom = 0
        for y in 0..<height {
            for x in 0..<width where pixels[(y * width + x) * 4 + 3] > 160 {
                // Ignore the translucent drop shadow.
                left = min(left, x)
                right = max(right, x + 1)
                top = min(top, y)
                bottom = max(bottom, y + 1)
            }
        }
        XCTAssertGreaterThan(right, left)
        return CGRect(x: CGFloat(left) / scale, y: CGFloat(top) / scale,
                      width: CGFloat(right - left) / scale, height: CGFloat(bottom - top) / scale)
    }

    private func apply(_ transform: CATransform3D, to point: CGPoint) -> CGPoint {
        let x = point.x
        let y = point.y
        let xp = x * transform.m11 + y * transform.m21 + transform.m41
        let yp = x * transform.m12 + y * transform.m22 + transform.m42
        let wp = x * transform.m14 + y * transform.m24 + transform.m44
        return CGPoint(x: xp / wp, y: yp / wp)
    }
}
