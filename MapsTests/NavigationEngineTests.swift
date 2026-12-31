import CoreLocation
import XCTest
@testable import Maps

final class NavigationEngineTests: XCTestCase {
    private let hangzhouWGS = CLLocationCoordinate2D(latitude: 30.3195, longitude: 120.1410)

    func testDetectorRequiresIndependentAccurateMovingFixesAndHonorsCooldown() {
        var detector = OffRouteDetector()
        var progress = NavigationProgress(stepIndex: 0, distanceToManeuverMeters: 1_000,
                                          remainingDistanceMeters: 3_000, remainingDurationSeconds: 150,
                                          hasArrived: false, isOffRoute: true, distanceOffRouteMeters: 60)
        func feed(_ second: Int, accuracy: Double = 5, moving: Bool = true) -> Bool {
            let coordinate = MapSession.coordinate(hangzhouWGS, movedMeters: moving ? Double(second * 10) : 0,
                                                  bearingDegrees: 0)
            let fix = CLLocation(coordinate: coordinate, altitude: 0, horizontalAccuracy: accuracy,
                                 verticalAccuracy: 5, timestamp: Date(timeIntervalSince1970: Double(second)))
            return detector.shouldReplan(fix: fix, progress: progress)
        }
        for i in 0...3 { XCTAssertFalse(feed(i, moving: false)) }
        for i in 4...7 { XCTAssertFalse(feed(i, accuracy: 32)) }
        XCTAssertFalse(feed(8))
        XCTAssertFalse(feed(8))
        XCTAssertFalse(feed(9))
        XCTAssertFalse(feed(16))
        XCTAssertFalse(feed(17))
        XCTAssertTrue(feed(18))
        for i in 19...42 { XCTAssertFalse(feed(i)) }
        XCTAssertFalse(feed(43))
        XCTAssertFalse(feed(44))
        XCTAssertTrue(feed(45))
        progress.hasArrived = true
        for i in 80...83 { XCTAssertFalse(feed(i)) }
    }

    func testKnownDatumCannotSnapDetourBackOntoParallelRoute() {
        var route = sampleRoute(usingGCJ: false)
        route.usesGCJGeometry = false
        let shifted = CoordinateTransform.wgs84ToGcj02(route.coordinates[0].coordinate)
        let progress = NavigationEngine(route: route).progress(from: shifted, previousStepIndex: 0)
        XCTAssertGreaterThan(progress.distanceOffRouteMeters ?? 0, 200)
        XCTAssertTrue(progress.isOffRoute)
    }

    func testStepsAdvanceAndRemainingValuesFallAsUserMoves() {
        let route = sampleRoute(usingGCJ: false)
        let start = NavigationEngine.progress(along: route, from: route.coordinates[0].coordinate, previousStepIndex: 0)
        XCTAssertEqual(start.stepIndex, 1, "A zero-length start step should yield to the first real maneuver")
        XCTAssertGreaterThan(start.distanceToManeuverMeters, 50)
        XCTAssertEqual(start.remainingDistanceMeters, route.distanceMeters, accuracy: 40)
        XCTAssertFalse(start.hasArrived)

        let mid = NavigationEngine.progress(
            along: route,
            from: route.coordinates[1].coordinate,
            previousStepIndex: start.stepIndex
        )
        XCTAssertGreaterThanOrEqual(mid.stepIndex, 1)
        XCTAssertLessThan(mid.remainingDistanceMeters, start.remainingDistanceMeters)
        XCTAssertLessThan(mid.remainingDurationSeconds, start.remainingDurationSeconds)
        XCTAssertLessThan(mid.distanceToManeuverMeters, start.distanceToManeuverMeters)

        let nearTurn = NavigationEngine.progress(
            along: route,
            from: route.coordinates[2].coordinate,
            previousStepIndex: mid.stepIndex
        )
        XCTAssertGreaterThanOrEqual(nearTurn.stepIndex, 2)
        XCTAssertLessThan(nearTurn.remainingDistanceMeters, mid.remainingDistanceMeters)
    }

