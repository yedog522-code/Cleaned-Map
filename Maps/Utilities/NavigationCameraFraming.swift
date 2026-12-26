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
