import CoreLocation
import Foundation
import MapKit

/// 高德 Web 服务客户端。搜索 / 逆地理 / 路径规划走 `restapi.amap.com`。
/// 请求坐标只做一次 WGS-84 → GCJ-02，返回坐标只做一次 GCJ-02 → WGS-84。
/// MapKit 搜索结果按 MapKit 返回值保存，交给高德前再转换一次，不会二次加偏。
@MainActor
final class AMapWebProvider: MapDataProvider {
    let source: MapDataSource = .amap
    private let settings: SettingsStore
    private let session: URLSession
    private typealias LookupPause = (until: ContinuousClock.Instant, error: MapDataError)
    private var backfillPause: LookupPause?
    private var inputTipsPause: LookupPause?
    private static let inputTipsPath = "/v3/assistant/inputtips"

    init(settings: SettingsStore, session: URLSession = .shared) {
        self.settings = settings
        self.session = session
    }

    func autocomplete(query: String, near coordinate: CLLocationCoordinate2D?) async throws -> [SearchSuggestion] {
        if let pause = inputTipsPause, ContinuousClock.now < pause.until { throw pause.error }
        let key = try await requireKey()
        var items = [
            URLQueryItem(name: "key", value: key),
            URLQueryItem(name: "keywords", value: query),
            URLQueryItem(name: "datatype", value: "all")
        ]
        if let coordinate {
            let gcj = CoordinateTransform.wgs84ToGcj02(coordinate)
            items.append(URLQueryItem(name: "location", value: AMapJSON.lonLatString(gcj)))
        }
        let json = try await get(path: Self.inputTipsPath, query: items)
        return AMapRouteParser.suggestions(fromTips: AMapJSON.dictionaries(json["tips"]))
    }

    func search(query: String, near coordinate: CLLocationCoordinate2D?, region: MKCoordinateRegion?) async throws -> [Place] {
        if let center = coordinate ?? region?.center, CLLocationCoordinate2DIsValid(center) {
            do {
                return try await around(keywords: query, types: nil, near: center, radius: 8_000)
            } catch MapDataError.noResults {
                try Task.checkCancellation()
                return try await around(keywords: query, types: nil, near: center, radius: 25_000)
            }
        }
        let key = try await requireKey()
        let json = try await get(path: "/v5/place/text", query: [
            URLQueryItem(name: "key", value: key),
            URLQueryItem(name: "keywords", value: query),
            URLQueryItem(name: "page_size", value: "20"),
            URLQueryItem(name: "show_fields", value: "business")
        ])
        let places = AMapRouteParser.places(from: json["pois"])
        if places.isEmpty { throw MapDataError.noResults }
        return places
    }

    func nearby(category: PlaceCategory, near coordinate: CLLocationCoordinate2D) async throws -> [Place] {
        do {
            return try await around(keywords: category.amapKeywords, types: category.amapTypes, near: coordinate, radius: 5_000)
        } catch MapDataError.noResults {
            try Task.checkCancellation()
            return try await around(keywords: category.amapKeywords, types: nil, near: coordinate, radius: 15_000)
        }
    }

    func lookupStructuredCategory(for place: Place) async throws -> Place? {
        // Resolving a limited detail can still save a pin and schedule a new backfill.
        // Only speculative requests wait. Explicit searches and retries remain available.
        if let pause = backfillPause, ContinuousClock.now < pause.until { throw pause.error }
        let results = try await search(query: place.name, near: place.coordinate, region: nil)
        return POIIconResolver.bestCategoryMatch(for: place, in: results)
    }

