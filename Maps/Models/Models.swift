import CoreLocation
import Foundation
import MapKit
import QuartzCore
import SwiftUI


struct GeoPoint: Hashable, Codable, Sendable {
    var latitude: Double
    var longitude: Double

    init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }

    init(_ coordinate: CLLocationCoordinate2D) {
        self.latitude = coordinate.latitude
        self.longitude = coordinate.longitude
    }

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    var location: CLLocation {
        CLLocation(latitude: latitude, longitude: longitude)
    }

    func distance(to other: GeoPoint) -> CLLocationDistance {
        location.distance(from: other.location)
    }
}

enum MapDataSource: String, CaseIterable, Identifiable, Codable {
    case appleMapKit
    case amap

    var id: String { rawValue }

    var title: String {
        switch self {
        case .appleMapKit: return L10n.appleNativeMapKit
        case .amap: return L10n.amapTitle
        }
    }

    var subtitle: String {
        switch self {
        case .appleMapKit: return L10n.appleMapKitSubtitle
        case .amap: return L10n.amapSubtitle
        }
    }

    var symbolName: String {
        switch self {
        case .appleMapKit: return "map.fill"
        case .amap: return "globe.asia.australia.fill"
        }
    }
}

enum MapVisualStyle: String, CaseIterable, Identifiable {
    case standard
    case driving
    case transit
    case satellite

    var id: String { rawValue }

    var title: String {
        switch self {
        case .standard: return L10n.standard
        case .driving: return L10n.driving
        case .transit: return L10n.transit
        case .satellite: return L10n.satellite
        }
    }

    var symbolName: String {
        switch self {
        case .standard: return "map"
        case .driving: return "car.fill"
        case .transit: return "bus.fill"
        case .satellite: return "globe.americas.fill"
        }
    }
}

enum TransportMode: String, CaseIterable, Identifiable, Codable {
    case driving
    case walking
    case transit

    var id: String { rawValue }

    var title: String {
        switch self {
        case .driving: return L10n.driving
        case .walking: return L10n.walking
        case .transit: return L10n.transit
        }
    }

    var symbolName: String {
        switch self {
        case .driving: return "car.fill"
        case .walking: return "figure.walk"
        case .transit: return "bus.fill"
        }
    }

    var mapKitType: MKDirectionsTransportType {
        switch self {
        case .driving: return .automobile
        case .walking: return .walking
        case .transit: return .transit
        }
    }
}

enum FollowMode: Equatable {
    case none
    case follow
    case heading
}

/// Navigation map orientation. Compass means the map turns with the device heading.
enum NavigationMapOrientation: Equatable {
    case northUp
    case compass

    var title: String {
        switch self {
        case .northUp: return L10n.alwaysNorthUp
        case .compass: return L10n.matchCompass
        }
    }
}

enum NavigationMapPerspective: String, Equatable, CaseIterable, Identifiable {
    case twoD
    case threeD

    var id: String { rawValue }

    var title: String {
        switch self {
        case .twoD: return "2D"
        case .threeD: return "3D"
        }
    }

    var subtitle: String {
        switch self {
        case .twoD: return L10n.flatMap
        case .threeD: return L10n.tiltedNavigation
        }
    }

    var pitch: Double {
        switch self {
        case .twoD: return NavigationCameraFraming.twoDPitch
        case .threeD: return NavigationCameraFraming.threeDPitch
        }
    }

    var is3D: Bool { self == .threeD }
}

enum NavigationHeadingArrow {
    /// Screen rotation for an arrow drawn in map space. Zero when heading is unknown.
    static func rotationDegrees(userHeading: CLLocationDirection?, mapHeading: CLLocationDirection) -> Double {
        guard let userHeading, userHeading.isFinite, userHeading >= 0, mapHeading.isFinite else { return 0 }
        let delta = (userHeading - mapHeading).truncatingRemainder(dividingBy: 360)
        return delta < 0 ? delta + 360 : delta
    }

    static func headingDegrees(from heading: CLHeading?) -> CLLocationDirection? {
        guard let heading, heading.headingAccuracy >= 0 else { return nil }
        let value = heading.trueHeading >= 0 ? heading.trueHeading : heading.magneticHeading
        return value.isFinite && value >= 0 ? value : nil
    }