    func testWalkingZoomWaitsUntilWePassTheAnnouncedTurn() {
        var route = sampleRoute(usingGCJ: false)
        route.mode = .walking
        let engine = NavigationEngine(route: route)
        var zoom = NavigationAutoZoom()
        var scale = 600.0
        var index = 0
        func move(_ latitude: Double, _ longitude: Double, at time: Double) {
            let fix = CLLocation(coordinate: .init(latitude: latitude, longitude: longitude), altitude: 0,
                                 horizontalAccuracy: 5, verticalAccuracy: 6, course: 0, speed: 1.4,
                                 timestamp: Date(timeIntervalSince1970: time))
            let progress = engine.progress(from: fix.coordinate, previousStepIndex: index)
            index = progress.stepIndex
            scale = zoom.target(mode: .walking, fix: fix, progress: progress, current: scale) ?? scale
        }
        move(30.3232, 120.1410, at: 0)
        XCTAssertEqual(index, 1)
        move(30.3233, 120.1410, at: 8)
        XCTAssertEqual(index, 2, "The banner still advances before the turn")
        let approachScale = scale
        XCTAssertEqual(approachScale, 266, accuracy: 1)
        move(30.3234, 120.1410, at: 16)
        // 266 to 250 m is inside the 8% deadband. Keep the close scale.
        XCTAssertEqual(scale, approachScale, "The junction is still 11 metres ahead")
        move(30.3235, 120.14101, at: 24)
        move(30.3235, 120.14103, at: 26)
        XCTAssertEqual(scale, approachScale)
        move(30.3235, 120.14106, at: 28)
        XCTAssertGreaterThan(scale, 500)
    }

    func testArrivalIsDetectedAtDestination() {
        let route = sampleRoute(usingGCJ: false)
        let arrived = NavigationEngine.progress(
            along: route,
            from: route.coordinates.last!.coordinate,
            previousStepIndex: 0
        )
        XCTAssertTrue(arrived.hasArrived)
        XCTAssertEqual(arrived.remainingDistanceMeters, 0)
        XCTAssertEqual(arrived.remainingDurationSeconds, 0)
        XCTAssertEqual(arrived.distanceToManeuverMeters, 0)
        XCTAssertEqual(arrived.stepIndex, route.steps.count - 1)
    }

    func testChinaWGSFixMatchesGCJRouteInsteadOfFreezingOnStart() {
        let route = sampleRoute(usingGCJ: true)
        let rawStart = hangzhouWGS
        let rawOffset = GeoPoint(rawStart).distance(to: route.coordinates[0])
        XCTAssertGreaterThan(rawOffset, 400, "Hangzhou WGS-84 / GCJ-02 shift should exceed the old 45 m matcher")

        let start = NavigationEngine.progress(along: route, from: rawStart, previousStepIndex: 0)
        XCTAssertFalse(start.hasArrived)
        XCTAssertGreaterThan(start.remainingDistanceMeters, 200)

        let laterWGS = CoordinateTransform.gcj02ToWgs84(route.coordinates[2].coordinate)
        let moved = NavigationEngine.progress(along: route, from: laterWGS, previousStepIndex: start.stepIndex)
        XCTAssertGreaterThan(moved.stepIndex, start.stepIndex)
        XCTAssertLessThan(moved.remainingDistanceMeters, start.remainingDistanceMeters)
        XCTAssertLessThan(moved.distanceToManeuverMeters, start.distanceToManeuverMeters + 1)
    }

    func testAMapStyleWGSRouteStillMatchesWGSFixes() {
        let route = sampleRoute(usingGCJ: false)
        let moved = NavigationEngine.progress(
            along: route,
            from: route.coordinates[2].coordinate,
            previousStepIndex: 0
        )
        XCTAssertGreaterThanOrEqual(moved.stepIndex, 2)
        XCTAssertFalse(moved.hasArrived)
    }

    func testPreparedRouteUsesSegmentGeometryAndDoesNotRegressAfterGPSJitter() {
        var route = sampleRoute(usingGCJ: false)
        let points = route.coordinates
        route.segments = [RouteSegment(id: "segment", kind: .driving, coordinates: points, lineName: nil)]
        route.coordinates = []
        let engine = NavigationEngine(route: route)
        let turn = engine.progress(from: points[2].coordinate, previousStepIndex: 0)
        let earlier = engine.progress(from: points[1].coordinate, previousStepIndex: turn.stepIndex)
        XCTAssertEqual(turn.stepIndex, 2)
        XCTAssertEqual(earlier.stepIndex, turn.stepIndex)
        XCTAssertTrue(engine.progress(from: points[4].coordinate, previousStepIndex: turn.stepIndex).hasArrived)
    }