    func resolve(_ suggestion: SearchSuggestion, near coordinate: CLLocationCoordinate2D?) async throws -> Place {
        var canRequestAddress = true
        if let poiId = suggestion.poiId, !poiId.isEmpty, poiId != "[]" {
            do {
                let detail = try await placeDetail(id: poiId)
                try Task.checkCancellation()
                return POIIconResolver.carryingSuggestionCategory(detail, from: suggestion)
            } catch {
                try Task.checkCancellation()
                if MapDataError.shouldPauseLookups(error) {
                    // Keep a known pin usable without another network request.
                    guard suggestion.point != nil, !(error is CancellationError) else { throw error }
                    canRequestAddress = false
                }
            }
        }
        if let point = suggestion.point {
            let nearbyPlace = canRequestAddress ? (try? await reverseGeocode(point.coordinate)) : nil
            var place = nearbyPlace ?? Place.fromCoordinate(point.coordinate, name: suggestion.title)
            try Task.checkCancellation()
            // Reverse geocoding may describe an unrelated nearby POI.
            if place.poiId == nil || place.poiId != suggestion.poiId {
                place = POIIconResolver.placeWithoutBorrowedCategory(place)
            }
            place.id = suggestion.id
            place.name = suggestion.title
            if place.address == nil || place.address?.isEmpty == true {
                place.address = suggestion.subtitle
            }
            place.poiId = suggestion.poiId
            return POIIconResolver.carryingSuggestionCategory(place, from: suggestion)
        }
        let results = try await search(query: suggestion.title, near: coordinate, region: nil)
        if let match = POIIconResolver.matchingResolvedPlace(for: suggestion, in: results) {
            return POIIconResolver.carryingSuggestionCategory(match, from: suggestion)
        }
        guard let first = results.first else { throw MapDataError.noResults }
        return POIIconResolver.carryingSuggestionCategory(
            POIIconResolver.placeWithoutBorrowedCategory(first),
            from: suggestion
        )
    }

    func reverseGeocode(_ coordinate: CLLocationCoordinate2D) async throws -> Place {
        guard CLLocationCoordinate2DIsValid(coordinate) else {
            throw MapDataError.locationUnavailable
        }
        let key = try await requireKey()
        let gcj = CoordinateTransform.wgs84ToGcj02(coordinate)
        let json = try await get(path: "/v3/geocode/regeo", query: [
            URLQueryItem(name: "key", value: key),
            URLQueryItem(name: "location", value: AMapJSON.lonLatString(gcj)),
            URLQueryItem(name: "extensions", value: "all"),
            URLQueryItem(name: "radius", value: "200")
        ])
        guard let regeo = AMapJSON.dictionary(json["regeocode"]) else {
            throw MapDataError.amap(L10n.reverseGeocodeFailed)
        }
        let formatted = AMapJSON.string(regeo["formatted_address"])
        let component = AMapJSON.dictionary(regeo["addressComponent"])
        let pois = AMapJSON.dictionaries(regeo["pois"])
        let nearest = pois.first
        let name = AMapJSON.string(nearest?["name"]) ?? formatted ?? L10n.droppedPin
        return Place(
            id: String(format: "amap-geo-%.5f-%.5f", coordinate.latitude, coordinate.longitude),
            name: name,
            category: AMapJSON.string(nearest?["type"]) ?? L10n.placeFallback,
            categoryCode: AMapRouteParser.structuredCategoryCode(
                typecode: nearest?["typecode"],
                type: nearest?["type"]
            ),
            address: formatted,
            point: GeoPoint(coordinate),
            phone: AMapJSON.string(nearest?["tel"]),
            website: nil,
            poiId: AMapJSON.string(nearest?["id"]),
            cityCode: AMapJSON.string(component?["citycode"]),
            adCode: AMapJSON.string(component?["adcode"]),
            cityName: AMapJSON.string(component?["city"]) ?? AMapJSON.string(component?["province"])
        )
    }

    func routes(from origin: CLLocationCoordinate2D, to destination: Place, mode: TransportMode) async throws -> [PlannedRoute] {
        guard CLLocationCoordinate2DIsValid(origin), CLLocationCoordinate2DIsValid(destination.coordinate) else {
            throw MapDataError.locationUnavailable
        }
        switch mode {
        case .driving:
            return try await drivingRoutes(from: origin, to: destination)
        case .walking:
            return try await walkingRoutes(from: origin, to: destination)
        case .transit:
            return try await transitRoutes(from: origin, to: destination)
        }
    }

