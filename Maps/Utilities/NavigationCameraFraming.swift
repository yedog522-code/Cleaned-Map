import CoreLocation
import Foundation
import MapKit
import SwiftUI

/// Places the navigation puck in the visible map, matching Apple / Google / AMap framing.
///
/// Heading-up keeps the arrow in the lower third so upcoming road stays ahead.
/// North-up centers the arrow between the maneuver banner and the bottom controls.
enum NavigationCameraFraming {
    /// Fraction of the visible map height, measured from the top of that area.
    static let headingUpVisibleFraction: CGFloat = 0.67
    /// Keep the puck clear of the banner and the bottom bar.
    static let arrowClearance: CGFloat = 40
    static let defaultDistance: CLLocationDistance = 900
    static let minimumDistance: CLLocationDistance = 250
    static let maximumDistance: CLLocationDistance = 4_000
    static let twoDPitch: Double = 0
    static let threeDPitch: Double = 55

    static func clampedDistance(_ distance: CLLocationDistance?) -> CLLocationDistance {
        let value = distance ?? defaultDistance
        guard value.isFinite, value > 0 else { return defaultDistance }
        return min(max(value, minimumDistance), maximumDistance)
    }

    static func pitch(is3D: Bool) -> Double {
        is3D ? threeDPitch : twoDPitch
    }

    static func visibleBounds(
        mapHeight: CGFloat,
        topInset: CGFloat,
        bottomInset: CGFloat
    ) -> (top: CGFloat, bottom: CGFloat, height: CGFloat) {
        let height = max(mapHeight, 1)
        let top = max(topInset, 0)
        let bottom = min(height - max(bottomInset, 0), height)
        return (top, bottom, max(bottom - top, 80))
    }

    static func targetScreenY(
        orientation: NavigationMapOrientation,
        mapHeight: CGFloat,
        topInset: CGFloat,
        bottomInset: CGFloat
    ) -> CGFloat {
        let bounds = visibleBounds(mapHeight: mapHeight, topInset: topInset, bottomInset: bottomInset)
        let minY = bounds.top + arrowClearance
        let maxY = bounds.bottom - arrowClearance
        let raw: CGFloat
        switch orientation {
        case .compass:
            raw = bounds.top + bounds.height * headingUpVisibleFraction
        case .northUp:
            raw = bounds.top + bounds.height / 2
        }
        if maxY < minY {
            return (bounds.top + bounds.bottom) / 2
        }
        return min(max(raw, minY), maxY)
    }

    /// Positive meters move the camera down-screen so the user appears higher.
    /// Heading-up uses a negative value so the camera sits ahead of the user.
    static func cameraOffsetMeters(
        orientation: NavigationMapOrientation,
        mapHeight: CGFloat,
        topInset: CGFloat,
        bottomInset: CGFloat,
        distance: CLLocationDistance,
        pitch: Double
    ) -> Double {
        let height = max(mapHeight, 1)
        let targetY = targetScreenY(
            orientation: orientation,
            mapHeight: height,
            topInset: topInset,
            bottomInset: bottomInset
        )
        let screenCenterY = height / 2
        let pixelOffset = screenCenterY - targetY
        let pitchFactor = max(cos(pitch * .pi / 180), 0.35)
        let metersPerPixel = (max(distance, 1) / pitchFactor) / (Double(height) * 0.9)
        return Double(pixelOffset) * metersPerPixel
    }

    static func cameraCenter(
        user: CLLocationCoordinate2D,
        heading: CLLocationDirection,
        distance: CLLocationDistance,
        pitch: Double,
        mapHeight: CGFloat,
        topInset: CGFloat,
        bottomInset: CGFloat,
        orientation: NavigationMapOrientation
    ) -> CLLocationCoordinate2D {
        let meters = cameraOffsetMeters(
            orientation: orientation,
            mapHeight: mapHeight,
            topInset: topInset,
            bottomInset: bottomInset,
            distance: distance,
            pitch: pitch
        )
        guard abs(meters) > 0.5 else { return user }
        let screenDownBearing = heading + 180
        return MapSession.coordinate(user, movedMeters: meters, bearingDegrees: screenDownBearing)
    }

