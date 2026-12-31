import CoreLocation
import MapKit
import SwiftUI
import XCTest
#if os(iOS)
import UIKit
#endif
@testable import Maps

@MainActor
final class NavigationControlsTests: XCTestCase {
    private let hangzhou = CLLocationCoordinate2D(latitude: 30.2741, longitude: 120.1551)
    private let destination = CLLocationCoordinate2D(latitude: 30.2821, longitude: 120.1551)

    func testHomeOpensFlatAndOnlyGuidanceUsesTheDefault3DView() async throws {
        let session = makeSession(provider: MockMapProvider())
        XCTAssertFalse(session.is3D)
        XCTAssertFalse(session.uses3DElevation)
        session.userDidPanMap()
        session.applyPitch()
        XCTAssertEqual(session.cameraPosition.camera?.pitch, 0)

        session.startDirections(to: .fromCoordinate(destination))
        try await waitFor { !session.isPlanningRoute }
        XCTAssertFalse(session.uses3DElevation)
        session.startNavigation()
        defer { session.endNavigation() }
        XCTAssertTrue(session.uses3DElevation)
        XCTAssertEqual(session.cameraPosition.camera?.pitch, NavigationCameraFraming.threeDPitch)
        session.toggleNavigationOverview()
        XCTAssertFalse(session.uses3DElevation)
        session.toggleNavigationOverview()
        XCTAssertTrue(session.uses3DElevation)
        session.endNavigation()
        XCTAssertFalse(session.uses3DElevation)
    }

    func testSaved2DGuidanceSurvivesRelaunchAndIgnoresManualBrowsingTilt() async throws {
        let suite = "maps.perspective.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let first = makeSession(provider: MockMapProvider(), settings: SettingsStore(defaults: defaults, keychainAccount: nil))
        let original = first.cameraPosition
        first.setNavigationPerspective(.twoD)
        XCTAssertEqual(first.cameraPosition, original)
        first.toggle3D()
        XCTAssertTrue(first.uses3DElevation)

        let restored = SettingsStore(defaults: defaults, keychainAccount: nil)
        let session = makeSession(provider: MockMapProvider(), settings: restored)
        XCTAssertFalse(session.uses3DElevation)
        session.toggle3D()
        session.startDirections(to: .fromCoordinate(destination))
        try await waitFor { !session.isPlanningRoute }
        session.startNavigation()
        defer { session.endNavigation() }
        XCTAssertEqual(session.panel, .navigation)
        XCTAssertFalse(session.uses3DElevation)
        XCTAssertEqual(session.cameraPosition.camera?.pitch, 0)
        session.setBackgrounded(true)
        session.setBackgrounded(false)
        XCTAssertEqual(session.cameraPosition.camera?.pitch, 0)
        session.endNavigation()
        XCTAssertTrue(session.uses3DElevation)
    }

    func testPerspectiveChosenDuringGuidanceAppliesToTheNextTrip() async throws {
        let session = try await navigatingSession(mode: .driving)
        defer { session.endNavigation() }
        session.setNavigationPerspective(.twoD)
        session.endNavigation()
        session.startNavigation()
        XCTAssertEqual(session.cameraPosition.camera?.pitch, 0)
        session.setNavigationPerspective(.threeD)
        session.endNavigation()
        XCTAssertFalse(session.uses3DElevation)
        session.startNavigation()
        XCTAssertEqual(session.cameraPosition.camera?.pitch, NavigationCameraFraming.threeDPitch)
    }

    func testDrivingNavigationStartsHeadingUp() async throws {
        let session = try await navigatingSession(mode: .driving)
        XCTAssertEqual(session.panel, .navigation)
        XCTAssertEqual(session.followMode, .heading)
        XCTAssertEqual(session.navigationMapOrientation, .compass)
        let camera = try XCTUnwrap(session.cameraPosition.camera)
        XCTAssertEqual(session.navigationPerspective, .threeD)
        XCTAssertEqual(camera.pitch, NavigationMapPerspective.threeD.pitch, accuracy: 0.1)
        try assertHeadingUpPuckIsBelowVisibleCenter(session)
    }

    func testWalkingNavigationStartsHeadingUp() async throws {
        let session = try await navigatingSession(mode: .walking)
        XCTAssertEqual(session.followMode, .heading)
        XCTAssertNotNil(session.cameraPosition.camera)
        try assertHeadingUpPuckIsBelowVisibleCenter(session)
    }

    func testRevokingPermissionStopsGuidanceAndDismissesDetails() async throws {
        let session = try await navigatingSession(mode: .walking)
        session.showNavigationRouteDetails = true
        session.locationService.authorization = .restricted
        XCTAssertEqual(session.panel, .directions)
        XCTAssertEqual(session.followMode, .none)
        XCTAssertFalse(session.showNavigationRouteDetails)
        XCTAssertFalse(session.locationService.isNavigating)
        XCTAssertFalse(NavigationLiveActivityManager.shared.isRunning)
        XCTAssertNil(session.navigationProgress)
        XCTAssertTrue(session.routes.isEmpty)
        XCTAssertTrue(session.routeError?.contains("允许") == true)
        session.locationService.authorization = .authorizedWhenInUse
        session.collapseHome()
        session.endNavigation()
        XCTAssertEqual(session.panel, .home)
    }

    func testReplanningDuringGuidanceStopsOnlyTheOldTrip() async throws {
        let session = try await navigatingSession(mode: .driving)
        session.setNavigationPerspective(.twoD)
        session.startNavigation()
        XCTAssertEqual(session.navigationPerspective, .twoD)
        session.planRoutes()
        XCTAssertEqual(session.panel, .directions)
        XCTAssertTrue(session.isPlanningRoute)
        XCTAssertFalse(session.locationService.isNavigating)
        XCTAssertFalse(NavigationLiveActivityManager.shared.isRunning)
        XCTAssertNil(session.navigationProgress)
        try await waitFor { !session.isPlanningRoute }
        session.startNavigation()
        XCTAssertTrue(session.locationService.isNavigating)
        session.collapseHome()
        XCTAssertFalse(session.locationService.isNavigating)
        XCTAssertFalse(NavigationLiveActivityManager.shared.isRunning)
    }

    func testBackgroundFixUpdatesProgressButDefersCameraUntilForeground() async throws {
        let session = try await navigatingSession(mode: .driving)
        session.setNavigationPerspective(.twoD)
        session.setNavigationMapOrientation(.northUp)
        let oldCamera = session.cameraPosition
        session.setBackgrounded(true)
        session.locationService.accept(CLLocation(
            coordinate: destination, altitude: 0, horizontalAccuracy: 8, verticalAccuracy: 8, timestamp: Date()
        ))
        XCTAssertEqual(session.navigationProgress?.hasArrived, true)
        XCTAssertEqual(oldCamera, session.cameraPosition)
        session.setBackgrounded(false)
        XCTAssertNotEqual(oldCamera, session.cameraPosition)
        XCTAssertEqual(session.navigationPerspective, .twoD)
        XCTAssertEqual(session.navigationMapOrientation, .northUp)
        session.endNavigation()
    }