    private func around(keywords: String?, types: String?, near coordinate: CLLocationCoordinate2D, radius: Int) async throws -> [Place] {
        let key = try await requireKey()
        let gcj = CoordinateTransform.wgs84ToGcj02(coordinate)
        var query = [
            URLQueryItem(name: "key", value: key),
            URLQueryItem(name: "location", value: AMapJSON.lonLatString(gcj)),
            URLQueryItem(name: "radius", value: "\(radius)"),
            URLQueryItem(name: "page_size", value: "20"),
            URLQueryItem(name: "sortrule", value: "distance"),
            URLQueryItem(name: "show_fields", value: "business")
        ]
        if let keywords, !keywords.isEmpty {
            query.append(URLQueryItem(name: "keywords", value: keywords))
        }
        if let types, !types.isEmpty {
            query.append(URLQueryItem(name: "types", value: types))
        }
        let json = try await get(path: "/v5/place/around", query: query)
        let places = AMapRouteParser.places(from: json["pois"])
        if places.isEmpty { throw MapDataError.noResults }
        return places
    }

    private func placeDetail(id: String) async throws -> Place {
        let key = try await requireKey()
        let json = try await get(path: "/v5/place/detail", query: [
            URLQueryItem(name: "key", value: key),
            URLQueryItem(name: "id", value: id),
            URLQueryItem(name: "show_fields", value: "business")
        ])
        let places = AMapRouteParser.places(from: json["pois"])
        guard let first = places.first else { throw MapDataError.noResults }
        return first
    }

    private func drivingRoutes(from origin: CLLocationCoordinate2D, to destination: Place) async throws -> [PlannedRoute] {
        let key = try await requireKey()
        let originGcj = CoordinateTransform.wgs84ToGcj02(origin)
        let destGcj = CoordinateTransform.wgs84ToGcj02(destination.coordinate)
        var query = [
            URLQueryItem(name: "key", value: key),
            URLQueryItem(name: "origin", value: AMapJSON.lonLatString(originGcj)),
            URLQueryItem(name: "destination", value: AMapJSON.lonLatString(destGcj)),
            URLQueryItem(name: "strategy", value: "32"),
            URLQueryItem(name: "show_fields", value: "cost,polyline,navi,tmcs")
        ]
        if let poiId = destination.poiId {
            query.append(URLQueryItem(name: "destination_id", value: poiId))
        }
        let json = try await get(path: "/v5/direction/driving", query: query)
        let planned = AMapRouteParser.pathRoutes(from: json, mode: .driving, fallbackPrefix: L10n.drivingRoutePrefix)
        if planned.isEmpty { throw MapDataError.noResults }
        return planned
    }

    private func walkingRoutes(from origin: CLLocationCoordinate2D, to destination: Place) async throws -> [PlannedRoute] {
        let key = try await requireKey()
        let originGcj = CoordinateTransform.wgs84ToGcj02(origin)
        let destGcj = CoordinateTransform.wgs84ToGcj02(destination.coordinate)
        let json = try await get(path: "/v5/direction/walking", query: [
            URLQueryItem(name: "key", value: key),
            URLQueryItem(name: "origin", value: AMapJSON.lonLatString(originGcj)),
            URLQueryItem(name: "destination", value: AMapJSON.lonLatString(destGcj)),
            URLQueryItem(name: "alternative_route", value: "3"),
            URLQueryItem(name: "show_fields", value: "cost,polyline,navi")
        ])
        let planned = AMapRouteParser.pathRoutes(from: json, mode: .walking, fallbackPrefix: L10n.walkingRoutePrefix)
        if planned.isEmpty { throw MapDataError.noResults }
        return planned
    }

    private func transitRoutes(from origin: CLLocationCoordinate2D, to destination: Place) async throws -> [PlannedRoute] {
        let key = try await requireKey()
        let originPlace = try await reverseGeocode(origin)
        try Task.checkCancellation()
        var destPlace = destination
        if destPlace.cityCode == nil {
            do {
                destPlace = try await reverseGeocode(destination.coordinate)
            } catch {
                if MapDataError.shouldPauseLookups(error) { throw error }
            }
            try Task.checkCancellation()
        }
        let originGcj = CoordinateTransform.wgs84ToGcj02(origin)
        let destGcj = CoordinateTransform.wgs84ToGcj02(destination.coordinate)

        if let city1 = originPlace.cityCode, let city2 = destPlace.cityCode ?? originPlace.cityCode {
            do {
                let planned = try await requestTransitV5(
                    key: key,
                    origin: originGcj,
                    destination: destGcj,
                    city1: city1,
                    city2: city2,
                    originAdcode: originPlace.adCode,
                    destAdcode: destPlace.adCode
                )
                if !planned.isEmpty { return planned }
            } catch {
                try Task.checkCancellation()
                if MapDataError.shouldPauseLookups(error) { throw error }
                // Fall through to the v3 integrated transit API.
            }
        }

        let city = originPlace.cityCode ?? originPlace.cityName
        let cityd = destPlace.cityCode ?? destPlace.cityName ?? city
        guard let city, let cityd else {
            throw MapDataError.amap(L10n.cannotDetermineTransitCity)
        }
        let planned = try await requestTransitV3(
            key: key,
            origin: originGcj,
            destination: destGcj,
            city: city,
            cityd: cityd
        )
        if planned.isEmpty { throw MapDataError.transitUnavailable }
        return planned
    }