    /// Compass heading when the device reports one; otherwise GPS course.
    static func preferredHeading(compass: CLLocationDirection?, course: CLLocationDirection?) -> CLLocationDirection? {
        if let compass, compass.isFinite, compass >= 0 { return compass }
        if let course, course.isFinite, course >= 0 { return course }
        return nil
    }
}

/// Projects the navigation puck as if it lies flat on the map surface.
///
/// The compass rotation happens in the ground plane first. Camera pitch then
/// tips that plane around the screen's horizontal axis: the far half recedes
/// and shrinks, the near half comes forward and widens. At pitch 0 the result
/// is a pure in-plane rotation, so the 2D puck keeps its original appearance.
enum NavigationArrowPerspective {
    /// MapKit's usable pitch stays below 80 degrees; clamping avoids collapsing
    /// the puck to a line during manual tilts.
    static let maximumPitch: Double = 75
    /// Virtual camera distance in points for the 34pt puck. Small enough that
    /// near-edge perspective reads clearly, large enough to avoid distortion.
    static let cameraDistance: CGFloat = 200

    static func clampedPitch(_ pitch: Double) -> Double {
        guard pitch.isFinite, pitch > 0 else { return 0 }
        return min(pitch, maximumPitch)
    }

    static func transform(
        size: CGSize,
        headingDegrees: Double,
        pitchDegrees: Double,
        cameraDistance: CGFloat = cameraDistance
    ) -> CATransform3D {
        guard size.width > 0, size.height > 0 else { return CATransform3DIdentity }
        let heading = headingDegrees.isFinite ? headingDegrees : 0
        let pitch = clampedPitch(pitchDegrees)
        let cx = size.width / 2
        let cy = size.height / 2
        let theta = CGFloat(heading * .pi / 180)
        let phi = CGFloat(pitch * .pi / 180)

        var transform = CATransform3DIdentity
        // Pivot around the puck center so the annotation anchor never drifts.
        transform = CATransform3DConcat(
            transform,
            CATransform3DTranslate(CATransform3DIdentity, -cx, -cy, 0)
        )
        // 1. Ground-plane rotation (positive is clockwise, matching compass heading).
        transform = CATransform3DConcat(
            transform,
            CATransform3DRotate(CATransform3DIdentity, theta, 0, 0, 1)
        )
        // 2. Pitch the ground away from the viewer, then apply perspective.
        if pitch > 0 {
            transform = CATransform3DConcat(
                transform,
                CATransform3DRotate(CATransform3DIdentity, phi, 1, 0, 0)
            )
            var perspective = CATransform3DIdentity
            perspective.m34 = -1 / max(cameraDistance, 1)
            transform = CATransform3DConcat(transform, perspective)
        }
        return CATransform3DConcat(
            transform,
            CATransform3DTranslate(CATransform3DIdentity, cx, cy, 0)
        )
    }

    /// Analytic equivalent of `transform` for tests and hit checks.
    static func project(
        _ point: CGPoint,
        in size: CGSize,
        headingDegrees: Double,
        pitchDegrees: Double,
        cameraDistance: CGFloat = cameraDistance
    ) -> CGPoint {
        guard size.width > 0, size.height > 0 else { return point }
        let heading = headingDegrees.isFinite ? headingDegrees : 0
        let pitch = clampedPitch(pitchDegrees)
        let cx = Double(size.width / 2)
        let cy = Double(size.height / 2)
        let px = Double(point.x) - cx
        let py = Double(point.y) - cy
        let theta = heading * .pi / 180
        let phi = pitch * .pi / 180

        // Rotate in the ground plane before any pitch foreshortening.
        let groundX = px * cos(theta) - py * sin(theta)
        let groundDown = px * sin(theta) + py * cos(theta)
        let depth = groundDown * sin(phi)
        let distance = Double(max(cameraDistance, 1))
        let scale = distance / (distance - depth)
        return CGPoint(
            x: cx + groundX * scale,
            y: cy + groundDown * cos(phi) * scale
        )
    }
}

enum SheetDetent: Equatable {
    case collapsed
    case medium
    case large
}

enum AppPanel: Equatable {
    case home
    case search
    case results
    case place
    case directions
    case navigation
}

struct PlaceCategory: Identifiable, Hashable {
    let id: String
    let symbolName: String
    let mapKitPOI: MKPointOfInterestCategory?
    let amapKeywords: String
    let amapTypes: String

    var title: String { L10n.categoryTitle(id) }
    var mapKitQuery: String { L10n.categoryMapKitQuery(id) }