    func testManeuverBetweenVerticesFallsBackToProjection() {
        var route = sampleRoute(usingGCJ: false)
        let start = route.coordinates[0]
        route.steps[1].point = GeoPoint(latitude: start.latitude + 0.001, longitude: start.longitude)
        let engine = NavigationEngine(route: route)
        let progress = engine.progress(from: start.coordinate, previousStepIndex: 0)
        XCTAssertEqual(progress.distanceToManeuverMeters, 111, accuracy: 2)
        XCTAssertEqual(progress.stepIndex, 1)
    }

    func testDuplicateVerticesAndMissingGeometryCannotCauseFalseArrival() {
        var route = sampleRoute(usingGCJ: false)
        let first = route.coordinates[0]
        route.coordinates = [first, first]
        let engine = NavigationEngine(route: route)
        let progress = engine.progress(from: first.coordinate, previousStepIndex: 0)
        XCTAssertFalse(progress.hasArrived)
        XCTAssertGreaterThan(progress.remainingDistanceMeters, 100)
        route.steps = []
        route.coordinates = []
        let missing = NavigationEngine(route: route).progress(from: first.coordinate, previousStepIndex: 100)
        XCTAssertEqual(missing.stepIndex, 0)
        XCTAssertFalse(missing.hasArrived)
        XCTAssertEqual(missing.remainingDistanceMeters, route.distanceMeters)
    }

    func testDistantProjectionOntoDestinationDoesNotFinishOrSkipTurns() {
        for useGCJ in [false, true] {
            let route = sampleRoute(usingGCJ: useGCJ)
            let engine = NavigationEngine(route: route)
            let beyondEnd = CLLocationCoordinate2D(latitude: 30.3235, longitude: 120.1600)
            let lost = engine.progress(from: beyondEnd, previousStepIndex: 1)
            XCTAssertFalse(lost.hasArrived)
            XCTAssertEqual(lost.stepIndex, 1)
            XCTAssertGreaterThan(lost.remainingDistanceMeters, 500)
            XCTAssertGreaterThan(lost.distanceToManeuverMeters, 0)
            XCTAssertGreaterThan(lost.remainingDurationSeconds, 0)
            let recovered = engine.progress(
                from: .init(latitude: 30.3235, longitude: 120.1410), previousStepIndex: lost.stepIndex
            )
            XCTAssertEqual(recovered.stepIndex, 2)
            XCTAssertFalse(recovered.hasArrived)
            let end = CLLocationCoordinate2D(latitude: 30.3235, longitude: 120.1470)
            XCTAssertTrue(engine.progress(from: end, previousStepIndex: recovered.stepIndex).hasArrived)
        }
    }

    func testArrivalRequiresProximityEvenForShortRoutesAndLateralOffsets() {
        var route = sampleRoute(usingGCJ: false)
        let destination = route.coordinates.last!
        let engine = NavigationEngine(route: route)
        let besideEnd = GeoPoint(latitude: destination.latitude + 0.0005, longitude: destination.longitude)
        let near = engine.progress(from: besideEnd.coordinate, previousStepIndex: 3)
        XCTAssertFalse(near.hasArrived)
        XCTAssertGreaterThan(near.remainingDistanceMeters, NavigationEngine.arrivalDistanceMeters)
        XCTAssertGreaterThan(near.distanceToManeuverMeters, 0)
        route.coordinates = [GeoPoint(latitude: destination.latitude - 0.0001, longitude: destination.longitude), destination]
        route.steps = []
        let short = NavigationEngine(route: route)
        let far = short.progress(from: hangzhouWGS, previousStepIndex: 0)
        XCTAssertFalse(far.hasArrived)
        XCTAssertGreaterThan(far.remainingDistanceMeters, 100)
        XCTAssertTrue(short.progress(from: route.coordinates[0].coordinate, previousStepIndex: 0).hasArrived)
    }

