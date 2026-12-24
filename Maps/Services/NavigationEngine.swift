import CoreLocation
import Foundation

struct NavigationProgress: Equatable {
    var stepIndex: Int
    var distanceToManeuverMeters: Double
    var remainingDistanceMeters: Double
    var remainingDurationSeconds: Double
    var hasArrived: Bool
}

/// Matches a live location fix to a planned route and produces turn-by-turn progress.
///
/// Core Location reports WGS-84. In mainland China, MapKit route geometry is GCJ-02,
/// while AMap routes in this app are stored as WGS-84. The matcher aligns the fix to
/// the route before measuring progress so a ~500 m datum shift cannot freeze guidance.
enum NavigationEngine {
    static let arrivalDistanceMeters: CLLocationDistance = 35
    static let maneuverAdvanceMeters: CLLocationDistance = 28
    static let datumSwitchRawOffRouteMeters: CLLocationDistance = 120
    static let datumSwitchAlignedOnRouteMeters: CLLocationDistance = 90

    static func progress(
        along route: PlannedRoute,
        from user: CLLocationCoordinate2D,
        previousStepIndex: Int
    ) -> NavigationProgress {
        let geometry = routeGeometry(route)
        guard geometry.count >= 2, CLLocationCoordinate2DIsValid(user) else {
            return fallbackProgress(route: route, user: user, previousStepIndex: previousStepIndex)
        }

        let aligned = alignedUserCoordinate(user, route: geometry)
        let snap = snap(aligned, onto: geometry)
        let ends = stepEndDistances(route: route, geometry: geometry, routeLength: snap.routeLength)
        let lastIndex = max(route.steps.count - 1, 0)
        var stepIndex = currentStepIndex(along: snap.distanceAlong, ends: ends, lastIndex: lastIndex)
        if route.steps.indices.contains(previousStepIndex) {
            stepIndex = max(stepIndex, previousStepIndex)
        }
        stepIndex = min(max(stepIndex, 0), lastIndex)

        let remaining = max(0, snap.routeLength - snap.distanceAlong)
        let destination = geometry.last?.coordinate ?? aligned
        let distanceToDestination = GeoPoint(aligned).distance(to: GeoPoint(destination))
        let arrived = remaining <= arrivalDistanceMeters
            || (distanceToDestination <= arrivalDistanceMeters && snap.distanceAlong >= snap.routeLength * 0.8)

        let maneuverEnd = ends.indices.contains(stepIndex) ? ends[stepIndex] : snap.routeLength
        let distanceToManeuver = arrived ? 0 : max(0, maneuverEnd - snap.distanceAlong)
        let remainingDistance = arrived ? 0 : remaining
        let remainingDuration = arrived ? 0 : remainingDurationSeconds(
            route: route,
            remainingDistance: remainingDistance,
            routeLength: snap.routeLength
        )

        return NavigationProgress(
            stepIndex: arrived ? lastIndex : stepIndex,
            distanceToManeuverMeters: distanceToManeuver,
            remainingDistanceMeters: remainingDistance,
            remainingDurationSeconds: remainingDuration,
            hasArrived: arrived
        )
    }

    static func alignedUserCoordinate(
        _ user: CLLocationCoordinate2D,
        route: [GeoPoint]
    ) -> CLLocationCoordinate2D {
        guard CLLocationCoordinate2DIsValid(user), route.count >= 2 else { return user }
        let inChina = CoordinateTransform.isInChina(user)
            || route.contains { CoordinateTransform.isInChina($0.coordinate) }
        guard inChina else { return user }

        let rawOff = snap(user, onto: route).distanceOff
        let candidates = uniqueCoordinates([
            user,
            CoordinateTransform.wgs84ToGcj02(user),
            CoordinateTransform.gcj02ToWgs84(user)
        ])
        var best = user
        var bestOff = rawOff
        for candidate in candidates {
            let off = snap(candidate, onto: route).distanceOff
            if off + 1 < bestOff {
                best = candidate
                bestOff = off
            }
        }
        if rawOff > datumSwitchRawOffRouteMeters,
           bestOff < datumSwitchAlignedOnRouteMeters,
           bestOff + 100 < rawOff {
            return best
        }
        return user
    }

    static func routeGeometry(_ route: PlannedRoute) -> [GeoPoint] {
        if route.coordinates.count >= 2 { return route.coordinates }
        let segmentPoints = route.segments.flatMap(\.coordinates)
        if segmentPoints.count >= 2 { return segmentPoints }
        return route.steps.compactMap(\.point)
    }

