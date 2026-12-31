import CoreLocation
import Foundation
import MapKit
import OSLog

@MainActor
final class AppleMapKitProvider: MapDataProvider {
    let source: MapDataSource = .appleMapKit
    private static let log = Logger(subsystem: "com.mapsbaseline.Maps", category: "LocalSearch")

    enum SearchRequest {
        case text(MKLocalSearch.Request)
        case points(MKLocalPointsOfInterestRequest)
    }

    private let perform: (SearchRequest) async throws -> [Place]

    init(perform: ((SearchRequest) async throws -> [Place])? = nil) {
        self.perform = perform ?? Self.startSearch
    }

    func autocomplete(query: String, near coordinate: CLLocationCoordinate2D?) async throws -> [SearchSuggestion] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        do {
            // The delegate callback carries no request ID. Never share it between fragments.
            return try await CompleterBridge().suggestions(for: trimmed, near: coordinate)
        } catch {
            try Task.checkCancellation()
            Self.recordFailure(error, operation: "autocomplete")
            throw MapDataError.searchFailure(error)
        }
    }

    func search(query: String, near coordinate: CLLocationCoordinate2D?, region: MKCoordinateRegion?) async throws -> [Place] {
        let category = PlaceCategory.all.first { $0.title == query || $0.mapKitQuery == query }
        return try await searchPlaces(query: query, category: category, near: coordinate, region: region)
    }

    func nearby(category: PlaceCategory, near coordinate: CLLocationCoordinate2D) async throws -> [Place] {
        try await searchPlaces(query: category.mapKitQuery, category: category, near: coordinate, region: nil, preferPOI: true)
    }

    private func searchPlaces(
        query: String, category: PlaceCategory?, near coordinate: CLLocationCoordinate2D?,
        region: MKCoordinateRegion?, preferPOI: Bool = false, completion: MKLocalSearchCompletion? = nil
    ) async throws -> [Place] {
        let visible = region.flatMap {
            CLLocationCoordinate2DIsValid($0.center) && $0.span.latitudeDelta > 0 && $0.span.longitudeDelta > 0 ? $0 : nil
        }
        let center = coordinate.flatMap { CLLocationCoordinate2DIsValid($0) ? $0 : nil } ?? visible?.center
        func around(_ meters: Double) -> MKCoordinateRegion? {
            center.map { MKCoordinateRegion(center: $0, latitudinalMeters: meters, longitudinalMeters: meters) }
        }
        func text(_ region: MKCoordinateRegion?, poiOnly: Bool = false) -> SearchRequest {
            let request = MKLocalSearch.Request()
            request.naturalLanguageQuery = query
            request.resultTypes = poiOnly ? .pointOfInterest : [.pointOfInterest, .address]
            if let region { request.region = region }
            return .text(request)
        }

        var requests: [SearchRequest] = []
        if let completion {
            let request = MKLocalSearch.Request(completion: completion)
            if let area = around(20_000) { request.region = area }
            requests.append(.text(request))
        }
        if let poi = category?.mapKitPOI, let center {
            // A category request can throw MKError 5 in mainland China even when
            // natural language search returns many nearby results for the same word.
            let points = MKLocalPointsOfInterestRequest(center: center, radius: 4_000)
            points.pointOfInterestFilter = MKPointOfInterestFilter(including: [poi])
            let local = text(around(8_000))
            requests += preferPOI ? [.points(points), local] : [local, .points(points)]
            requests.append(text(around(30_000), poiOnly: true))
        } else {
            requests.append(text(visible ?? around(12_000)))
            requests.append(text(around(40_000)))
        }

        var failure = MapDataError.noResults
        for request in requests {
            try Task.checkCancellation()
            do {
                let results = try await perform(request)
                try Task.checkCancellation()
                var places = results
                if let center, category != nil {
                    let origin = GeoPoint(center)
                    // MapKit treats region as a hint, so exclude distant namesakes.
                    places = results.map { ($0, $0.point.distance(to: origin)) }
                        .filter { $0.1 <= 15_000 }
                        .sorted { $0.1 < $1.1 }
                        .map(\.0)
                }
                if !places.isEmpty { return Array(places.prefix(25)) }
                failure = .noResults
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                try Task.checkCancellation()
                switch request {
                case .points: Self.recordFailure(error, operation: "category")
                case .text: Self.recordFailure(error, operation: completion == nil ? "text" : "resolve")
                }
                failure = MapDataError.searchFailure(error)
                if case .throttled = failure { break }
                if MapDataError.isOffline(error) { break }
            }
        }
        throw failure
    }

    private static func recordFailure(_ error: Error, operation: String) {
        let nsError = error as NSError
        log.debug("\(operation, privacy: .public) failed: \(nsError.domain, privacy: .public) \(nsError.code)")
    }

    func resolve(_ suggestion: SearchSuggestion, near coordinate: CLLocationCoordinate2D?) async throws -> Place {
        if suggestion.completion != nil {
            let places = try await searchPlaces(
                query: suggestion.title, category: nil, near: coordinate, region: nil, completion: suggestion.completion
            )
            if let match = POIIconResolver.matchingResolvedPlace(for: suggestion, in: places) {
                return POIIconResolver.carryingSuggestionCategory(match, from: suggestion)
            }
            if let first = places.first {
                return POIIconResolver.carryingSuggestionCategory(
                    POIIconResolver.placeWithoutBorrowedCategory(first),
                    from: suggestion
                )
            }
            throw MapDataError.noResults
        }

        if let point = suggestion.point {
            let place = try? await reverseGeocode(point.coordinate)
            try Task.checkCancellation()
            if var place {
                place.name = suggestion.title
                if place.address == nil || place.address?.isEmpty == true {
                    place.address = suggestion.subtitle
                }
                return POIIconResolver.carryingSuggestionCategory(place, from: suggestion)
            }
            return POIIconResolver.carryingSuggestionCategory(
                Place(
                    id: suggestion.id,
                    name: suggestion.title,
                    category: suggestion.category,
                    categoryCode: suggestion.categoryCode,
                    address: suggestion.subtitle,
                    point: point,
                    phone: nil,
                    website: nil,
                    poiId: suggestion.poiId,
                    cityCode: nil,
                    adCode: nil
                ),
                from: suggestion
            )
        }

        let places = try await searchPlaces(
            query: suggestion.title, category: nil, near: coordinate, region: nil, completion: suggestion.completion
        )
        if let match = POIIconResolver.matchingResolvedPlace(for: suggestion, in: places) {
            return POIIconResolver.carryingSuggestionCategory(match, from: suggestion)
        }
        guard let first = places.first else { throw MapDataError.noResults }
        return POIIconResolver.carryingSuggestionCategory(
            POIIconResolver.placeWithoutBorrowedCategory(first),
            from: suggestion
        )
    }

    func lookupStructuredCategory(for place: Place) async throws -> Place? {
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = place.name
        request.resultTypes = .pointOfInterest
        request.region = MKCoordinateRegion(
            center: place.coordinate,
            latitudinalMeters: 300,
            longitudinalMeters: 300
        )
        let results = try await perform(.text(request))
        return POIIconResolver.bestCategoryMatch(for: place, in: results)
    }

    func lookupSuggestionCategory(_ suggestion: SearchSuggestion) async throws -> SearchSuggestion {
        if POIIconResolver.isStructuredCategoryCode(suggestion.categoryCode) {
            return suggestion
        }
        guard let completion = suggestion.completion else { return suggestion }
        // A badge lookup must not expand into multiple global text searches.
        try Task.checkCancellation()
        let results = try await perform(.text(MKLocalSearch.Request(completion: completion)))
        try Task.checkCancellation()
        guard let match = POIIconResolver.bestCategoryMatch(
            forName: suggestion.title,
            near: suggestion.point,
            in: results
        ) else {
            return suggestion
        }
        var resolved = suggestion
        resolved.category = match.category
        resolved.categoryCode = match.categoryCode
        return resolved
    }

    func reverseGeocode(_ coordinate: CLLocationCoordinate2D) async throws -> Place {
        guard CLLocationCoordinate2DIsValid(coordinate) else {
            throw MapDataError.locationUnavailable
        }
        let geocoder = CLGeocoder()
        let location = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
        let marks = try await withTaskCancellationHandler {
            try await geocoder.reverseGeocodeLocation(location)
        } onCancel: {
            geocoder.cancelGeocode()
        }
        let mark = marks.first
        let name = mark?.name ?? mark?.thoroughfare ?? "地图选点"
        let address = Self.joinedAddress([
            mark?.administrativeArea,
            mark?.locality,
            mark?.subLocality,
            mark?.thoroughfare,
            mark?.subThoroughfare
        ].compactMap { $0 }.filter { !$0.isEmpty })
        return Place(
            id: String(format: "geo-%.5f-%.5f", coordinate.latitude, coordinate.longitude),
            name: name,
            category: "地点",
            categoryCode: nil,
            address: address.isEmpty ? mark?.name : address,
            point: GeoPoint(coordinate),
            phone: nil,
            website: nil,
            poiId: nil,
            cityCode: nil,
            adCode: nil,
            cityName: mark?.locality
        )
    }

    func routes(from origin: CLLocationCoordinate2D, to destination: Place, mode: TransportMode) async throws -> [PlannedRoute] {
        guard CLLocationCoordinate2DIsValid(origin), CLLocationCoordinate2DIsValid(destination.coordinate) else {
            throw MapDataError.locationUnavailable
        }
        if mode == .transit {
            return [try await transitETARoute(from: origin, to: destination)]
        }
        var planned = try await calculateRoutes(from: origin, to: destination, mode: mode)
        if planned.isEmpty { throw MapDataError.noResults }
        for index in planned.indices {
            if let start = planned[index].coordinates.first {
                let shifted = CoordinateTransform.wgs84ToGcj02(origin)
                planned[index].usesGCJGeometry = start.distance(to: GeoPoint(shifted)) + 50 < start.distance(to: GeoPoint(origin))
            }
        }
        return planned
    }

    func transitETARoute(from origin: CLLocationCoordinate2D, to destination: Place) async throws -> PlannedRoute {
        let eta = try await calculateETA(from: origin, to: destination)
        let distance = eta.distance > 0 ? eta.distance : GeoPoint(origin).distance(to: destination.point)
        return PlannedRoute(
            id: "mk-transit-eta",
            name: "公交预计到达",
            distanceMeters: distance,
            durationSeconds: eta.expectedTravelTime,
            coordinates: [],
            steps: [
                RouteStep(
                    id: "mk-transit-eta-step",
                    instruction: "Apple 地图可提供该路线的公交方案与到站时间",
                    distanceMeters: distance,
                    point: destination.point,
                    symbolName: "bus.fill"
                )
            ],
            mode: .transit,
            sourceLabel: "Apple 地图仅提供公交预计时间，完整换乘方案请在 Apple 地图中查看。",
            isETAOnly: true,
            departureDate: eta.expectedDepartureDate,
            arrivalDate: eta.expectedArrivalDate
        )
    }

    /// Mainland China asks MapKit to start from the device location.
    /// `MKMapItem.forCurrentLocation()` carries no coordinate, so a failed
    /// current-location request falls back to the explicit Core Location fix.
    /// Destination coordinates stay exactly as MapKit search returned them.
    private func calculateRoutes(
        from origin: CLLocationCoordinate2D,
        to destination: Place,
        mode: TransportMode
    ) async throws -> [PlannedRoute] {
        if MapKitDirectionsOrigin.prefersCurrentLocationItem(for: origin) {
            do {
                let planned = try await requestRoutes(
                    source: .forCurrentLocation(),
                    destination: destination,
                    mode: mode
                )
                if !planned.isEmpty { return planned }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                try Task.checkCancellation()
                if MapDataError.isOffline(error) || MapDataError.shouldPauseLookups(error) { throw error }
            }
        }
        return try await requestRoutes(
            source: MKMapItem(placemark: MKPlacemark(coordinate: origin)),
            destination: destination,
            mode: mode
        )
    }

    private func requestRoutes(
        source: MKMapItem,
        destination: Place,
        mode: TransportMode
    ) async throws -> [PlannedRoute] {
        let request = MKDirections.Request()
        request.source = source
        request.destination = MKMapItem(placemark: MKPlacemark(coordinate: destination.coordinate))
        request.transportType = mode.mapKitType
        request.requestsAlternateRoutes = true
        if mode == .driving { request.departureDate = Date() }
        let directions = MKDirections(request: request)
        let response = try await withTaskCancellationHandler {
            try await directions.calculate()
        } onCancel: {
            directions.cancel()
        }
        return response.routes.enumerated().map { index, route in
            Self.makeRoute(route, index: index, mode: mode)
        }
    }

    func drivingETA(from origin: CLLocationCoordinate2D, to destination: Place) async throws -> DrivingETA {
        let response = try await calculateETA(from: origin, to: destination, mode: .driving)
        return DrivingETA(distance: response.distance, duration: response.expectedTravelTime)
    }

    private func calculateETA(
        from origin: CLLocationCoordinate2D,
        to destination: Place,
        mode: TransportMode = .transit
    ) async throws -> MKDirections.ETAResponse {
        if MapKitDirectionsOrigin.prefersCurrentLocationItem(for: origin) {
            do {
                return try await requestETA(source: .forCurrentLocation(), destination: destination, mode: mode)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                try Task.checkCancellation()
                if MapDataError.isOffline(error) || MapDataError.shouldPauseLookups(error) { throw error }
            }
        }
        return try await requestETA(
            source: MKMapItem(placemark: MKPlacemark(coordinate: origin)),
            destination: destination, mode: mode
        )
    }

    private func requestETA(source: MKMapItem, destination: Place, mode: TransportMode) async throws -> MKDirections.ETAResponse {
        let request = MKDirections.Request()
        request.source = source
        request.destination = MKMapItem(placemark: MKPlacemark(coordinate: destination.coordinate))
        request.transportType = mode.mapKitType
        if mode == .driving { request.departureDate = Date() }
        request.requestsAlternateRoutes = false
        let directions = MKDirections(request: request)
        return try await withTaskCancellationHandler {
            try await directions.calculateETA()
        } onCancel: {
            directions.cancel()
        }
    }

    private static func startSearch(_ request: SearchRequest) async throws -> [Place] {
        let search: MKLocalSearch
        switch request {
        case .text(let request): search = MKLocalSearch(request: request)
        case .points(let request): search = MKLocalSearch(request: request)
        }
        let response = try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await search.start()
        } onCancel: {
            search.cancel()
        }
        try Task.checkCancellation()
        return response.mapItems.compactMap(Self.place(from:))
    }

    private static func place(from item: MKMapItem) -> Place? {
        let coordinate = item.placemark.coordinate
        guard CLLocationCoordinate2DIsValid(coordinate) else { return nil }
        let name = item.name ?? item.placemark.name ?? "未命名地点"
        let address = formattedAddress(item.placemark)
        return Place(
            id: item.identifier?.rawValue ?? "\(name)-\(coordinate.latitude)-\(coordinate.longitude)",
            name: name,
            category: localizedCategory(item.pointOfInterestCategory) ?? item.placemark.areasOfInterest?.first,
            categoryCode: item.pointOfInterestCategory?.rawValue,
            address: address,
            point: GeoPoint(coordinate),
            phone: item.phoneNumber,
            website: item.url?.absoluteString,
            poiId: item.identifier?.rawValue,
            cityCode: nil,
            adCode: nil,
            cityName: item.placemark.locality
        )
    }

    private static func formattedAddress(_ placemark: MKPlacemark) -> String? {
        let parts = [
            placemark.administrativeArea,
            placemark.locality,
            placemark.subLocality,
            placemark.thoroughfare,
            placemark.subThoroughfare
        ]
        .compactMap { $0 }
        .filter { !$0.isEmpty }
        if parts.isEmpty { return placemark.title }
        return joinedAddress(parts)
    }

    static func joinedAddress(_ parts: [String]) -> String {
        parts.reduce(into: "") { result, part in
            guard !part.isEmpty else { return }
            if result.isEmpty {
                result = part
                return
            }
            let needsSpace = result.last?.isASCII == true || part.first?.isASCII == true
            result += (needsSpace ? " " : "") + part
        }
    }

    private static func makeRoute(_ route: MKRoute, index: Int, mode: TransportMode) -> PlannedRoute {
        let polyline = route.polyline
        var coords = Array(repeating: kCLLocationCoordinate2DInvalid, count: polyline.pointCount)
        polyline.getCoordinates(&coords, range: NSRange(location: 0, length: polyline.pointCount))
        let points = coords.filter { CLLocationCoordinate2DIsValid($0) }.map(GeoPoint.init)
        let steps = route.steps.enumerated().compactMap { offset, step -> RouteStep? in
            let instruction = step.instructions.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !instruction.isEmpty else { return nil }
            return RouteStep(
                id: "mk-\(index)-\(offset)",
                instruction: instruction,
                distanceMeters: step.distance,
                point: stepManeuverPoint(step),
                symbolName: symbol(for: instruction, mode: mode)
            )
        }
        let name = route.name.isEmpty ? "路线 \(index + 1)" : route.name
        return PlannedRoute(
            id: "mk-route-\(index)-\(Int(exactly: route.distance.rounded(.towardZero)) ?? 0)",
            name: name,
            distanceMeters: route.distance,
            durationSeconds: route.expectedTravelTime,
            coordinates: points,
            steps: steps,
            mode: mode,
            source: .appleMapKit,
            isPreferredAppleRoute: index == 0
        )
    }

    /// `MKPolyline.coordinate` is the overlay's bounding-box center, not the maneuver.
    /// The last vertex is the end of the step, which is the point guidance should match.
    private static func stepManeuverPoint(_ step: MKRoute.Step) -> GeoPoint? {
        let polyline = step.polyline
        guard polyline.pointCount > 0 else { return nil }
        var coords = Array(repeating: kCLLocationCoordinate2DInvalid, count: polyline.pointCount)
        polyline.getCoordinates(&coords, range: NSRange(location: 0, length: polyline.pointCount))
        guard let last = coords.last(where: { CLLocationCoordinate2DIsValid($0) }) else { return nil }
        return GeoPoint(last)
    }

    private static func localizedCategory(_ category: MKPointOfInterestCategory?) -> String? {
        guard let category else { return nil }
        switch category {
        case .restaurant: return "餐厅"
        case .cafe: return "咖啡"
        case .bakery: return "面包店"
        case .park: return "公园"
        case .parking: return "停车场"
        case .gasStation: return "加油站"
        case .hotel: return "酒店"
        case .foodMarket: return "超市"
        case .hospital: return "医院"
        case .pharmacy: return "药店"
        case .bank: return "银行"
        case .atm: return "ATM"
        case .publicTransport: return "公共交通"
        case .airport: return "机场"
        case .store: return "商店"
        case .museum: return "博物馆"
        case .theater: return "剧院"
        case .nightlife: return "夜生活"
        case .fitnessCenter: return "健身"
        case .school: return "学校"
        case .university: return "大学"
        case .library: return "图书馆"
        case .postOffice: return "邮局"
        case .police: return "警察局"
        case .fireStation: return "消防站"
        case .beach: return "海滩"
        case .nationalPark: return "国家公园"
        case .zoo: return "动物园"
        case .aquarium: return "水族馆"
        case .stadium: return "体育场"
        case .movieTheater: return "电影院"
        default: return category.rawValue.replacingOccurrences(of: "MKPOICategory", with: "")
        }
    }

    private static func symbol(for instruction: String, mode: TransportMode) -> String {
        let text = instruction.lowercased()
        if text.contains("左") || text.contains("left") { return "arrow.turn.up.left" }
        if text.contains("右") || text.contains("right") { return "arrow.turn.up.right" }
        if text.contains("到达") || text.contains("arrive") || text.contains("destination") { return "flag.checkered" }
        if mode == .walking { return "figure.walk" }
        if mode == .transit { return "bus.fill" }
        return "arrow.up"
    }
}

