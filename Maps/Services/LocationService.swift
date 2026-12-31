import CoreLocation
import Foundation
import Observation

@MainActor
@Observable
final class LocationService: NSObject, CLLocationManagerDelegate {
    var authorization: CLAuthorizationStatus {
        didSet {
            guard oldValue != authorization else { return }
            if isAuthorized {
                start()
            } else {
                stop()
                location = nil
                distanceLocation = nil
                headingDegrees = nil
                courseDegrees = nil
                onUpdate?()
            }
        }
    }
    @ObservationIgnored private(set) var location: CLLocation?
    @ObservationIgnored var onUpdate: (() -> Void)?
    @ObservationIgnored var onHeadingUpdate: (() -> Void)?
    @ObservationIgnored var onFixFailure: (() -> Void)?
    private(set) var distanceLocation: CLLocation?
    private(set) var headingDegrees: CLLocationDirection?
    private(set) var courseDegrees: CLLocationDirection?

    /// Fixes worse than this are too coarse to start or follow a route.
    static let maximumHorizontalAccuracy: CLLocationAccuracy = 65
    /// Cached Core Location fixes older than this are ignored.
    static let maximumFixAge: TimeInterval = 20

    private let manager: CLLocationManager?
    @ObservationIgnored private var lastHeadingTimestamp: Date?
    @ObservationIgnored private(set) var isNavigating = false
    @ObservationIgnored private(set) var isBackgrounded = false

    init(manager: CLLocationManager? = CLLocationManager()) {
        self.manager = manager
        authorization = manager?.authorizationStatus ?? .notDetermined
        super.init()
        guard let manager else { return }
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.distanceFilter = 10
        manager.activityType = .otherNavigation
        manager.pausesLocationUpdatesAutomatically = false
    }

    var coordinate: CLLocationCoordinate2D? {
        guard let coordinate = location?.coordinate, CLLocationCoordinate2DIsValid(coordinate) else { return nil }
        return coordinate
    }

    var isAuthorized: Bool {
        authorization == .authorizedWhenInUse || authorization == .authorizedAlways
    }

    var isDenied: Bool {
        authorization == .denied || authorization == .restricted
    }

    func requestIfNeeded() {
        guard let manager, !isBackgrounded else { return }
        if authorization != manager.authorizationStatus {
            authorization = manager.authorizationStatus
            if isAuthorized { return }
        }
        switch authorization {
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        case .authorizedAlways, .authorizedWhenInUse:
            start()
        default:
            break
        }
    }

    /// Recheck age when starting a trip, even if the app never left the foreground.
    var freshCoordinate: CLLocationCoordinate2D? {
        guard let location, Self.isUsable(location) else { return nil }
        return location.coordinate
    }

    func requestFreshFix(now: Date = Date()) {
        guard !isBackgrounded else { return }
        if let location, !Self.isUsable(location, now: now) {
            self.location = nil
            distanceLocation = nil
            courseDegrees = nil
            // requestLocation() is ignored during continuous updates. Restart an
            // idle, distance-filtered stream without interrupting active guidance.
            if !isNavigating { manager?.stopUpdatingLocation() }
        }
        requestIfNeeded()
    }

    func setNavigating(_ navigating: Bool, walking: Bool = false) {
        guard isNavigating != navigating else { return }
        isNavigating = navigating
        lastHeadingTimestamp = navigating ? Date() : nil
        manager?.distanceFilter = navigating ? kCLDistanceFilterNone : 10
        manager?.desiredAccuracy = navigating ? kCLLocationAccuracyBestForNavigation : kCLLocationAccuracyBest
        manager?.activityType = navigating
            ? (walking ? .fitness : .automotiveNavigation)
            : .otherNavigation
        if navigating {
            start()
        } else {
            manager?.stopUpdatingHeading()
            headingDegrees = nil
            if isBackgrounded { manager?.stopUpdatingLocation() }
        }
    }