    func testLongRouteProjectsAcrossBlockEdgesAndKeepsFirstVisitOnLoops() {
        var route = sampleRoute(usingGCJ: false)
        let points = (0...192).map { index in
            GeoPoint(latitude: 37.32, longitude: -122.1 + Double(index) * 0.0001)
        }
        route.coordinates = points + points.dropLast().reversed()
        route.steps = []
        let engine = NavigationEngine(route: route)
        let segment = points[0].distance(to: points[1])
        for index in [0, 63, 64, 65, 127, 128, 191] {
            let halfway = CLLocationCoordinate2D(
                latitude: points[index].latitude + 0.00002,
                longitude: points[index].longitude + 0.00005
            )
            let result = engine.progress(from: halfway, previousStepIndex: 0)
            XCTAssertEqual(result.remainingDistanceMeters, (384 - Double(index) - 0.5) * segment, accuracy: 0.02)
            XCTAssertFalse(result.hasArrived)
        }
    }

    func testEquatorialBlockFilterKeepsASegmentInsideTheTrueLatitudeCutoff() {
        var route = sampleRoute(usingGCJ: false)
        let points = (0...130).map { index in
            GeoPoint(latitude: 0, longitude: Double(index) * 0.00018)
        }
        route.coordinates = points
        route.steps = []
        let engine = NavigationEngine(route: route)
        // Block size is 64, so index 64 starts the second block. Stay just
        // inside a 50 m cutoff using the equatorial metres-per-degree minimum.
        let anchor = points[64]
        let offsetMeters = 49.9
        let user = CLLocationCoordinate2D(
            latitude: offsetMeters / 110_574.0,
            longitude: anchor.longitude
        )
        let result = engine.progress(from: user, previousStepIndex: 0)
        XCTAssertEqual(result.distanceOffRouteMeters ?? -1, offsetMeters, accuracy: 1.5)
        XCTAssertTrue((63...65).contains(result.segmentIndex))
        XCTAssertFalse(result.hasArrived)
        XCTAssertGreaterThan(result.remainingDistanceMeters, 100)
    }

    func testSelectedRouteStrokeStaysOpaqueWithUnchangedWidth() {
        XCTAssertEqual(RouteOverlayStyle.selectedLineWidth, 7)
        XCTAssertEqual(RouteOverlayStyle.selectedOpacity, 1)
        XCTAssertEqual(RouteOverlayStyle.selectedRed, 0.00)
        XCTAssertEqual(RouteOverlayStyle.selectedGreen, 0.48)
        XCTAssertEqual(RouteOverlayStyle.selectedBlue, 1.00)
        XCTAssertEqual(RouteOverlayStyle.alternateLineWidth, 5)
        XCTAssertEqual(RouteOverlayStyle.walkingLineWidth, 4)
    }

    private func sampleRoute(usingGCJ: Bool) -> PlannedRoute {
        let wgsPoints = [
            hangzhouWGS,
            CLLocationCoordinate2D(latitude: 30.3215, longitude: 120.1410),
            CLLocationCoordinate2D(latitude: 30.3235, longitude: 120.1410),
            CLLocationCoordinate2D(latitude: 30.3235, longitude: 120.1440),
            CLLocationCoordinate2D(latitude: 30.3235, longitude: 120.1470)
        ]
        let coordinates = wgsPoints.map { point -> GeoPoint in
            usingGCJ ? GeoPoint(CoordinateTransform.wgs84ToGcj02(point)) : GeoPoint(point)
        }
        let distances = zip(coordinates, coordinates.dropFirst()).map { $0.distance(to: $1) }
        let total = distances.reduce(0, +)
        return PlannedRoute(
            id: usingGCJ ? "gcj-route" : "wgs-route",
            name: "导航测试",
            distanceMeters: total,
            durationSeconds: 420,
            coordinates: coordinates,
            steps: [
                RouteStep(id: "start", instruction: "Start on Shixiang Road Side Road", distanceMeters: 0, point: coordinates[0], symbolName: "arrow.up"),
                RouteStep(id: "north", instruction: "沿道路继续直行", distanceMeters: distances[0] + distances[1], point: coordinates[2], symbolName: "arrow.up"),
                RouteStep(id: "right", instruction: "右转", distanceMeters: distances[2], point: coordinates[3], symbolName: "arrow.turn.up.right"),
                RouteStep(id: "arrive", instruction: "到达目的地", distanceMeters: distances[3], point: coordinates[4], symbolName: "flag.checkered")
            ],
            mode: .driving
        )
    }
}