/// Chooses the MapKit directions source for a Core Location origin.
///
/// `MKMapItem.forCurrentLocation()` is a sentinel: Apple documents that it
/// contains no coordinate data. It is used only so MapKit can resolve the
/// device location itself. Callers must never read its placemark as a route origin.
enum MapKitDirectionsOrigin {
    static func prefersCurrentLocationItem(for origin: CLLocationCoordinate2D) -> Bool {
        CoordinateTransform.isInChina(origin)
    }

    static func currentLocationItemHasCoordinate(_ item: MKMapItem) -> Bool {
        item.isCurrentLocation && CLLocationCoordinate2DIsValid(item.placemark.coordinate)
            && !(item.placemark.coordinate.latitude == 0 && item.placemark.coordinate.longitude == 0)
    }
}

@MainActor
private final class CompleterBridge: NSObject, @preconcurrency MKLocalSearchCompleterDelegate {
    private let completer = MKLocalSearchCompleter()
    private var continuation: CheckedContinuation<[SearchSuggestion], Error>?
    private var timeout: Task<Void, Never>?

    override init() {
        super.init()
        completer.delegate = self
        completer.resultTypes = [.pointOfInterest, .address, .query]
    }

    func suggestions(for query: String, near coordinate: CLLocationCoordinate2D?) async throws -> [SearchSuggestion] {
        try Task.checkCancellation()
        if let coordinate, CLLocationCoordinate2DIsValid(coordinate) {
            completer.region = MKCoordinateRegion(center: coordinate, latitudinalMeters: 30_000, longitudinalMeters: 30_000)
        }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                guard !Task.isCancelled else {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                self.continuation = continuation
                timeout = Task { [weak self] in
                    do { try await Task.sleep(for: .seconds(8)) } catch { return }
                    self?.finish(.failure(URLError(.timedOut)))
                }
                completer.queryFragment = query
            }
        } onCancel: {
            Task { @MainActor in
                self.finish(.failure(CancellationError()))
            }
        }
    }

    func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        let suggestions = completer.results.prefix(12).enumerated().map { index, item in
            SearchSuggestion(
                id: "mk-complete-\(index)-\(item.title)-\(item.subtitle)",
                title: item.title,
                subtitle: item.subtitle,
                point: nil,
                poiId: nil,
                completion: item
            )
        }
        finish(.success(Array(suggestions)))
    }

    func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {
        finish(.failure(error))
    }

    private func finish(_ result: Result<[SearchSuggestion], Error>) {
        guard let continuation else { return }
        self.continuation = nil
        timeout?.cancel()
        timeout = nil
        completer.delegate = nil
        completer.cancel()
        continuation.resume(with: result)
    }
}