    func setBackgrounded(_ backgrounded: Bool, now: Date = Date()) {
        guard isBackgrounded != backgrounded else { return }
        isBackgrounded = backgrounded
        if backgrounded {
            manager?.stopUpdatingHeading()
            headingDegrees = nil
            if !isNavigating { manager?.stopUpdatingLocation() }
        } else {
            if isNavigating { lastHeadingTimestamp = now }
            requestFreshFix(now: now)
        }
    }

    private func start() {
        guard isAuthorized, !isBackgrounded || isNavigating else { return }
        manager?.startUpdatingLocation()
        if isNavigating && !isBackgrounded { startHeadingUpdates() }
    }

    private func startHeadingUpdates() {
        guard let manager, CLLocationManager.headingAvailable() else { return }
        manager.headingFilter = 2
        manager.startUpdatingHeading()
    }

    private func stop() {
        manager?.stopUpdatingLocation()
        manager?.stopUpdatingHeading()
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        // Read the current status on the main actor in case callbacks were queued.
        hopToMain { service in
            guard let manager = service.manager else { return }
            service.authorization = manager.authorizationStatus
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        hopToMain { $0.accept(locations) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        hopToMain { service in
            guard let manager = service.manager else { return }
            service.authorization = manager.authorizationStatus
            if (error as? CLError)?.code == .headingFailure {
                service.acceptHeading(nil)
            } else if service.freshCoordinate == nil, service.isAuthorized {
                service.onFixFailure?()
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateHeading newHeading: CLHeading) {
        let degrees = NavigationHeadingArrow.headingDegrees(from: newHeading)
        let timestamp = newHeading.timestamp
        hopToMain { $0.acceptHeading(degrees, timestamp: timestamp) }
    }

    /// Core Location delivers on the manager's thread, which is the main thread
    /// for this app. Apply the sample immediately there so guidance does not wait
    /// for an extra unstructured task hop.
    nonisolated private func hopToMain(_ work: @escaping @MainActor (LocationService) -> Void) {
        if Thread.isMainThread {
            MainActor.assumeIsolated { work(self) }
        } else {
            Task { @MainActor [weak self] in
                guard let self else { return }
                work(self)
            }
        }
    }

    func acceptHeading(_ degrees: CLLocationDirection?, timestamp: Date = Date()) {
        guard isNavigating, !isBackgrounded, isAuthorized else { return }
        if let lastHeadingTimestamp, timestamp < lastHeadingTimestamp { return }
        lastHeadingTimestamp = timestamp
        let valid = degrees.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
        guard headingDegrees != valid else { return }
        headingDegrees = valid
        onHeadingUpdate?()
    }

    /// Returns whether the fix is fresh and accurate enough to use.
    static func isUsable(_ fix: CLLocation, now: Date = Date()) -> Bool {
        guard CLLocationCoordinate2DIsValid(fix.coordinate) else { return false }
        guard fix.horizontalAccuracy >= 0, fix.horizontalAccuracy <= maximumHorizontalAccuracy else { return false }
        return abs(fix.timestamp.timeIntervalSince(now)) <= maximumFixAge
    }

    func accept(_ fix: CLLocation) {
        accept([fix])
    }

    /// Filter the batch in delivery order, but publish only the newest usable fix.
    func accept(_ locations: [CLLocation], now: Date = Date()) {
        guard !isDenied, manager == nil || isAuthorized, !isBackgrounded || isNavigating else { return }
        var candidate: CLLocation?
        for fix in locations where Self.isUsable(fix, now: now) {
            if let previous = candidate ?? location {
                let elapsed = fix.timestamp.timeIntervalSince(previous.timestamp)
                guard elapsed >= 0 else { continue }
                if elapsed < 8, previous.horizontalAccuracy <= 30,
                   fix.horizontalAccuracy > previous.horizontalAccuracy + 20 { continue }
            }
            candidate = fix
        }
        guard let fix = candidate else { return }
        location = fix
        let course = fix.course.isFinite && fix.course >= 0 ? fix.course : nil
        if course != courseDegrees { courseDegrees = course }

        // Navigation uses every fix. Only distance labels subscribe to this coarser value.
        if let previous = distanceLocation {
            let elapsed = fix.timestamp.timeIntervalSince(previous.timestamp)
            if elapsed >= 2 && (fix.distance(from: previous) >= 15 || previous.horizontalAccuracy - fix.horizontalAccuracy > 20) {
                distanceLocation = fix
            }
        } else {
            distanceLocation = fix
        }
        onUpdate?()
    }
}

/// Evaluated only for driving fixes. A cached course, a single jump or a
/// stationary device cannot displace the compass at the start of a trip.
struct DrivingHeading {
    private var samples: [CLLocation] = []
    private(set) var degrees: CLLocationDirection?

    mutating func update(_ fix: CLLocation, compass: CLLocationDirection?) -> CLLocationDirection? {
        guard (4...70).contains(fix.speed), Self.isReliableAccuracy(fix.speedAccuracy, maximum: 5),
              (0...20).contains(fix.horizontalAccuracy) else {
            self = Self()
            return nil
        }
        if let last = samples.last {
            let elapsed = fix.timestamp.timeIntervalSince(last.timestamp)
            guard elapsed > 0 else { return degrees }
            let travel = fix.distance(from: last)
            if elapsed > 4 || travel > max(fix.speed, last.speed) * elapsed * 1.7 + 15 {
                self = Self()
            }
        }
        samples.append(fix)
        samples.removeAll { fix.timestamp.timeIntervalSince($0.timestamp) > 6 }
        guard samples.count >= 3, let first = samples.first,
              fix.timestamp.timeIntervalSince(first.timestamp) >= 1.5,
              fix.distance(from: first) >= max(14, 1.6 * max(fix.horizontalAccuracy, first.horizontalAccuracy)) else {
            degrees = nil
            return nil
        }

        // Prefer a short baseline on bends, extending it at lower speeds.
        let anchor = samples.dropLast().last {
            fix.distance(from: $0) >= max(12, fix.horizontalAccuracy, $0.horizontalAccuracy)
        } ?? first
        let a = anchor.coordinate, b = fix.coordinate
        let dx = (b.longitude - a.longitude) * cos(b.latitude * .pi / 180)
        let displacement = Self.wrap(atan2(dx, b.latitude - a.latitude) * 180 / .pi)
        let hasCourse = (0..<360).contains(fix.course) && Self.isReliableAccuracy(fix.courseAccuracy, maximum: 25)
        let motion = hasCourse && abs(Self.delta(displacement, fix.course)) <= 45
            ? Self.blend(displacement, fix.course, 0.85) : displacement
        let target: Double
        if let compass, abs(Self.delta(motion, compass)) < 18 {
            target = Self.blend(motion, compass, 0.25)
        } else {
            target = motion
        }
        let previous = degrees ?? compass ?? target
        let weight = degrees == nil ? 0.45 : 0.7
        degrees = Self.blend(previous, target, weight)
        return degrees
    }

    /// Core Location reports a negative accuracy (typically `-1`) when the value is unavailable.
    static func isReliableAccuracy(_ accuracy: CLLocationAccuracy, maximum: CLLocationAccuracy) -> Bool {
        accuracy.isFinite && accuracy >= 0 && accuracy <= maximum
    }

    private static func wrap(_ degrees: Double) -> Double {
        (degrees + 360).truncatingRemainder(dividingBy: 360)
    }

    private static func delta(_ start: Double, _ end: Double) -> Double {
        wrap(end - start + 180) - 180
    }

    private static func blend(_ start: Double, _ end: Double, _ weight: Double) -> Double {
        wrap(start + delta(start, end) * weight)
    }
}