    private func requestTransitV5(
        key: String,
        origin: CLLocationCoordinate2D,
        destination: CLLocationCoordinate2D,
        city1: String,
        city2: String,
        originAdcode: String?,
        destAdcode: String?
    ) async throws -> [PlannedRoute] {
        var query = [
            URLQueryItem(name: "key", value: key),
            URLQueryItem(name: "origin", value: AMapJSON.lonLatString(origin)),
            URLQueryItem(name: "destination", value: AMapJSON.lonLatString(destination)),
            URLQueryItem(name: "city1", value: city1),
            URLQueryItem(name: "city2", value: city2),
            URLQueryItem(name: "AlternativeRoute", value: "5"),
            URLQueryItem(name: "show_fields", value: "cost,polyline,navi")
        ]
        if let originAdcode {
            query.append(URLQueryItem(name: "ad1", value: originAdcode))
        }
        if let destAdcode {
            query.append(URLQueryItem(name: "ad2", value: destAdcode))
        }
        let json = try await get(path: "/v5/direction/transit/integrated", query: query)
        return AMapRouteParser.transitRoutes(from: json, originGCJ: origin, destinationGCJ: destination)
    }

    private func requestTransitV3(
        key: String,
        origin: CLLocationCoordinate2D,
        destination: CLLocationCoordinate2D,
        city: String,
        cityd: String
    ) async throws -> [PlannedRoute] {
        let json = try await get(path: "/v3/direction/transit/integrated", query: [
            URLQueryItem(name: "key", value: key),
            URLQueryItem(name: "origin", value: AMapJSON.lonLatString(origin)),
            URLQueryItem(name: "destination", value: AMapJSON.lonLatString(destination)),
            URLQueryItem(name: "city", value: city),
            URLQueryItem(name: "cityd", value: cityd),
            URLQueryItem(name: "extensions", value: "all"),
            URLQueryItem(name: "strategy", value: "0")
        ])
        return AMapRouteParser.transitRoutes(from: json, originGCJ: origin, destinationGCJ: destination)
    }

    private func requireKey() async throws -> String {
        await settings.waitForAMapKey()
        try Task.checkCancellation()
        let key = settings.resolvedAMapKey
        guard !key.isEmpty else { throw MapDataError.missingAMapKey }
        return key
    }

    private func get(path: String, query: [URLQueryItem]) async throws -> [String: Any] {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "restapi.amap.com"
        components.path = path
        components.queryItems = query
        guard let url = components.url else {
            throw MapDataError.network(L10n.cannotBuildAMapRequest)
        }
        try Task.checkCancellation()
        let request = URLRequest(url: url, timeoutInterval: 15)
        let (data, response) = try await session.data(for: request)
        try Task.checkCancellation()
        let status = (response as? HTTPURLResponse)?.statusCode ?? 200
        let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        if let json, (200...299).contains(status), AMapJSON.statusOK(json) { return json }
        let error = status == 429
            ? MapDataError.amapRateLimited(L10n.amapTooFrequent)
            : json.map(AMapJSON.serviceError)
        if let error, case .amapRateLimited = error {
            backfillPause = (.now + .seconds(15), error)
            // Only the input-tips endpoint can pause typing. Submit remains available.
            if path == Self.inputTipsPath {
                inputTipsPause = (.now + .seconds(2), error)
            }
            throw error
        }
        guard (200...299).contains(status) else {
            throw MapDataError.network(L10n.amapUnreachable)
        }
        throw error ?? MapDataError.network(L10n.amapUnreadable)
    }
}