    static let all: [PlaceCategory] = [
        PlaceCategory(id: "food", symbolName: "fork.knife", mapKitPOI: .restaurant, amapKeywords: "美食", amapTypes: "050000"),
        PlaceCategory(id: "coffee", symbolName: "cup.and.saucer.fill", mapKitPOI: .cafe, amapKeywords: "咖啡", amapTypes: "050500"),
        PlaceCategory(id: "park", symbolName: "leaf.fill", mapKitPOI: .park, amapKeywords: "公园", amapTypes: "110101"),
        PlaceCategory(id: "parking", symbolName: "parkingsign", mapKitPOI: .parking, amapKeywords: "停车场", amapTypes: "150900"),
        PlaceCategory(id: "gas", symbolName: "fuelpump.fill", mapKitPOI: .gasStation, amapKeywords: "加油站", amapTypes: "010100"),
        PlaceCategory(id: "hotel", symbolName: "bed.double.fill", mapKitPOI: .hotel, amapKeywords: "酒店", amapTypes: "100000"),
        PlaceCategory(id: "market", symbolName: "cart.fill", mapKitPOI: .foodMarket, amapKeywords: "超市", amapTypes: "060400"),
        PlaceCategory(id: "hospital", symbolName: "cross.case.fill", mapKitPOI: .hospital, amapKeywords: "医院", amapTypes: "090100")
    ]
}

struct SearchSuggestion: Identifiable, Hashable {
    var id: String
    var title: String
    var subtitle: String
    var point: GeoPoint?
    var poiId: String?
    var category: String? = nil
    var categoryCode: String? = nil
    var completion: MKLocalSearchCompletion? = nil
}

struct Place: Identifiable, Hashable, Codable {
    var id: String
    var name: String
    var category: String?
    var categoryCode: String? = nil
    var address: String?
    var point: GeoPoint
    var phone: String?
    var website: String?
    var poiId: String?
    var cityCode: String?
    var adCode: String?
    var cityName: String? = nil

    var coordinate: CLLocationCoordinate2D { point.coordinate }

    var shareText: String {
        var parts = [name]
        if let address, !address.isEmpty { parts.append(address) }
        parts.append(String(format: "%.5f, %.5f", point.latitude, point.longitude))
        return parts.joined(separator: "\n")
    }

    static func fromCoordinate(_ coordinate: CLLocationCoordinate2D, name: String = L10n.droppedPin) -> Place {
        Place(
            id: String(format: "pin-%.5f-%.5f", coordinate.latitude, coordinate.longitude),
            name: name,
            category: L10n.placeFallback,
            categoryCode: nil,
            address: nil,
            point: GeoPoint(coordinate),
            phone: nil,
            website: nil,
            poiId: nil,
            cityCode: nil,
            adCode: nil,
            cityName: nil
        )
    }
}

struct RouteStep: Identifiable, Hashable {
    var id: String
    var instruction: String
    var distanceMeters: Double
    var point: GeoPoint?
    var symbolName: String
    var lineName: String? = nil
}

enum RouteSegmentKind: String, Hashable, Codable {
    case walking
    case transit
    case driving
}

struct RouteSegment: Identifiable, Hashable {
    var id: String
    var kind: RouteSegmentKind
    var coordinates: [GeoPoint]
    var lineName: String?

    var mapCoordinates: [CLLocationCoordinate2D] {
        coordinates.map(\.coordinate)
    }
}

struct TrafficSection: Identifiable, Hashable {
    enum Status: String {
        case clear = "畅通", slow = "缓行", congested = "拥堵", severe = "严重拥堵"
    }

    var id: Int
    var status: Status
    var coordinates: [GeoPoint]
}

struct PlannedRoute: Identifiable, Hashable {
    var id: String
    var name: String
    var distanceMeters: Double
    var durationSeconds: Double
    var coordinates: [GeoPoint]
    var steps: [RouteStep]
    var mode: TransportMode
    var segments: [RouteSegment] = []
    var fareText: String? = nil
    var walkingDistanceMeters: Double? = nil
    var transferCount: Int? = nil
    var sourceLabel: String? = nil
    var isETAOnly: Bool = false
    var departureDate: Date? = nil
    var arrivalDate: Date? = nil
    var source: MapDataSource? = nil
    // Keep matching in the provider's original datum for the entire trip.
    var usesGCJGeometry: Bool? = nil
    var trafficSections: [TrafficSection] = []
    var isPreferredAppleRoute = false