    func testNavigationHeadingChoicesSwitchCameraFollow() async throws {
        let session = try await navigatingSession(mode: .driving)
        session.setNavigationMapOrientation(.northUp)
        XCTAssertEqual(session.navigationMapOrientation, .northUp)
        XCTAssertEqual(session.followMode, .follow)
        let northCamera = try XCTUnwrap(session.cameraPosition.camera)
        XCTAssertEqual(northCamera.heading, 0, accuracy: 0.1)
        try assertNorthUpPuckIsNearVisibleCenter(session)

        session.setNavigationMapOrientation(.compass)
        XCTAssertEqual(session.navigationMapOrientation, .compass)
        XCTAssertEqual(session.followMode, .heading)
        try assertHeadingUpPuckIsBelowVisibleCenter(session)
    }

    func testReturnToCurrentLocationRestoresNavigationFollowAfterPan() async throws {
        let session = try await navigatingSession(mode: .driving)
        session.userDidPanMap()
        XCTAssertEqual(session.followMode, .none)

        session.returnToCurrentLocation()
        XCTAssertEqual(session.followMode, .heading)
        try assertHeadingUpPuckIsBelowVisibleCenter(session)

        session.setNavigationMapOrientation(.northUp)
        session.userDidPanMap()
        session.returnToCurrentLocation()
        XCTAssertEqual(session.followMode, .follow)
        let camera = try XCTUnwrap(session.cameraPosition.camera)
        XCTAssertEqual(camera.heading, 0, accuracy: 0.1)
        try assertNorthUpPuckIsNearVisibleCenter(session)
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
        let heading = try XCTUnwrap(session.cameraPosition.camera?.heading)
        XCTAssertTrue(heading < 1 || heading > 359)
        try assertNorthUpPuckIsNearVisibleCenter(session)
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

    func testCompassBurstUsesFinalHeadingWithoutRunningGPSOrLosingZoom() async throws {
        let session = try await navigatingSession(mode: .driving)
        defer { session.endNavigation() }
        var camera = try XCTUnwrap(session.cameraPosition.camera)
        camera.distance = 1_800
        session.updateMapCamera(camera, positionedByUser: true)
        session.finishMapCameraChange(camera, positionedByUser: true)
        let position = session.cameraPosition
        XCTAssertEqual(position.camera?.distance, 1_800)
        var fixes = 0
        session.locationService.onUpdate = { fixes += 1 }
        for degrees in 1...90 { session.locationService.acceptHeading(Double(degrees)) }
        XCTAssertEqual(session.cameraPosition, position)
        try await waitFor { session.cameraPosition.camera?.heading == 90 }
        XCTAssertEqual(session.cameraPosition.camera?.distance, 1_800)
        XCTAssertEqual(fixes, 0)
    }

    func testDelayedHeadingCannotOverridePanNorthUpOrStop() async throws {
        let session = try await navigatingSession(mode: .walking)
        session.locationService.acceptHeading(110)
        session.userDidPanMap()
        let panned = session.cameraPosition
        try await Task.sleep(for: .milliseconds(140))
        XCTAssertEqual(session.cameraPosition, panned)
        session.returnToCurrentLocation()
        XCTAssertEqual(session.cameraPosition.camera?.heading, 110)
        session.locationService.acceptHeading(160)
        session.setNavigationMapOrientation(.northUp)
        session.locationService.acceptHeading(180)
        try await Task.sleep(for: .milliseconds(140))
        XCTAssertEqual(session.cameraPosition.camera?.heading, 0)
        session.setNavigationMapOrientation(.compass)
        session.locationService.acceptHeading(240)
        session.endNavigation()
        let stopped = session.cameraPosition
        session.locationService.acceptHeading(260)
        try await Task.sleep(for: .milliseconds(140))
        XCTAssertEqual(session.cameraPosition, stopped)
        XCTAssertNil(session.locationService.headingDegrees)
    }

    func testHeadingWrapAndInvalidSensorSamples() {
        XCTAssertEqual(NavigationHeadingArrow.rotationDegrees(userHeading: 1, mapHeading: 359), 2)
        XCTAssertEqual(NavigationHeadingArrow.rotationDegrees(userHeading: .infinity, mapHeading: 5), 0)
        XCTAssertEqual(NavigationHeadingArrow.preferredHeading(compass: .infinity, course: 30), 30)
        XCTAssertNil(NavigationHeadingArrow.preferredHeading(compass: .nan, course: .infinity))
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
        XCTAssertEqual(NavigationMapPerspective.twoD.title, "2D")
        XCTAssertEqual(NavigationMapPerspective.threeD.title, "3D")
    }

    func testNavigationTracksActualCameraPitchForGroundArrow() async throws {
        let session = try await navigatingSession(mode: .driving)
        XCTAssertEqual(session.mapCameraPitch, NavigationCameraFraming.threeDPitch, accuracy: 0.1)

        let base = try XCTUnwrap(session.cameraPosition.camera)
        session.userDidPanMap()
        session.updateMapCamera(
            MapCamera(centerCoordinate: base.centerCoordinate, distance: 900, heading: base.heading, pitch: 32)
        )
        XCTAssertEqual(session.mapCameraPitch, 32, accuracy: 0.1)

        session.updateMapCamera(
            MapCamera(centerCoordinate: base.centerCoordinate, distance: 900, heading: base.heading, pitch: 0)
        )
        XCTAssertEqual(session.mapCameraPitch, 0, accuracy: 0.001)

        session.setNavigationPerspective(.twoD)
        XCTAssertEqual(session.mapCameraPitch, 0, accuracy: 0.001)
        session.setNavigationPerspective(.threeD)
        XCTAssertEqual(session.mapCameraPitch, NavigationCameraFraming.threeDPitch, accuracy: 0.1)

        session.userDidPanMap()
        session.updateMapCamera(
            MapCamera(centerCoordinate: base.centerCoordinate, distance: 900, heading: base.heading, pitch: 41)
        )
        XCTAssertEqual(session.mapCameraPitch, 41, accuracy: 0.1)
        session.setNavigationPerspective(.twoD)
        XCTAssertEqual(session.mapCameraPitch, 0, accuracy: 0.001)
    }

    func testStationaryFixKeepsMeasuredPitchUntilCameraActuallyChanges() async throws {
        let session = try await navigatingSession(mode: .driving)
        defer { session.endNavigation() }
        let position = session.cameraPosition
        let progress = session.navigationProgress
        var measured = try XCTUnwrap(position.camera)
        measured.pitch = 40
        session.updateMapCamera(measured)
        session.locationService.accept(CLLocation(
            coordinate: hangzhou, altitude: 0, horizontalAccuracy: 6, verticalAccuracy: 8, timestamp: Date()
        ))
        XCTAssertEqual(session.cameraPosition, position)
        XCTAssertEqual(session.mapCameraPitch, 40)
        XCTAssertEqual(session.navigationProgress, progress)
        session.locationService.accept(CLLocation(
            coordinate: hangzhou, altitude: 0, horizontalAccuracy: 6, verticalAccuracy: 8,
            course: 60, speed: 2, timestamp: Date()
        ))
        XCTAssertEqual(session.cameraPosition.camera?.heading, 60)
        XCTAssertEqual(session.navigationProgress, progress)
    }

    func testEndingNavigationResetsPitchAndIgnoresLateCameraUpdates() async throws {
        let session = try await navigatingSession(mode: .driving)
        let lastCamera = try XCTUnwrap(session.cameraPosition.camera)
        XCTAssertGreaterThan(session.mapCameraPitch, 0)
        session.endNavigation()
        XCTAssertEqual(session.mapCameraPitch, 0)
        session.updateMapCamera(lastCamera)
        XCTAssertEqual(session.mapCameraPitch, 0)
        session.startNavigation()
        XCTAssertNotNil(session.navigationProgress)
        XCTAssertEqual(session.mapCameraPitch, NavigationCameraFraming.threeDPitch)
        session.endNavigation()
    }

    func testNavigationPerspectiveSwitchesPitchImmediately() async throws {
        let session = try await navigatingSession(mode: .driving)
        XCTAssertEqual(session.navigationPerspective, .threeD)
        XCTAssertEqual(try XCTUnwrap(session.cameraPosition.camera?.pitch), 55, accuracy: 0.1)

        session.setNavigationPerspective(.twoD)
        XCTAssertEqual(session.navigationPerspective, .twoD)
        XCTAssertEqual(try XCTUnwrap(session.cameraPosition.camera?.pitch), 0, accuracy: 0.1)

        session.setNavigationPerspective(.threeD)
        XCTAssertEqual(try XCTUnwrap(session.cameraPosition.camera?.pitch), 55, accuracy: 0.1)
    }

    func testHeadingAndPerspectiveCombinationsKeepChosenCamera() async throws {
        let session = try await navigatingSession(mode: .driving)
        let combinations: [(NavigationMapOrientation, NavigationMapPerspective)] = [
            (.compass, .twoD),
            (.compass, .threeD),
            (.northUp, .twoD),
            (.northUp, .threeD)
        ]
        for (orientation, perspective) in combinations {
            session.setNavigationMapOrientation(orientation)
            session.setNavigationPerspective(perspective)
            let camera = try XCTUnwrap(session.cameraPosition.camera)
            XCTAssertEqual(session.navigationMapOrientation, orientation)
            XCTAssertEqual(session.navigationPerspective, perspective)
            XCTAssertEqual(camera.pitch, perspective.pitch, accuracy: 0.1)
            if orientation == .northUp {
                XCTAssertEqual(camera.heading, 0, accuracy: 0.1)
                try assertNorthUpPuckIsNearVisibleCenter(session)
            } else {
                try assertHeadingUpPuckIsBelowVisibleCenter(session)
            }
        }
    }

    func testRecenteringPreservesTwoDAndHeadingChoice() async throws {
        let session = try await navigatingSession(mode: .driving)
        session.setNavigationPerspective(.twoD)
        session.setNavigationMapOrientation(.northUp)
        session.userDidPanMap()
        session.returnToCurrentLocation()
        XCTAssertEqual(session.navigationPerspective, .twoD)
        XCTAssertEqual(session.navigationMapOrientation, .northUp)
        let camera = try XCTUnwrap(session.cameraPosition.camera)
        XCTAssertEqual(camera.pitch, 0, accuracy: 0.1)
        XCTAssertEqual(camera.heading, 0, accuracy: 0.1)

        session.locationService.accept(
            CLLocation(
                coordinate: hangzhou,
                altitude: 0,
                horizontalAccuracy: 8,
                verticalAccuracy: 8,
                course: 45,
                speed: 11,
                timestamp: Date()
            )
        )
        XCTAssertEqual(session.navigationPerspective, .twoD)
        XCTAssertEqual(try XCTUnwrap(session.cameraPosition.camera?.pitch), 0, accuracy: 0.1)
    }

    func testAutoZoomTracksSpeedAndApproachWithoutFeedbackFromMapKit() async throws {
        let session = try await navigatingSession(mode: .driving)
        defer { session.endNavigation() }
        XCTAssertTrue(session.navigationAutoZoomEnabled)
        session.locationService.accept(zoomFix(hangzhou, speed: 100 / 3.6, after: 1))
        var frame = try XCTUnwrap(session.cameraPosition.camera)
        XCTAssertEqual(frame.distance, 2200, accuracy: 0.1)
        frame.distance = 1300
        session.updateMapCamera(frame, positionedByUser: false)
        session.finishMapCameraChange(frame, positionedByUser: false)
        session.setNavigationMapOrientation(.northUp)
        XCTAssertEqual(session.cameraPosition.camera?.distance, 2200)
        session.locationService.accept(zoomFix(.init(latitude: 30.2816, longitude: 120.1551), speed: 22, after: 2))
        XCTAssertEqual(session.cameraPosition.camera?.distance, 400)
        try assertNorthUpPuckIsNearVisibleCenter(session)
        session.locationService.accept(zoomFix(destination, speed: 0, after: 3))
        XCTAssertEqual(session.cameraPosition.camera?.distance, 350)
        XCTAssertTrue(session.navigationAutoZoomEnabled)
    }

    func testManualZoomHoldsOnlyThisTripAndCanBeReenabled() async throws {
        let session = try await navigatingSession(mode: .walking)
        defer { session.endNavigation() }
        var camera = try XCTUnwrap(session.cameraPosition.camera)
        XCTAssertEqual(camera.distance, 600)
        camera.distance = 1700
        session.updateMapCamera(camera, positionedByUser: true)
        let duringGesture = session.cameraPosition
        session.locationService.accept(zoomFix(.init(latitude: 30.2819, longitude: 120.1551), speed: 1, after: 1))
        XCTAssertEqual(session.cameraPosition, duringGesture)
        session.finishMapCameraChange(camera, positionedByUser: true)
        XCTAssertFalse(session.navigationAutoZoomEnabled)
        XCTAssertTrue(session.settings.navigationAutoZoom)
        XCTAssertEqual(session.followMode, .heading)
        session.setNavigationPerspective(.twoD)
        session.setNavigationMapOrientation(.northUp)
        session.userDidPanMap()
        session.returnToCurrentLocation()
        XCTAssertEqual(session.cameraPosition.camera?.distance, 1700)
        session.setNavigationAutoZoom(true)
        XCTAssertTrue(session.navigationAutoZoomEnabled)
        XCTAssertEqual(session.cameraPosition.camera?.distance, 250)
        session.finishMapCameraChange(camera, positionedByUser: true)
        session.endNavigation()
        session.startNavigation()
        XCTAssertTrue(session.navigationAutoZoomEnabled)
        XCTAssertEqual(session.cameraPosition.camera?.distance, 250)
    }

    func testThreeDRotationDoesNotDisableAutoZoomWhilePinchStillDoes() async throws {
        let session = try await navigatingSession(mode: .driving)
        defer { session.endNavigation() }
        session.setNavigationPerspective(.threeD)
        XCTAssertTrue(session.navigationAutoZoomEnabled)
        var rotated = try XCTUnwrap(session.cameraPosition.camera)
        rotated.heading = (rotated.heading + 35).truncatingRemainder(dividingBy: 360)
        rotated.distance *= 1.12
        rotated.pitch = NavigationCameraFraming.threeDPitch
        session.mapGestureChanged(active: true, panned: false, pinched: false, rotated: true)
        session.updateMapCamera(rotated, positionedByUser: true)
        session.finishMapCameraChange(rotated, positionedByUser: true)
        session.mapGestureChanged(active: false, panned: false, pinched: false, rotated: false)
        XCTAssertTrue(session.navigationAutoZoomEnabled)
        XCTAssertEqual(session.followMode, .none)

        session.returnToCurrentLocation()
        XCTAssertTrue(session.navigationAutoZoomEnabled)
        var zoom = try XCTUnwrap(session.cameraPosition.camera)
        zoom.distance = 1_700
        session.mapGestureChanged(active: true, panned: false, pinched: true, rotated: false)
        session.updateMapCamera(zoom, positionedByUser: true)
        session.finishMapCameraChange(zoom, positionedByUser: true)
        XCTAssertFalse(session.navigationAutoZoomEnabled)
        session.mapGestureChanged(active: false, panned: false, pinched: false, rotated: false)
        XCTAssertEqual(session.cameraPosition.camera?.distance ?? 0, 1_700, accuracy: 0.1)
    }

    func testThreeDPanDoesNotDisableAutoZoomWhilePinchStillDoes() async throws {
        let session = try await navigatingSession(mode: .driving)
        defer { session.endNavigation() }
        session.setNavigationPerspective(.threeD)
        XCTAssertTrue(session.navigationAutoZoomEnabled)
        var pan = try XCTUnwrap(session.cameraPosition.camera)
        pan.centerCoordinate = destination
        pan.distance *= 1.12
        pan.pitch = NavigationCameraFraming.threeDPitch
        session.mapGestureChanged(active: true, panned: true, pinched: false)
        session.updateMapCamera(pan, positionedByUser: true)
        // MapKit can report the camera as settled before SwiftUI lifts the finger.
        session.finishMapCameraChange(pan, positionedByUser: true)
        session.mapGestureChanged(active: false, panned: false, pinched: false)
        XCTAssertTrue(session.navigationAutoZoomEnabled)
        XCTAssertEqual(session.followMode, .none)

        session.returnToCurrentLocation()
        XCTAssertTrue(session.navigationAutoZoomEnabled)
        var zoom = try XCTUnwrap(session.cameraPosition.camera)
        zoom.distance = 1_700
        session.mapGestureChanged(active: true, panned: false, pinched: true)
        session.updateMapCamera(zoom, positionedByUser: true)
        session.finishMapCameraChange(zoom, positionedByUser: true)
        XCTAssertFalse(session.navigationAutoZoomEnabled)
        session.mapGestureChanged(active: false, panned: false, pinched: false)
        XCTAssertEqual(
            session.cameraPosition.camera?.distance ?? 0, 1_700, accuracy: 0.1,
            "A centered pinch after a 3D pan must keep the user's scale"
        )
    }

    func testConcurrentPanDoesNotErasePinchDuringTheSameGesture() async throws {
        let session = try await navigatingSession(mode: .driving)
        defer { session.endNavigation() }
        session.setNavigationPerspective(.threeD)
        XCTAssertTrue(session.navigationAutoZoomEnabled)
        var camera = try XCTUnwrap(session.cameraPosition.camera)
        camera.distance = 1_700
        session.mapGestureChanged(active: true, panned: false, pinched: true)
        session.updateMapCamera(camera, positionedByUser: true)
        session.userDidPanMap()
        session.mapGestureChanged(active: true, panned: true, pinched: false)
        session.finishMapCameraChange(camera, positionedByUser: true)
        session.mapGestureChanged(active: false, panned: false, pinched: false)
        XCTAssertFalse(session.navigationAutoZoomEnabled)
        session.returnToCurrentLocation()
        XCTAssertEqual(session.cameraPosition.camera?.distance ?? 0, 1_700, accuracy: 0.1)
    }

    func testPanSuspendsZoomAndBackgroundDoesNotMoveCamera() async throws {
        let session = try await navigatingSession(mode: .driving)
        defer { session.endNavigation() }
        var camera = try XCTUnwrap(session.cameraPosition.camera)
        camera.centerCoordinate = destination
        session.updateMapCamera(camera, positionedByUser: true)
        session.finishMapCameraChange(camera, positionedByUser: true)
        XCTAssertTrue(session.navigationAutoZoomEnabled)
        XCTAssertEqual(session.followMode, .none)
        let panned = session.cameraPosition
        session.locationService.accept(zoomFix(hangzhou, speed: 100 / 3.6, after: 1))
        XCTAssertEqual(session.cameraPosition, panned)
        session.returnToCurrentLocation()
        XCTAssertEqual(session.cameraPosition.camera?.distance, 2200)
        session.setBackgrounded(true)
        session.locationService.accept(zoomFix(destination, speed: 0, after: 2))
        XCTAssertEqual(session.cameraPosition.camera?.distance, 2200)
        session.setBackgrounded(false)
        XCTAssertEqual(session.cameraPosition.camera?.distance, 350)
    }

    func testTurningOffDuringAnimationFreezesVisibleScaleAndIgnoresLateFrames() async throws {
        let session = try await navigatingSession(mode: .driving)
        defer { session.endNavigation() }
        session.locationService.accept(zoomFix(hangzhou, speed: 100 / 3.6, after: 1))
        var frame = try XCTUnwrap(session.cameraPosition.camera)
        let target = frame
        frame.distance = 1350
        session.updateMapCamera(frame, positionedByUser: false)
        session.setNavigationAutoZoom(false)
        session.updateMapCamera(target, positionedByUser: false)
        session.finishMapCameraChange(target, positionedByUser: false)
        session.setNavigationMapOrientation(.northUp)
        XCTAssertEqual(session.cameraPosition.camera?.distance, 1350)
        session.setNavigationAutoZoom(true)
        XCTAssertEqual(session.cameraPosition.camera?.distance, 2200)
    }

    func testAutoZoomPreferencePersistsAndTransitKeepsExistingScale() async throws {
        let suite = "maps.zoom.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = SettingsStore(defaults: defaults, keychainAccount: nil)
        XCTAssertTrue(settings.navigationAutoZoom)
        settings.navigationAutoZoom = false
        XCTAssertFalse(SettingsStore(defaults: defaults, keychainAccount: nil).navigationAutoZoom)

        let session = try await navigatingSession(mode: .driving)
        session.setNavigationAutoZoom(false)
        session.locationService.accept(zoomFix(hangzhou, speed: 30, after: 1))
        XCTAssertEqual(session.cameraPosition.camera?.distance, 900)
        session.endNavigation()
        session.startNavigation()
        XCTAssertFalse(session.navigationAutoZoomEnabled)
        XCTAssertEqual(session.cameraPosition.camera?.distance, 900)
        session.endNavigation()

        let transit = try await navigatingSession(mode: .transit)
        defer { transit.endNavigation() }
        XCTAssertFalse(transit.navigationAutoZoomEnabled)
        transit.setNavigationAutoZoom(false)
        XCTAssertTrue(transit.settings.navigationAutoZoom)
        transit.locationService.accept(zoomFix(destination, speed: 0, after: 1))
        XCTAssertEqual(transit.cameraPosition.camera?.distance, 900)
    }

    private func zoomFix(_ coordinate: CLLocationCoordinate2D, speed: Double, after seconds: Double) -> CLLocation {
        CLLocation(coordinate: coordinate, altitude: 0, horizontalAccuracy: 8, verticalAccuracy: 8,
                   course: 0, courseAccuracy: 8, speed: speed, speedAccuracy: 1,
                   timestamp: Date().addingTimeInterval(seconds))
    }

    func testNavigationPreservesUserZoomDistance() async throws {
        let session = try await navigatingSession(mode: .driving)
        let started = try XCTUnwrap(session.cameraPosition.camera)
        XCTAssertEqual(started.distance, NavigationCameraFraming.defaultDistance, accuracy: 0.1)

        session.finishMapCameraChange(
            MapCamera(
                centerCoordinate: started.centerCoordinate,
                distance: 1_600,
                heading: started.heading,
                pitch: started.pitch
            ),
            positionedByUser: true
        )
        session.locationService.accept(
            CLLocation(
                coordinate: hangzhou,
                altitude: 0,
                horizontalAccuracy: 8,
                verticalAccuracy: 8,
                course: 20,
                speed: 10,
                timestamp: Date()
            )
        )
        let updated = try XCTUnwrap(session.cameraPosition.camera)
        XCTAssertEqual(updated.distance, 1_600, accuracy: 0.1)

        session.userDidPanMap()
        session.returnToCurrentLocation()
        let recentered = try XCTUnwrap(session.cameraPosition.camera)
        XCTAssertEqual(recentered.distance, 1_600, accuracy: 0.1)
    }

    func testReturnToCurrentLocationUsesHeadingAwareFraming() async throws {
        let session = try await navigatingSession(mode: .driving)
        session.locationService.accept(
            CLLocation(
                coordinate: hangzhou,
                altitude: 0,
                horizontalAccuracy: 8,
                verticalAccuracy: 8,
                course: 0,
                speed: 10,
                timestamp: Date()
            )
        )
        session.userDidPanMap()
        session.returnToCurrentLocation()
        try assertHeadingUpPuckIsBelowVisibleCenter(session)

        session.setNavigationMapOrientation(.northUp)
        session.userDidPanMap()
        session.returnToCurrentLocation()
        try assertNorthUpPuckIsNearVisibleCenter(session)
    }

    #if os(iOS)
    func testBannerExpandsForLongBilingualDirectionsInBothStyles() async throws {
        let session = try await navigatingSession(mode: .driving)
        defer { session.endNavigation() }
        let index = session.navigationStepIndex
        func measure(_ instruction: String, style: UIStyle, width: CGFloat) -> CGSize {
            session.routes[session.selectedRouteIndex].steps[index].instruction = instruction
            let banner = NavigationBanner(session: session)
                .environment(\.mapsUIStyle, style)
                .environment(\.dynamicTypeSize, .large)
            let host = UIHostingController(rootView: banner)
            return host.sizeThatFits(in: CGSize(width: width, height: 800))
        }
        for style in UIStyle.allCases {
            for width: CGFloat in [320, 390] {
                let short = measure("右转进入中河路", style: style, width: width)
                let long = measure("从右侧出口驶入杭州绕城高速公路，沿 Hangzhou Ring Expressway / Xiaoshan International Airport 方向继续行驶",
                                   style: style, width: width)
                XCTAssertLessThanOrEqual(long.width, width + 1)
                XCTAssertGreaterThan(long.height, short.height + 25)
                XCTAssertLessThan(long.height, 340)
            }
        }
    }
    #endif

    func testAnnouncedDistanceStillBelongsToTurnBeforeArrivalStep() async throws {
        let provider = MockMapProvider()
        let intersection = MapSession.coordinate(hangzhou, movedMeters: 400, bearingDegrees: 0)
        var route = road("right", from: hangzhou, via: intersection)
        route.steps = [
            RouteStep(id: "right", instruction: "右转进入解放路", distanceMeters: 400,
                      point: GeoPoint(intersection), symbolName: "arrow.turn.up.right"),
            RouteStep(id: "end", instruction: "到达目的地", distanceMeters: 490,
                      point: GeoPoint(destination), symbolName: "flag.checkered")
        ]
        provider.routeHandler = { _ in [route] }
        let session = makeSession(provider: provider)
        session.startDirections(to: .fromCoordinate(destination))
        try await waitFor { !session.isPlanningRoute }
        session.startNavigation()
        defer { session.endNavigation() }
        let before = MapSession.coordinate(intersection, movedMeters: 18, bearingDegrees: 180)
        session.locationService.accept(zoomFix(before, speed: 10, after: 1))
        XCTAssertEqual(session.navigationProgress?.nextTurnMeters ?? 0, 18, accuracy: 1)
        XCTAssertEqual(session.currentNavigationStep?.id, "right")
        XCTAssertFalse(try XCTUnwrap(session.navigationProgress).hasArrived)
        session.locationService.accept(zoomFix(intersection, speed: 10, after: 2))
        XCTAssertEqual(session.currentNavigationStep?.id, "end")
        XCTAssertGreaterThan(session.navigationProgress?.nextTurnMeters ?? 0, 400)
    }

    func testDragSuspendsGPSBeforeMapKitReportsUserPositioning() async throws {
        let session = try await navigatingSession(mode: .driving)
        defer { session.endNavigation() }
        let camera = session.cameraPosition
        session.mapGestureChanged(active: true, panned: true)
        session.locationService.accept(zoomFix(hangzhou, speed: 28, after: 1))
        session.mapGestureChanged(active: false, panned: false)
        session.locationService.accept(zoomFix(hangzhou, speed: 28, after: 2))
        XCTAssertEqual(session.followMode, .none)
        XCTAssertEqual(session.cameraPosition, camera)
        session.returnToCurrentLocation()
        XCTAssertEqual(session.followMode, .heading)
        XCTAssertNotEqual(session.cameraPosition, camera)
    }

    func testRealTimerWaitsForReleaseAndRestoresNearTurnWithoutNewGPS() async throws {
        let session = try await navigatingSession(mode: .driving)
        defer { session.endNavigation() }
        session.setNavigationPerspective(.twoD)
        session.setNavigationMapOrientation(.northUp)
        let near = MapSession.coordinate(destination, movedMeters: 90, bearingDegrees: 180)
        session.locationService.accept(zoomFix(near, speed: 12, after: 1))
        var pan = try XCTUnwrap(session.cameraPosition.camera)
        pan.centerCoordinate = hangzhou
        pan.distance *= 1.03
        session.mapGestureChanged(active: true, panned: true)
        session.updateMapCamera(pan, positionedByUser: true)
        session.finishMapCameraChange(pan, positionedByUser: true)
        XCTAssertTrue(session.navigationAutoZoomEnabled)
        XCTAssertEqual(session.followMode, .none)
        try await Task.sleep(for: .seconds(2.2))
        XCTAssertEqual(session.followMode, .none)
        session.mapGestureChanged(active: false, panned: false)
        try await Task.sleep(for: .seconds(6.5))
        XCTAssertEqual(session.followMode, .none, "The 8s wait cannot begin while a finger is down")
        try await Task.sleep(for: .seconds(2))
        XCTAssertEqual(session.followMode, .follow)
        XCTAssertEqual(session.cameraPosition.camera?.pitch, 0)
        XCTAssertEqual(session.cameraPosition.camera?.heading, 0)
    }

    func testMotionHeadingDrivesCameraOnlyAfterStableTravelAndReleasesAtStop() async throws {
        let session = try await navigatingSession(mode: .driving)
        defer { session.endNavigation() }
        session.setNavigationPerspective(.twoD)
        session.locationService.acceptHeading(55)
        for i in 1...6 {
            let point = MapSession.coordinate(hangzhou, movedMeters: Double(i * 10), bearingDegrees: 0)
            session.locationService.accept(zoomFix(point, speed: 10, after: Double(i)))
            if i < 3 {
                XCTAssertNil(session.motionHeading)
                XCTAssertEqual(session.cameraPosition.camera?.heading, 55)
            }
            if i == 3 {
                let entering = try XCTUnwrap(session.motionHeading)
                XCTAssertGreaterThan(entering, 20)
                XCTAssertLessThan(entering, 50)
            }
        }
        XCTAssertLessThan(try XCTUnwrap(session.motionHeading), 2)
        session.locationService.acceptHeading(73)
        try await Task.sleep(for: .milliseconds(130))
        XCTAssertEqual(session.cameraPosition.camera?.heading, session.motionHeading)
        session.locationService.accept(zoomFix(hangzhou, speed: 0, after: 7))
        XCTAssertNil(session.motionHeading)
        XCTAssertEqual(session.cameraPosition.camera?.heading, 73)
    }

    private func road(_ id: String, from start: CLLocationCoordinate2D, via bend: CLLocationCoordinate2D? = nil,
                      source: MapDataSource = .appleMapKit, gcj: Bool = false,
                      seconds: Double = 240) -> PlannedRoute {
        let line = [start, bend, destination].compactMap { $0 }.map {
            GeoPoint(gcj ? CoordinateTransform.wgs84ToGcj02($0) : $0)
        }
        let length = zip(line, line.dropFirst()).reduce(0.0) { $0 + $1.0.distance(to: $1.1) }
        return PlannedRoute(id: id, name: id, distanceMeters: length, durationSeconds: seconds,
                            coordinates: line, steps: [
                                RouteStep(id: id, instruction: id, distanceMeters: length, point: line.last, symbolName: "arrow.up")
                            ], mode: .driving, source: source, usesGCJGeometry: gcj)
    }

    private func headingRoute(
        _ id: String,
        from start: CLLocationCoordinate2D,
        bearing: CLLocationDirection,
        meters: Double,
        seconds: Double
    ) -> PlannedRoute {
        let end = MapSession.coordinate(start, movedMeters: meters, bearingDegrees: bearing)
        let line = [GeoPoint(start), GeoPoint(end)]
        return PlannedRoute(
            id: id, name: id, distanceMeters: meters, durationSeconds: seconds,
            coordinates: line,
            steps: [RouteStep(id: id, instruction: id, distanceMeters: meters, point: line.last, symbolName: "arrow.up")],
            mode: .driving, source: .appleMapKit, usesGCJGeometry: false
        )
    }

    func testOverviewClipsTravelledLineSelectsByTapAndRestoresChosenCamera() async throws {
        let provider = MockMapProvider()
        let fork = MapSession.coordinate(hangzhou, movedMeters: 180, bearingDegrees: 0)
        let bend = MapSession.coordinate(fork, movedMeters: 220, bearingDegrees: 90)
        let primary = road("中河路", from: hangzhou)
        var alternate = road("延安路", from: hangzhou, via: bend, seconds: 410)
        alternate.coordinates.insert(GeoPoint(fork), at: 1)
        provider.routeHandler = { _ in [primary, alternate] }
        let session = makeSession(provider: provider)
        session.startDirections(to: .fromCoordinate(destination))
        try await waitFor { !session.isPlanningRoute }
        session.startNavigation()
        defer { session.endNavigation() }
        session.setNavigationMapOrientation(.northUp)
        session.setNavigationPerspective(.twoD)
        let car = MapSession.coordinate(hangzhou, movedMeters: 60, bearingDegrees: 0)
        session.locationService.accept(zoomFix(car, speed: 14, after: 1))
        let before = try XCTUnwrap(session.navigationProgress)
        session.toggleNavigationOverview()
        XCTAssertTrue(session.isNavigationOverview)
        XCTAssertEqual(session.followMode, .none)
        XCTAssertEqual(session.tripStart, GeoPoint(hangzhou))
        XCTAssertEqual(session.overviewRoutes.count, 2)
        let clipped = try XCTUnwrap(session.overviewRoutes.first?.points.first)
        XCTAssertLessThan(clipped.distance(to: GeoPoint(car)), 1)
        let rect = try XCTUnwrap(session.cameraPosition.rect)
        for point in [hangzhou, destination, bend] { XCTAssertTrue(rect.contains(MKMapPoint(point))) }
        let nearest = NavigationOverviewRoute.nearest(to: bend, within: 15, routes: session.overviewRoutes, selected: 0)
        XCTAssertEqual(nearest, 1)
        XCTAssertNil(NavigationOverviewRoute.nearest(to: hangzhou, within: 15, routes: session.overviewRoutes, selected: 0))
        session.chooseNavigationRoute(try XCTUnwrap(nearest))
        XCTAssertEqual(session.selectedRouteIndex, 1)
        XCTAssertEqual(session.currentNavigationStep?.instruction, "延安路")
        let after = try XCTUnwrap(session.navigationProgress)
        XCTAssertGreaterThan(after.remainingDistanceMeters, before.remainingDistanceMeters)
        XCTAssertGreaterThan(after.remainingDurationSeconds, before.remainingDurationSeconds)
        XCTAssertTrue(NavigationLiveActivityManager.shared.isRunning)
        XCTAssertTrue(session.isNavigationOverview)
        session.showTrafficOnly = true
        session.returnToCurrentLocation()
        XCTAssertFalse(session.showTrafficOnly)
        XCTAssertFalse(session.isNavigationOverview)
        XCTAssertEqual(session.followMode, .follow)
        XCTAssertEqual(session.cameraPosition.camera?.pitch, 0)
        XCTAssertEqual(session.cameraPosition.camera?.heading, 0)
    }

    func testAlternativesAfterMissedForkComeFromCurrentPosition() async throws {
        let provider = MockMapProvider()
        let old = road("old", from: hangzhou)
        let missed = road("missed", from: hangzhou, via: MapSession.coordinate(hangzhou, movedMeters: 200, bearingDegrees: 90))
        provider.routeHandler = { _ in [old, missed] }
        let session = makeSession(provider: provider)
        session.startDirections(to: .fromCoordinate(destination))
        try await waitFor { !session.isPlanningRoute }
        session.startNavigation()
        defer { session.endNavigation() }
        let car = MapSession.coordinate(hangzhou, movedMeters: 320, bearingDegrees: 0)
        let fresh = road("fresh", from: car, via: MapSession.coordinate(car, movedMeters: 120, bearingDegrees: 90))
        provider.routeHandler = { _ in [fresh] }
        session.locationService.accept(zoomFix(car, speed: 15, after: 1))
        session.toggleNavigationOverview()
        XCTAssertEqual(session.overviewRoutes.map(\.id), [0])
        session.chooseNavigationRoute(1)
        XCTAssertEqual(session.selectedRoute?.id, "old")
        try await waitFor { session.overviewRoutes.count == 2 }
        XCTAssertEqual(provider.routeOrigins.last, GeoPoint(car))
        session.chooseNavigationRoute(1)
        XCTAssertEqual(session.selectedRoute?.id, "fresh")
        XCTAssertEqual(session.tripStart, GeoPoint(hangzhou))
    }

    func testDeviationReplansInPlaceWithBothProvidersAndPreservesCamera() async throws {
        for source in [MapDataSource.appleMapKit, .amap] {
            let provider = MockMapProvider()
            provider.source = source
            let original = road("original", from: hangzhou, source: source, gcj: source == .appleMapKit)
            provider.routeHandler = { _ in [original] }
            let session = makeSession(provider: provider)
            session.startDirections(to: .fromCoordinate(destination))
            try await waitFor { !session.isPlanningRoute }
            session.startNavigation()
            session.setNavigationPerspective(.twoD)
            session.setNavigationMapOrientation(.northUp)
            let detour = MapSession.coordinate(hangzhou, movedMeters: 75, bearingDegrees: 90)
            let latest = MapSession.coordinate(detour, movedMeters: 30, bearingDegrees: 0)
            let replacement = road("replacement", from: latest, source: source, gcj: source == .appleMapKit, seconds: 310)
            provider.routeHandler = { _ in [replacement] }
            session.locationService.accept(zoomFix(detour, speed: 12, after: 1))
            XCTAssertTrue(session.navigationProgress?.isOffRoute == true)
            session.locationService.accept(zoomFix(hangzhou, speed: 12, after: 2))
            for i in 0...2 {
                let point = MapSession.coordinate(detour, movedMeters: Double(i * 15), bearingDegrees: 0)
                session.locationService.accept(zoomFix(point, speed: 15, after: Double(i + 3)))
                if i < 2 { XCTAssertFalse(session.isRerouting) }
            }
            XCTAssertTrue(session.isRerouting)
            try await waitFor { !session.isRerouting }
            XCTAssertEqual(provider.routeModes, [.driving, .driving])
            XCTAssertEqual(provider.routeOrigins.last, GeoPoint(latest))
            XCTAssertEqual(session.panel, .navigation)
            XCTAssertEqual(session.followMode, .follow)
            XCTAssertEqual(session.cameraPosition.camera?.pitch, 0)
            XCTAssertEqual(session.currentNavigationStep?.instruction, "replacement")
            XCTAssertEqual(session.navigationProgress?.isOffRoute, false)
            XCTAssertEqual(session.tripStart, original.coordinates.first)
            XCTAssertEqual(session.navigationProgress?.remainingDurationSeconds ?? 0, 310, accuracy: 1)
            XCTAssertTrue(NavigationLiveActivityManager.shared.isRunning)
            session.endNavigation()
        }
    }

    func testLateRerouteCannotReplaceRejoinedOrEndedTrip() async throws {
        for ends in [false, true] {
            let provider = MockMapProvider()
            let session = makeSession(provider: provider)
            session.startDirections(to: .fromCoordinate(destination))
            try await waitFor { !session.isPlanningRoute }
            session.startNavigation()
            let old = session.selectedRoute
            provider.holdRoute = true
            for i in 1...3 {
                let point = MapSession.coordinate(hangzhou, movedMeters: 75 + Double(i * 12), bearingDegrees: 90)
                session.locationService.accept(zoomFix(point, speed: 12, after: Double(i)))
            }
            try await waitFor { provider.pendingRoute != nil }
            if ends { session.endNavigation() }
            else { session.locationService.accept(zoomFix(hangzhou, speed: 12, after: 4)) }
            provider.pendingRoute?.resume(returning: [road("late", from: hangzhou)])
            try await waitFor { provider.heldRouteReturned }
            XCTAssertFalse(session.isRerouting)
            XCTAssertEqual(session.selectedRoute, old)
            XCTAssertEqual(session.panel, ends ? .directions : .navigation)
            if !ends { session.endNavigation() }
        }
    }

    func testRerouteSelectionPrefersForwardRouteOverImmediateUTurn() {
        let origin = hangzhou
        let uTurn = headingRoute("uturn", from: origin, bearing: 180, meters: 900, seconds: 240)
        let forward = headingRoute("forward", from: origin, bearing: 0, meters: 980, seconds: 255)
        XCTAssertEqual(RerouteCandidateSelection.index(in: [uTurn, forward], heading: 0), 1)
        XCTAssertEqual(RerouteCandidateSelection.index(in: [uTurn, forward], heading: nil), 0)
        XCTAssertEqual(RerouteCandidateSelection.index(in: [forward, uTurn], heading: 0), 0)
        let costly = headingRoute("costly", from: origin, bearing: 5, meters: 2_400, seconds: 520)
        XCTAssertEqual(RerouteCandidateSelection.index(in: [uTurn, costly], heading: 0), 0)
        XCTAssertEqual(RerouteCandidateSelection.index(in: [uTurn], heading: 0), 0)
    }

    func testReroutePenaltyKeepsValidMetricWhenTheOtherIsZeroOrDegenerate() {
        let origin = hangzhou
        let baseline = headingRoute("uturn", from: origin, bearing: 180, meters: 900, seconds: 240)
        var longDistance = headingRoute("forward-long", from: origin, bearing: 0, meters: 2_400, seconds: 0)
        XCTAssertTrue(RerouteCandidateSelection.isUnreasonablePenalty(longDistance, comparedTo: baseline))
        XCTAssertEqual(RerouteCandidateSelection.index(in: [baseline, longDistance], heading: 0), 0)

        var longDuration = headingRoute("forward-slow", from: origin, bearing: 0, meters: 980, seconds: 520)
        longDuration.distanceMeters = 0
        XCTAssertTrue(RerouteCandidateSelection.isUnreasonablePenalty(longDuration, comparedTo: baseline))
        XCTAssertEqual(RerouteCandidateSelection.index(in: [baseline, longDuration], heading: 0), 0)

        var reasonable = headingRoute("forward", from: origin, bearing: 0, meters: 980, seconds: 255)
        XCTAssertFalse(RerouteCandidateSelection.isUnreasonablePenalty(reasonable, comparedTo: baseline))
        XCTAssertEqual(RerouteCandidateSelection.index(in: [baseline, reasonable], heading: 0), 1)

        longDistance.durationSeconds = .nan
        XCTAssertTrue(RerouteCandidateSelection.isUnreasonablePenalty(longDistance, comparedTo: baseline))
        longDuration.distanceMeters = .infinity
        XCTAssertTrue(RerouteCandidateSelection.isUnreasonablePenalty(longDuration, comparedTo: baseline))
        reasonable.durationSeconds = -10
        XCTAssertTrue(RerouteCandidateSelection.isUnreasonablePenalty(reasonable, comparedTo: baseline))

        var zeroBaseline = baseline
        zeroBaseline.durationSeconds = 0
        let stillLong = headingRoute("forward-long", from: origin, bearing: 0, meters: 2_400, seconds: 250)
        XCTAssertTrue(
            RerouteCandidateSelection.isUnreasonablePenalty(stillLong, comparedTo: zeroBaseline),
            "A zero baseline duration must not skip the distance penalty"
        )
    }

    func testOffRouteRerouteUsesForwardCandidateWhenHeadingIsReliable() async throws {
        let provider = MockMapProvider()
        provider.routeHandler = { _ in [self.road("original", from: self.hangzhou)] }
        let session = makeSession(provider: provider)
        session.startDirections(to: .fromCoordinate(destination))
        try await waitFor { !session.isPlanningRoute }
        session.startNavigation()
        defer { session.endNavigation() }

        for i in 1...4 {
            let point = MapSession.coordinate(hangzhou, movedMeters: Double(i * 12), bearingDegrees: 0)
            session.locationService.accept(zoomFix(point, speed: 12, after: Double(i)))
        }
        XCTAssertNotNil(session.motionHeading)

        let detour = MapSession.coordinate(hangzhou, movedMeters: 80, bearingDegrees: 90)
        let latest = MapSession.coordinate(detour, movedMeters: 30, bearingDegrees: 0)
        let uTurn = headingRoute("uturn", from: latest, bearing: 180, meters: 900, seconds: 240)
        let forward = headingRoute("forward", from: latest, bearing: 0, meters: 960, seconds: 250)
        provider.routeHandler = { _ in [uTurn, forward] }
        for i in 0...2 {
            let point = MapSession.coordinate(detour, movedMeters: Double(i * 15), bearingDegrees: 0)
            session.locationService.accept(zoomFix(point, speed: 15, after: Double(i + 6)))
        }
        try await waitFor { !session.isRerouting && session.selectedRoute?.id == "forward" }
        XCTAssertEqual(session.selectedRouteIndex, 1)
        XCTAssertEqual(session.selectedRoute?.id, "forward")
    }

    func testFailedRerouteKeepsGuidanceAndDoesNotLoop() async throws {
        let provider = MockMapProvider()
        let session = makeSession(provider: provider)
        session.startDirections(to: .fromCoordinate(destination))
        try await waitFor { !session.isPlanningRoute }
        session.startNavigation()
        defer { session.endNavigation() }
        let initial = session.selectedRoute
        provider.routeError = URLError(.notConnectedToInternet)
        for i in 1...9 {
            let point = MapSession.coordinate(hangzhou, movedMeters: 75 + Double(i * 12), bearingDegrees: 90)
            session.locationService.accept(zoomFix(point, speed: 12, after: Double(i)))
            if i == 3 { try await waitFor { !session.isRerouting } }
        }
        XCTAssertEqual(provider.routeModes.count, 2)
        XCTAssertEqual(session.selectedRoute, initial)
        XCTAssertEqual(session.panel, .navigation)
        XCTAssertTrue(session.rerouteUnavailable)
        XCTAssertNotNil(session.rerouteStatus)
        session.locationService.accept(zoomFix(hangzhou, speed: 10, after: 10))
        XCTAssertNil(session.rerouteStatus)
    }

    func testDrivingETAUpdatesOnlyPreferredMatchingRoute() async throws {
        let provider = MockMapProvider()
        var preferred = road("preferred", from: hangzhou)
        preferred.isPreferredAppleRoute = true
        let alternate = road("alternative", from: hangzhou, seconds: 410)
        provider.routeHandler = { _ in [preferred, alternate] }
        provider.eta = DrivingETA(distance: preferred.distanceMeters + 1, duration: 350)
        let session = makeSession(provider: provider)
        session.startDirections(to: .fromCoordinate(destination))
        try await waitFor { session.selectedRoute?.durationSeconds == 350 }
        session.startNavigation()
        defer { session.endNavigation() }
        XCTAssertEqual(session.navigationProgress?.remainingDurationSeconds ?? 0, 350, accuracy: 1)
        session.toggleNavigationOverview()
        session.chooseNavigationRoute(1)
        XCTAssertEqual(session.navigationProgress?.remainingDurationSeconds ?? 0, 410, accuracy: 1)
        XCTAssertEqual(provider.etaRequests, 1)
        XCTAssertFalse(DrivingETA(distance: 700, duration: 80).matches(900))
        XCTAssertFalse(DrivingETA(distance: 900, duration: .nan).matches(900))
        session.visualStyle = .transit
        XCTAssertTrue(session.showsRoadTraffic)
        session.visualStyle = .standard
        XCTAssertTrue(session.showsRoadTraffic)
        session.visualStyle = .satellite
        XCTAssertTrue(session.showsRoadTraffic)
    }

    private func assertHeadingUpPuckIsBelowVisibleCenter(_ session: MapSession) throws {
        let camera = try XCTUnwrap(session.cameraPosition.camera)
        let user = try XCTUnwrap(session.locationService.coordinate)
        let userOnMap = CoordinateTransform.wgs84ToGcj02(user)
        let heading = camera.heading
        let ahead = MapSession.coordinate(userOnMap, movedMeters: 40, bearingDegrees: heading)
        XCTAssertLessThan(
            GeoPoint(camera.centerCoordinate).distance(to: GeoPoint(ahead)),
            GeoPoint(camera.centerCoordinate).distance(to: GeoPoint(userOnMap))
        )
        let targetY = NavigationCameraFraming.targetScreenY(
            orientation: .compass,
            mapHeight: session.mapSize.height,
            topInset: session.mapTopInset,
            bottomInset: session.mapBottomInset
        )
        XCTAssertGreaterThan(targetY, session.mapSize.height / 2)
    }

    private func assertNorthUpPuckIsNearVisibleCenter(_ session: MapSession) throws {
        let camera = try XCTUnwrap(session.cameraPosition.camera)
        XCTAssertEqual(camera.heading, 0, accuracy: 0.1)
        let bounds = NavigationCameraFraming.visibleBounds(
            mapHeight: session.mapSize.height,
            topInset: session.mapTopInset,
            bottomInset: session.mapBottomInset
        )
        let targetY = NavigationCameraFraming.targetScreenY(
            orientation: .northUp,
            mapHeight: session.mapSize.height,
            topInset: session.mapTopInset,
            bottomInset: session.mapBottomInset
        )
        XCTAssertEqual(targetY, bounds.top + bounds.height / 2, accuracy: 1)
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

    private func makeSession(provider: MockMapProvider, settings: SettingsStore? = nil) -> MapSession {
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
            settings: settings ?? SettingsStore(defaults: defaults, keychainAccount: nil),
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
