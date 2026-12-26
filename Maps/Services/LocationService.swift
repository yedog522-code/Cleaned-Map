import CoreLocation
import Foundation
import Observation

@MainActor
@Observable
final class LocationService: NSObject, CLLocationManagerDelegate {
    var authorization: CLAuthorizationStatus
    @ObservationIgnored private(set) var location: CLLocation?
    @ObservationIgnored var onUpdate: (() -> Void)?
    private(set) var distanceLocation: CLLocation?
    private(set) var headingDegrees: CLLocationDirection?
    private(set) var courseDegrees: CLLocationDirection?

    /// Fixes worse than this are too coarse to start or follow a route.
    static let maximumHorizontalAccuracy: CLLocationAccuracy = 65
    /// Cached Core Location fixes older than this are ignored.
    static let maximumFixAge: TimeInterval = 20

    private let manager: CLLocationManager?
    private var isNavigating = false

    init(manager: CLLocationManager? = CLLocationManager()) {
        self.manager = manager
        authorization = manager?.authorizationStatus ?? .notDetermined
        super.init()
        guard let manager else { return }
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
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
        guard let manager else { return }
        switch manager.authorizationStatus {
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        case .authorizedAlways, .authorizedWhenInUse:
            start()
        default:
            break
        }
    }

    func requestFreshFix() {
        requestIfNeeded()
        guard isAuthorized, let manager else { return }
        manager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        manager.requestLocation()
    }

    func setNavigating(_ navigating: Bool, walking: Bool = false) {
        guard isNavigating != navigating else { return }
        isNavigating = navigating
        manager?.distanceFilter = navigating ? kCLDistanceFilterNone : 10
        manager?.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        manager?.activityType = navigating
            ? (walking ? .fitness : .automotiveNavigation)
            : .otherNavigation
        if navigating {
            manager?.startUpdatingLocation()
            startHeadingUpdates()
        } else {
            manager?.stopUpdatingHeading()
            headingDegrees = nil
        }
    }

    func start() {
        manager?.startUpdatingLocation()
        if isNavigating { startHeadingUpdates() }
    }

    private func startHeadingUpdates() {
        guard let manager, CLLocationManager.headingAvailable() else { return }
        manager.headingFilter = 2
        manager.startUpdatingHeading()
    }

    func stop() {
        manager?.stopUpdatingLocation()
        manager?.stopUpdatingHeading()
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor in
            guard authorization != status else { return }
            authorization = status
            if isAuthorized {
                start()
            } else if isDenied {
                stop()
                location = nil
                distanceLocation = nil
                headingDegrees = nil
                courseDegrees = nil
                onUpdate?()
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let latest = locations.last else { return }
        Task { @MainActor in accept(latest) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // A failed one-shot request leaves the last accepted fix in place.
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateHeading newHeading: CLHeading) {
        let degrees = NavigationHeadingArrow.headingDegrees(from: newHeading)
        Task { @MainActor in
            guard isNavigating, !isDenied, headingDegrees != degrees else { return }
            headingDegrees = degrees
            onUpdate?()
        }
    }

    /// Returns whether the fix is fresh and accurate enough to use.
    static func isUsable(_ fix: CLLocation, now: Date = Date()) -> Bool {
        guard CLLocationCoordinate2DIsValid(fix.coordinate) else { return false }
        guard fix.horizontalAccuracy >= 0, fix.horizontalAccuracy <= maximumHorizontalAccuracy else { return false }
        return abs(fix.timestamp.timeIntervalSince(now)) <= maximumFixAge
    }

    func accept(_ fix: CLLocation) {
        guard !isDenied, Self.isUsable(fix) else { return }
        if let previous = location, previous.timestamp > fix.timestamp { return }
        if let previous = location,
           fix.horizontalAccuracy > previous.horizontalAccuracy + 20,
           previous.horizontalAccuracy <= 30,
           fix.timestamp.timeIntervalSince(previous.timestamp) < 8 {
            return
        }
        location = fix
        courseDegrees = fix.course >= 0 ? fix.course : nil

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