    var mapCoordinates: [CLLocationCoordinate2D] {
        coordinates.map(\.coordinate)
    }
}

enum FrequentSlotKind: String, Codable, CaseIterable, Identifiable {
    case home
    case work
    case school

    var id: String { rawValue }

    var title: String {
        switch self {
        case .home: return L10n.home
        case .work: return L10n.work
        case .school: return L10n.school
        }
    }

    var symbolName: String {
        switch self {
        case .home: return "house.fill"
        case .work: return "briefcase.fill"
        case .school: return "graduationcap.fill"
        }
    }
}

struct FrequentPlace: Identifiable, Hashable, Codable {
    var id: String
    var title: String
    var symbolName: String
    var place: Place
}

enum FrequentAssignmentTarget: Equatable, Identifiable {
    case slot(FrequentSlotKind)
    case customNew
    case custom(String)

    var id: String {
        switch self {
        case .slot(let kind): return kind.rawValue
        case .customNew: return "custom-new"
        case .custom(let id): return id
        }
    }

    var title: String {
        switch self {
        case .slot(let kind): return kind.title
        case .customNew: return L10n.frequentPlaces
        case .custom: return L10n.frequentPlaces
        }
    }
}

enum MapDataError: LocalizedError {
    case missingAMapKey
    case amap(String)
    case amapRateLimited(String)
    case noResults
    case transitUnavailable
    case locationUnavailable
    case network(String)
    case throttled
    case searchUnavailable

    /// MapKit can wrap a connectivity error in a provider error.
    static func isOffline(_ error: Error) -> Bool {
        let error = error as NSError
        let underlying = error.userInfo[NSUnderlyingErrorKey] as? NSError
        return [error, underlying].compactMap { $0 }.contains {
            $0.domain == NSURLErrorDomain && $0.code == NSURLErrorNotConnectedToInternet
        }
    }

    static func shouldPauseLookups(_ error: Error) -> Bool {
        switch searchFailure(error) {
        case .throttled, .amapRateLimited, .missingAMapKey: return true
        default: return isOffline(error) || error is CancellationError
        }
    }

    static func searchFailure(_ error: Error) -> MapDataError {
        if isOffline(error) { return .network(L10n.networkUnavailable) }
        if let known = error as? MapDataError { return known }
        if let mapError = error as? MKError {
            switch mapError.code {
            case .loadingThrottled: return .throttled
            case .placemarkNotFound: return .noResults
            default: return .searchUnavailable
            }
        }
        if error is URLError {
            return .network(L10n.searchServiceUnreachable)
        }
        return .searchUnavailable
    }

    var errorDescription: String? {
        switch self {
        case .missingAMapKey:
            return L10n.missingAMapKey
        case .amap(let message), .amapRateLimited(let message):
            return message
        case .noResults:
            return L10n.noSearchResults
        case .throttled:
            return L10n.searchThrottled
        case .searchUnavailable:
            return L10n.searchUnavailable
        case .transitUnavailable:
            return L10n.transitUnavailable
        case .locationUnavailable:
            return L10n.locationUnavailable
        case .network(let message):
            return message
        }
    }
}

enum UIStyle: String, CaseIterable, Identifiable, Codable {
    case classic18
    case liquidGlass27

    var id: String { rawValue }

    var title: String {
        switch self {
        case .classic18: return "iOS 18"
        case .liquidGlass27: return L10n.liquidGlass27
        }
    }

    var subtitle: String {
        switch self {
        case .classic18: return L10n.classic18Subtitle
        case .liquidGlass27: return L10n.liquidGlass27Subtitle
        }
    }

    var symbolName: String {
        switch self {
        case .classic18: return "rectangle.bottomthird.inset.filled"
        case .liquidGlass27: return "capsule.portrait"
        }
    }

    var isLiquidGlass: Bool { self == .liquidGlass27 }
}

enum MapsTheme {
    static let blue = Color(red: 0.00, green: 0.48, blue: 1.00, opacity: 1)
    static let pin = Color(red: 1.00, green: 0.27, blue: 0.23)
    static let sheetCorner: CGFloat = 16
    static let pillCorner: CGFloat = 14
    static let glassSheetCorner: CGFloat = 28
    static let glassPillCorner: CGFloat = 22
}
