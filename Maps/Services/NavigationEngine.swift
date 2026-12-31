import CoreLocation
import Foundation

struct NavigationProgress: Equatable {
    var stepIndex: Int
    var distanceToManeuverMeters: Double
    var remainingDistanceMeters: Double
    var remainingDurationSeconds: Double
    var hasArrived: Bool
    var isOffRoute: Bool = false
    /// The matcher can advance before the user physically passes the junction.
    var distanceToAnnouncedTurnMeters: Double? = nil
    var distanceOffRouteMeters: Double? = nil
    var segmentIndex: Int = 0
    var segmentFraction: Double = 0

    var nextTurnMeters: Double { distanceToAnnouncedTurnMeters ?? distanceToManeuverMeters }
}

/// Matches a live location fix to a planned route and produces turn-by-turn progress.
///
/// Core Location reports WGS-84. In mainland China, MapKit route geometry is GCJ-02,
/// while AMap routes in this app are stored as WGS-84. The matcher aligns the fix to
/// the route before measuring progress so a ~500 m datum shift cannot freeze guidance.
struct NavigationEngine {
    static let arrivalDistanceMeters: CLLocationDistance = 35
    static let maneuverAdvanceMeters: CLLocationDistance = 28
    static let datumSwitchRawOffRouteMeters: CLLocationDistance = 120
    static let datumSwitchAlignedOnRouteMeters: CLLocationDistance = 90

    private let route: PlannedRoute
    private let geometry: [GeoPoint]
    private let segmentLengths: [Double]
    private let blocks: [SegmentBlock]
    private let ends: [Double]

    init(route: PlannedRoute) {
        self.route = route
        let points = Self.routeGeometry(route)
        geometry = points
        let lengths = zip(points, points.dropFirst()).map { $0.distance(to: $1) }
        segmentLengths = lengths
        let blocks = Self.segmentBlocks(points: points, lengths: lengths)
        self.blocks = blocks
        ends = Self.stepEndDistances(route: route, geometry: points, segmentLengths: lengths, blocks: blocks)
    }

    static func progress(
        along route: PlannedRoute,
        from user: CLLocationCoordinate2D,
        previousStepIndex: Int
    ) -> NavigationProgress {
        NavigationEngine(route: route).progress(from: user, previousStepIndex: previousStepIndex)
    }

    func progress(from user: CLLocationCoordinate2D, previousStepIndex: Int) -> NavigationProgress {
        guard geometry.count >= 2, CLLocationCoordinate2DIsValid(user) else {
            return Self.fallbackProgress(route: route, user: user, previousStepIndex: previousStepIndex)
        }
        let (aligned, snap) = alignedSnap(user)
        guard snap.routeLength > 0 else {
            return Self.fallbackProgress(route: route, user: user, previousStepIndex: previousStepIndex)
        }
        let lastIndex = max(route.steps.count - 1, 0)
        let remaining = max(0, snap.routeLength - snap.distanceAlong)
        let destination = geometry.last?.coordinate ?? aligned
        let distanceToDestination = GeoPoint(aligned).distance(to: GeoPoint(destination))
        // A projection clamps to the last vertex even kilometers beyond the route.
        // Require both physical proximity and progress to avoid early arrival on loops.
        let nearEnd = remaining <= Self.arrivalDistanceMeters
        let arrived = distanceToDestination <= Self.arrivalDistanceMeters
            && (nearEnd || snap.distanceAlong >= snap.routeLength * 0.8)

        let previous = route.steps.indices.contains(previousStepIndex) ? previousStepIndex : 0
        let offRoute = snap.distanceOff > (route.mode == .driving ? OffRouteDetector.minimumDeviation : Self.datumSwitchAlignedOnRouteMeters) || (nearEnd && !arrived)
        // Advancing is monotonic. A bad fix must not permanently skip a turn.
        let stepIndex = offRoute ? previous : max(previous, Self.currentStepIndex(
            along: snap.distanceAlong, ends: ends, lastIndex: lastIndex
        ))
        let maneuverEnd = ends.indices.contains(stepIndex) ? ends[stepIndex] : snap.routeLength
        var announcedTurn: Double?
        if !arrived, !offRoute, ends.indices.contains(stepIndex - 1) {
            let ahead = ends[stepIndex - 1] - snap.distanceAlong
            if ahead > 0, ahead <= Self.maneuverAdvanceMeters { announcedTurn = ahead }
        }
        var distanceToManeuver = arrived ? 0 : max(0, maneuverEnd - snap.distanceAlong)
        var remainingDistance = arrived ? 0 : remaining
        if offRoute {
            // Estimate distance back to the pending maneuver, then include the remaining legs.
            let point = route.steps.indices.contains(stepIndex) ? route.steps[stepIndex].point : nil
            distanceToManeuver = max(distanceToManeuver, point.map { GeoPoint(aligned).distance(to: $0) } ?? snap.distanceOff)
            remainingDistance = max(distanceToDestination, distanceToManeuver + snap.routeLength - maneuverEnd)
        }
        let remainingDuration = arrived ? 0 : Self.remainingDurationSeconds(
            route: route,
            remainingDistance: remainingDistance,
            routeLength: snap.routeLength
        )

        return NavigationProgress(
            stepIndex: arrived ? lastIndex : stepIndex,
            distanceToManeuverMeters: distanceToManeuver,
            remainingDistanceMeters: remainingDistance,
            remainingDurationSeconds: remainingDuration,
            hasArrived: arrived,
            isOffRoute: offRoute,
            distanceToAnnouncedTurnMeters: announcedTurn,
            distanceOffRouteMeters: snap.distanceOff,
            segmentIndex: snap.segmentIndex,
            segmentFraction: snap.fraction
        )
    }