    static func camera(
        userWGS84: CLLocationCoordinate2D,
        heading: CLLocationDirection,
        distance: CLLocationDistance = defaultDistance,
        is3D: Bool,
        mapHeight: CGFloat,
        topInset: CGFloat,
        bottomInset: CGFloat,
        orientation: NavigationMapOrientation
    ) -> MapCamera {
        let pitch = pitch(is3D: is3D)
        let mapUser = CoordinateTransform.wgs84ToGcj02(userWGS84)
        let cameraHeading = orientation == .northUp ? 0 : heading
        let center = cameraCenter(
            user: mapUser,
            heading: cameraHeading,
            distance: distance,
            pitch: pitch,
            mapHeight: mapHeight,
            topInset: topInset,
            bottomInset: bottomInset,
            orientation: orientation
        )
        return MapCamera(
            centerCoordinate: center,
            distance: distance,
            heading: cameraHeading,
            pitch: pitch
        )
    }
}

/// A trip-local filter, sampled only when a new location is available.
/// Distances here describe the MapKit camera, not the width of the visible map.
struct NavigationAutoZoom {
    private var speed: Double?
    private var sampleTime: Date?
    private var step: Int?
    private var holdUntil: Date?

    mutating func target(
        mode: TransportMode, fix: CLLocation, progress: NavigationProgress,
        current: CLLocationDistance
    ) -> CLLocationDistance? {
        guard mode != .transit, !progress.isOffRoute,
              fix.horizontalAccuracy >= 0, fix.horizontalAccuracy <= 40,
              progress.distanceToManeuverMeters.isFinite, progress.remainingDistanceMeters.isFinite else { return nil }
        let time = fix.timestamp
        if let sampleTime, time <= sampleTime { return nil }
        // At walking speed the banner can lead the physical turn by 20 seconds.
        // Start the three-second hold when the matched position crosses the turn.
        let pending = progress.distanceToAnnouncedTurnMeters
        let physicalStep = progress.stepIndex - (pending == nil ? 0 : 1)
        if let step, physicalStep != step { holdUntil = time.addingTimeInterval(3) }
        step = physicalStep

        let meters = max(0, min(pending ?? progress.distanceToManeuverMeters, progress.remainingDistanceMeters))
        let distance: Double
        if progress.hasArrived {
            distance = mode == .walking ? 250 : 350
        } else if mode == .walking {
            distance = Self.interpolate(meters, [(15, 250), (60, 350), (180, 500), (400, 600)])
        } else {
            // An unavailable speed or a red light should not change the last usable scale.
            guard fix.speed.isFinite, (0...70).contains(fix.speed),
                  DrivingHeading.isReliableAccuracy(fix.speedAccuracy, maximum: 10) else { return nil }
            if fix.speed < 1, sampleTime != nil { return nil }
            let elapsed = sampleTime.map { time.timeIntervalSince($0) } ?? 0
            let filtered: Double
            if let speed, elapsed < 20 {
                filtered = speed + (fix.speed - speed) * (1 - exp(-elapsed / 2))
            } else {
                filtered = fix.speed
            }
            speed = filtered
            let cruise = filtered < 1 ? 700 : Self.interpolate(filtered * 3.6, [
                (5, 550), (20, 700), (40, 900), (60, 1_200),
                (80, 1_800), (100, 2_200), (120, 2_800)
            ])
            let approach = Self.interpolate(meters, [
                (50, 400), (200, 600), (500, 1_000), (800, 2_800)
            ])
            let seconds = meters / max(1, filtered)
            let timed = Self.interpolate(seconds, [(5, 400), (12, 600), (25, 2_800)])
            distance = min(cruise, approach, timed)
        }
        sampleTime = time
        // Stay close when another action immediately follows the turn.
        if distance > current, let holdUntil,
           time < holdUntil || meters <= (mode == .walking ? 40 : 130) { return nil }
        guard abs(distance - current) >= current * 0.08 else { return nil }
        return distance
    }

    private static func interpolate(_ value: Double, _ stops: [(Double, Double)]) -> Double {
        var (x, y) = stops[0]
        if value <= x { return y }
        for (nextX, nextY) in stops.dropFirst() {
            if value <= nextX { return y + (value - x) / (nextX - x) * (nextY - y) }
            (x, y) = (nextX, nextY)
        }
        return y
    }
}

struct NavigationReturnTiming: Equatable {
    let wait: TimeInterval
    let animation: TimeInterval

    static func policy(mode: TransportMode, speed: Double, progress: NavigationProgress?) -> Self {
        let drivingSpeed = mode == .driving && (0...70).contains(speed) ? speed : 0
        if let progress, !progress.hasArrived, !progress.isOffRoute,
           progress.nextTurnMeters <= max(mode == .driving ? 120 : 35, drivingSpeed * 15) {
            return Self(wait: 8, animation: 0.7)
        }
        if drivingSpeed >= 20 { return Self(wait: 40, animation: 1.4) }
        return Self(wait: 25, animation: 1.0)
    }
}