    private static func fallbackProgress(
        route: PlannedRoute,
        user: CLLocationCoordinate2D,
        previousStepIndex: Int
    ) -> NavigationProgress {
        let lastIndex = max(route.steps.count - 1, 0)
        var stepIndex = min(max(previousStepIndex, 0), lastIndex)
        if let destination = route.steps.last?.point ?? route.coordinates.last,
           CLLocationCoordinate2DIsValid(user) {
            let aligned = alignedUserCoordinate(user, route: [GeoPoint(user), destination])
            let remaining = GeoPoint(aligned).distance(to: destination)
            let arrived = remaining <= arrivalDistanceMeters
            if arrived { stepIndex = lastIndex }
            return NavigationProgress(
                stepIndex: stepIndex,
                distanceToManeuverMeters: arrived ? 0 : remaining,
                remainingDistanceMeters: arrived ? 0 : remaining,
                remainingDurationSeconds: arrived ? 0 : remainingDurationSeconds(
                    route: route,
                    remainingDistance: remaining,
                    routeLength: max(route.distanceMeters, remaining)
                ),
                hasArrived: arrived
            )
        }
        return NavigationProgress(
            stepIndex: stepIndex,
            distanceToManeuverMeters: route.steps.indices.contains(stepIndex) ? route.steps[stepIndex].distanceMeters : route.distanceMeters,
            remainingDistanceMeters: route.distanceMeters,
            remainingDurationSeconds: route.durationSeconds,
            hasArrived: false
        )
    }

    private static func currentStepIndex(along distanceAlong: Double, ends: [Double], lastIndex: Int) -> Int {
        guard !ends.isEmpty else { return 0 }
        var index = 0
        while index < lastIndex, index < ends.count {
            let end = ends[index]
            let stepLength = index == 0 ? end : end - ends[index - 1]
            let advanceWindow = stepLength <= 8 ? 0 : maneuverAdvanceMeters
            if distanceAlong + advanceWindow >= end {
                index += 1
            } else {
                break
            }
        }
        return min(index, lastIndex)
    }

    private static func stepEndDistances(
        route: PlannedRoute,
        geometry: [GeoPoint],
        routeLength: Double
    ) -> [Double] {
        guard !route.steps.isEmpty else { return [routeLength] }
        var ends: [Double] = []
        var consumed = 0.0
        for (index, step) in route.steps.enumerated() {
            consumed += max(step.distanceMeters, 0)
            var end = min(consumed, routeLength)
            if let point = step.point {
                let snapped = snap(point.coordinate, onto: geometry)
                if snapped.distanceOff < 80 {
                    end = snapped.distanceAlong
                }
            }
            if index == route.steps.count - 1 {
                end = routeLength
            }
            if let previous = ends.last {
                end = max(end, previous)
            }
            ends.append(min(max(end, 0), routeLength))
        }
        return ends
    }

    private static func remainingDurationSeconds(
        route: PlannedRoute,
        remainingDistance: Double,
        routeLength: Double
    ) -> Double {
        let total = max(route.distanceMeters, routeLength, 1)
        if route.durationSeconds > 0 {
            return max(0, route.durationSeconds * min(1, remainingDistance / total))
        }
        let speed = route.mode == .walking ? 1.4 : 8.0
        return remainingDistance / speed
    }

    private struct RouteSnap {
        var distanceAlong: Double
        var distanceOff: Double
        var routeLength: Double
    }

    private static func snap(_ coordinate: CLLocationCoordinate2D, onto points: [GeoPoint]) -> RouteSnap {
        guard points.count >= 2 else {
            let off = points.first.map { GeoPoint(coordinate).distance(to: $0) } ?? .greatestFiniteMagnitude
            return RouteSnap(distanceAlong: 0, distanceOff: off, routeLength: 0)
        }

        var bestOff = CLLocationDistance.greatestFiniteMagnitude
        var bestAlong = 0.0
        var traveled = 0.0
        for index in 0..<(points.count - 1) {
            let start = points[index]
            let end = points[index + 1]
            let segment = start.distance(to: end)
            let projection = project(coordinate, onto: start, end)
            if projection.distance < bestOff {
                bestOff = projection.distance
                bestAlong = traveled + segment * projection.t
            }
            traveled += segment
        }
        return RouteSnap(distanceAlong: bestAlong, distanceOff: bestOff, routeLength: traveled)
    }

    private static func project(
        _ point: CLLocationCoordinate2D,
        onto start: GeoPoint,
        _ end: GeoPoint
    ) -> (t: Double, distance: Double) {
        let latitude = (start.latitude + end.latitude + point.latitude) / 3
        let metersPerLat = 111_132.92
        let metersPerLon = 111_412.84 * cos(latitude * .pi / 180) - 93.5 * cos(3 * latitude * .pi / 180)
        let bx = (end.longitude - start.longitude) * metersPerLon
        let by = (end.latitude - start.latitude) * metersPerLat
        let px = (point.longitude - start.longitude) * metersPerLon
        let py = (point.latitude - start.latitude) * metersPerLat
        let denom = bx * bx + by * by
        let t = denom > 0 ? min(1, max(0, (px * bx + py * by) / denom)) : 0
        let dx = px - t * bx
        let dy = py - t * by
        return (t, hypot(dx, dy))
    }

    private static func uniqueCoordinates(_ coordinates: [CLLocationCoordinate2D]) -> [CLLocationCoordinate2D] {
        var unique: [CLLocationCoordinate2D] = []
        for coordinate in coordinates where CLLocationCoordinate2DIsValid(coordinate) {
            if !unique.contains(where: {
                abs($0.latitude - coordinate.latitude) < 0.0000001
                    && abs($0.longitude - coordinate.longitude) < 0.0000001
            }) {
                unique.append(coordinate)
            }
        }
        return unique
    }
}