    private func alignedSnap(_ user: CLLocationCoordinate2D) -> (CLLocationCoordinate2D, RouteSnap) {
        // Do not re-interpret a genuine detour as a datum switch when a
        // parallel road happens to sit one China coordinate offset away.
        if let gcj = route.usesGCJGeometry {
            let fix = gcj ? CoordinateTransform.wgs84ToGcj02(user) : user
            return (fix, Self.snap(fix, onto: geometry, segmentLengths: segmentLengths, blocks: blocks))
        }
        let raw = Self.snap(user, onto: geometry, segmentLengths: segmentLengths, blocks: blocks)
        // A datum switch is forbidden near the raw route. Reuse the projection in that common case.
        guard raw.distanceOff > Self.datumSwitchRawOffRouteMeters,
              CoordinateTransform.isInChina(user) else { return (user, raw) }
        var best = (user, raw)
        for candidate in [CoordinateTransform.wgs84ToGcj02(user), CoordinateTransform.gcj02ToWgs84(user)] {
            let projected = Self.snap(candidate, onto: geometry, segmentLengths: segmentLengths, blocks: blocks)
            if projected.distanceOff + 1 < best.1.distanceOff { best = (candidate, projected) }
        }
        guard best.1.distanceOff < Self.datumSwitchAlignedOnRouteMeters,
              best.1.distanceOff + 100 < raw.distanceOff else { return (user, raw) }
        return best
    }

    func remainingGeometry(at progress: NavigationProgress) -> [GeoPoint] {
        let i = progress.segmentIndex
        guard geometry.indices.contains(i + 1), i >= 0 else { return geometry }
        let a = geometry[i], b = geometry[i + 1]
        let start = GeoPoint(
            latitude: a.latitude + (b.latitude - a.latitude) * progress.segmentFraction,
            longitude: a.longitude + (b.longitude - a.longitude) * progress.segmentFraction
        )
        return [start] + geometry[(i + 1)...]
    }

    /// TMC coordinates share the route's datum. Only color sections we can
    /// locate on the remaining line so an overview never redraws the past trip.
    func remainingTraffic(on remaining: [GeoPoint]) -> [TrafficSection] {
        guard !route.trafficSections.isEmpty, remaining.count > 1 else { return [] }
        let vertices = Set(remaining.dropFirst())
        return route.trafficSections.compactMap { section in
            guard let start = section.coordinates.firstIndex(where: vertices.contains) else { return nil }
            var points = Array(section.coordinates[start...])
            if points.first == remaining[1], start > 0 {
                points.insert(remaining[0], at: 0)
            }
            guard points.count >= 2 else { return nil }
            return TrafficSection(id: section.id, status: section.status, coordinates: points)
        }
    }

