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

    func requestFreshFix() {
        requestIfNeeded()
        guard isAuthorized, !isBackgrounded else { return }
        manager?.requestLocation()
    }

    func setNavigating(_ navigating: Bool, walking: Bool = false) {
        guard isNavigating != navigating else { return }
        isNavigating = navigating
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
            if let location, !Self.isUsable(location, now: now) {
                self.location = nil
                distanceLocation = nil
                courseDegrees = nil
            }
            requestFreshFix()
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
        Task { @MainActor [weak self] in
            guard let self, let manager = self.manager else { return }
            self.authorization = manager.authorizationStatus
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let latest = locations.last else { return }
        Task { @MainActor in accept(latest) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor [weak self] in
            guard let self, let manager = self.manager else { return }
            self.authorization = manager.authorizationStatus
            if self.location == nil, self.isAuthorized { self.onFixFailure?() }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateHeading newHeading: CLHeading) {
        let degrees = NavigationHeadingArrow.headingDegrees(from: newHeading)
        Task { @MainActor [weak self] in self?.acceptHeading(degrees) }
    }

    func acceptHeading(_ degrees: CLLocationDirection?) {
        guard isNavigating, !isBackgrounded, isAuthorized else { return }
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
        guard !isDenied, manager == nil || isAuthorized, !isBackgrounded || isNavigating,
              Self.isUsable(fix) else { return }
        if let previous = location, previous.timestamp > fix.timestamp { return }
        if let previous = location,
           fix.horizontalAccuracy > previous.horizontalAccuracy + 20,
           previous.horizontalAccuracy <= 30,
           fix.timestamp.timeIntervalSince(previous.timestamp) < 8 {
            return
        }
        location = fix
        courseDegrees = fix.course.isFinite && fix.course >= 0 ? fix.course : nil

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
