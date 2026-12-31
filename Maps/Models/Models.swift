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
        case .appleMapKit: return "Apple 原生 MapKit"
        case .amap: return "高德地图（AMap）"
        }
    }

    var subtitle: String {
        switch self {
        case .appleMapKit: return "默认数据源，无需配置即可搜索与规划路线"
        case .amap: return "使用高德 Web 服务进行搜索、逆地理编码与路径规划"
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
        case .standard: return "标准"
        case .driving: return "驾车"
        case .transit: return "公交"
        case .satellite: return "卫星"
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
        case .driving: return "驾车"
        case .walking: return "步行"
        case .transit: return "公交"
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
        case .northUp: return "始终朝北"
        case .compass: return "始终和指南针方向相同"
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
        case .twoD: return "平面地图"
        case .threeD: return "倾斜导航视角"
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
    let title: String
    let symbolName: String
    let mapKitQuery: String
    let mapKitPOI: MKPointOfInterestCategory?
    let amapKeywords: String
    let amapTypes: String

    static let all: [PlaceCategory] = [
        PlaceCategory(id: "food", title: "美食", symbolName: "fork.knife", mapKitQuery: "餐厅", mapKitPOI: .restaurant, amapKeywords: "美食", amapTypes: "050000"),
        PlaceCategory(id: "coffee", title: "咖啡", symbolName: "cup.and.saucer.fill", mapKitQuery: "咖啡", mapKitPOI: .cafe, amapKeywords: "咖啡", amapTypes: "050500"),
        PlaceCategory(id: "park", title: "公园", symbolName: "leaf.fill", mapKitQuery: "公园", mapKitPOI: .park, amapKeywords: "公园", amapTypes: "110101"),
        PlaceCategory(id: "parking", title: "停车场", symbolName: "parkingsign", mapKitQuery: "停车场", mapKitPOI: .parking, amapKeywords: "停车场", amapTypes: "150900"),
        PlaceCategory(id: "gas", title: "加油站", symbolName: "fuelpump.fill", mapKitQuery: "加油站", mapKitPOI: .gasStation, amapKeywords: "加油站", amapTypes: "010100"),
        PlaceCategory(id: "hotel", title: "酒店", symbolName: "bed.double.fill", mapKitQuery: "酒店", mapKitPOI: .hotel, amapKeywords: "酒店", amapTypes: "100000"),
        PlaceCategory(id: "market", title: "超市", symbolName: "cart.fill", mapKitQuery: "超市", mapKitPOI: .foodMarket, amapKeywords: "超市", amapTypes: "060400"),
        PlaceCategory(id: "hospital", title: "医院", symbolName: "cross.case.fill", mapKitQuery: "医院", mapKitPOI: .hospital, amapKeywords: "医院", amapTypes: "090100")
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

    static func fromCoordinate(_ coordinate: CLLocationCoordinate2D, name: String = "地图选点") -> Place {
        Place(
            id: String(format: "pin-%.5f-%.5f", coordinate.latitude, coordinate.longitude),
            name: name,
            category: "地点",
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
        case .home: return "家"
        case .work: return "公司"
        case .school: return "学校"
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
        case .customNew: return "常用地点"
        case .custom: return "常用地点"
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
        if isOffline(error) { return .network("当前网络不可用，请联网后重试。") }
        if let known = error as? MapDataError { return known }
        if let mapError = error as? MKError {
            switch mapError.code {
            case .loadingThrottled: return .throttled
            case .placemarkNotFound: return .noResults
            default: return .searchUnavailable
            }
        }
        if error is URLError {
            return .network("暂时无法连接搜索服务，请检查网络后重试。")
        }
        return .searchUnavailable
    }

    var errorDescription: String? {
        switch self {
        case .missingAMapKey:
            return "尚未填写高德 Web 服务 API Key。请点击右上角头像，在设置中粘贴 Key。"
        case .amap(let message), .amapRateLimited(let message):
            return message
        case .noResults:
            return "没有找到相关地点，请移动地图或换个关键词后重试。"
        case .throttled:
            return "搜索过于频繁，请稍后重试。"
        case .searchUnavailable:
            return "暂时无法搜索地点，请稍后重试。"
        case .transitUnavailable:
            return "暂时无法规划公交路线。可在 Apple 地图中查看公交，或填写高德 Key 以在应用内显示公交方案。"
        case .locationUnavailable:
            return "暂时无法获取当前位置"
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
        case .liquidGlass27: return "iOS 27 液态玻璃"
        }
    }

    var subtitle: String {
        switch self {
        case .classic18: return "经典磨砂材质、分组圆角控件、贴底卡片"
        case .liquidGlass27: return "悬浮玻璃胶囊、高光描边、同心圆角搜索卡片"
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