    static func distance(from point: CLLocationCoordinate2D, to line: [GeoPoint]) -> Double {
        var nearest = Double.infinity
        for index in line.indices.dropLast() {
            nearest = min(nearest, project(point, onto: line[index], line[index + 1]).distance)
        }
        return nearest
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
           CLLocationCoordinate2DIsValid(user), CLLocationCoordinate2DIsValid(destination.coordinate) {
            let remaining = GeoPoint(user).distance(to: destination)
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
        segmentLengths: [Double],
        blocks: [SegmentBlock]
    ) -> [Double] {
        guard !route.steps.isEmpty, let first = geometry.first else { return [] }
        // AMap step endpoints are usually vertices. Preserve the first visit on loops.
        var vertices: [GeoPoint: Double] = [first: 0]
        var routeLength = 0.0
        for (length, point) in zip(segmentLengths, geometry.dropFirst()) {
            routeLength += length
            if vertices[point] == nil { vertices[point] = routeLength }
        }
        var ends: [Double] = []
        var consumed = 0.0
        for (index, step) in route.steps.enumerated() {
            consumed += max(step.distanceMeters, 0)
            var end = min(consumed, routeLength)
            if index == route.steps.count - 1 {
                end = routeLength
            } else if let point = step.point {
                if let exact = vertices[point] {
                    end = exact
                } else {
                    let snapped = snap(point.coordinate, onto: geometry, segmentLengths: segmentLengths, blocks: blocks)
                    if snapped.distanceOff < 80 { end = snapped.distanceAlong }
                }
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
        var segmentIndex = 0
        var fraction = 0.0
    }

    /// Consecutive segments share a bounding box and a starting distance. Skipping
    /// a box never changes the order of projections or the first match on a loop.
    private struct SegmentBlock {
        let indices: Range<Int>
        let startDistance: Double
        var endDistance: Double
        var south: Double
        var north: Double
        var west: Double
        var east: Double
        /// WGS-84 equatorial metres per degree of latitude, a lower bound everywhere.
        static let minimumMetersPerDegreeLatitude = 110_574.0

        func canMatch(_ point: CLLocationCoordinate2D, within meters: Double) -> Bool {
            let dy = max(south - point.latitude, point.latitude - north)
            // Equatorial metres per degree are the Earth-wide minimum. A larger
            // mid-latitude factor can skip a block that is still inside `meters`.
            if dy * Self.minimumMetersPerDegreeLatitude > meters { return false }
            let dx = max(west - point.longitude, point.longitude - east)
            if dx <= 0 { return true }
            // Lower bound for project() at any mean latitude in this block.
            let latitude = max(abs(south), abs(north), abs(point.latitude))
            let scale = max(0, 111_412.84 * cos(latitude * .pi / 180) - 93.5)
            return dx * scale <= meters
        }
    }

    private static func segmentBlocks(points: [GeoPoint], lengths: [Double]) -> [SegmentBlock] {
        let size = 64
        var traveled = 0.0
        var blocks: [SegmentBlock] = []
        for start in stride(from: 0, to: lengths.count, by: size) {
            let first = points[start]
            let indices = start..<min(start + size, lengths.count)
            var block = SegmentBlock(
                indices: indices, startDistance: traveled, endDistance: traveled,
                south: first.latitude, north: first.latitude, west: first.longitude, east: first.longitude
            )
            for index in indices {
                let point = points[index + 1]
                block.south = min(block.south, point.latitude)
                block.north = max(block.north, point.latitude)
                block.west = min(block.west, point.longitude)
                block.east = max(block.east, point.longitude)
                traveled += lengths[index]
            }
            block.endDistance = traveled
            blocks.append(block)
        }
        return blocks
    }

    private static func snap(
        _ coordinate: CLLocationCoordinate2D, onto points: [GeoPoint], segmentLengths: [Double], blocks: [SegmentBlock]
    ) -> RouteSnap {
        guard points.count >= 2 else {
            let off = points.first.map { GeoPoint(coordinate).distance(to: $0) } ?? .greatestFiniteMagnitude
            return RouteSnap(distanceAlong: 0, distanceOff: off, routeLength: 0)
        }

        // Sample one segment per block for an upper bound, even late in the trip.
        var cutoff = CLLocationDistance.greatestFiniteMagnitude
        if blocks.count > 1 {
            for block in blocks {
                let i = block.indices.lowerBound
                cutoff = min(cutoff, project(coordinate, onto: points[i], points[i + 1]).distance)
            }
        }
        var bestOff = CLLocationDistance.greatestFiniteMagnitude
        var bestAlong = 0.0
        var bestIndex = 0
        var fraction = 0.0
        for block in blocks {
            guard block.canMatch(coordinate, within: min(bestOff, cutoff) + 0.001) else { continue }
            var traveled = block.startDistance
            for index in block.indices {
                let segment = segmentLengths[index]
                let projection = project(coordinate, onto: points[index], points[index + 1])
                if projection.distance < bestOff {
                    bestOff = projection.distance
                    bestAlong = traveled + segment * projection.t
                    bestIndex = index
                    fraction = projection.t
                }
                traveled += segment
            }
        }
        return RouteSnap(distanceAlong: bestAlong, distanceOff: bestOff, routeLength: blocks.last?.endDistance ?? 0,
                         segmentIndex: bestIndex, fraction: fraction)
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
}

// Use GPS time for debounce. Repeated callbacks, stale batches and poor
// horizontal accuracy cannot substitute for independent off-route fixes.
struct OffRouteDetector {
    static let minimumDeviation: Double = 45
    static let cooldown: TimeInterval = 25
    private var first: CLLocation?
    private var lastTime: Date?
    private var count = 0
    private var retryAfter = Date.distantPast

    mutating func resetSamples() {
        first = nil
        lastTime = nil
        count = 0
    }

    mutating func pause(until date: Date) {
        retryAfter = max(retryAfter, date)
        resetSamples()
    }

    mutating func shouldReplan(fix: CLLocation, progress: NavigationProgress) -> Bool {
        let time = fix.timestamp
        guard time >= retryAfter, !progress.hasArrived,
              let distance = progress.distanceOffRouteMeters, distance.isFinite,
              (0...35).contains(fix.horizontalAccuracy),
              distance > max(Self.minimumDeviation, 2 * fix.horizontalAccuracy) else {
            resetSamples()
            return false
        }
        if let lastTime {
            let interval = time.timeIntervalSince(lastTime)
            if interval < 0.5 { return false }
            if interval > 6 { resetSamples() }
        }
        if first == nil { first = fix }
        lastTime = time
        count += 1
        guard let first, count >= 3, time.timeIntervalSince(first.timestamp) >= 2,
              fix.distance(from: first) >= max(8, fix.horizontalAccuracy) else { return false }
        pause(until: time.addingTimeInterval(Self.cooldown))
        return true
    }
}
