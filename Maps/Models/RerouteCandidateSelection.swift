import CoreLocation
import Foundation

/// Chooses a reroute when the provider's first result would immediately reverse
/// the car. The rule stays conservative: a missing heading, a first route that
/// already continues forward, or a much slower alternative all keep index 0.
enum RerouteCandidateSelection {
    static let uTurnHeadingDelta: CLLocationDirection = 120
    static let forwardHeadingDelta: CLLocationDirection = 60
    static let maximumDurationRatio = 1.25
    static let maximumExtraDuration: TimeInterval = 180
    static let maximumDistanceRatio = 1.25
    static let maximumExtraDistance: CLLocationDistance = 800
    static let lookAheadMeters: CLLocationDistance = 25

    static func index(in routes: [PlannedRoute], heading: CLLocationDirection?) -> Int {
        guard routes.count > 1, let heading, heading.isFinite, heading >= 0, heading < 360 else { return 0 }
        guard let firstBearing = initialBearing(of: routes[0]) else { return 0 }
        let firstDelta = headingDelta(heading, firstBearing)
        guard firstDelta >= uTurnHeadingDelta else { return 0 }

        let baseline = routes[0]
        var bestIndex = 0
        var bestDelta = firstDelta
        for index in routes.indices.dropFirst() {
            guard let bearing = initialBearing(of: routes[index]) else { continue }
            let delta = headingDelta(heading, bearing)
            guard delta <= forwardHeadingDelta, !isUnreasonablePenalty(routes[index], comparedTo: baseline) else {
                continue
            }
            if delta + 5 < bestDelta
                || (abs(delta - bestDelta) <= 5 && routes[index].durationSeconds < routes[bestIndex].durationSeconds)
                || (abs(delta - bestDelta) <= 5
                    && routes[index].durationSeconds == routes[bestIndex].durationSeconds
                    && index < bestIndex) {
                bestIndex = index
                bestDelta = delta
            }
        }
        return bestIndex
    }

    static func initialBearing(of route: PlannedRoute) -> CLLocationDirection? {
        let points = NavigationEngine.routeGeometry(route)
        guard let start = points.first else { return nil }
        var traveled = 0.0
        var previous = start
        for point in points.dropFirst() {
            traveled += previous.distance(to: point)
            previous = point
            if traveled >= lookAheadMeters {
                return bearing(from: start, to: point)
            }
        }
        guard let end = points.last, start.distance(to: end) >= 8 else { return nil }
        return bearing(from: start, to: end)
    }

    /// Duration and distance are independent. A missing or zero value on one
    /// metric must not skip the other, and a non-finite candidate is never chosen.
    static func isUnreasonablePenalty(_ candidate: PlannedRoute, comparedTo baseline: PlannedRoute) -> Bool {
        if !candidate.durationSeconds.isFinite || !candidate.distanceMeters.isFinite { return true }
        if candidate.durationSeconds < 0 || candidate.distanceMeters < 0 { return true }
        if baseline.durationSeconds.isFinite, baseline.durationSeconds > 0, candidate.durationSeconds > 0 {
            if candidate.durationSeconds > baseline.durationSeconds * maximumDurationRatio { return true }
            if candidate.durationSeconds > baseline.durationSeconds + maximumExtraDuration { return true }
        }
        if baseline.distanceMeters.isFinite, baseline.distanceMeters > 0, candidate.distanceMeters > 0 {
            if candidate.distanceMeters > baseline.distanceMeters * maximumDistanceRatio { return true }
            if candidate.distanceMeters > baseline.distanceMeters + maximumExtraDistance { return true }
        }
        return false
    }

    private static func headingDelta(_ start: CLLocationDirection, _ end: CLLocationDirection) -> CLLocationDirection {
        let delta = abs(start - end).truncatingRemainder(dividingBy: 360)
        return min(delta, 360 - delta)
    }

    private static func bearing(from start: GeoPoint, to end: GeoPoint) -> CLLocationDirection {
        let lat1 = start.latitude * .pi / 180
        let lat2 = end.latitude * .pi / 180
        let deltaLon = (end.longitude - start.longitude) * .pi / 180
        let y = sin(deltaLon) * cos(lat2)
        let x = cos(lat1) * sin(lat2) - sin(lat1) * cos(lat2) * cos(deltaLon)
        let degrees = atan2(y, x) * 180 / .pi
        return (degrees + 360).truncatingRemainder(dividingBy: 360)
    }
}
